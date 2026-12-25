<div align="center">

<h1>XIAO Robot Lab · HarmonyOS</h1>

<p><strong>别急着回收旧手机，给它装一副身体。</strong></p>
<p>原生 <strong>HarmonyOS 7.0（ArkTS / ArkUI）</strong> 驱动的 <strong>XIAO Robot Kit</strong> 表情大脑、眼睛、耳朵与声音——认识一下桌面宠物 <strong>Spark（火种）</strong>。</p>

<p>
  <a href="./README.md">English</a> •
  <a href="https://github.com/AYproject/XIAO-Robot-Lab">安卓版仓库</a> •
  <a href="#实机演示">实机演示</a> •
  <a href="#下载安装">下载安装</a> •
  <a href="#硬件套件">硬件套件</a> •
  <a href="#实机截图">实机截图</a> •
  <a href="#快速开始">快速开始</a>
</p>

</div>

---

## 实机演示

| 近景互动演示（Pura 70 Ultra + XIAO Robot Kit） | 实验室地面演示（AI Native 空间） |
| :---: | :---: |
| <a href="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/harmonyos-demo-1.mp4"><img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/harmonyos-demo-1.gif" width="240" alt="鸿蒙版近景演示预览" /></a> | <a href="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/harmonyos-demo-2.mp4"><img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/harmonyos-demo-2.gif" width="380" alt="鸿蒙版地面演示预览" /></a> |
| **[▶️ 观看完整演示 1（46 秒 MP4 · 4.9 MB）](https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/harmonyos-demo-1.mp4)** | **[▶️ 观看完整演示 2（33 秒 MP4 · 1.6 MB）](https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/harmonyos-demo-2.mp4)** |

