# Firmware Baseline

- Source repository: `https://github.com/AYproject/XIAO-Robot-Kit-Sticky`
- Baseline commit: `7baad3998b429aaf60179552ea35e29cb07f485e`
- License: Apache-2.0 (preserved from Sticky upstream)
- Carrier profile: `production` (`MOTOR_M1_IN2_GPIO=GPIO_NUM_3`)
- Toolchain: ESP-IDF `v6.0.2`, `IDF_TARGET=esp32s3`

## Changes Relative to Baseline

All existing Sticky V1 frames (`RV1`/`V|1`, `D`, `A`, `S`, `K`, `F`, `E`, `stop`), 450 ms drive lease, GAP disconnect protection, PID speed control, encoders, IMU, and arm presets are preserved unchanged.

Minimal additions for Stage 2 measured actions:
1. `shared_protocol/robot_protocol.h`: added `RC` / `C|1|DM,TD,WV` capability negotiation and bounds/lease constants for measured move (`M`) and measured turn (`T`).
2. `robot_firmware/main/chassis_action.{h,c}`: added `chassis_action_start_move_mm`, `chassis_action_start_turn_deg`, `chassis_action_get_last_measurement`, and NVS-persisted `counts_per_mm` calibration (`motion_cal/cpm`).
3. `robot_firmware/main/sticky_remote.c`: added `RC`, `M|seq|dist_mm`, `T|seq|dir|angle_deg`, `P|seq` (1200 ms lease heartbeat), and measured terminal frames `F|seq|code|<val>`.
4. `robot_firmware/main/main.c`: added USB shell commands `move_cal`, `move_mm`, and `turn_deg`.
5. **M2 Upgrade (`C|2|DM,TD,WV,AP,TM`)**: added `Q` telemetry query (`I|state|bat_mv|l_deg|r_deg|imu`) and `G|seq|left|right|ms` custom dual-arm pose primitive (`arm_action_start_pose`), plus **Anti-Stall Boost** and load-tuned feedforward PID in `speed_control.c` / `chassis_action.c` for carrying a smartphone chassis payload.
