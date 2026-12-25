import { curves } from '@kit.ArkUI';
import { AppLanguage, ColorToken, RobotMood, eyeColor, eyeColorDeep, eyeGlow, moodLabel, secondaryAura } from '../theme/Tokens';

/**
 * Flagship Portrait OLED Robot Face for Spark (XIAO Robot Lab):
 * - Pure sculptural multi-layer glowing eyes (ZERO hard black eyebrow mask!)
 * - Dual-tone breathing ambient aura + orbital thinking arc
 * - Natural randomized blinks with occasional double-blinks & calm gaze rests
 * - Rising floating "z Z" sleep particles & 7-bar liquid speaking equalizer
 * - Tap-to-pet happy bounce reaction; 100% text-free inside live voice mode
 */
@Component
export struct RobotFace {
  @Prop mood: RobotMood = 'offline';
  @Prop lang: AppLanguage = 'zh';
  @Prop subtitle: string = '';
  @Prop replyText: string = '';
  @Prop voiceStage: boolean = false;
  @Prop externalFaceActive: boolean = false;
  @Prop externalGazeX: number = 0;
  @Prop externalGazeY: number = 0;
  onPet: () => void = () => {};

  @State private blinkClosed: boolean = false;
  @State private lookX: number = 0;
  @State private lookY: number = 0;
  @State private headTilt: number = 0;
  @State private breathY: number = 0;
  @State private breathScale: number = 1.0;
  @State private ringExpand: boolean = false;
  @State private sleepDrift: number = 0;
  @State private orbitAngle: number = 0;
  @State private wavePhase: number = 0;
  @State private petBounce: number = 1.0;

  @State private pxScale: number = 3.0;
  private breathTimer: number = -1;
  private blinkTimer: number = -1;
  private blinkCloseTimer: number = -1;
  private blinkSecondTimer: number = -1;
  private gazeTimer: number = -1;
  private waveTimer: number = -1;
  private orbitTimer: number = -1;
  private petTimer: number = -1;
  private disposed: boolean = false;

  aboutToAppear(): void {
    this.disposed = false;
    try {
      const s = this.getUIContext().vp2px(1);
      if (s > 0.5 && s < 8) {
        this.pxScale = s;
      }
    } catch (_) {
    }
    this.startBreathing();
    this.scheduleNextBlink();
    this.scheduleNextGaze();
    this.startWaveLoop();
    this.startOrbitLoop();
  }

  aboutToDisappear(): void {
    this.disposed = true;
    clearInterval(this.breathTimer);
    clearTimeout(this.blinkTimer);
    clearTimeout(this.blinkCloseTimer);
    clearTimeout(this.blinkSecondTimer);
    clearTimeout(this.gazeTimer);
    clearInterval(this.waveTimer);
    clearInterval(this.orbitTimer);
    clearTimeout(this.petTimer);
  }

  private handlePetTap(): void {
    this.petBounce = 1.09;
    clearTimeout(this.petTimer);
    this.petTimer = setTimeout(() => {
      if (!this.disposed) {
        this.petBounce = 1.0;
      }
    }, 220);
    this.onPet();
  }

  /** Slow serene breathing + dual-tone ambient aura pulse + sleep z drift. */
  private startBreathing(): void {
    let inhale = true;
    this.breathY = -4;
    this.breathScale = 1.05;
    this.ringExpand = true;
    this.sleepDrift = 1;
    this.breathTimer = setInterval(() => {
      if (this.disposed) {
        return;
      }
      inhale = !inhale;
      this.sleepDrift = inhale ? 1 : 0;
      if (this.mood === 'offline') {
        this.breathY = inhale ? -4 : 4;
        this.breathScale = inhale ? 1.04 : 0.96;
        this.ringExpand = inhale;
      } else if (this.mood === 'dancing' || this.mood === 'excited') {
        this.breathY = inhale ? -8 : 4;
        this.breathScale = inhale ? 1.08 : 0.97;
        this.ringExpand = inhale;
      } else {
        this.breathY = inhale ? -4 : 3;
        this.breathScale = inhale ? 1.05 : 0.97;
        this.ringExpand = inhale;
      }
    }, 2400);
  }

