# BLE 与动作映射

Sticky 是 Central，小车是 Peripheral。连接要求广播中的完整设备名称和扫描响应中的服务 UUID 一致。

| GATT | UUID |
| --- | --- |
| Service | `a2f39c10-7e4b-4d21-8a61-0f3bc9d15001` |
| Write、Read 和 Notify 特征 | `a2f39c11-7e4b-4d21-8a61-0f3bc9d15001` |

连接后，Central 订阅 Notify，写入 `RV1`。收到 `V|1` 时进入带超时保护的控制会话。每帧 ASCII，不带换行，最多 20 字节。序号为十进制 `1..65535`，设备对新连接重新计数。每次新操作使用递增序号，回绕跳过 0。

| 帧 | 示例 | 含义 |
| --- | --- | --- |
| `D\|seq\|left\|right` | `D\|12\|70\|70` | 双轮速度百分比，单轮范围 −90 到 +90，每 120 ms 用同序号原值续期 |
| `A\|seq\|id` | `A\|15\|1` | 执行一个已注册预设 |
| `S\|seq` | `S\|16` | 停止，终止正在运行的操作，保持当前手臂姿态 |
| `K\|seq` | `K\|15` | 小车已受理操作 |
| `F\|seq\|code` | `F\|15\|0` | 小车给出的终态，`0` 为完成，`2` 为超时，`3` 为执行失败 |
| `E\|seq\|code` | `E\|15\|4` | 小车拒绝操作，`4` 为忙或过期，`5` 为输入非法 |

续期中断约 450 ms 后，小车停车；收不到 STOP 回执时 Sticky 主动断连。动作超时为 8 s，转圈为 16 s，Believer 版舞蹈为 40 s。小车收到另一条动作时返回忙，STOP 随时受理。断开连接后清空会话。普通 BLE 客户端继续使用原来的文本协议及 `M|left|right|$`，此模式和 USB 标定 Shell 沿用发布会固件原有行为。

| ID | 原有动作接口 | Sticky 标题 / 中文命令 |
| --- | --- | --- |
| 1 | `wave_hand` | Wave / 挥手 |
| 2 | `handshake` | Handshake / 握手 |
| 3 | `open_arms` | 预留动作接口 |
| 4 | `close_arms` | Home / 复位 |
| 5 | `greeting` | Greeting / 打招呼 |
| 6 | `spin_clockwise` | Spin |
| 7 | `dance_believer` | Dance / 跳舞 |
| 8 | `move_forward` | 前进 |
| 9 | `move_backward` | 后退 |
| 10 | `turn_left` | 左转 |
| 11 | `turn_right` | 右转 |
| — | 优先停止 | STOP / 停止 |

转圈、航向保持动作及部分组合动作依赖原有 IMU 校准。Home 调用原有收臂预设。两款设备的官方示例提供了相同 GATT UUID 和 Sticky 硬件参考接口。[Robot Kit BLE 示例](https://github.com/Seeed-Projects/XIAO-Robot-Kit/tree/main/examples/xiao_robot_kit_ble_control) · [Sticky ESP-IDF Dashboard](https://github.com/Seeed-Projects/OSHW-reTerminal-Sticky/tree/main/examples/esp-idf/dashboard)
