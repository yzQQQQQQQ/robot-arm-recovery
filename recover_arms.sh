#!/usr/bin/env bash
set -euo pipefail

controller_pattern='^/opt/ros/humble/lib/controller_manager/ros2_control_node([[:space:]]|$)'
moveit_pattern='^/opt/ros/humble/lib/moveit_ros_move_group/move_group([[:space:]]|$)'
mode=${1:-status}
env_file=${ROBOT_ENV_FILE:-$HOME/new_robot_wall75/robot_env.bash}

fail() { printf '%s\n' "$*" >&2; exit 1; }

confirm() {
    local token=$1 message=$2 answer
    [[ -t 0 ]] || fail 'Run this command with a terminal at the robot.'
    printf '%s\n' "$message"
    read -r -p "Type $token to continue: " answer
    [[ "$answer" == "$token" ]] || fail 'Cancelled.'
}

can_ready() {
    local iface=$1 link queue
    link=$(ip -details link show dev "$iface") &&
        queue=$(tc -s qdisc show dev "$iface") &&
        [[ "$link" == *'can state ERROR-ACTIVE '* && "$link" == *'bitrate 500000 '* &&
           "$queue" == *'backlog 0b 0p'* ]]
}

show_can() {
    local iface=$1
    printf '\n%s\n' "$iface"
    ip -details link show dev "$iface" | grep -E 'can state|bitrate'
    tc -s qdisc show dev "$iface" | grep backlog
}

load_ros() {
    [[ -r "$env_file" ]] || fail "Cannot read ROS environment: $env_file"
    # ROS workspace setup files may read unset variables.
    set +u
    source "$env_file"
    set -u
    command -v ros2 >/dev/null || fail 'ROS 2 is unavailable.'
}

show_status() {
    show_can can1
    show_can can2
    printf '\nController manager processes\n'
    pgrep -af "$controller_pattern" || true
    if [[ -r "$env_file" ]]; then
        load_ros
        printf '\nControllers\n'
        timeout 7 ros2 control list_controllers || printf 'Controller states unavailable.\n' >&2
    fi
}

no_control_stack() {
    ! pgrep -f "$controller_pattern|$moveit_pattern" >/dev/null
}

stop_existing_stack() {
    local -a managers=() planners=()
    local manager launch planner command
    mapfile -t managers < <(pgrep -f "$controller_pattern" || true)
    mapfile -t planners < <(pgrep -f "$moveit_pattern" || true)
    if ((${#managers[@]} == 0 && ${#planners[@]} == 0)); then return; fi
    ((${#managers[@]} == 1 && ${#planners[@]} <= 1)) || fail 'Expected at most one arm control stack.'
    manager=${managers[0]}
    launch=$(ps -o ppid= -p "$manager" | tr -d ' ')
    [[ "$launch" =~ ^[0-9]+$ && "$launch" -gt 1 && -r /proc/$launch/cmdline ]] || fail 'Cannot identify the controller launch owner.'
    command=$(tr '\0' ' ' < "/proc/$launch/cmdline")
    [[ "$command" == *'ros2 launch em_robot_moveit_config demo.launch.py '* &&
       "$command" == *'simulation:=false '* && "$command" == *'hardware:=can '* ]] || fail 'The running launch differs from the verified real arm launch.'
    if ((${#planners[@]} == 1)); then
        planner=${planners[0]}
        [[ $(ps -o ppid= -p "$planner" | tr -d ' ') == "$launch" ]] || fail 'MoveIt belongs to a different launch.'
    fi
    kill -INT "$launch"
    for _ in {1..48}; do
        if ! kill -0 "$launch" 2>/dev/null && no_control_stack; then return; fi
        sleep .25
    done
    fail 'The control stack is still present. CAN was left unchanged.'
}

reset_can() {
    local iface
    for iface in can1 can2; do ip link show dev "$iface" >/dev/null; done
    if pgrep -af 'run_github_coarse.py|right_return_zero.py|run_fine.sh|wrist_auto.py'; then
        fail 'An arm operation is open. Finish it before resetting.'
    fi
    confirm RESET 'Stop arm commands, empty the grippers and secure both arms against dropping before shutdown.'
    sudo -v
    stop_existing_stack
    for iface in can1 can2; do
        sudo -n ip link set dev "$iface" down
        sudo -n ip link set dev "$iface" type can bitrate 500000 restart-ms 100
        sudo -n ip link set dev "$iface" txqueuelen 1000
        sudo -n ip link set dev "$iface" up
    done
    show_can can1
    show_can can2
    can_ready can1 && can_ready can2 || fail 'CAN is not ready. Leave arm control stopped.'
}

start_arms() {
    local log
    load_ros
    no_control_stack || fail 'A control stack is already running.'
    can_ready can1 && can_ready can2 || fail 'Both CAN interfaces need ERROR-ACTIVE and an empty send queue.'
    confirm HOME 'Starting moves both arms and closes the grippers to find zero. Clear the sweep area and keep the hardware emergency stop within reach.'
    no_control_stack || fail 'A control stack appeared while waiting for confirmation.'
    can_ready can1 && can_ready can2 || fail 'CAN is no longer ready.'
    mkdir -p "$HOME/restore_session_logs"
    log=$(mktemp "$HOME/restore_session_logs/arm_can_reset_$(date +%Y%m%d_%H%M%S).XXXXXX.log")
    nohup ros2 launch em_robot_moveit_config demo.launch.py simulation:=false hardware:=can use_rviz:=false \
        > "$log" 2>&1 < /dev/null 9>&- &
    printf 'Launch PID %s\nLog %s\nCheck activation and fresh joint feedback before use.\n' "$!" "$log"
}

case "$mode" in
    status) show_status ;;
    reset|start)
        exec 9>"$HOME/.right_green_coarse.lock"
        flock -n 9 || fail 'A coarse positioning or recovery process is running.'
        if [[ "$mode" == reset ]]; then reset_can; else start_arms; fi
        ;;
    -h|--help) printf 'Usage: bash recover_arms.sh [status|reset|start]\n' ;;
    *) fail 'Usage: bash recover_arms.sh [status|reset|start]' ;;
esac