  private startOrbitLoop(): void {
    this.orbitTimer = setInterval(() => {
      if (this.disposed) {
        return;
      }
      if (this.mood === 'thinking' || this.mood === 'curious') {
        this.orbitAngle = (this.orbitAngle + 45) % 36000;
      }
    }, 520);
  }

  /** Natural randomized blinking with occasional cute double-blink. */
  private scheduleNextBlink(): void {
    if (this.disposed) {
      return;
    }
    const delay = 2800 + Math.floor(Math.random() * 2600);
    this.blinkTimer = setTimeout(() => {
      if (this.disposed) {
        return;
      }
      if (this.mood === 'stopped' || this.mood === 'waving' ||
        this.mood === 'done' || this.mood === 'dancing' ||
        this.mood === 'excited' || this.mood === 'offline') {
        this.scheduleNextBlink();
        return;
      }
      this.blinkClosed = true;
      this.blinkCloseTimer = setTimeout(() => {
        if (this.disposed) {
          return;
        }
        this.blinkClosed = false;
        if (Math.random() < 0.22) {
          this.blinkSecondTimer = setTimeout(() => {
            if (this.disposed) {
              return;
            }
            this.blinkClosed = true;
            this.blinkCloseTimer = setTimeout(() => {
              if (!this.disposed) {
                this.blinkClosed = false;
                this.scheduleNextBlink();
              }
            }, 140);
          }, 170);
        } else {
          this.scheduleNextBlink();
        }
      }, 155);
    }, delay);
  }

  private scheduleNextGaze(): void {
    if (this.disposed) {
      return;
    }
    let nextDelay = 2600;
    if (this.mood === 'idle') {
      const r = Math.random();
      if (r < 0.45) {
        this.lookX = 0;
        this.lookY = 0;
        this.headTilt = 0;
      } else if (r < 0.72) {
        this.lookX = 11;
        this.lookY = -3;
        this.headTilt = 2;
      } else {
        this.lookX = -11;
        this.lookY = 2;
        this.headTilt = -2;
      }
      nextDelay = 2600 + Math.floor(Math.random() * 1800);
    } else if (this.mood === 'listening') {
      this.lookX = this.lookX === 0 ? 3 : (this.lookX > 0 ? -3 : 0);
      this.lookY = -3;
      this.headTilt = this.headTilt === 2 ? -2 : 2;
      nextDelay = 2800 + Math.floor(Math.random() * 1200);
    } else if (this.mood === 'thinking') {
      const ptsX: number[] = [-10, 0, 12, 8, -6];
      const ptsY: number[] = [-11, -15, -10, -7, -9];
      const idx = Math.floor(this.wavePhase * 0.5) % ptsX.length;
      this.lookX = ptsX[idx];
      this.lookY = ptsY[idx];
      this.headTilt = idx % 2 === 0 ? -3.5 : 2.5;
      nextDelay = 1650;
    } else if (this.mood === 'speaking') {
      this.lookX = 0;
      this.lookY = -2;
      this.headTilt = this.headTilt === 0 ? 1.5 : 0;
      nextDelay = 1900;
    } else if (this.mood === 'dancing') {
      this.lookX = this.lookX >= 0 ? -9 : 9;
      this.lookY = this.lookY >= 0 ? -5 : 3;
      this.headTilt = this.headTilt >= 0 ? -5 : 5;
      nextDelay = 520;
    } else if (this.mood === 'moving') {
      this.lookX = 0;
      this.lookY = -5;
      this.headTilt = this.headTilt >= 0 ? -2 : 2;
      nextDelay = 1200;
    } else if (this.mood === 'shy') {
      this.lookX = -12;
      this.lookY = 6;
      this.headTilt = -5;
      nextDelay = 2600;
    } else if (this.mood === 'curious') {
      this.lookX = this.lookX >= 0 ? -12 : 12;
      this.lookY = -5;
      this.headTilt = this.headTilt >= 0 ? -7 : 7;
      nextDelay = 1800;
    } else if (this.mood === 'oops') {
      this.lookX = -6;
      this.lookY = 4;
      this.headTilt = -4;
      nextDelay = 2400;
    } else {
      this.lookX = 0;
      this.lookY = 0;
      this.headTilt = 0;
      nextDelay = 2000;
    }

    this.gazeTimer = setTimeout(() => {
      this.scheduleNextGaze();
    }, nextDelay);
  }

