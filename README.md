<div align="center">

<h1>XIAO Robot Lab · HarmonyOS</h1>

<p><strong>Don't recycle your old phone. Give it a body.</strong></p>
<p>Native <strong>HarmonyOS 7.0 (ArkTS / ArkUI)</strong> brain, eyes, ears, and voice for the <strong>XIAO Robot Kit</strong> — meet <strong>Spark</strong>.</p>

<p>
  <a href="./README_ZH.md">中文文档</a> •
  <a href="https://github.com/AYproject/XIAO-Robot-Lab">Android Edition</a> •
  <a href="#demo">Demo</a> •
  <a href="#downloads">Downloads</a> •
  <a href="#hardware">Hardware</a> •
  <a href="#screenshots">Screenshots</a> •
  <a href="#quick-start">Quick Start</a>
</p>

<p>
  <img alt="Platform" src="https://img.shields.io/badge/Platform-HarmonyOS%207.0%20(API%2026)-39E8A0?style=flat-square" />
  <img alt="ArkTS" src="https://img.shields.io/badge/Language-ArkTS%20%2F%20ArkUI-57B8FF?style=flat-square" />
  <img alt="Realtime" src="https://img.shields.io/badge/Voice-Seed%202.0%20%7C%20Seed--Realtime-FFC54F?style=flat-square" />
  <img alt="Hardware" src="https://img.shields.io/badge/Chassis-XIAO%20Robot%20Kit-FF7EA8?style=flat-square" />
  <img alt="License" src="https://img.shields.io/badge/License-Apache%202.0-ABB5C9?style=flat-square" />
</p>

</div>

---

## Demo

| Close-Up Interaction (Pura 70 Ultra + XIAO Robot Kit) | Lab Floor Demo (AI Native Workspace) |
| :---: | :---: |
| <a href="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/harmonyos-demo-1.mp4"><img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/harmonyos-demo-1.gif" width="240" alt="HarmonyOS demo 1 preview" /></a> | <a href="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/harmonyos-demo-2.mp4"><img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/harmonyos-demo-2.gif" width="380" alt="HarmonyOS demo 2 preview" /></a> |
| **[▶️ Watch Demo 1 (46 s MP4 · 4.9 MB)](https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/harmonyos-demo-1.mp4)** | **[▶️ Watch Demo 2 (33 s MP4 · 1.6 MB)](https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/harmonyos-demo-2.mp4)** |