> 寻找 Kotlin / Jetpack Compose 安卓版？请访问兄弟仓库 **[AYproject/XIAO-Robot-Lab](https://github.com/AYproject/XIAO-Robot-Lab)**。

## 下载安装

前往 **[v1.0.0 Release](https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/tag/v1.0.0)** 获取构建产物与小车固件：

| 文件 | 说明 | 大小 |
| :--- | :--- | :---: |
| **[`XIAO-Robot-Lab-HarmonyOS-v1.0.0-unsigned.hap`](https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0/XIAO-Robot-Lab-HarmonyOS-v1.0.0-unsigned.hap)** | HarmonyOS 7.0 未签名 HAP（用 DevEco Studio 配置本机签名后安装） | 1.1 MB |
| **[`xiao_motor_firmware.bin`](https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0/xiao_motor_firmware.bin)** | ESP32-S3 小车固件（`V1+M1+M2`，防堵转满扭矩 PID，量产板型） | 683 KB |
| **[`harmonyos-demo-1.mp4`](https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/harmonyos-demo-1.mp4)** | 近景语音互动有声演示视频 | 4.9 MB |
| **[`harmonyos-demo-2.mp4`](https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/harmonyos-demo-2.mp4)** | 实验室地面行驶有声演示视频 | 1.6 MB |

## 硬件套件

小车基于开源模块化套件 **[Seeed Studio XIAO Robot Kit](https://www.seeedstudio.com/XIAO-Robot-Kit-p-7054.html)** 搭建（[官方 Wiki 入门文档](https://wiki.seeedstudio.com/xiao_robot_kit_getting_started/)）：

<p align="center">
  <a href="https://www.seeedstudio.com/XIAO-Robot-Kit-p-7054.html">
    <img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/xiao-robot-kit.jpg" width="560" alt="Seeed Studio XIAO Robot Kit 套件" />
  </a>
</p>

- **主控核心**：XIAO ESP32-S3 Plus（双核 LX7 @ 240 MHz，8 MB PSRAM，16 MB Flash，Wi-Fi + BLE 5.0）
- **一体化底板**：双路 GC9112 电机驱动、4 路 PWM 舵机接口、板载 **LSM6DS3TR-C** 六轴 IMU、2S 7.4V 锂电充放管理与电源开关、Grove 扩展口（`I2C` / `UART` / `RGB`）
- **标配执行器**：2× N20 编码器减速电机、2× 飞特 FT1190M 金属齿轮舵机、轮子与万向滚珠
- **相关链接**：**[Seeed 官方商城](https://www.seeedstudio.com/XIAO-Robot-Kit-p-7054.html)** • **[官方 Wiki](https://wiki.seeedstudio.com/xiao_robot_kit_getting_started/)** • **[小车固件源码（`firmware/`）](./firmware/)**

## 实机截图

实机采集于 **华为 Pura 70 Ultra**（`HBP-AL00`，HarmonyOS `7.0.0.130`，API `26`，`1260×2844`）：

| 待机睡眼 | 蓝眼思考与自我介绍 | 轻点摸头笑眼 | 设置与三模语音 | 十字遥控盘 | BLE 连接抽屉 |
| :---: | :---: | :---: | :---: | :---: | :---: |
| <img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/main-sleeping.png" width="145" alt="待机睡眼界面" /> | <img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/thinking-identity.png" width="145" alt="蓝眼思考与 Spark 自我介绍" /> | <img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/tap-to-pet.png" width="145" alt="摸头同心圆头金色笑眼" /> | <img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/settings.png" width="145" alt="设置抽屉" /> | <img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/remote-dpad.png" width="145" alt="方向遥控与动作网格" /> | <img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/ble-connect.png" width="145" alt="蓝牙连接抽屉" /> |

## 核心特性

- **OLED 旗舰拟人表情（`RobotFace.ets`）**：多层发光渐变眼神、纯非对称形态表情（无黑色眼睑矩形遮罩）、双色呼吸光晕、思考轨道弧、漂浮 `z Z` 睡眠粒子、7 柱流体说话均衡器及 **`vp2px` 纯矢量 `Path` 摸头笑眼**；语音通话模式 **100% 零文字**，配备烟熏玻璃 **3 键悬浮通话岛**（切镜 / 急停 / 挂断）与画中画视频预览。
- **本地优先安全急停 & 诚实执行**：`STOP` 绕过云端与忙锁直发 `S|seq`；仅收到车端 `K|seq` 受理后才播报启程意图；已在 Pura 70 Ultra 实测切后台、强杀进程和锁屏均在 `< 0.5 s` 内断连归零停车。
- **三模实时语音与音视频**：
  - **豆包 2.0（默认推荐）**：锁定火山 Coding Plan `/api/v3/plan/` 端点 + 硬件 AEC/NS/AGC + `AudioSessionManager`/`RoutingManager` 强制扬声器外放 + 自适应 VAD 打断，内置 **`儒雅管家` / `云舟沉稳` / `Ryan 英音` / `VV 女声`** 四档预设。
  - **Seed-Realtime（并行体验）**：端到端全双工音视频 + 1 FPS 实时画面 + 机器人工具调用。
  - **离线系统语音**：基于 `@kit.CoreSpeechKit`。
- **双速端侧视觉与具身智能**：前后双摄画中画切换、滚动帧缓冲、`8×8` 亮度变化检测、仅叠加在上传帧顶部的绿色空间标尺；支持 `SpatialMemory` 8 扇区地标记忆、`ProactiveEngine` 主动互动、多视角寻物与自动转头追人。
- **丝滑遥控与双语**：方向盘与 3×3 动作网格支持最新指令无缝抢占（不置灰断触）；内置 **`中文 / English`** 切换、`Spark（火种）` 自我介绍及 **「把螺丝刀拿过来 / Bring me the screwdriver」** 演示编排。

## 快速开始

### 刷写小车固件（ESP32-S3）

用 `esptool` 将 `xiao_motor_firmware.bin`（量产板型，SHA-256 `79D715363B02EFF82B8C7C0435B4BDCA365D5BE6EF682B6898D265ADC965B157`）刷入 `0x10000` 应用分区：

```bash
esptool.py --chip esp32s3 --port COM11 --baud 460800 write_flash 0x10000 xiao_motor_firmware.bin
```

也可基于 [`firmware/`](./firmware/) 使用 **ESP-IDF `v6.0.2`**（`IDF_TARGET=esp32s3`、`STICKY_ROBOT_PROFILE=production`）自行编译，改动说明见 [`firmware/BASELINE.md`](./firmware/BASELINE.md)。

### 在 DevEco Studio 打开并运行

1. 用 **DevEco Studio `26.0.1.450+`** 直接打开本仓库根目录（编译 SDK `26.0.1`，目标/兼容 SDK `26.0.0`）。
2. 连接 HarmonyOS 7.0 手机并打开 USB 调试。
3. 在 **File → Project Structure → Signing Configs** 生成你自己的本地调试签名（签名文件已忽略，绝不入库）。
4. 点击 **Run**（`entry` / `default`），或通过命令行构建并安装：
   ```bash
   node "<DevEco>/tools/hvigor/bin/hvigorw.js" assembleHap --mode module -p module=entry@default -p product=default --no-daemon
   hdc install -r entry/build/default/outputs/default/entry-default-signed.hap
   ```
5. 点击右上角 **连接** 配对 `XIAO-Robot-Kit`，点击右上角设置图标配置 **系统语言**、**对话引擎**、**语音模式 / 音色** 与本机 **API Key**（仅存本地 `preferences`，不入库）。

> **费用提醒**：`VolcSpeechProtocol.ts` 中的语音接口地址已锁定为 `openspeech.bytedance.com/api/v3/plan/...`（不使用 `ark.cn-beijing.volces.com/api/v3`）；`Seed-Realtime` 使用独立 Key 并按量计费。

## 开源协议

本项目基于 [Apache License 2.0](LICENSE) 开源。