  private startWaveLoop(): void {
    this.waveTimer = setInterval(() => {
      if (this.disposed) {
        return;
      }
      this.wavePhase = (this.wavePhase + 0.58) % (Math.PI * 200);
    }, 280);
  }

  private sinBar(offset: number, minH: number, maxH: number): number {
    const t = (Math.sin(this.wavePhase + offset) + 1) * 0.5;
    return Math.round(minH + t * (maxH - minH));
  }

  private sinOpacity(offset: number, minO: number, maxO: number): number {
    const t = (Math.sin(this.wavePhase * 0.72 + offset) + 1) * 0.5;
    return minO + t * (maxO - minO);
  }

  /** Sculptural eye geometry (pure shape morphing — zero hard black eyebrow mask!). */
  private eyeW(isLeft: boolean): number {
    switch (this.mood) {
      case 'listening':
        return 94;
      case 'offline':
        return 84;
      case 'thinking':
        return isLeft ? 84 : 92;
      case 'curious':
        return isLeft ? 96 : 80;
      case 'shy':
        return 78;
      case 'moving':
        return 92;
      case 'oops':
      case 'error':
        return 86;
      case 'stopped':
        return 88;
      default:
        return 90;
    }
  }

  private eyeH(isLeft: boolean): number {
    if (this.blinkClosed) {
      return 10;
    }
    switch (this.mood) {
      case 'offline':
        return 17;
      case 'stopped':
        return 20;
      case 'error':
        return isLeft ? 58 : 44;
      case 'oops':
        return isLeft ? 68 : 54;
      case 'listening':
        return 112;
      case 'speaking':
        return 108;
      case 'thinking':
        return isLeft ? 94 : 78;
      case 'curious':
        return isLeft ? 106 : 84;
      case 'shy':
        return 74;
      case 'moving':
        return 86;
      default:
        return 104;
    }
  }

  private eyeRadius(): number {
    if (this.blinkClosed || this.mood === 'stopped' || this.mood === 'offline') {
      return 12;
    }
    if (this.mood === 'thinking' || this.mood === 'curious') {
      return 38;
    }
    if (this.mood === 'listening') {
      return 40;
    }
    return 35;
  }

  private eyeTilt(isLeft: boolean): number {
    switch (this.mood) {
      case 'stopped':
        return isLeft ? 8 : -8;
      case 'error':
        return isLeft ? -11 : 10;
      case 'oops':
        return isLeft ? -8 : 7;
      case 'thinking':
        return isLeft ? 3 : -6;
      case 'curious':
        return isLeft ? 4 : -9;
      case 'shy':
        return isLeft ? -9 : 9;
      case 'moving':
        return isLeft ? 6 : -6;
      default:
        return 0;
    }
  }

  private eyeShiftY(isLeft: boolean): number {
    if (this.mood === 'thinking') {
      return isLeft ? 3 : -6;
    }
    if (this.mood === 'curious') {
      return isLeft ? 3 : -8;
    }
    if (this.mood === 'oops' || this.mood === 'error') {
      return isLeft ? -2 : 4;
    }
    return 0;
  }

  private isHappyArc(): boolean {
    return this.mood === 'waving' || this.mood === 'done' ||
      this.mood === 'ready_plan' || this.mood === 'dancing' || this.mood === 'excited';
  }

  private showBlush(): boolean {
    return this.isHappyArc() || this.mood === 'idle' ||
      this.mood === 'listening' || this.mood === 'speaking' || this.mood === 'shy';
  }