> Looking for the Kotlin / Jetpack Compose Android app? Visit **[AYproject/XIAO-Robot-Lab](https://github.com/AYproject/XIAO-Robot-Lab)**.

## Downloads

Grab prebuilt artifacts from the **[v1.0.0 Release](https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/tag/v1.0.0)**:

| Artifact | Description | Size |
| :--- | :--- | :---: |
| **[`XIAO-Robot-Lab-HarmonyOS-v1.0.0-unsigned.hap`](https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0/XIAO-Robot-Lab-HarmonyOS-v1.0.0-unsigned.hap)** | HarmonyOS 7.0 Stage HAP (unsigned — sign locally in DevEco Studio to install on your own device) | 1.1 MB |
| **[`xiao_motor_firmware.bin`](https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0/xiao_motor_firmware.bin)** | ESP32-S3 robot firmware (`V1+M1+M2`, Anti-Stall PID, `production` board) | 683 KB |
| **[`harmonyos-demo-1.mp4`](https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/harmonyos-demo-1.mp4)** | Close-up voice & robot interaction demo with audio | 4.9 MB |
| **[`harmonyos-demo-2.mp4`](https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/harmonyos-demo-2.mp4)** | Lab floor driving & embodied showcase with audio | 1.6 MB |

## Hardware

Built on the open, modular **[Seeed Studio XIAO Robot Kit](https://www.seeedstudio.com/XIAO-Robot-Kit-p-7054.html)** ([Getting Started Wiki](https://wiki.seeedstudio.com/xiao_robot_kit_getting_started/)):

<p align="center">
  <a href="https://www.seeedstudio.com/XIAO-Robot-Kit-p-7054.html">
    <img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/xiao-robot-kit.jpg" width="560" alt="Seeed Studio XIAO Robot Kit" />
  </a>
</p>

- **Controller**: XIAO ESP32-S3 Plus (dual-core LX7 @ 240 MHz, 8 MB PSRAM, 16 MB Flash, Wi-Fi + BLE 5.0)
- **All-in-One Carrier Board**: 2× GC9112 H-bridge motor drivers, 4× PWM servo ports, onboard **LSM6DS3TR-C** 6-axis IMU, 2S 7.4 V LiPo charging & power switch, Grove expansion (`I2C` / `UART` / `RGB`)
- **Actuators Included**: 2× N20 encoder-geared DC motors, 2× Feetech FT1190M metal-gear servos, wheels & ball casters
- **Links**: **[Buy on Seeed Studio](https://www.seeedstudio.com/XIAO-Robot-Kit-p-7054.html)** • **[Official Wiki](https://wiki.seeedstudio.com/xiao_robot_kit_getting_started/)** • **[Firmware Source (`firmware/`)](./firmware/)**

## Screenshots

Captured on **Huawei Pura 70 Ultra** (`HBP-AL00`, HarmonyOS `7.0.0.130`, API `26`, `1260×2844`):

| Sleeping Stage | Thinking & Identity | Tap-to-Pet | Settings & Voice | D-Pad & Actions | BLE Connect |
| :---: | :---: | :---: | :---: | :---: | :---: |
| <img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/main-sleeping.png" width="145" alt="Sleeping OLED stage" /> | <img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/thinking-identity.png" width="145" alt="Sculpted blue thinking eyes and Spark identity" /> | <img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/tap-to-pet.png" width="145" alt="Tap-to-pet smiling golden arcs" /> | <img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/settings.png" width="145" alt="Opaque settings sheet with bilingual toggle and 3 voice tabs" /> | <img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/remote-dpad.png" width="145" alt="Fluid D-pad remote and preset actions" /> | <img src="https://github.com/AYproject/XIAO-Robot-Lab-HarmonyOS/releases/download/v1.0.0-demo/ble-connect.png" width="145" alt="BLE device connection sheet" /> |

## Features

- **Sculpted OLED Companion Face (`RobotFace.ets`)**
  - Multi-layer luminous gradient eyes with pure asymmetric morphing (no harsh rectangular lid mask), dual-tone ambient aura, orbital thinking arc, floating `z Z` sleep particles, 7-bar liquid speaking equalizer, and concentric amber ear ripples.
  - **Tap-to-pet** bounce with `vp2px`-scaled native vector `Path` golden smiling arcs and curved smile mouth.
  - **100% text-free** live voice stage with a floating 3-button smoked-glass control island (`Flip Camera` / `Emergency Stop` / `Hang Up`) and FaceTime-style camera PiP.
- **Local-First Safety & Honest Execution**
  - **STOP always bypasses cloud LLMs and busy locks**, sending priority `S|seq` directly over BLE (2400 ms confirmation timeout, disconnects safely if unconfirmed).
  - **Two-phase honest speech**: Spark only speaks an opening action line after the robot physically acknowledges (`K|seq`), never fabricating completion when disconnected.
  - Verified foreground lifecycle safety on Pura 70 Ultra: backgrounding, force-stop, and screen lock all trigger GAP disconnect and zero wheel outputs in `< 0.5 s`.
- **Three Parallel Voice & Realtime Modes**
  - **Volcengine Coding Plan `Seed ASR 2.0` + `Seed TTS 2.0`** (default, locked to `/api/v3/plan/` endpoints) with hardware AEC/NS/AGC, loudspeaker routing (`AudioSessionManager` + `RoutingManager`), adaptive energy VAD barge-in, and 4 one-tap voice presets (`Jarvis Butler` / `Yunzhou` / `Ryan EN` / `VV`).
  - **Parallel `Doubao-Seed-Realtime-1.0`** end-to-end audio + 1 FPS live video mode with flat tool calling (`stop_robot`, `switch_camera`, `set_face_follow`, robot skills).
  - **Offline System Voice** (`@kit.CoreSpeechKit`).
- **Dual-Speed On-Device Vision & Embodied Intelligence**
  - Front/rear camera live PiP preview (tap to flip), rolling frame buffer, `8×8` luma scene-diff detection, and outgoing-only green spatial bearing ruler (`FRONT(+Y)` / `BACK(-Y)` / `HDG`).
  - `SpatialMemory` (odometry heading, 8-sector landmark recall, return-to-user), `ProactiveEngine` (user return greeting, shy approach reaction, scene comments, idle micro-life, low-battery alert), `VisualSearch` (multi-angle object scan), and `VisualFollowController` (desktop-safe face following).
- **Fluid Remote Control & Bilingual Support**
  - Latest-wins preemptive **D-pad** and 3×3 preset action grid (zero grey-out while busy), live monospace BLE log card, **`中文 / English`** UI toggle, Spark self-introduction, and **`Bring me the screwdriver` / `把螺丝刀拿过来`** demo choreography.

## Architecture

```mermaid
flowchart LR
    User["Voice / Text / Touch"] --> App["XIAO Robot Lab (ArkTS / ArkUI)"]
    Cam["CameraKit (Front / Rear PiP)"] --> Vision["VisionService (Ring Buffer · Spatial Ruler · Face Tracking)"]
    Vision --> App
    Mic["AudioCapturer (16 kHz · HW AEC)"] --> Voice["VolcVoiceClient (Seed 2.0) / SeedRealtimeClient"]
    Voice --> App
    App --> Local["Local-First Router\n(STOP · Identity · Delivery · Follow · Switch Cam)"]
    App --> LLM["OpenAI-Compatible Gateway\n(DeepSeek-V4.1-Flash / VLM)"]
    LLM --> Validator["SkillPlan Validator\n(11 Skills · Max 8 Steps)"]
    Validator --> BLE["StickyRobotClient (ConnectivityKit BLE)\nV1 + M1 + M2"]
    Local --> BLE
    BLE <--> Robot["XIAO Robot Kit\n(ESP32-S3 · Motors · Encoders · IMU · Servos)"]
    App --> Spk["AudioRenderer (Speaker Route)"]
```

## Project Structure

```text
AppScope/                        # Global app label ("XIAO Robot Lab") & glowing Spark icon
entry/src/main/ets/
├── entryability/                # Dark-mode Stage UIAbility entry
├── theme/Tokens.ts              # OLED obsidian palette, mood auras & bilingual labels
├── components/RobotFace.ets     # Sculpted eyes, vector smiling arcs, aura & tap-to-pet
├── pages/Index.ets              # Main stage, 3-button call island, D-pad & sheets
├── robot/
│   ├── Protocol.ts              # Sticky V1 + M1 + M2 ASCII frame codec
│   ├── SkillPlan.ts             # 11 registered skills & parameter validator
│   └── StickyRobotClient.ets    # Serialized BLE GATT central & priority STOP
└── agent/
    ├── AgentTypes.ts            # Config, body state & planner types
    ├── OpenAiCompatibleGateway.ets # OpenAI-compatible multimodal client & local Preferences
    ├── PlanParser.ts            # Bilingual parser, spatial prompts, identity & stop words
    ├── VolcSpeechProtocol.ts    # /api/v3/plan/ Seed ASR 2.0 & TTS 2.0 protocol
    ├── VolcVoiceClient.ets      # HW AEC capture, speaker routing & barge-in playback
    ├── SeedRealtimeProtocol.ts  # Parallel Doubao-Seed-Realtime-1.0 protocol & tool map
    ├── SeedRealtimeClient.ets   # Full-duplex audio + 1 FPS video WebSocket client
    ├── SpeechService.ets        # Offline CoreSpeechKit fallback
    ├── VoiceVad.ts              # Adaptive RMS VAD
    ├── VisionService.ets        # Dual-camera PiP, ring buffer, spatial ruler & face gaze
    ├── SpatialWorld.ts          # Odometry heading, 8-sector landmarks & distance est.
    ├── ProactiveEngine.ts       # Return / approach / scene-diff / idle / low-battery engine
    ├── VisualSearch.ts          # Multi-angle VLM object search
    └── VisualSearchFollow.ts    # In-place face-following controller
firmware/                        # ESP32-S3 robot firmware source (Apache-2.0, V1+M1+M2)
```

## Quick Start

### Prerequisites
- **DevEco Studio** `26.0.1.450+` (compile SDK `26.0.1`, target/compatible SDK `26.0.0`, HarmonyOS 7.0)
- A HarmonyOS 7.0 device with BLE, microphone, and camera (verified on **Huawei Pura 70 Ultra**, `HBP-AL00`)
- A **XIAO Robot Kit** running Sticky-compatible BLE firmware (`V1`, optionally `M1`/`M2`)

### Flash Robot Firmware (ESP32-S3)

Flash the prebuilt `xiao_motor_firmware.bin` (`production` board profile, app partition `0x10000`, SHA-256 `79D715363B02EFF82B8C7C0435B4BDCA365D5BE6EF682B6898D265ADC965B157`) with `esptool`:

```bash
esptool.py --chip esp32s3 --port COM11 --baud 460800 write_flash 0x10000 xiao_motor_firmware.bin
```

Or build from [`firmware/`](./firmware/) using **ESP-IDF `v6.0.2`** (`IDF_TARGET=esp32s3`, `STICKY_ROBOT_PROFILE=production`). See [`firmware/BASELINE.md`](./firmware/BASELINE.md).

### Build & Run in DevEco Studio

1. Open this repository root directly in **DevEco Studio**.
2. Connect your HarmonyOS phone and enable **USB Debugging**.
3. Open **File → Project Structure → Signing Configs** and generate a local automatic debug signature (stored locally, never committed).
4. Click **Run** (`entry` module, `default` product) — or build from CLI:
   ```bash
   node "<DevEco>/tools/hvigor/bin/hvigorw.js" assembleHap --mode module -p module=entry@default -p product=default --no-daemon
   hdc install -r entry/build/default/outputs/default/entry-default-signed.hap
   ```
5. Tap **Connect** (top-right) to scan and pair with `XIAO-Robot-Kit`.
6. Tap the **Settings** sliders icon to choose **Language** (`中文` / `English`), **Dialogue Engine** (`Local Rules` / `Cloud LLM`), **Voice Mode** (`Doubao 2.0` / `Realtime` / `Offline`), speaker preset, and your local API Key (stored strictly in HarmonyOS `preferences`, never committed).

> **Billing note for Volcengine Coding Plan users:** Speech endpoints in `VolcSpeechProtocol.ts` are strictly locked to `openspeech.bytedance.com/api/v3/plan/...` (never `ark.cn-beijing.volces.com/api/v3`). `Seed-Realtime` uses a separate API key and pay-as-you-go billing.

## BLE Protocol Summary

Compatible with **Sticky V1** (`a2f39c10-7e4b-4d21-8a61-0f3bc9d15001`, shared characteristic `a2f39c11-7e4b-4d21-8a61-0f3bc9d15001`), with optional `M1`/`M2` capability negotiation via `RC`:

| Frame | Direction | Purpose |
| :--- | :--- | :--- |
| `RV1` → `V\|1` | Handshake | Protocol version check |
| `RC` → `C\|2\|DM,TD,WV,AP,TM` | Negotiate | Distance move, turn deg, wave, arm pose, telemetry |
| `A\|seq\|id` | Cmd | Preset actions (`1` wave, `2` handshake, `3` open_arms, `4` home, `5` greeting, `6` spin, `7` dance) |
| `M\|seq\|mm` / `T\|seq\|L\|R\|deg` | Cmd | Measured move / turn with `P\|seq` 250 ms lease heartbeat |
| `G\|seq\|l\|r\|ms` | Cmd | Custom arm pose (client inverts left servo `180 - leftDeg`) |
| `Q` → `I\|state\|batMv\|l\|r\|imu` | Poll | Battery & sensor telemetry (paused while busy/stopping) |
| `S\|seq` → `F\|seq\|0` | Priority | Emergency stop bypassing busy & sequence checks |

## Acknowledgments

- Built for the [Seeed Studio XIAO Robot Kit](https://wiki.seeedstudio.com/xiao_robot_kit_getting_started/)
- Compatible with the [XIAO-Robot-Kit-Sticky](https://github.com/AYproject/XIAO-Robot-Kit-Sticky) BLE protocol (Apache-2.0)
- Companion UX inspired by **LOOI**, **EMO**, **Loona**, and **ChatGPT Voice Mode**

## License

Released under the [Apache License 2.0](LICENSE).