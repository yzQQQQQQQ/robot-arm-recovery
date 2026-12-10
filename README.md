# Orin 双臂 CAN 复位

归档 2026-12-11 在大圣机器人上完成的恢复过程。适用于已核对左右臂接口为 `can1` 和 `can2`、使用 500 kbps CAN 和 ROS 2 Humble 的 Orin。换机器人时先核对接口和驱动配置。`start` 默认读取本机已有的 `~/new_robot_wall75/robot_env.bash`，也可用 `ROBOT_ENV_FILE` 指定该设备的 ROS 环境脚本。

```bash
bash recover_arms.sh status
bash recover_arms.sh reset
bash recover_arms.sh start
```

- `status` 是默认入口，查看 CAN 状态、发送队列及控制器。
- `reset` 在确认双臂已支撑后，停止现有厂家控制栈。确认进程退出才复位两路 CAN，依次设置 500 kbps、100 ms 自动重启间隔、1000 帧发送队列长度。旧控制栈退出会使双臂和夹爪失能。
- `start` 要求现场再次确认。两路 CAN 接口均处于 `ERROR-ACTIVE` 且发送队列为空时，启动一套厂家控制栈。启动会使双臂和夹爪回零，日志位置会打印在终端。

看到驱动日志 `Successfully activated!` 后，再用 `status` 核对五个控制器均为 `active`，最后用实时关节反馈确认双臂到位。`start` 输出启动 PID 仅表示启动请求已发出。

本次实机复位后，两路 CAN 在 7 秒采样内保持 `ERROR-ACTIVE` 和零队列。收到 701 帧完整的 14 轴反馈，最大零位偏差 0.002°，反馈最大速度 0.000°/秒。归档脚本增加了独立入口和现场确认，上传前仅在 Orin 验证语法及只读状态入口。