  private happyArcPath(r: number = 42, cx: number = 57, cy: number = 76, spanDeg: number = 148): string {
    const s = this.pxScale;
    const halfRad = (spanDeg * 0.5) * Math.PI / 180;
    const x1 = (cx - r * Math.sin(halfRad)) * s;
    const y1 = (cy - r * Math.cos(halfRad)) * s;
    const x2 = (cx + r * Math.sin(halfRad)) * s;
    const y2 = y1;
    const rr = r * s;
    return `M ${x1.toFixed(1)} ${y1.toFixed(1)} A ${rr.toFixed(1)} ${rr.toFixed(1)} 0 0 1 ${x2.toFixed(1)} ${y2.toFixed(1)}`;
  }

  private smileArcPath(): string {
    const s = this.pxScale;
    const x1 = 5 * s;
    const y1 = 5 * s;
    const x2 = 41 * s;
    const y2 = 5 * s;
    const rx = 20 * s;
    const ry = 18 * s;
    return `M ${x1.toFixed(1)} ${y1.toFixed(1)} A ${rx.toFixed(1)} ${ry.toFixed(1)} 0 0 0 ${x2.toFixed(1)} ${y2.toFixed(1)}`;
  }

  @Builder
  private SculptedEye(isLeft: boolean) {
    if (this.isHappyArc()) {
      Stack() {
        // Layer 1: soft luminous outer halo arc (px-scaled Path + vp strokeWidth!)
        Path()
          .width(114)
          .height(114)
          .commands(this.happyArcPath(42, 57, 78, 146))
          .fill(Color.Transparent)
          .stroke(`#48${eyeColor(this.mood).substring(1)}`)
          .strokeWidth(21)
          .strokeLineCap(LineCapStyle.Round)

        // Layer 2: silky main golden/mint/pink arc
        Path()
          .width(114)
          .height(114)
          .commands(this.happyArcPath(42, 57, 78, 146))
          .fill(Color.Transparent)
          .stroke(eyeColor(this.mood))
          .strokeWidth(12)
          .strokeLineCap(LineCapStyle.Round)

        // Layer 3: concentric upper specular highlight crest
        Path()
          .width(114)
          .height(114)
          .commands(this.happyArcPath(44, 57, 78, 112))
          .fill(Color.Transparent)
          .stroke('#70FFFFFF')
          .strokeWidth(3)
          .strokeLineCap(LineCapStyle.Round)
      }
      .width(114)
      .height(114)
      .alignContent(Alignment.Center)
    } else {
      Stack() {
        // Layer 1: Soft outer bezel halo so glowing eyes feel recessed under OLED glass
        Column()
          .width(this.eyeW(isLeft) + 14)
          .height(this.eyeH(isLeft) + 14)
          .borderRadius(this.eyeRadius() + 7)
          .backgroundColor(`#1C${eyeColor(this.mood).substring(1)}`)
          .rotate({ angle: this.eyeTilt(isLeft) })
          .translate({ x: 0, y: this.eyeShiftY(isLeft) })
          .animation({ curve: curves.springMotion(0.46, 0.84) })

        // Layer 2: Multi-stop sculpted luminous eye body (ZERO black lid rectangle!)
        Column()
          .width(this.eyeW(isLeft))
          .height(this.eyeH(isLeft))
          .borderRadius(this.eyeRadius())
          .linearGradient({
            direction: GradientDirection.Bottom,
            colors: [
              ['#F4FFFFFF', 0.0],
              [eyeColor(this.mood), 0.28],
              [eyeColor(this.mood), 0.72],
              [eyeColorDeep(this.mood), 1.0]
            ]
          })
          .border({
            width: 1,
            color: '#45FFFFFF'
          })
          .shadow({
            radius: this.mood === 'offline' ? 20 : 34,
            color: this.mood === 'offline' ? '#406A86BD' : `#78${eyeColor(this.mood).substring(1)}`,
            offsetX: 0,
            offsetY: 0
          })
          .rotate({ angle: this.eyeTilt(isLeft) })
          .translate({ x: 0, y: this.eyeShiftY(isLeft) })
          .animation({ curve: curves.springMotion(0.44, 0.84) })

        // Layer 3: Upper crescent specular glint
        if (!this.blinkClosed && this.mood !== 'stopped' && this.mood !== 'offline') {
          Column()
            .width(16)
            .height(Math.min(26, Math.max(12, this.eyeH(isLeft) * 0.26)))
            .borderRadius(9)
            .backgroundColor('#68FFFFFF')
            .rotate({ angle: -20 + this.eyeTilt(isLeft) * 0.4 })
            .translate({
              x: -this.eyeW(isLeft) * 0.21,
              y: -this.eyeH(isLeft) * 0.21 + this.eyeShiftY(isLeft)
            })
            .animation({ curve: curves.springMotion(0.44, 0.84) })

          // Layer 4: Secondary micro pinpoint starlight glint
          Circle()
            .width(7)
            .height(7)
            .fill('#B3FFFFFF')
            .translate({
              x: this.eyeW(isLeft) * 0.22,
              y: -this.eyeH(isLeft) * 0.25 + this.eyeShiftY(isLeft)
            })
            .animation({ curve: curves.springMotion(0.44, 0.84) })
        }
      }
      .width(114)
      .height(132)
      .alignContent(Alignment.Center)
    }
  }

  @Builder
  private MouthBar() {
    if (this.mood === 'listening') {
      // Attentive ear icon with dual slow breathing amber halo rings
      Stack() {
        Circle()
          .width(50)
          .height(50)
          .fill('#18FFC44D')
          .scale({ x: this.ringExpand ? 1.24 : 0.84, y: this.ringExpand ? 1.24 : 0.84 })
          .opacity(this.ringExpand ? 0.35 : 0.88)
          .animation({ duration: 2200, curve: Curve.EaseInOut })

        Circle()
          .width(36)
          .height(36)
          .fill('#28FFC44D')
          .scale({ x: this.ringExpand ? 1.12 : 0.94, y: this.ringExpand ? 1.12 : 0.94 })
          .animation({ duration: 2200, curve: Curve.EaseInOut })

        Image($r('app.media.ic_ear_amber'))
          .width(23)
          .height(23)
          .objectFit(ImageFit.Contain)
      }
      .width(56)
      .height(52)
      .alignContent(Alignment.Center)
    } else if (this.mood === 'thinking') {
      Row({ space: 10 }) {
        Circle().width(9).height(9)
          .fill(eyeColor(this.mood))
          .opacity(this.sinOpacity(0, 0.25, 1.0))
          .animation({ duration: 280, curve: Curve.EaseInOut })
        Circle().width(9).height(9)
          .fill(eyeColor(this.mood))
          .opacity(this.sinOpacity(1.1, 0.25, 1.0))
          .animation({ duration: 280, curve: Curve.EaseInOut })
        Circle().width(9).height(9)
          .fill(eyeColor(this.mood))
          .opacity(this.sinOpacity(2.2, 0.25, 1.0))
          .animation({ duration: 280, curve: Curve.EaseInOut })
      }.height(32).alignItems(VerticalAlign.Center)
    } else if (this.mood === 'speaking') {
      // Smooth 7-bar liquid speaking equalizer
      Row({ space: 5 }) {
        Column().width(4.5).height(this.sinBar(0.0, 7, 16)).borderRadius(3).backgroundColor(eyeColor(this.mood))
          .animation({ duration: 260, curve: Curve.EaseInOut })
        Column().width(4.5).height(this.sinBar(0.7, 10, 24)).borderRadius(3).backgroundColor(eyeColor(this.mood))
          .animation({ duration: 260, curve: Curve.EaseInOut })
        Column().width(4.5).height(this.sinBar(1.4, 13, 30)).borderRadius(3).backgroundColor(eyeColor(this.mood))
          .animation({ duration: 260, curve: Curve.EaseInOut })
        Column().width(4.5).height(this.sinBar(2.1, 15, 34)).borderRadius(3).backgroundColor(eyeColor(this.mood))
          .animation({ duration: 260, curve: Curve.EaseInOut })
        Column().width(4.5).height(this.sinBar(2.8, 13, 28)).borderRadius(3).backgroundColor(eyeColor(this.mood))
          .animation({ duration: 260, curve: Curve.EaseInOut })
        Column().width(4.5).height(this.sinBar(3.5, 10, 22)).borderRadius(3).backgroundColor(eyeColor(this.mood))
          .animation({ duration: 260, curve: Curve.EaseInOut })
        Column().width(4.5).height(this.sinBar(4.2, 7, 16)).borderRadius(3).backgroundColor(eyeColor(this.mood))
          .animation({ duration: 260, curve: Curve.EaseInOut })
      }.height(38).alignItems(VerticalAlign.Center)
    } else if (this.mood === 'moving') {
      Row({ space: 8 }) {
        Column().width(14).height(5).borderRadius(3).backgroundColor(eyeColor(this.mood))
          .opacity(this.sinOpacity(0, 0.25, 0.95)).animation({ duration: 300, curve: Curve.EaseInOut })
        Column().width(20).height(5).borderRadius(3).backgroundColor(eyeColor(this.mood))
          .opacity(this.sinOpacity(1.0, 0.25, 0.95)).animation({ duration: 300, curve: Curve.EaseInOut })
        Column().width(14).height(5).borderRadius(3).backgroundColor(eyeColor(this.mood))
          .opacity(this.sinOpacity(2.0, 0.25, 0.95)).animation({ duration: 300, curve: Curve.EaseInOut })
      }.height(28).alignItems(VerticalAlign.Center)
    } else if (this.isHappyArc()) {
      // Cute curved smile mouth (px-scaled Path + vp strokeWidth)
      Path()
        .width(46)
        .height(24)
        .commands(this.smileArcPath())
        .fill(Color.Transparent)
        .stroke(eyeColor(this.mood))
        .strokeWidth(4)
        .strokeLineCap(LineCapStyle.Round)
    } else {
      // Serene slim resting pill
      Column()
        .width(24)
        .height(4.5)
        .borderRadius(3)
        .backgroundColor(eyeColor(this.mood))
        .opacity(this.mood === 'offline' ? 0.44 : 0.36)
    }
  }

  private effectiveLookX(): number {
    if (this.externalFaceActive && (this.mood === 'idle' || this.mood === 'listening' || this.mood === 'speaking')) {
      return this.externalGazeX * 26;
    }
    return this.lookX;
  }

  private effectiveLookY(): number {
    if (this.externalFaceActive && (this.mood === 'idle' || this.mood === 'listening' || this.mood === 'speaking')) {
      return this.externalGazeY * 18;
    }
    return this.lookY;
  }

  build() {
    Column({ space: 18 }) {
      Stack() {
        // Dual-tone breathing ambient aura (primary center glow)
        Column()
          .width(this.voiceStage ? 370 : 330)
          .height(this.voiceStage ? 290 : 230)
          .borderRadius(180)
          .radialGradient({
            center: ['50%', '50%'],
            radius: '56%',
            colors: [
              [eyeGlow(this.mood), 0.0],
              ['#00030408', 1.0]
            ]
          })
          .scale({ x: this.breathScale, y: this.breathScale })
          .animation({ duration: 2400, curve: Curve.EaseInOut })

        // Secondary offset ambient glow for atmospheric depth
        Column()
          .width(240)
          .height(170)
          .borderRadius(120)
          .radialGradient({
            center: ['50%', '50%'],
            radius: '58%',
            colors: [
              [secondaryAura(this.mood), 0.0],
              ['#00030408', 1.0]
            ]
          })
          .translate({ x: 38, y: 26 })
          .scale({ x: this.ringExpand ? 1.08 : 0.94, y: this.ringExpand ? 1.08 : 0.94 })
          .animation({ duration: 2400, curve: Curve.EaseInOut })

        // Subtle orbital thinking arc
        if (this.mood === 'thinking' || this.mood === 'curious') {
          Column()
            .width(296)
            .height(232)
            .borderRadius(148)
            .border({
              width: { top: 2.0, right: 1.4, bottom: 0, left: 0 },
              color: '#886AA8FF'
            })
            .rotate({ angle: this.orbitAngle })
            .opacity(0.62)
            .animation({ duration: 520, curve: Curve.Linear })
        }

        // Rising floating "z Z" sleep particles clearly above the right eye
        if (this.mood === 'offline') {
          Text('z')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(ColorToken.EYE_SLEEP)
            .opacity(this.sleepDrift > 0 ? 0.85 : 0.30)
            .translate({ x: 118, y: this.sleepDrift > 0 ? -66 : -48 })
            .scale({ x: this.sleepDrift > 0 ? 1.08 : 0.90, y: this.sleepDrift > 0 ? 1.08 : 0.90 })
            .animation({ duration: 2400, curve: Curve.EaseInOut })

          Text('Z')
            .fontSize(21)
            .fontWeight(FontWeight.Medium)
            .fontColor(ColorToken.EYE_SLEEP)
            .opacity(this.sleepDrift > 0 ? 0.50 : 0.16)
            .translate({ x: 138, y: this.sleepDrift > 0 ? -102 : -80 })
            .scale({ x: this.sleepDrift > 0 ? 1.1 : 0.92, y: this.sleepDrift > 0 ? 1.1 : 0.92 })
            .animation({ duration: 2400, curve: Curve.EaseInOut })
        }

        // Face body moves on silky slow springs with tap-to-pet bounce
        Column({ space: 10 }) {
          Row({ space: 26 }) {
            this.SculptedEye(true)
            this.SculptedEye(false)
          }

          Row() {
            if (this.showBlush()) {
              Column()
                .width(this.mood === 'shy' ? 38 : 26)
                .height(this.mood === 'shy' ? 12 : 10)
                .borderRadius(6)
                .backgroundColor(this.mood === 'dancing' || this.mood === 'shy' ? '#52FF6B9E' : '#28FF85A1')
                .shadow({ radius: 14, color: '#38FF6B9E', offsetX: 0, offsetY: 0 })
            } else {
              Column().width(26).height(10)
            }
            Blank()
            this.MouthBar()
            Blank()
            if (this.showBlush()) {
              Column()
                .width(this.mood === 'shy' ? 38 : 26)
                .height(this.mood === 'shy' ? 12 : 10)
                .borderRadius(6)
                .backgroundColor(this.mood === 'dancing' || this.mood === 'shy' ? '#52FF6B9E' : '#28FF85A1')
                .shadow({ radius: 14, color: '#38FF6B9E', offsetX: 0, offsetY: 0 })
            } else {
              Column().width(26).height(10)
            }
          }
          .width(244)
          .height(this.mood === 'listening' ? 52 : 38)
          .alignItems(VerticalAlign.Center)
        }
        .translate({ x: this.effectiveLookX(), y: this.effectiveLookY() + this.breathY })
        .rotate({ angle: this.externalFaceActive && (this.mood === 'idle' || this.mood === 'listening') ? this.externalGazeX * 6 : this.headTilt })
        .scale({ x: this.petBounce, y: this.petBounce })
        .animation({ curve: curves.springMotion(0.68, 0.84) })
      }
      .width('100%')
      .height(this.voiceStage ? 290 : 234)
      .scale({ x: this.voiceStage ? 1.14 : 1.0, y: this.voiceStage ? 1.14 : 1.0 })
      .animation({ curve: curves.springMotion(0.60, 0.86) })
      .alignContent(Alignment.Center)
      .onClick(() => {
        this.handlePetTap();
      })

      // Pure visual emotion in live voice mode: ZERO text labels!
      if (!this.voiceStage) {
        if (this.replyText.length > 0) {
          Text(this.replyText)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .lineHeight(22)
            .fontColor(ColorToken.TEXT_PRIMARY)
            .textAlign(TextAlign.Center)
            .padding({ left: 20, right: 20, top: 12, bottom: 12 })
            .borderRadius(20)
            .backgroundColor('#E6141925')
            .border({ width: 1, color: ColorToken.GLASS_RIM_TOP })
            .margin({ left: 26, right: 26 })
        } else {
          Column({ space: 5 }) {
            Text(moodLabel(this.mood, this.lang))
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .letterSpacing(0.3)
              .fontColor(ColorToken.TEXT_PRIMARY)
            if (this.subtitle.length > 0) {
              Text(this.subtitle)
                .fontSize(12)
                .fontColor(ColorToken.TEXT_MUTED)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .padding({ left: 32, right: 32 })
            }
          }
          .alignItems(HorizontalAlign.Center)
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }
}
