import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { ble } from '@kit.ConnectivityKit';
import { curves } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ChatTurn, ExecutedStepSummary, LlmConfig, LlmMood, PlanResult, PlannerMode, RobotBodyState, VoiceMode, defaultLlmConfig } from '../agent/AgentTypes';
import { askVisionJson, loadLlmConfig, planWithOpenAiGateway, saveLlmConfig } from '../agent/OpenAiCompatibleGateway';
import { extractActionHintFallback, detectCameraSwitchCommand, detectVisionIntent, formatFriendlyFailure, isLocalStopPhrase, needsTemporalFrames, parseLocalCommand, summarizeExecution } from '../agent/PlanParser';
import { SpeechService } from '../agent/SpeechService';
import { SeedRealtimeClient } from '../agent/SeedRealtimeClient';
import { SeedFunctionCall, SeedToolResult, toolCallToRobotStep } from '../agent/SeedRealtimeProtocol';
import { ProactiveDecision, ProactiveEngine } from '../agent/ProactiveEngine';
import { SpatialMemory, detectLandmarkRecallQuery, estimateFaceDistanceCm, isReturnToOriginCommand, sectorName } from '../agent/SpatialWorld';
import { CameraFacing, FaceGazeUpdate, VisionService } from '../agent/VisionService';
import { buildSearchSystemPrompt, detectSearchTarget, fineCenterAngleForPosition, isConfirmedSearchHit, parseSearchVerdictJson } from '../agent/VisualSearch';
import { VisualFollowController, detectFollowCommand } from '../agent/VisualSearchFollow';
import { VolcVoiceClient } from '../agent/VolcVoiceClient';
import { RobotFace } from '../components/RobotFace';
import { ROBOT_SERVICE_UUID, RobotCapabilities, RobotTelemetry, v1FallbackCapabilities } from '../robot/Protocol';
import { RobotSkillStep, describeStep } from '../robot/SkillPlan';
import { PlanExecutionReport, StepProgress, StickyRobotClient } from '../robot/StickyRobotClient';
import { ColorToken, RadiusToken, RobotMood, SpaceToken, TypeToken, AppLanguage, backdropWash } from '../theme/Tokens';

const LOG_DOMAIN = 0xD001;
const LOG_TAG = 'XiaoRobotBench';

interface PlanRowItem {
  label: string;
  detail: string;
  state: 'pending' | 'ok' | 'fail';
}

interface QuickPrompt {
  id: string;
  label: string;
  command: string;
  icon: Resource;
}

interface SpeakerPreset {
  labelZh: string;
  labelEn: string;
  id: string;
}

const SPEAKER_PRESETS: SpeakerPreset[] = [
  { labelZh: '儒雅管家', labelEn: 'Jarvis', id: 'zh_male_ruyayichen_uranus_bigtts' },
  { labelZh: '云舟沉稳', labelEn: 'Deep', id: 'zh_male_yunzhou_uranus_bigtts' },
  { labelZh: 'Ryan 英音', labelEn: 'Ryan EN', id: 'en_male_ryan_moon_bigtts' },
  { labelZh: 'VV 女声', labelEn: 'VV', id: 'zh_female_vv_uranus_bigtts' }
];

@Entry
@Component
struct Index {
  @State private devices: ble.ScanResult[] = [];
  @State private status: string = '轻触右上角连接小车';
  @State private replyText: string = '';
  @State private trace: string[] = [];
  @State private planRows: PlanRowItem[] = [];
  @State private ready: boolean = false;
  @State private scanning: boolean = false;
  @State private connecting: boolean = false;
  @State private busy: boolean = false;
  @State private stopping: boolean = false;
  @State private lifted: boolean = false;
  @State private caps: RobotCapabilities = v1FallbackCapabilities();
  @State private batteryMv: number = 0;

  @State private commandText: string = '';
  @State private liveCaption: string = '';
  @State private planning: boolean = false;
  @State private listening: boolean = false;
  @State private voiceSpeaking: boolean = false;
  @State private voicePreparing: boolean = false;
  @State private gentleError: boolean = false;
  @State private emergencyLatched: boolean = false;
  @State private hasError: boolean = false;
  @State private celebrating: boolean = false;
  @State private previewReady: boolean = false;
  @State private activeWave: boolean = false;
  @State private activeDance: boolean = false;
  @State private llmMood: LlmMood | undefined = undefined;

  @State private showDeviceSheet: boolean = false;
  @State private showConsoleSheet: boolean = false;
  @State private consoleTab: number = 0;

  @State private appLanguage: AppLanguage = 'zh';
  @State private plannerMode: PlannerMode = 'local';
  @State private voiceMode: VoiceMode = 'volc';
  @State private ttsSpeaker: string = defaultLlmConfig().ttsSpeaker;
  @State private llmBaseUrl: string = defaultLlmConfig().baseUrl;
  @State private llmModel: string = defaultLlmConfig().model;
  @State private llmApiKey: string = '';
  @State private seedRealtimeApiKey: string = '';
  @State private seedRealtimeResourceId: string = '';
  @State private seedRealtimeVoice: string = defaultLlmConfig().seedRealtimeVoice;
  @State private lastSeedRtError: string = '';

  @State private eyeTrackingEnabled: boolean = false;
  @State private autoFollowEnabled: boolean = false;
  @State private proactiveEnabled: boolean = true;
  @State private searchingTarget: string = '';
  @State private videoPreviewOn: boolean = false;
  @State private cameraFacing: CameraFacing = 'front';
  @State private faceDetected: boolean = false;
  @State private faceGazeX: number = 0;
  @State private faceGazeY: number = 0;

  private robotClient?: StickyRobotClient;
  private speechService: SpeechService = new SpeechService();
  private volcVoice: VolcVoiceClient = new VolcVoiceClient();
  private seedRealtime: SeedRealtimeClient = new SeedRealtimeClient();
  private visionService: VisionService = new VisionService();
  private spatialMemory: SpatialMemory = new SpatialMemory();
  private proactive: ProactiveEngine = new ProactiveEngine();
  private followCtrl: VisualFollowController = new VisualFollowController();
  private followTurnInFlight: boolean = false;
  private proactiveTimer: number = -1;
  private lastUserInteractionAtMs: number = Date.now();
  private lastFaceWidthRatio: number = 0;
  private lastFaceUpdateAtMs: number = 0;
  private previewController: XComponentController = new XComponentController();
  private scanTimer: number = -1;
  private moodTimer: number = -1;
  private visible: boolean = false;
  private planEpoch: number = 0;
  private directEpoch: number = 0;
  private lastVoiceStopAt: number = 0;
  private chatHistory: ChatTurn[] = [];
  private lastBodyOutcome: string = '';
  private stepSummaries: ExecutedStepSummary[] = [];

  private appendChatTurn(userText: string, mood: LlmMood | undefined, reply: string, steps: RobotSkillStep[]): void {
    if (this.plannerMode !== 'llm') {
      return;
    }
    // Keep assistant history strictly as clean JSON (NO bracket status tags!) so the model
    // never mimics "[已真实完成:...]" or drifts into plain text dropping "steps".
    const assistantJson = JSON.stringify({
      mood: mood ?? 'calm',
      reply: reply,
      steps: steps
    });
    const userTurn: ChatTurn = { role: 'user', content: userText };
    const assistantTurn: ChatTurn = { role: 'assistant', content: assistantJson };
    const nextHistory = this.chatHistory.slice();
    nextHistory.push(userTurn);
    nextHistory.push(assistantTurn);
    this.chatHistory = nextHistory.slice(-8);
  }

  private buildLiveSceneSummary(): string | undefined {
    const facing = this.visionService.getActiveFacing();
    const ageMs = Date.now() - this.lastFaceUpdateAtMs;
    const faceFresh = this.eyeTrackingEnabled && this.faceDetected &&
      this.lastFaceUpdateAtMs > 0 && ageMs <= 3000;
    const widthRatio = faceFresh && this.lastFaceWidthRatio > 0 ? this.lastFaceWidthRatio : undefined;
    return this.spatialMemory.formatForPrompt(facing, faceFresh, this.faceGazeX, widthRatio, Date.now());
  }

  private recordCompletedStepOdometry(step: RobotSkillStep, measuredMm?: number, measuredDeg?: number): void {
    if (step.skill === 'rotate') {
      this.spatialMemory.recordTurn(step.direction, measuredDeg !== undefined ? Math.abs(measuredDeg) : step.angleDeg);
    } else if (step.skill === 'move_forward') {
      this.spatialMemory.recordMove(measuredMm !== undefined ? measuredMm : step.distanceMm);
    } else if (step.skill === 'move_backward') {
      this.spatialMemory.recordMove(measuredMm !== undefined ? measuredMm : -step.distanceMm);
    }
  }

  private startProactiveLoop(): void {
    clearInterval(this.proactiveTimer);
    this.proactiveTimer = setInterval(() => {
      this.evaluateProactive(0);
    }, 4000);
  }

  private stopProactiveLoop(): void {
    clearInterval(this.proactiveTimer);
    this.proactiveTimer = -1;
  }

  private handleSceneDiff(score: number, _facing: CameraFacing): void {
    if (!this.visible || !this.proactiveEnabled) {
      return;
    }
    this.evaluateProactive(score);
  }

  private evaluateProactive(sceneDiffScore: number): void {
    if (!this.visible || !this.proactiveEnabled || this.emergencyLatched) {
      return;
    }
    const client = this.robotClient;
    const now = Date.now();
    const distCm = this.faceDetected && this.lastFaceWidthRatio > 0
      ? estimateFaceDistanceCm(this.lastFaceWidthRatio)
      : undefined;
    const decision = this.proactive.evaluate({
      enabled: this.proactiveEnabled,
      connected: client ? client.isReady() : this.ready,
      busy: client ? client.isBusy() : this.busy,
      stopping: client ? client.isStopping() : this.stopping,
      planning: this.planning,
      searching: this.searchingTarget.length > 0,
      speaking: this.voiceSpeaking || this.voicePreparing,
      faceTrackingOn: this.eyeTrackingEnabled,
      faceDetected: this.faceDetected,
      faceDistanceCm: distCm,
      sceneDiffScore: sceneDiffScore,
      batteryMv: this.batteryMv,
      lastUserInteractionAtMs: this.lastUserInteractionAtMs,
      nowMs: now
    });
    if (decision.kind !== 'none') {
      this.runProactiveEvent(decision);
    }
  }

  private async runProactiveEvent(decision: ProactiveDecision): Promise<void> {
    if (this.voiceMode === 'seedrealtime' && this.seedRealtime.isActive()) {
      // Avoid speaking over Seed-Realtime's own continuous stream; allow silent micro-life only.
      if (decision.kind !== 'idle_curious') {
        return;
      }
    }
    const client = this.robotClient;
    this.log(`proactive(${decision.kind}): ${decision.reason}`);
    if (decision.kind === 'low_battery') {
      const msg = '哎呀，我电量有点低啦，快帮我充充电吧';
      this.replyText = msg;
      this.status = '电量偏低';
      this.flashMood(false, 'sorry');
      this.speakReply(msg);
      return;
    }
    if (decision.kind === 'user_returned') {
      const msg = '哎呀，你回来啦！';
      this.replyText = msg;
      this.flashMood(false, 'excited');
      this.speakReply(msg);
      if (client && client.isReady() && !client.isBusy()) {
        this.activeWave = true;
        await client.executeStep({ skill: 'wave' });
        this.activeWave = false;
      }
      return;
    }
    if (decision.kind === 'user_approached') {
      const msg = '哇，你凑得好近呀！';
      this.replyText = msg;
      this.flashMood(false, 'shy');
      this.speakReply(msg);
      return;
    }
    if (decision.kind === 'scene_changed') {
      if (this.plannerMode !== 'llm' || this.llmApiKey.trim().length === 0 || !this.videoPreviewOn) {
        return;
      }
      const frames = this.visionService.getRecentFrames(this.cameraFacing, 1, 3500);
      if (frames.length === 0) {
        return;
      }
      const raw = await askVisionJson(
        this.currentLlmConfig(),
        '你是桌面机甲伙伴 XIAO。刚刚你的镜头画面明显变化了。如果看到有意思的新变化（比如有人放下水杯/零食、拿着新东西、开关灯、有人坐过来），输出 {"skip":false,"comment":"14字以内自然活泼的中文主动搭话"}；如果只是光线晃动/普通噪声，输出 {"skip":true,"comment":""}。只输出严格JSON。',
        '看看刚刚眼前发生了什么变化？',
        frames[0],
        'proactive_scene'
      );
      if (!raw || this.emergencyLatched || this.planning || this.voiceSpeaking) {
        return;
      }
      try {
        const parsed = JSON.parse(raw.substring(raw.indexOf('{'), raw.lastIndexOf('}') + 1)) as Record<string, Object>;
        const skip = parsed['skip'] === true;
        const comment = typeof parsed['comment'] === 'string' ? (parsed['comment'] as string).trim() : '';
        if (!skip && comment.length > 0 && comment.length <= 28) {
          this.replyText = comment;
          this.flashMood(false, 'curious');
          this.speakReply(comment);
        }
      } catch (_) {
      }
      return;
    }
    if (decision.kind === 'idle_curious' && client && client.isReady() && !client.isBusy()) {
      // Zero-cloud autonomous micro-life: gentle glance left/right or playful arm wiggle.
      this.flashMood(false, 'curious');
      if (Math.random() < 0.5 && client.getCapabilities().hasArmPose) {
        await client.executeStep({ skill: 'arm_pose', leftDeg: 45, rightDeg: 110, durationMs: 420 });
        if (client.isReady() && !client.isBusy()) {
          await client.executeStep({ skill: 'arm_pose', leftDeg: 10, rightDeg: 10, durationMs: 420 });
        }
      } else if (client.getCapabilities().hasTurnDeg) {
        const dir = Math.random() < 0.5 ? 'LEFT' : 'RIGHT';
        const o1 = await client.executeStep({ skill: 'rotate', direction: dir, angleDeg: 15 });
        if (o1.state === 'Completed') {
          this.spatialMemory.recordTurn(dir, o1.measuredDeg !== undefined ? Math.abs(o1.measuredDeg) : 15);
          const opp = dir === 'LEFT' ? 'RIGHT' : 'LEFT';
          const o2 = await client.executeStep({ skill: 'rotate', direction: opp, angleDeg: 15 });
          if (o2.state === 'Completed') {
            this.spatialMemory.recordTurn(opp, o2.measuredDeg !== undefined ? Math.abs(o2.measuredDeg) : 15);
          }
        }
      }
    }
  }

  private buildBodyState(): RobotBodyState {
    const client = this.robotClient;
    return {
      connected: client ? client.isReady() : this.ready,
      busy: client ? client.isBusy() : this.busy,
      stopping: client ? client.isStopping() : this.stopping,
      capabilities: client ? client.getCapabilities() : this.caps,
      telemetry: client ? client.getTelemetry() : undefined,
      lastOutcomeSummary: this.lastBodyOutcome.length > 0 ? this.lastBodyOutcome : undefined,
      cameraReady: this.visionService.isCameraOpen(),
      activeCameraFacing: this.cameraFacing,
      liveSceneSummary: this.buildLiveSceneSummary()
    };
  }

  aboutToAppear(): void {
    this.robotClient = new StickyRobotClient({
      onStatus: (text: string) => {
        this.status = text;
        if (text.startsWith('正在连接')) {
          this.connecting = true;
        }
        if (text.includes('失败') || text.includes('超时') || text.includes('未确认')) {
          this.hasError = true;
        }
      },
      onLog: (line: string) => {
        this.trace = [line, ...this.trace].slice(0, 24);
      },
      onReady: (isReady: boolean, capabilities: RobotCapabilities, reason?: string) => {
        const wasReady = this.ready;
        this.ready = isReady;
        this.caps = capabilities;
        this.connecting = false;
        if (isReady) {
          this.hasError = false;
          this.emergencyLatched = false;
          this.showDeviceSheet = false;
          this.spatialMemory.resetOrigin();
          this.proactive.reset(Date.now());
          this.lastBodyOutcome = '小车已连接就绪';
        } else {
          this.batteryMv = 0;
          this.lifted = false;
          this.planEpoch += 1;
          this.planning = false;
          this.searchingTarget = '';
          this.autoFollowEnabled = false;
          this.followCtrl.reset();
          if (wasReady && reason && !reason.startsWith('重连前') && !reason.startsWith('已离开前台')) {
            this.lastBodyOutcome = `BLE 已断开：${reason}`;
            this.log(`! disconnect: ${reason}`);
            if (this.listening) {
              this.replyText = `哎呀，小车断连了（${reason}）`;
              this.speakReply('哎呀，小车蓝牙断连了');
            }
          }
        }
      },
      onTelemetry: (telemetry: RobotTelemetry) => {
        this.batteryMv = telemetry.batteryMv;
      },
      onBusy: (isBusy: boolean, isStopping: boolean) => {
        this.busy = isBusy;
        this.stopping = isStopping;
        if (!isBusy) {
          this.activeWave = false;
          this.activeDance = false;
        }
      },
      onStepProgress: (progress: StepProgress) => {
        const o = progress.outcome;
        let detail = o.message;
        if (o.measuredMm !== undefined) {
          detail = `${o.measuredMm} mm`;
        } else if (o.measuredDeg !== undefined) {
          detail = `${o.measuredDeg}°`;
        }
        const ok = o.state === 'Completed';
        const row: PlanRowItem = {
          label: `${progress.index + 1}. ${progress.description}`,
          detail: detail,
          state: ok ? 'ok' : 'fail'
        };
        const next = this.planRows.slice();
        if (progress.index < next.length) {
          next[progress.index] = row;
        } else {
          next.push(row);
        }
        this.planRows = next;
        this.stepSummaries.push({
          description: progress.description,
          completed: ok,
          message: o.message,
          measuredMm: o.measuredMm,
          measuredDeg: o.measuredDeg
        });
        if (ok && progress.description.includes('左转')) {
          this.spatialMemory.recordTurn('LEFT', o.measuredDeg !== undefined ? Math.abs(o.measuredDeg) : 0);
        } else if (ok && progress.description.includes('右转')) {
          this.spatialMemory.recordTurn('RIGHT', o.measuredDeg !== undefined ? Math.abs(o.measuredDeg) : 0);
        } else if (ok && progress.description.includes('前进') && o.measuredMm !== undefined) {
          this.spatialMemory.recordMove(o.measuredMm);
        } else if (ok && progress.description.includes('后退') && o.measuredMm !== undefined) {
          this.spatialMemory.recordMove(o.measuredMm);
        }
      }
    });
    this.visionService.setHeadingProvider(() => this.spatialMemory.getHeadingDeg());
    this.visionService.setSceneDiffListener((score: number, facing: CameraFacing) => {
      this.handleSceneDiff(score, facing);
    });
    this.initConfig();
  }

  aboutToDisappear(): void {
    clearTimeout(this.moodTimer);
    this.stopProactiveLoop();
    this.visionService.shutdown();
    this.seedRealtime.shutdown();
    this.volcVoice.shutdown();
    this.speechService.shutdown();
  }

  private async ensureCameraPermission(): Promise<boolean> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const perm = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(
        context, ['ohos.permission.CAMERA']);
      if (perm.authResults[0] !== 0) {
        this.status = '需要相机权限';
        return false;
      }
      return true;
    } catch (error) {
      this.log(this.describe(error as BusinessError));
      return false;
    }
  }

  private async onPipSurfaceReady(): Promise<void> {
    try {
      const surfaceId = this.previewController.getXComponentSurfaceId();
      if (surfaceId.length === 0) {
        return;
      }
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const ok = await this.visionService.setDisplaySurface(context, surfaceId, this.cameraFacing);
      if (ok && this.eyeTrackingEnabled) {
        await this.visionService.startFaceTracking(context, (gaze) => {
          this.handleFaceGaze(gaze);
        });
      }
    } catch (error) {
      this.log(this.describe(error as BusinessError));
    }
  }

  private onPipSurfaceDestroy(): void {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.visionService.setDisplaySurface(context, '', this.cameraFacing);
    } catch (_) {
    }
  }

  private async flipCamera(): Promise<void> {
    const next: CameraFacing = this.cameraFacing === 'front' ? 'back' : 'front';
    this.cameraFacing = next;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await this.visionService.switchFacing(context, next);
      if (this.seedRealtime.isActive()) {
        this.seedRealtime.updateInstructions(this.buildBodyState());
      }
      this.log(`camera flipped -> ${next}`);
    } catch (error) {
      this.log(this.describe(error as BusinessError));
    }
  }

  private handleFaceGaze(gaze: FaceGazeUpdate): void {
    this.faceDetected = gaze.detected;
    this.faceGazeX = gaze.normX;
    this.faceGazeY = gaze.normY;
    this.lastFaceUpdateAtMs = Date.now();
    if (gaze.detected && gaze.faceWidthRatio !== undefined) {
      this.lastFaceWidthRatio = gaze.faceWidthRatio;
    } else if (!gaze.detected) {
      this.lastFaceWidthRatio = 0;
    }
    if (gaze.detected && this.visionService.getActiveFacing() === 'front') {
      this.spatialMemory.recordUserObservation(gaze.normX, gaze.faceWidthRatio);
    }
    this.evaluateProactive(0);
    if (!this.autoFollowEnabled || this.followTurnInFlight || this.visionService.getActiveFacing() !== 'front') {
      return;
    }
    const client = this.robotClient;
    const cmd = this.followCtrl.evaluate({
      enabled: this.autoFollowEnabled,
      connected: client ? client.isReady() : this.ready,
      busy: client ? client.isBusy() : this.busy,
      stopping: client ? client.isStopping() : this.stopping,
      planning: this.planning,
      searching: this.searchingTarget.length > 0,
      faceDetected: gaze.detected,
      normX: gaze.normX,
      nowMs: Date.now()
    });
    if (cmd) {
      this.runFollowTurn(cmd.direction, cmd.angleDeg);
    }
  }

  private async runFollowTurn(direction: 'LEFT' | 'RIGHT', angleDeg: number): Promise<void> {
    const client = this.robotClient;
    if (!client || !client.isReady() || client.isBusy() || this.followTurnInFlight) {
      return;
    }
    this.followTurnInFlight = true;
    this.followCtrl.markTurnSent(Date.now());
    this.log(`follow turn: ${direction} ${angleDeg}°`);
    try {
      const outcome = await client.executeStep({
        skill: 'rotate',
        direction: direction,
        angleDeg: angleDeg
      });
      if (outcome.state === 'Completed') {
        this.followCtrl.recordTurnSuccess();
        this.spatialMemory.recordTurn(direction, outcome.measuredDeg !== undefined ? Math.abs(outcome.measuredDeg) : angleDeg);
      } else if (outcome.state !== 'Cancelled') {
        this.log(`! follow turn failed: ${outcome.message}`);
        const shouldPause = this.followCtrl.recordTurnFailure();
        if (shouldPause && this.autoFollowEnabled) {
          this.autoFollowEnabled = false;
          this.gentleError = true;
          this.status = '追人暂停：刚刚没转到位';
          this.replyText = '哎呀，刚刚没转到位，我先歇一下';
          this.speakReply(this.replyText);
          clearTimeout(this.moodTimer);
          this.moodTimer = setTimeout(() => {
            this.gentleError = false;
          }, 3000);
        }
      }
    } finally {
      this.followTurnInFlight = false;
    }
  }

  private async setAutoFollow(enabled: boolean): Promise<boolean> {
    if (!enabled) {
      this.autoFollowEnabled = false;
      this.followCtrl.reset();
      this.log('autoFollow -> off');
      return true;
    }
    if (!this.eyeTrackingEnabled) {
      await this.setEyeTracking(true);
      if (!this.eyeTrackingEnabled) {
        this.autoFollowEnabled = false;
        return false;
      }
    }
    this.followCtrl.reset();
    this.autoFollowEnabled = true;
    this.log('autoFollow -> on');
    return true;
  }

  private async setEyeTracking(enabled: boolean): Promise<void> {
    if (!enabled) {
      this.eyeTrackingEnabled = false;
      this.autoFollowEnabled = false;
      this.followCtrl.reset();
      this.faceDetected = false;
      this.faceGazeX = 0;
      this.faceGazeY = 0;
      await this.visionService.stopFaceTracking();
      return;
    }
    const granted = await this.ensureCameraPermission();
    if (!granted) {
      this.eyeTrackingEnabled = false;
      return;
    }
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const ok = await this.visionService.startFaceTracking(context, (gaze) => {
      this.handleFaceGaze(gaze);
    });
    this.eyeTrackingEnabled = ok;
    if (!ok) {
      this.status = '端侧人脸追踪启动失败';
    }
  }

  private async runVisualSearch(target: string, myEpoch: number): Promise<void> {
    if (this.plannerMode !== 'llm' || this.llmApiKey.trim().length === 0) {
      const msg = '寻物需要开启云端大模型哦';
      this.status = msg;
      this.replyText = msg;
      this.speakReply(msg);
      return;
    }
    const granted = await this.ensureCameraPermission();
    if (myEpoch !== this.planEpoch) {
      return;
    }
    if (!granted) {
      const msg = '需要相机权限才能帮你找东西';
      this.status = msg;
      this.replyText = msg;
      this.speakReply(msg);
      return;
    }

    const wasFollow = this.autoFollowEnabled;
    if (wasFollow) {
      this.followCtrl.reset();
    }
    this.searchingTarget = target;
    this.planning = false;
    this.voicePreparing = false;
    this.llmMood = 'curious';
    this.status = `正在环视寻找「${target}」…`;
    const intro = `好呀，我转圈找找${target}`;
    this.replyText = intro;
    this.speakReply(intro);
    this.log(`search start: target=${target}`);

    const client = this.robotClient;
    const canTurn = Boolean(client && client.isReady() && client.getCapabilities().hasTurnDeg);
    const maxPoses = canTurn ? 6 : 1;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;

    try {
      for (let pose = 0; pose < maxPoses; pose++) {
        if (myEpoch !== this.planEpoch) {
          return;
        }
        const imgUrl = await this.visionService.captureSnapshotDataUrl(context, 'front');
        if (myEpoch !== this.planEpoch) {
          return;
        }
        if (!imgUrl) {
          this.log(`! search pose=${pose} snapshot failed`);
          if (pose === 0) {
            const failMsg = `刚才镜头没拍清楚，再让我找一次${target}吧`;
            this.replyText = failMsg;
            this.status = failMsg;
            this.flashMood(false, 'sorry');
            this.speakReply(failMsg);
            return;
          }
        } else {
          const raw = await askVisionJson(
            this.currentLlmConfig(),
            buildSearchSystemPrompt(target),
            `请检查当前画面有没有「${target}」`,
            imgUrl,
            `search_${pose}`
          );
          if (myEpoch !== this.planEpoch) {
            return;
          }
          if (raw) {
            const verdict = parseSearchVerdictJson(raw);
            this.log(`search pose=${pose} found=${verdict.found} pos=${verdict.position} conf=${verdict.confidence.toFixed(2)} note=${verdict.note}`);
            if (isConfirmedSearchHit(verdict)) {
              const centerMove = canTurn ? fineCenterAngleForPosition(verdict.position) : undefined;
              if (centerMove && client && client.isReady()) {
                const cOut = await client.executeStep({
                  skill: 'rotate',
                  direction: centerMove.direction,
                  angleDeg: centerMove.angleDeg
                });
                if (cOut.state === 'Completed') {
                  this.spatialMemory.recordTurn(centerMove.direction, cOut.measuredDeg !== undefined ? Math.abs(cOut.measuredDeg) : centerMove.angleDeg);
                }
                if (myEpoch !== this.planEpoch) {
                  return;
                }
              }
              this.spatialMemory.rememberLandmark(target, 0, Date.now(), undefined, verdict.note);
              const hitMsg = verdict.note.length > 0
                ? `找到啦！${target}就在这儿，${verdict.note}`
                : `找到啦！我看到${target}了！`;
              this.searchingTarget = '';
              this.replyText = hitMsg;
              this.status = `已找到「${target}」`;
              this.lastBodyOutcome = `寻物成功(${target}, 第${pose + 1}视角)`;
              this.flashMood(false, 'excited');
              this.appendChatTurn(`帮我找一下${target}`, 'excited', hitMsg, []);
              this.speakReply(hitMsg);
              if (client && client.isReady() && !client.isBusy()) {
                this.activeWave = true;
                await client.executeStep({ skill: 'wave' });
                this.activeWave = false;
              }
              return;
            }
          }
        }

        if (pose + 1 < maxPoses && canTurn && client && client.isReady()) {
          this.status = `寻找「${target}」(${pose + 2}/${maxPoses})…`;
          const turnOutcome = await client.executeStep({
            skill: 'rotate',
            direction: 'RIGHT',
            angleDeg: 60
          });
          if (myEpoch !== this.planEpoch) {
            return;
          }
          if (turnOutcome.state !== 'Completed') {
            const msg = `哎呀，刚才没转过去，当前角度没看到${target}`;
            this.replyText = msg;
            this.status = msg;
            this.gentleError = true;
            this.lastBodyOutcome = `寻物中断(${target}): ${turnOutcome.message}`;
            this.speakReply(msg);
            clearTimeout(this.moodTimer);
            this.moodTimer = setTimeout(() => {
              this.gentleError = false;
            }, 3400);
            return;
          }
          this.spatialMemory.recordTurn('RIGHT', turnOutcome.measuredDeg !== undefined ? Math.abs(turnOutcome.measuredDeg) : 60);
          // Let camera exposure & motion blur settle before grabbing next angle.
          await new Promise<void>((resolve) => {
            setTimeout(resolve, 350);
          });
        }
      }

      const missMsg = canTurn
        ? `转了一圈没看到${target}，换个地方让我找找吧`
        : `当前画面没看到${target}，连上小车就能转圈找啦`;
      this.replyText = missMsg;
      this.status = `未找到「${target}」`;
      this.lastBodyOutcome = `寻物完成未发现(${target})`;
      this.flashMood(false, 'sorry');
      this.appendChatTurn(`帮我找一下${target}`, 'sorry', missMsg, []);
      this.speakReply(missMsg);
    } finally {
      if (this.searchingTarget === target) {
        this.searchingTarget = '';
      }
    }
  }

  private flashMood(isPreview: boolean = false, customMood?: LlmMood): void {
    clearTimeout(this.moodTimer);
    this.previewReady = isPreview;
    this.celebrating = !isPreview && !customMood;
    this.llmMood = customMood;
    this.moodTimer = setTimeout(() => {
      this.celebrating = false;
      this.previewReady = false;
      this.llmMood = undefined;
    }, 3600);
  }

  private mapLlmMood(mood: LlmMood | undefined): RobotMood | undefined {
    switch (mood) {
      case 'excited':
        return 'excited';
      case 'shy':
        return 'shy';
      case 'curious':
      case 'surprised':
        return 'curious';
      case 'happy':
      case 'proud':
      case 'playful':
        return 'done';
      case 'sorry':
        return 'error';
      default:
        return undefined;
    }
  }

  private currentMood(): RobotMood {
    if (this.emergencyLatched || this.stopping) {
      return 'stopped';
    }
    if (this.activeDance) {
      return 'dancing';
    }
    if (this.activeWave) {
      return 'waving';
    }
    if (this.voiceSpeaking) {
      return 'speaking';
    }
    if (this.planning || this.voicePreparing) {
      return 'thinking';
    }
    if (this.searchingTarget.length > 0) {
      return 'curious';
    }
    if (this.busy) {
      return 'moving';
    }
    if (this.gentleError) {
      return 'oops';
    }
    if (this.listening) {
      return 'listening';
    }
    const mapped = this.mapLlmMood(this.llmMood);
    if (mapped) {
      return mapped;
    }
    if (this.hasError) {
      return 'error';
    }
    if (this.previewReady) {
      return 'ready_plan';
    }
    if (this.celebrating) {
      return 'done';
    }
    if (!this.ready) {
      return 'offline';
    }
    return 'idle';
  }

  private isEn(): boolean {
    return this.appLanguage === 'en';
  }

  private quickPrompts(): QuickPrompt[] {
    if (this.isEn()) {
      return [
        { id: 'who', label: 'Who are you', command: 'Who are you?', icon: $r('app.media.ic_spark_cyan') },
        { id: 'tool', label: 'Screwdriver', command: 'Bring me the screwdriver', icon: $r('app.media.ic_tool_amber') },
        { id: 'follow', label: 'Follow me', command: '跟着我', icon: $r('app.media.ic_target_mint') },
        { id: 'cup', label: 'Find cup', command: '帮我找一下水杯', icon: $r('app.media.ic_search_amber') },
        { id: 'look', label: 'Look at me', command: '看看我', icon: $r('app.media.ic_eye_cyan') },
        { id: 'dance', label: 'Dance', command: '跳个舞', icon: $r('app.media.ic_music_pink') },
        { id: 'greet', label: 'Greet', command: '打招呼', icon: $r('app.media.ic_bolt_pink') },
        { id: 'spin', label: 'Spin', command: '转个圈', icon: $r('app.media.ic_spin_blue') },
        { id: 'combo', label: 'Combo', command: '向前走30厘米，然后左转90度，最后挥挥手', icon: $r('app.media.ic_layers_blue') }
      ];
    }
    return [
      { id: 'who', label: '你是谁', command: '你是谁？', icon: $r('app.media.ic_spark_cyan') },
      { id: 'tool', label: '递螺丝刀', command: '把螺丝刀拿过来', icon: $r('app.media.ic_tool_amber') },
      { id: 'follow', label: '追着我', command: '跟着我', icon: $r('app.media.ic_target_mint') },
      { id: 'cup', label: '找水杯', command: '帮我找一下水杯', icon: $r('app.media.ic_search_amber') },
      { id: 'look', label: '看看我', command: '看看我', icon: $r('app.media.ic_eye_cyan') },
      { id: 'dance', label: '跳个舞', command: '跳个舞', icon: $r('app.media.ic_music_pink') },
      { id: 'greet', label: '打招呼', command: '打招呼', icon: $r('app.media.ic_bolt_pink') },
      { id: 'spin', label: '转个圈', command: '转个圈', icon: $r('app.media.ic_spin_blue') },
      { id: 'combo', label: '组合演示', command: '向前走30厘米，然后左转90度，最后挥挥手', icon: $r('app.media.ic_layers_blue') }
    ];
  }

  private handlePet(): void {
    this.lastUserInteractionAtMs = Date.now();
    this.flashMood(false, 'excited');
    if (!this.listening) {
      this.replyText = this.isEn() ? 'Hehe, that tickles!' : '嘿嘿，好痒呀～';
      clearTimeout(this.moodTimer);
      this.moodTimer = setTimeout(() => {
        this.celebrating = false;
        this.previewReady = false;
        this.llmMood = undefined;
        if (this.replyText === '嘿嘿，好痒呀～' || this.replyText === 'Hehe, that tickles!') {
          this.replyText = '';
        }
      }, 3400);
    }
  }

  private async selectLanguage(lang: AppLanguage): Promise<void> {
    this.appLanguage = lang;
    await this.persistConfig(true);
    if (!this.ready && !this.listening) {
      this.status = lang === 'en' ? 'Tap top-right to connect' : '轻触右上角连接小车';
    }
  }

  private selectSpeakerPreset(speakerId: string): void {
    this.ttsSpeaker = speakerId;
  }

  private async initConfig(): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const cfg = await loadLlmConfig(context);
      this.appLanguage = cfg.appLanguage;
      this.plannerMode = cfg.mode;
      this.voiceMode = cfg.voiceMode;
      this.ttsSpeaker = cfg.ttsSpeaker;
      this.llmBaseUrl = cfg.baseUrl;
      this.llmModel = cfg.model;
      this.llmApiKey = cfg.apiKey;
      this.seedRealtimeApiKey = cfg.seedRealtimeApiKey;
      this.seedRealtimeResourceId = cfg.seedRealtimeResourceId;
      this.seedRealtimeVoice = cfg.seedRealtimeVoice;
      if (!this.ready && this.appLanguage === 'en') {
        this.status = 'Tap top-right to connect';
      }
    } catch (_) {
      // Keep default offline mode.
    }
  }

  private currentLlmConfig(): LlmConfig {
    return {
      appLanguage: this.appLanguage,
      mode: this.plannerMode,
      baseUrl: this.llmBaseUrl,
      model: this.llmModel,
      apiKey: this.llmApiKey,
      timeoutMs: 12000,
      voiceMode: this.voiceMode,
      ttsSpeaker: this.ttsSpeaker,
      seedRealtimeApiKey: this.seedRealtimeApiKey,
      seedRealtimeResourceId: this.seedRealtimeResourceId,
      seedRealtimeVoice: this.seedRealtimeVoice
    };
  }

  private async persistConfig(silent: boolean = false): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await saveLlmConfig(context, this.currentLlmConfig());
      this.hasError = false;
      if (!silent) {
        this.status = this.plannerMode === 'llm'
          ? `已启用云端模型：${this.llmModel}`
          : '已切换为离线本地规则';
      }
      this.log(`mode=${this.plannerMode} voice=${this.voiceMode} model=${this.llmModel}`);
    } catch (error) {
      this.log(this.describe(error as BusinessError));
      this.status = '保存配置失败';
      this.hasError = true;
    }
  }

  private async selectMode(mode: PlannerMode): Promise<void> {
    this.plannerMode = mode;
    await this.persistConfig(false);
  }

  private async selectVoiceMode(mode: VoiceMode): Promise<void> {
    if (this.listening) {
      this.listening = false;
      this.voiceSpeaking = false;
      this.voicePreparing = false;
      this.visionService.setLiveFrameListener(undefined, 1800);
      await this.seedRealtime.stop();
      await this.volcVoice.stopLiveSession();
      await this.speechService.stopListening();
    }
    this.voiceMode = mode;
    await this.persistConfig(true);
    if (mode === 'seedrealtime') {
      this.status = '已选 Seed-Realtime 实时视频（请确保已填独立 Key）';
    } else if (mode === 'volc') {
      this.status = '已启用豆包实时语音 2.0（Coding Plan）';
    } else {
      this.status = '已切换为离线系统语音';
    }
  }

  private async handleSeedToolCalls(calls: SeedFunctionCall[]): Promise<SeedToolResult[]> {
    const results: SeedToolResult[] = [];
    for (let i = 0; i < calls.length; i++) {
      const call = calls[i];
      let args: Record<string, Object> = {};
      if (call.argumentsJson.trim().length > 0) {
        try {
          args = JSON.parse(call.argumentsJson) as Record<string, Object>;
        } catch (_) {
        }
      }

      if (call.name === 'stop_robot') {
        this.stopRobotOnly('SeedRT工具急停');
        results.push({ callId: call.callId, text: JSON.stringify({ ok: true, status: 'stopped' }) });
        continue;
      }
      if (call.name === 'switch_camera') {
        const target: CameraFacing = args['facing'] === 'back' ? 'back' : 'front';
        this.cameraFacing = target;
        try {
          const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
          await this.visionService.switchFacing(context, target);
          this.seedRealtime.updateInstructions(this.buildBodyState());
        } catch (_) {
        }
        results.push({
          callId: call.callId,
          text: JSON.stringify({
            ok: true,
            facing: target,
            note: target === 'back' ? '已切到后摄（小车正后方）' : '已切到前摄（小车正前方）'
          })
        });
        continue;
      }
      if (call.name === 'set_face_follow') {
        const enabled = args['enabled'] === true;
        const ok = await this.setAutoFollow(enabled);
        results.push({ callId: call.callId, text: JSON.stringify({ ok: ok, enabled: enabled }) });
        continue;
      }

      const step = toolCallToRobotStep(call.name, call.argumentsJson);
      if (!step) {
        results.push({
          callId: call.callId,
          text: JSON.stringify({ ok: false, reason: 'invalid_parameters' })
        });
        continue;
      }
      const client = this.robotClient;
      if (!client || !client.isReady()) {
        results.push({
          callId: call.callId,
          text: JSON.stringify({ ok: false, reason: 'robot_ble_disconnected' })
        });
        continue;
      }
      if (client.isBusy()) {
        client.stop();
        await this.waitForRobotIdle(2500);
      }
      this.activeDance = step.skill === 'dance' || step.skill === 'spin';
      this.activeWave = !this.activeDance &&
        (step.skill === 'wave' || step.skill === 'greeting' || step.skill === 'handshake');
      const outcome = await client.executeStep(step);
      this.activeDance = false;
      this.activeWave = false;
      const ok = outcome.state === 'Completed';
      if (ok) {
        this.recordCompletedStepOdometry(step, outcome.measuredMm, outcome.measuredDeg);
      }
      this.lastBodyOutcome = ok ? `SeedRT执行完成(${describeStep(step)})` : `SeedRT执行未完成(${describeStep(step)}): ${outcome.message}`;
      this.log(`SeedRT tool ${call.name} => ${outcome.state} ${outcome.message}`);
      results.push({
        callId: call.callId,
        text: JSON.stringify({
          ok: ok,
          state: outcome.state,
          message: outcome.message,
          measuredMm: outcome.measuredMm,
          measuredDeg: outcome.measuredDeg
        })
      });
    }
    return results;
  }

  private speakReply(text: string): void {
    const trimmed = text.trim();
    if (trimmed.length === 0) {
      return;
    }
    if (this.voiceMode === 'volc' && this.llmApiKey.trim().length > 0) {
      this.voicePreparing = true;
      // Never fall back to harsh offline system TTS when Volc TTS was intentionally cancelled
      // (barge-in / exit voice / emergency stop)!
      this.volcVoice.speak(trimmed, this.llmApiKey, this.ttsSpeaker).then((res) => {
        if (!this.voiceSpeaking) {
          this.voicePreparing = false;
        }
        if (res === 'error' && !this.emergencyLatched) {
          this.log('! Volc TTS error (offline fallback suppressed to avoid harsh voice)');
        }
      }).catch(() => {
        this.voicePreparing = false;
      });
    } else {
      this.voicePreparing = false;
      this.speechService.speak(trimmed);
    }
  }

  onPageShow(): void {
    this.visible = true;
    this.startProactiveLoop();
  }

  onPageHide(): void {
    this.visible = false;
    this.stopProactiveLoop();
    this.planEpoch += 1;
    this.planning = false;
    this.searchingTarget = '';
    this.autoFollowEnabled = false;
    this.followCtrl.reset();
    this.stopScan();
    if (this.listening) {
      this.listening = false;
      this.voiceSpeaking = false;
      this.videoPreviewOn = false;
      this.visionService.setLiveFrameListener(undefined, 1800);
      this.seedRealtime.stop();
      this.volcVoice.stopLiveSession();
      this.speechService.stopListening();
      try {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
        this.visionService.setDisplaySurface(context, '', this.cameraFacing);
      } catch (_) {
      }
    } else {
      this.volcVoice.stopSpeaking();
    }
    if (this.videoPreviewOn) {
      this.videoPreviewOn = false;
      try {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
        this.visionService.setDisplaySurface(context, '', this.cameraFacing);
      } catch (_) {
      }
    }
    if (this.eyeTrackingEnabled) {
      this.faceDetected = false;
      this.visionService.stopFaceTracking();
    }
    this.speechService.stopSpeaking();
    this.robotClient?.disconnect('已离开前台，连接已安全关闭');
  }

  private log(message: string): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, '%{public}s', message);
    this.trace = [message, ...this.trace].slice(0, 24);
  }

  private describe(error: BusinessError): string {
    return `${error.code ?? ''} ${error.message}`.trim();
  }

  private receiveScan = (results: ble.ScanResult[]): void => {
    if (!this.scanning) {
      return;
    }
    const next = this.devices.slice();
    for (const result of results) {
      if (result.connectable && result.deviceName.startsWith('XIAO-Robot-Kit') &&
        !next.some(device => device.deviceId === result.deviceId)) {
        next.push(result);
      }
    }
    this.devices = next;
  };

  private async startScan(): Promise<void> {
    this.scanning = true;
    this.devices = [];
    this.hasError = false;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const permission = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(
        context, ['ohos.permission.ACCESS_BLUETOOTH']);
      if (!this.visible || !this.scanning) {
        return;
      }
      if (permission.authResults[0] !== 0) {
        this.stopScan();
        this.status = '需要蓝牙权限';
        this.hasError = true;
        return;
      }
      ble.on('BLEDeviceFind', this.receiveScan);
      ble.startBLEScan([{ serviceUuid: ROBOT_SERVICE_UUID }]);
      this.status = '正在搜索附近小车…';
      this.scanTimer = setTimeout(() => {
        this.stopScan();
        this.status = this.devices.length ? '请选择要连接的小车' : '附近未找到 XIAO 小车';
      }, 9000);
    } catch (error) {
      this.stopScan();
      this.status = '扫描失败';
      this.hasError = true;
      this.log(this.describe(error as BusinessError));
    }
  }

  private stopScan(): void {
    if (!this.scanning) {
      return;
    }
    this.scanning = false;
    clearTimeout(this.scanTimer);
    try {
      ble.off('BLEDeviceFind', this.receiveScan);
      ble.stopBLEScan();
    } catch (_) {
      // Ignore stop errors if scan never started.
    }
  }

  private connect(device: ble.ScanResult): void {
    this.stopScan();
    this.planRows = [];
    this.replyText = '';
    this.hasError = false;
    this.emergencyLatched = false;
    this.connecting = true;
    this.robotClient?.connect(device);
  }

  /**
   * Voice-triggered zero-latency robot stop: cancels planning, stops TTS, and
   * immediately sends priority S|seq while keeping the live voice session open.
   */
  private stopRobotOnly(reason: string = '语音指令急停'): void {
    const now = Date.now();
    if (now - this.lastVoiceStopAt < 1200) {
      return;
    }
    this.lastVoiceStopAt = now;
    this.planEpoch += 1;
    this.planning = false;
    this.searchingTarget = '';
    this.autoFollowEnabled = false;
    this.followCtrl.reset();
    this.celebrating = false;
    this.previewReady = false;
    this.activeWave = false;
    this.activeDance = false;
    this.llmMood = undefined;
    this.hasError = false;
    this.emergencyLatched = true;
    this.liveCaption = '';
    this.replyText = '好哒，停下啦！';
    clearTimeout(this.moodTimer);
    this.moodTimer = setTimeout(() => {
      if (!this.stopping) {
        this.emergencyLatched = false;
      }
    }, 2000);
    this.seedRealtime.cancelCurrentResponse();
    this.volcVoice.stopSpeaking();
    this.speechService.stopSpeaking();
    this.log(`! ${reason}`);
    if (this.ready) {
      this.robotClient?.stop();
    } else {
      this.status = '已停止当前任务';
    }
  }

  private async waitForRobotIdle(timeoutMs: number): Promise<boolean> {
    const start = Date.now();
    while (Date.now() - start < timeoutMs) {
      const busyNow = this.robotClient ? this.robotClient.isBusy() : this.busy;
      const stoppingNow = this.robotClient ? this.robotClient.isStopping() : this.stopping;
      if (!busyNow && !stoppingNow) {
        return true;
      }
      await new Promise<void>((resolve) => {
        setTimeout(resolve, 60);
      });
    }
    const finalBusy = this.robotClient ? this.robotClient.isBusy() : this.busy;
    const finalStopping = this.robotClient ? this.robotClient.isStopping() : this.stopping;
    return !finalBusy && !finalStopping;
  }

  private localStop(): void {
    this.planEpoch += 1;
    this.planning = false;
    this.searchingTarget = '';
    this.autoFollowEnabled = false;
    this.followCtrl.reset();
    this.celebrating = false;
    this.previewReady = false;
    this.activeWave = false;
    this.activeDance = false;
    this.llmMood = undefined;
    this.hasError = false;
    this.emergencyLatched = true;
    this.liveCaption = '';
    this.replyText = '好的，马上停下！';
    clearTimeout(this.moodTimer);
    this.moodTimer = setTimeout(() => {
      if (!this.stopping) {
        this.emergencyLatched = false;
      }
    }, 2400);
    if (this.listening) {
      this.listening = false;
      this.voiceSpeaking = false;
      this.visionService.setLiveFrameListener(undefined, 1800);
      this.seedRealtime.stop();
      this.volcVoice.stopLiveSession();
      this.speechService.stopListening();
    } else {
      this.volcVoice.stopSpeaking();
    }
    if (this.ready) {
      this.robotClient?.stop();
    } else {
      this.status = '已取消当前任务';
    }
    // Only speak local TTS "已急停" when user explicitly selected offline system voice mode.
    if (this.voiceMode === 'local') {
      this.speechService.speak('已急停');
    }
  }

  private async toggleVoice(): Promise<void> {
    if (this.listening) {
      this.listening = false;
      this.voiceSpeaking = false;
      this.voicePreparing = false;
      this.gentleError = false;
      this.videoPreviewOn = false;
      this.liveCaption = '';
      this.visionService.setLiveFrameListener(undefined, 1800);
      try {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
        await this.visionService.setDisplaySurface(context, '', this.cameraFacing);
      } catch (_) {
      }
      await this.seedRealtime.stop();
      await this.volcVoice.stopLiveSession();
      await this.speechService.stopListening();
      this.status = '通话已结束';
      return;
    }
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const permission = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(
        context, ['ohos.permission.MICROPHONE']);
      if (permission.authResults[0] !== 0) {
        this.status = '需要麦克风权限';
        this.hasError = true;
        return;
      }
    } catch (error) {
      this.log(this.describe(error as BusinessError));
      this.status = '麦克风权限请求失败';
      this.hasError = true;
      return;
    }

    this.hasError = false;
    this.emergencyLatched = false;
    this.replyText = '';
    this.liveCaption = '';
    this.planRows = [];

    // Mode B: Parallel Volcengine Doubao-Seed-Realtime-1.0 (end-to-end audio+video + flat tools)
    if (this.voiceMode === 'seedrealtime') {
      if (this.seedRealtimeApiKey.trim().length === 0) {
        this.status = '请先在设置中填写 Seed-Realtime API Key';
        this.hasError = true;
        this.consoleTab = 0;
        this.showConsoleSheet = true;
        return;
      }
      this.listening = true;
      this.voiceSpeaking = false;
      this.voicePreparing = true;
      this.lastSeedRtError = '';
      this.cameraFacing = 'front';
      this.status = '正在连接实时视频…';
      this.ensureCameraPermission().then((camOk: boolean) => {
        if (camOk && this.listening) {
          this.videoPreviewOn = true;
          this.visionService.setLiveFrameListener((_facing: CameraFacing, b64: string) => {
            this.seedRealtime.sendVideoFrameBase64(b64);
          }, 1000);
        }
      }).catch(() => {
      });
      const ok = await this.seedRealtime.start(
        this.seedRealtimeApiKey,
        this.seedRealtimeResourceId,
        this.seedRealtimeVoice,
        this.buildBodyState(),
        {
          onSessionReady: () => {
            this.voicePreparing = false;
            this.status = '';
            this.log('Seed-Realtime ready (1 FPS video + full-duplex audio)');
          },
          onSpeakingChange: (speaking: boolean) => {
            this.voiceSpeaking = speaking;
            if (speaking) {
              this.voicePreparing = false;
            }
          },
          onBargeIn: () => {
            this.voiceSpeaking = false;
            this.voicePreparing = false;
            this.log('! SeedRT barge-in');
          },
          onLocalStop: (reason: string) => {
            this.stopRobotOnly(reason);
          },
          onToolCalls: async (calls: SeedFunctionCall[]): Promise<SeedToolResult[]> => {
            return await this.handleSeedToolCalls(calls);
          },
          onStatus: (text: string) => {
            this.status = text;
          },
          onError: (message: string) => {
            this.log(`SeedRT err: ${message}`);
            this.lastSeedRtError = message;
            this.status = message;
            this.voicePreparing = false;
            this.hasError = true;
          }
        }
      );
      if (!ok) {
        this.listening = false;
        this.voicePreparing = false;
        this.visionService.setLiveFrameListener(undefined, 1800);
      }
      return;
    }

    // Scheme A: Use Volcengine Coding Plan Seed ASR 2.0 + Seed TTS 2.0 + Hardware AEC + Loudspeaker + Video-Call PiP
    if (this.voiceMode === 'volc' && this.llmApiKey.trim().length > 0) {
      this.listening = true;
      this.voiceSpeaking = false;
      this.cameraFacing = 'front';
      this.status = '正在连接实时语音…';
      // Open FaceTime-style live camera PiP if camera permission is granted (non-blocking)
      this.ensureCameraPermission().then((camOk: boolean) => {
        if (camOk && this.listening) {
          this.videoPreviewOn = true;
        }
      }).catch(() => {
      });
      const ok = await this.volcVoice.startLiveSession(
        this.llmApiKey,
        this.ttsSpeaker,
        {
          onPartialText: (text: string) => {
            if (text.length === 0) {
              return;
            }
            this.liveCaption = text;
            // Instant zero-latency stop right on partial ASR (even mid-dance!)
            const activeNow = (this.robotClient ? this.robotClient.isBusy() : this.busy) ||
              this.planning || this.voiceSpeaking;
            if (isLocalStopPhrase(text) && activeNow) {
              this.stopRobotOnly(`ASR即时停车: ${text}`);
            }
          },
          onUtteranceReady: (text: string) => {
            this.liveCaption = '';
            // Instant 0 ms visual shift into thinking orb (NO transcript clutter in voice mode!)
            this.voicePreparing = true;
            this.gentleError = false;
            this.log(`VolcASR: ${text}`);
            if (isLocalStopPhrase(text)) {
              this.voicePreparing = false;
              this.stopRobotOnly(`ASR停下: ${text}`);
              return;
            }
            this.planCommand(true, text);
          },
          onBargeIn: () => {
            this.planEpoch += 1;
            this.planning = false;
            this.voiceSpeaking = false;
            this.voicePreparing = false;
            this.gentleError = false;
            this.replyText = '';
            this.status = '我在听';
            this.log('! VAD barge-in');
          },
          onSpeakingChange: (speaking: boolean) => {
            this.voiceSpeaking = speaking;
            if (speaking) {
              this.voicePreparing = false;
            }
            if (!this.listening) {
              return;
            }
            this.status = speaking ? '' : '我在听';
          },
          onStatus: (text: string) => {
            this.status = text;
          },
          onError: (message: string) => {
            this.log(`VolcVoice err: ${message}`);
            this.status = message;
            this.hasError = true;
          }
        }
      );
      if (!ok) {
        this.listening = false;
      }
      return;
    }

    this.listening = true;
    this.status = '正在听你说话（离线）…';
    await this.speechService.startListening({
      onPartial: (text: string) => {
        if (text.length > 0) {
          this.commandText = text;
        }
      },
      onFinal: (text: string) => {
        this.listening = false;
        if (text.length > 0) {
          this.commandText = text;
          this.status = `听到：${text}`;
          this.log(`ASR: ${text}`);
        }
      },
      onError: (message: string) => {
        this.listening = false;
        this.status = message;
        this.hasError = true;
        this.log(`ASR err: ${message}`);
      }
    });
  }

  private async runDirectStep(step: RobotSkillStep): Promise<void> {
    if (!this.ready || !this.robotClient) {
      this.status = this.isEn() ? 'Connect robot first' : '请先连接小车';
      return;
    }
    // Latest-wins fluid preemption: NEVER grey out buttons or drop fresh taps while busy!
    this.directEpoch += 1;
    const myEpoch = this.directEpoch;
    this.planEpoch += 1;
    if (this.robotClient.isBusy() || this.robotClient.isStopping()) {
      this.robotClient.stop();
      const idleNow = await this.waitForRobotIdle(1400);
      if (myEpoch !== this.directEpoch || !idleNow || !this.ready || !this.robotClient) {
        return;
      }
    }
    this.planRows = [{ label: `1. ${describeStep(step)}`, detail: this.isEn() ? 'Running' : '执行中', state: 'pending' }];
    this.replyText = '';
    this.stepSummaries = [];
    this.activeWave = step.skill === 'wave' || step.skill === 'greeting' || step.skill === 'handshake';
    this.activeDance = step.skill === 'dance' || step.skill === 'spin';
    const report: PlanExecutionReport = await this.robotClient.runPlan([step]);
    if (myEpoch !== this.directEpoch) {
      return;
    }
    this.activeWave = false;
    this.activeDance = false;
    if (report.ok) {
      this.lastBodyOutcome = `手动执行(${describeStep(step)})已完成`;
      this.flashMood(false);
    } else if (!report.cancelled) {
      this.lastBodyOutcome = `手动执行(${describeStep(step)})未完成：${report.reason}`;
      this.hasError = true;
    }
  }

  private async planCommand(executeAfterPlan: boolean, inputOverride?: string): Promise<void> {
    const text = (inputOverride ?? this.commandText).trim();
    if (text.length === 0) {
      this.status = '先说一句话，或者打字告诉我吧';
      return;
    }

    // Priority 0: Never let stop intent get blocked by busy/planning locks or wait for cloud LLM!
    this.lastUserInteractionAtMs = Date.now();
    if (isLocalStopPhrase(text)) {
      this.stopRobotOnly(`指令停下: ${text}`);
      this.lastBodyOutcome = '已响应用户指令紧急停车';
      return;
    }

    // Priority 0.4: Return straight to user / initial heading using odometry memory!
    if (isReturnToOriginCommand(text) && this.ready && this.robotClient && this.caps.hasTurnDeg) {
      const turn = this.spatialMemory.turnToUserTurn();
      if (!turn) {
        const msg = '我已经正对着你啦！';
        this.replyText = msg;
        this.flashMood(false, 'happy');
        this.speakReply(msg);
        return;
      }
      this.planEpoch += 1;
      const myEpoch = this.planEpoch;
      this.replyText = '这就转回来看你！';
      this.speakReply(this.replyText);
      const outcome = await this.robotClient.executeStep({
        skill: 'rotate',
        direction: turn.direction,
        angleDeg: turn.angleDeg
      });
      if (myEpoch === this.planEpoch && outcome.state === 'Completed') {
        this.spatialMemory.recordTurn(turn.direction, outcome.measuredDeg !== undefined ? Math.abs(outcome.measuredDeg) : turn.angleDeg);
      }
      return;
    }

    // Priority 0.5: Local zero-latency camera switch ("切到后摄" / "切回前摄").
    const camSwitch = detectCameraSwitchCommand(text);
    if (camSwitch !== 'none') {
      this.cameraFacing = camSwitch;
      if (this.videoPreviewOn) {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
        await this.visionService.switchFacing(context, camSwitch);
      }
      const msg = camSwitch === 'back' ? '好呀，切到后摄看身后啦' : '好呀，切回前摄看你啦';
      this.replyText = msg;
      this.status = camSwitch === 'back' ? '已切到后摄' : '已切回前摄';
      this.flashMood(false, 'curious');
      this.speakReply(msg);
      return;
    }

    // Priority 0.6: Local zero-latency follow toggle ("跟着我" / "别追了").
    const followCmd = detectFollowCommand(text);
    if (followCmd === 'start') {
      this.planEpoch += 1;
      this.searchingTarget = '';
      const ok = await this.setAutoFollow(true);
      const msg = ok
        ? (this.ready ? '好呀，我会一直看着你转！' : '眼神追随已开，连上小车就能转头追你啦')
        : '需要相机权限才能追着你看哦';
      this.replyText = msg;
      this.status = ok ? '已开启追人模式' : '未开启追人';
      this.flashMood(false, ok ? 'excited' : 'sorry');
      this.speakReply(msg);
      return;
    }
    if (followCmd === 'stop') {
      await this.setAutoFollow(false);
      const msg = '好的，我不追啦';
      this.replyText = msg;
      this.status = '已关闭追人模式';
      this.flashMood(false, 'calm');
      this.speakReply(msg);
      return;
    }

    // Cancel stale in-flight planning or preempt running robot motion for a fresh command.
    this.planEpoch += 1;
    const myEpoch = this.planEpoch;
    this.searchingTarget = '';
    const busyNow = this.robotClient ? this.robotClient.isBusy() : this.busy;
    const readyNow = this.robotClient ? this.robotClient.isReady() : this.ready;
    if (busyNow && readyNow && this.robotClient) {
      this.log('! 收到新指令，先中止当前动作');
      this.robotClient.stop();
      const becameIdle = await this.waitForRobotIdle(2500);
      if (myEpoch !== this.planEpoch) {
        return;
      }
      if (!becameIdle) {
        const msg = '上一动作还没停稳，暂时无法执行新指令';
        this.status = msg;
        this.replyText = msg;
        this.lastBodyOutcome = msg;
        this.hasError = true;
        this.speakReply(msg);
        return;
      }
    }

    // Priority 1: Recall remembered landmark sector or launch multi-angle visual search!
    const recallQuery = detectLandmarkRecallQuery(text);
    if (recallQuery && this.ready && this.robotClient && this.caps.hasTurnDeg) {
      const hit = this.spatialMemory.recallLandmark(recallQuery);
      if (hit && (Date.now() - hit.entry.updatedAtMs) <= 10 * 60 * 1000) {
        const dirText = hit.turn
          ? `，这就${hit.turn.direction === 'LEFT' ? '左转' : '右转'}${hit.turn.angleDeg}°去看！`
          : '，就在我正前方！';
        const msg = `我记得${hit.entry.label}在${sectorName(hit.entry.sector)}${dirText}`;
        this.replyText = msg;
        this.flashMood(false, 'excited');
        this.speakReply(msg);
        if (hit.turn) {
          const out = await this.robotClient.executeStep({
            skill: 'rotate',
            direction: hit.turn.direction,
            angleDeg: hit.turn.angleDeg
          });
          if (out.state === 'Completed') {
            this.spatialMemory.recordTurn(hit.turn.direction, out.measuredDeg !== undefined ? Math.abs(out.measuredDeg) : hit.turn.angleDeg);
          }
        }
        return;
      }
    }

    const searchTarget = detectSearchTarget(text);
    if (searchTarget) {
      await this.runVisualSearch(searchTarget, myEpoch);
      return;
    }

    this.hasError = false;
    this.gentleError = false;
    this.emergencyLatched = false;
    this.celebrating = false;
    this.previewReady = false;
    this.llmMood = undefined;
    this.replyText = '';
    this.planning = true;
    this.voicePreparing = true;
    this.planRows = [];
    this.stepSummaries = [];
    this.status = this.plannerMode === 'llm' ? '正在思考…' : '正在本地解析…';

    const bodyState = this.buildBodyState();
    const effectiveCaps: RobotCapabilities = bodyState.connected
      ? bodyState.capabilities
      : {
        version: 2,
        hasDistanceMove: true,
        hasTurnDeg: true,
        hasWave: true,
        hasArmPose: true,
        hasTelemetry: false,
        rawTokens: ['DM', 'TD', 'WV', 'AP']
      };

    let result: PlanResult;
    if (this.plannerMode === 'llm') {
      let imageDataUrls: string[] = [];
      let imageFacing: CameraFacing = this.cameraFacing;
      let captureFailed = false;
      const visionIntent = detectVisionIntent(text);
      const liveVideoActive = this.listening && this.videoPreviewOn;
      const wantTemporal = needsTemporalFrames(text);

      // Live video-call mode attaches buffered real-time frames automatically (0 ms wait!),
      // eliminating the brittle "voice real-time, vision non-real-time" mismatch.
      if (visionIntent !== 'none' || liveVideoActive) {
        const targetFacing: CameraFacing = (visionIntent === 'front' || visionIntent === 'back')
          ? visionIntent
          : this.cameraFacing;
        imageFacing = targetFacing;
        bodyState.activeCameraFacing = this.cameraFacing;
        const granted = await this.ensureCameraPermission();
        if (myEpoch !== this.planEpoch) {
          return;
        }
        if (granted) {
          const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
          const wantedCount = wantTemporal ? 2 : 1;
          imageDataUrls = await this.visionService.getOrCaptureFrames(context, targetFacing, wantedCount);
          if (myEpoch !== this.planEpoch) {
            return;
          }
          if (imageDataUrls.length === 0) {
            captureFailed = true;
            this.log('! vision snapshot failed; proceeding text-only');
          } else {
            this.log(`vision attach: facing=${targetFacing} frames=${imageDataUrls.length} intent=${visionIntent}`);
          }
        } else {
          captureFailed = true;
          this.log('! vision camera permission denied');
        }
      }
      bodyState.cameraReady = this.visionService.isCameraOpen();
      bodyState.imageAttached = imageDataUrls.length > 0;
      bodyState.imageCount = imageDataUrls.length;
      bodyState.imageFacing = imageFacing;
      bodyState.imageCaptureFailed = captureFailed;
      result = await planWithOpenAiGateway(
        this.currentLlmConfig(),
        text,
        effectiveCaps,
        this.chatHistory,
        bodyState,
        imageDataUrls
      );
    } else {
      result = parseLocalCommand(text, effectiveCaps, this.appLanguage);
    }

    if (myEpoch !== this.planEpoch) {
      this.log('! 丢弃已取消的规划结果');
      return;
    }
    this.planning = false;

    if (!result.ok) {
      const msg = result.reply ?? result.error ?? '没理解这个指令';
      this.status = result.error ?? '校验未通过';
      this.replyText = msg;
      this.hasError = true;
      this.lastBodyOutcome = `规划或校验失败：${msg}`;
      this.log(`! rejected: ${msg}`);
      this.speakReply(msg);
      return;
    }

    if (result.isStopIntent) {
      this.stopRobotOnly('LLM识别停下');
      this.lastBodyOutcome = '已响应指令紧急停车';
      return;
    }

    if (result.mood) {
      this.llmMood = result.mood;
    }

    // Safety net: if connected and the LLM returned empty steps for a clear explicit action
    // (e.g. "跳个舞。" or "前进。"), recover the exact local step so we never ignore direct commands!
    if (result.steps.length === 0 && executeAfterPlan && bodyState.connected && !result.isStopIntent) {
      const recovered = extractActionHintFallback(text, effectiveCaps);
      if (recovered.length > 0) {
        this.log(`! LLM omitted steps for "${text}" (raw=${(result.rawText ?? '').slice(0, 80)}); recovered locally`);
        result.steps = recovered;
      }
    }

    // Pure conversational reply (zero robot actions)
    if (result.steps.length === 0) {
      const spoken = result.reply ?? '我在这儿呢～';
      this.replyText = spoken;
      this.status = this.listening ? '我在听，随时说…' : (this.plannerMode === 'llm' ? '云端回复' : '本地回复');
      this.flashMood(false, result.mood);
      this.log(`reply(${result.mood ?? 'calm'}): ${spoken} | raw=${(result.rawText ?? '').slice(0, 120)}`);
      this.appendChatTurn(text, result.mood, spoken, []);
      this.speakReply(spoken);
      return;
    }

    const planDesc = result.steps.map(s => describeStep(s)).join('→');
    const rows: PlanRowItem[] = [];
    for (let i = 0; i < result.steps.length; i++) {
      rows.push({
        label: `${i + 1}. ${describeStep(result.steps[i])}`,
        detail: executeAfterPlan && this.ready ? '待执行' : '已就绪',
        state: 'pending'
      });
    }
    this.planRows = rows;
    this.log(`plan(${result.source}/${result.mood ?? '-'}): ${planDesc}`);

    if (!executeAfterPlan) {
      const previewText = result.reply ?? `已生成${result.steps.length}步计划`;
      this.replyText = previewText;
      this.status = `${result.source === 'llm' ? '云端规划' : '本地规则'} · ${result.steps.length} 步`;
      this.flashMood(true, result.mood);
      this.appendChatTurn(text, result.mood, previewText, []);
      this.speakReply(previewText);
      return;
    }

    // CRITICAL TRUTHFULNESS GATE: Never speak optimistic reply or record fake success if BLE isn't ready!
    const client = this.robotClient;
    if (!client || !client.isReady()) {
      const disconnectMsg = '小车现在还没连上，我没法动呢';
      this.status = '未连接小车，动作未执行';
      this.replyText = disconnectMsg;
      this.hasError = true;
      this.lastBodyOutcome = `未执行(${planDesc})：未连接小车`;
      this.log(`! blocked (disconnected): ${planDesc}`);
      this.appendChatTurn(text, 'sorry', disconnectMsg, []);
      this.speakReply(disconnectMsg);
      if (!this.listening) {
        this.showDeviceSheet = true;
      }
      return;
    }

    // Two-phase honest execution: speak the model's opening line ONLY after the robot physically accepts (K|seq)!
    let openingSpoken = false;
    const speakAcceptedOpening = (): void => {
      if (openingSpoken || myEpoch !== this.planEpoch) {
        return;
      }
      openingSpoken = true;
      if (result.reply && result.reply.length > 0) {
        this.replyText = result.reply;
        this.speakReply(result.reply);
      }
    };

    this.stepSummaries = [];
    this.activeDance = result.steps.some(step => step.skill === 'dance' || step.skill === 'spin');
    this.activeWave = !this.activeDance &&
      result.steps.some(step => step.skill === 'wave' || step.skill === 'greeting' || step.skill === 'handshake');

    const report: PlanExecutionReport = await client.runPlan(result.steps, speakAcceptedOpening);
    if (myEpoch !== this.planEpoch) {
      return;
    }
    this.activeWave = false;
    this.activeDance = false;

    if (report.ok) {
      const summary = summarizeExecution(report.steps, report.totalSteps);
      this.lastBodyOutcome = `已真实完成(${planDesc})`;
      this.log(`ok: ${summary}`);
      this.appendChatTurn(text, result.mood, result.reply ?? summary, result.steps);
      if (!openingSpoken) {
        this.replyText = result.reply ?? summary;
        this.speakReply(result.reply ?? summary);
      }
      this.flashMood(false, result.mood);
      return;
    }

    if (report.cancelled) {
      this.lastBodyOutcome = `动作已取消(${report.completedSteps}/${report.totalSteps})`;
      this.log(`! cancelled: ${report.completedSteps}/${report.totalSteps}`);
      this.appendChatTurn(text, 'calm', '好的，已停止', []);
      return;
    }

    // Graceful human failure feedback (never speak raw "xxx失败：超时"!)
    const techReason = report.failedStepDesc
      ? `${report.failedStepDesc}: ${report.reason}`
      : report.reason;
    const friendlyMsg = formatFriendlyFailure(report.failedStepDesc, report.reason);
    this.replyText = friendlyMsg;
    this.status = friendlyMsg;
    this.gentleError = true;
    this.hasError = false;
    this.voicePreparing = false;
    this.lastBodyOutcome = `未完成(${techReason})`;
    this.log(`! exec failed: ${techReason}`);
    this.appendChatTurn(text, 'sorry', friendlyMsg, []);
    this.seedRealtime.cancelCurrentResponse();
    this.volcVoice.stopSpeaking();
    this.speechService.stopSpeaking();
    this.speakReply(friendlyMsg);
    clearTimeout(this.moodTimer);
    this.moodTimer = setTimeout(() => {
      this.gentleError = false;
    }, 3400);
  }

  private canRunMeasured(): boolean {
    return this.ready && !this.busy && this.caps.hasDistanceMove && this.caps.hasTurnDeg;
  }

  private isStopUrgent(): boolean {
    return this.ready && (this.busy || this.planning);
  }

  @Builder
  private CardBadge(icon: Resource, tintBg: string) {
    Stack() {
      Image(icon)
        .width(16)
        .height(16)
        .objectFit(ImageFit.Contain)
    }
    .width(30)
    .height(30)
    .borderRadius(9)
    .backgroundColor(tintBg)
    .alignContent(Alignment.Center)
  }

  @Builder
  private DeviceSheetContent() {
    Column({ space: SpaceToken.LG }) {
      Row({ space: SpaceToken.MD }) {
        Stack() {
          Image($r('app.media.ic_bluetooth'))
            .width(20)
            .height(20)
            .objectFit(ImageFit.Contain)
        }
        .width(42)
        .height(42)
        .borderRadius(14)
        .backgroundColor(ColorToken.ACCENT_CLOUD_GLASS)
        .border({ width: 1, color: ColorToken.ACCENT_CLOUD_RIM })
        .alignContent(Alignment.Center)

        Column({ space: 2 }) {
          Text(this.isEn() ? 'Connect Robot' : '连接小车')
            .fontSize(TypeToken.TITLE)
            .fontWeight(FontWeight.Bold)
            .fontColor(ColorToken.TEXT_PRIMARY)
          Text(this.ready
            ? (this.caps.hasDistanceMove && this.caps.hasTurnDeg
              ? (this.isEn() ? 'V1+M1 full capabilities ready' : 'V1+M1 完整能力已就绪')
              : (this.isEn() ? 'Sticky V1 basic mode' : 'Sticky V1 基础模式'))
            : (this.isEn() ? 'Scanning nearby XIAO Robot Kit' : '搜索附近的 XIAO Robot Kit'))
            .fontSize(TypeToken.SUB)
            .fontColor(ColorToken.TEXT_SECONDARY)
        }.alignItems(HorizontalAlign.Start)
        Blank()
        if (this.ready || this.connecting) {
          Button(this.isEn() ? 'Disconnect' : '断开')
            .height(34)
            .fontSize(TypeToken.SUB)
            .fontColor(ColorToken.ACCENT_DANGER_SOFT)
            .backgroundColor(ColorToken.ACCENT_DANGER_GLASS)
            .border({ width: 1, color: ColorToken.ACCENT_DANGER_RIM })
            .borderRadius(RadiusToken.PILL)
            .onClick(() => {
              this.robotClient?.disconnect(this.isEn() ? 'BLE disconnected' : '已主动断开 BLE');
            })
        }
      }.width('100%')

      // Inline visible status / error banner (matches flagship Android sheet)
      if (this.status.length > 0 && this.status !== '轻触右上角连接小车' && this.status !== 'Tap top-right to connect') {
        Row({ space: 8 }) {
          Circle()
            .width(7)
            .height(7)
            .fill(this.hasError ? ColorToken.ACCENT_DANGER : (this.ready ? ColorToken.ACCENT_LIVE : ColorToken.ACCENT_CLOUD))
          Text(this.status)
            .fontSize(TypeToken.CAPTION)
            .fontColor(this.hasError ? ColorToken.ACCENT_DANGER_SOFT : ColorToken.TEXT_SECONDARY)
            .layoutWeight(1)
            .maxLines(2)
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 10, bottom: 10 })
        .borderRadius(RadiusToken.SM)
        .backgroundColor(this.hasError ? ColorToken.ACCENT_DANGER_GLASS : ColorToken.BG_CARD)
        .border({ width: 1, color: this.hasError ? ColorToken.ACCENT_DANGER_RIM : ColorToken.GLASS_RIM_SOFT })
      }

      Button(this.scanning ? (this.isEn() ? 'Scanning…' : '正在搜索…') : (this.isEn() ? 'Scan Nearby Robots' : '扫描附近小车'))
        .width('100%')
        .height(48)
        .fontSize(TypeToken.BODY)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.scanning ? ColorToken.TEXT_SECONDARY : ColorToken.TEXT_ON_LIGHT)
        .backgroundColor(this.scanning ? ColorToken.BG_CARD_ELEVATED : ColorToken.TEXT_PRIMARY)
        .borderRadius(RadiusToken.PILL)
        .enabled(!this.scanning && !this.connecting)
        .onClick(() => {
          this.startScan();
        })

      if (this.devices.length === 0) {
        Column({ space: 6 }) {
          Text(this.scanning
            ? (this.isEn() ? 'Listening for BLE advertisements…' : '正在监听 BLE 广播…')
            : (this.isEn() ? 'No robot found yet' : '暂未发现设备'))
            .fontSize(TypeToken.BODY)
            .fontColor(ColorToken.TEXT_SECONDARY)
          Text(this.isEn()
            ? 'Power on XIAO Robot Kit and ensure Bluetooth is enabled'
            : '确认小车已通电且未被其他手机占用')
            .fontSize(TypeToken.CAPTION)
            .fontColor(ColorToken.TEXT_MUTED)
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding(SpaceToken.XXL)
        .borderRadius(RadiusToken.LG)
        .backgroundColor(ColorToken.BG_CARD)
        .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
        .alignItems(HorizontalAlign.Center)
      } else {
        Column({ space: SpaceToken.SM }) {
          ForEach(this.devices, (device: ble.ScanResult) => {
            Row({ space: SpaceToken.MD }) {
              Circle().width(10).height(10).fill(ColorToken.ACCENT_LIVE)
              Column({ space: 2 }) {
                Text(device.deviceName)
                  .fontSize(TypeToken.BODY)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ColorToken.TEXT_PRIMARY)
                Text(device.deviceId)
                  .fontSize(TypeToken.MICRO)
                  .fontFamily('monospace')
                  .fontColor(ColorToken.TEXT_MUTED)
              }.alignItems(HorizontalAlign.Start)
              Blank()
              Text(this.isEn() ? 'Connect' : '连接')
                .fontSize(TypeToken.SUB)
                .fontWeight(FontWeight.Medium)
                .fontColor(ColorToken.ACCENT_LIVE)
            }
            .width('100%')
            .padding({ left: SpaceToken.LG, right: SpaceToken.LG, top: 15, bottom: 15 })
            .borderRadius(RadiusToken.MD)
            .backgroundColor(ColorToken.BG_CARD)
            .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
            .onClick(() => {
              this.connect(device);
            })
          }, (device: ble.ScanResult) => device.deviceId)
        }.width('100%')
      }
    }
    .width('100%')
    .padding({ left: SpaceToken.XL, right: SpaceToken.XL, top: SpaceToken.MD, bottom: SpaceToken.XXL })
    .backgroundColor(ColorToken.BG_SHEET)
  }

  @Builder
  private ConsoleSheetContent() {
    Column({ space: SpaceToken.MD }) {
      // Pinned top segmented tabs
      Row({ space: 4 }) {
        Button(this.isEn() ? 'Chat & Model' : '对话与模型')
          .layoutWeight(1)
          .height(38)
          .fontSize(TypeToken.SUB)
          .fontWeight(this.consoleTab === 0 ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.consoleTab === 0 ? ColorToken.TEXT_ON_LIGHT : ColorToken.TEXT_SECONDARY)
          .backgroundColor(this.consoleTab === 0 ? ColorToken.TEXT_PRIMARY : '#00000000')
          .borderRadius(RadiusToken.PILL)
          .onClick(() => { this.consoleTab = 0; })
        Button(this.isEn() ? 'Actions & Remote' : '动作与遥控')
          .layoutWeight(1)
          .height(38)
          .fontSize(TypeToken.SUB)
          .fontWeight(this.consoleTab === 1 ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.consoleTab === 1 ? ColorToken.TEXT_ON_LIGHT : ColorToken.TEXT_SECONDARY)
          .backgroundColor(this.consoleTab === 1 ? ColorToken.TEXT_PRIMARY : '#00000000')
          .borderRadius(RadiusToken.PILL)
          .onClick(() => { this.consoleTab = 1; })
      }
      .width('100%')
      .padding(4)
      .borderRadius(RadiusToken.PILL)
      .backgroundColor(ColorToken.BG_CARD)
      .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })

      Scroll() {
        Column({ space: SpaceToken.MD }) {
          if (this.consoleTab === 0) {
            // Card 1: System Language
            Column({ space: 10 }) {
              Row({ space: 10 }) {
                this.CardBadge($r('app.media.ic_globe_mint'), '#1E38E59E')
                Text(this.isEn() ? 'Language' : '系统语言')
                  .fontSize(TypeToken.SUB)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ColorToken.TEXT_PRIMARY)
              }.width('100%').alignItems(VerticalAlign.Center)

              Row({ space: 8 }) {
                Row({ space: 6 }) {
                  Circle()
                    .width(7)
                    .height(7)
                    .fill(!this.isEn() ? ColorToken.ACCENT_LIVE : ColorToken.TEXT_MUTED)
                  Text('中文')
                    .fontSize(TypeToken.SUB)
                    .fontWeight(!this.isEn() ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(!this.isEn() ? ColorToken.TEXT_PRIMARY : ColorToken.TEXT_SECONDARY)
                }
                .layoutWeight(1)
                .height(42)
                .justifyContent(FlexAlign.Center)
                .borderRadius(RadiusToken.SM)
                .backgroundColor(!this.isEn() ? '#1E38E59E' : ColorToken.BG_INPUT)
                .border({
                  width: 1,
                  color: !this.isEn() ? ColorToken.ACCENT_LIVE_RIM : ColorToken.GLASS_RIM_SOFT
                })
                .onClick(() => { this.selectLanguage('zh'); })

                Row({ space: 6 }) {
                  Circle()
                    .width(7)
                    .height(7)
                    .fill(this.isEn() ? ColorToken.ACCENT_LIVE : ColorToken.TEXT_MUTED)
                  Text('English')
                    .fontSize(TypeToken.SUB)
                    .fontWeight(this.isEn() ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.isEn() ? ColorToken.TEXT_PRIMARY : ColorToken.TEXT_SECONDARY)
                }
                .layoutWeight(1)
                .height(42)
                .justifyContent(FlexAlign.Center)
                .borderRadius(RadiusToken.SM)
                .backgroundColor(this.isEn() ? '#1E38E59E' : ColorToken.BG_INPUT)
                .border({
                  width: 1,
                  color: this.isEn() ? ColorToken.ACCENT_LIVE_RIM : ColorToken.GLASS_RIM_SOFT
                })
                .onClick(() => { this.selectLanguage('en'); })
              }.width('100%')
            }
            .width('100%')
            .padding(SpaceToken.LG)
            .borderRadius(RadiusToken.LG)
            .backgroundColor(ColorToken.BG_CARD)
            .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
            .alignItems(HorizontalAlign.Start)

            // Card 2: Dialogue engine
            Column({ space: 10 }) {
              Row({ space: 10 }) {
                this.CardBadge($r('app.media.ic_brain_blue'), '#1E52B8FF')
                Text(this.isEn() ? 'Dialogue Engine' : '对话引擎')
                  .fontSize(TypeToken.SUB)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ColorToken.TEXT_PRIMARY)
              }.width('100%').alignItems(VerticalAlign.Center)

              Row({ space: 8 }) {
                Row({ space: 6 }) {
                  Circle()
                    .width(7)
                    .height(7)
                    .fill(this.plannerMode === 'local' ? ColorToken.ACCENT_LIVE : ColorToken.TEXT_MUTED)
                  Text(this.isEn() ? 'Local Rules' : '离线规则')
                    .fontSize(TypeToken.SUB)
                    .fontWeight(this.plannerMode === 'local' ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.plannerMode === 'local' ? ColorToken.TEXT_PRIMARY : ColorToken.TEXT_SECONDARY)
                }
                .layoutWeight(1)
                .height(42)
                .justifyContent(FlexAlign.Center)
                .borderRadius(RadiusToken.SM)
                .backgroundColor(this.plannerMode === 'local' ? ColorToken.ACCENT_LIVE_GLASS : ColorToken.BG_INPUT)
                .border({
                  width: 1,
                  color: this.plannerMode === 'local' ? ColorToken.ACCENT_LIVE_RIM : ColorToken.GLASS_RIM_SOFT
                })
                .onClick(() => { this.selectMode('local'); })

                Row({ space: 6 }) {
                  Circle()
                    .width(7)
                    .height(7)
                    .fill(this.plannerMode === 'llm' ? ColorToken.ACCENT_CLOUD : ColorToken.TEXT_MUTED)
                  Text(this.isEn() ? 'Cloud LLM' : '云端大模型')
                    .fontSize(TypeToken.SUB)
                    .fontWeight(this.plannerMode === 'llm' ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.plannerMode === 'llm' ? ColorToken.TEXT_PRIMARY : ColorToken.TEXT_SECONDARY)
                }
                .layoutWeight(1)
                .height(42)
                .justifyContent(FlexAlign.Center)
                .borderRadius(RadiusToken.SM)
                .backgroundColor(this.plannerMode === 'llm' ? ColorToken.ACCENT_CLOUD_GLASS : ColorToken.BG_INPUT)
                .border({
                  width: 1,
                  color: this.plannerMode === 'llm' ? ColorToken.ACCENT_CLOUD_RIM : ColorToken.GLASS_RIM_SOFT
                })
                .onClick(() => { this.selectMode('llm'); })
              }.width('100%')

              Text(this.plannerMode === 'llm'
                ? (this.isEn() ? 'Chat, vision (front/back cams), and multi-step action plans' : '支持自由聊天、看图理解（前/后摄）和多动作编排')
                : (this.isEn() ? 'Offline rules: wave, dance, spin, handshake, screwdriver demo' : '无需联网，支持挥手/跳舞/转圈/握手/递螺丝刀'))
                .fontSize(TypeToken.MICRO)
                .fontColor(ColorToken.TEXT_MUTED)
                .width('100%')
            }
            .width('100%')
            .padding(SpaceToken.LG)
            .borderRadius(RadiusToken.LG)
            .backgroundColor(ColorToken.BG_CARD)
            .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
            .alignItems(HorizontalAlign.Start)

            // Card 3: Voice / Realtime Video Engine (preserves Seed-Realtime 3-tab selector + 1-tap Jarvis presets!)
            Column({ space: 10 }) {
              Row({ space: 10 }) {
                this.CardBadge($r('app.media.ic_wave_mint'), '#1E38E59E')
                Text(this.isEn() ? 'Voice & Realtime Video' : '语音与实时视频')
                  .fontSize(TypeToken.SUB)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ColorToken.TEXT_PRIMARY)
              }.width('100%').alignItems(VerticalAlign.Center)

              Row({ space: 6 }) {
                Row({ space: 4 }) {
                  Circle()
                    .width(6)
                    .height(6)
                    .fill(this.voiceMode === 'volc' ? ColorToken.ACCENT_CLOUD : ColorToken.TEXT_MUTED)
                  Text(this.isEn() ? 'Doubao 2.0' : '豆包 2.0')
                    .fontSize(TypeToken.CAPTION)
                    .fontWeight(this.voiceMode === 'volc' ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.voiceMode === 'volc' ? ColorToken.TEXT_PRIMARY : ColorToken.TEXT_SECONDARY)
                }
                .layoutWeight(1)
                .height(40)
                .justifyContent(FlexAlign.Center)
                .borderRadius(RadiusToken.SM)
                .backgroundColor(this.voiceMode === 'volc' ? ColorToken.ACCENT_CLOUD_GLASS : ColorToken.BG_INPUT)
                .border({
                  width: 1,
                  color: this.voiceMode === 'volc' ? ColorToken.ACCENT_CLOUD_RIM : ColorToken.GLASS_RIM_SOFT
                })
                .onClick(() => { this.selectVoiceMode('volc'); })

                Row({ space: 4 }) {
                  Circle()
                    .width(6)
                    .height(6)
                    .fill(this.voiceMode === 'seedrealtime' ? ColorToken.EYE_AMBER : ColorToken.TEXT_MUTED)
                  Text(this.isEn() ? 'Realtime' : '实时视频')
                    .fontSize(TypeToken.CAPTION)
                    .fontWeight(this.voiceMode === 'seedrealtime' ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.voiceMode === 'seedrealtime' ? ColorToken.TEXT_PRIMARY : ColorToken.TEXT_SECONDARY)
                }
                .layoutWeight(1)
                .height(40)
                .justifyContent(FlexAlign.Center)
                .borderRadius(RadiusToken.SM)
                .backgroundColor(this.voiceMode === 'seedrealtime' ? ColorToken.ACCENT_AMBER_GLASS : ColorToken.BG_INPUT)
                .border({
                  width: 1,
                  color: this.voiceMode === 'seedrealtime' ? ColorToken.ACCENT_AMBER_RIM : ColorToken.GLASS_RIM_SOFT
                })
                .onClick(() => { this.selectVoiceMode('seedrealtime'); })

                Row({ space: 4 }) {
                  Circle()
                    .width(6)
                    .height(6)
                    .fill(this.voiceMode === 'local' ? ColorToken.ACCENT_LIVE : ColorToken.TEXT_MUTED)
                  Text(this.isEn() ? 'Offline' : '离线语音')
                    .fontSize(TypeToken.CAPTION)
                    .fontWeight(this.voiceMode === 'local' ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.voiceMode === 'local' ? ColorToken.TEXT_PRIMARY : ColorToken.TEXT_SECONDARY)
                }
                .layoutWeight(1)
                .height(40)
                .justifyContent(FlexAlign.Center)
                .borderRadius(RadiusToken.SM)
                .backgroundColor(this.voiceMode === 'local' ? ColorToken.ACCENT_LIVE_GLASS : ColorToken.BG_INPUT)
                .border({
                  width: 1,
                  color: this.voiceMode === 'local' ? ColorToken.ACCENT_LIVE_RIM : ColorToken.GLASS_RIM_SOFT
                })
                .onClick(() => { this.selectVoiceMode('local'); })
              }.width('100%')

              if (this.voiceMode === 'seedrealtime') {
                Column({ space: 6 }) {
                  Text('SEED-REALTIME API KEY').fontSize(TypeToken.MICRO).fontColor(ColorToken.TEXT_MUTED)
                  TextInput({ text: this.seedRealtimeApiKey, placeholder: this.isEn() ? 'Paste Seed-Realtime Key' : '粘贴豆包语音 Seed-Realtime Key' })
                    .type(InputType.Password)
                    .width('100%')
                    .height(42)
                    .fontSize(TypeToken.SUB)
                    .fontColor(ColorToken.TEXT_PRIMARY)
                    .placeholderColor(ColorToken.TEXT_MUTED)
                    .backgroundColor(ColorToken.BG_INPUT)
                    .borderRadius(RadiusToken.SM)
                    .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
                    .onChange((val: string) => { this.seedRealtimeApiKey = val; })
                }.width('100%').alignItems(HorizontalAlign.Start)

                Column({ space: 6 }) {
                  Text(this.isEn() ? 'RESOURCE ID (OPTIONAL)' : 'RESOURCE ID（可选）').fontSize(TypeToken.MICRO).fontColor(ColorToken.TEXT_MUTED)
                  TextInput({ text: this.seedRealtimeResourceId, placeholder: 'volc.speech.dialog' })
                    .width('100%')
                    .height(42)
                    .fontSize(TypeToken.SUB)
                    .fontColor(ColorToken.TEXT_PRIMARY)
                    .placeholderColor(ColorToken.TEXT_MUTED)
                    .backgroundColor(ColorToken.BG_INPUT)
                    .borderRadius(RadiusToken.SM)
                    .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
                    .onChange((val: string) => { this.seedRealtimeResourceId = val; })
                }.width('100%').alignItems(HorizontalAlign.Start)

                Column({ space: 6 }) {
                  Text(this.isEn() ? 'SEED VOICE' : 'SEED 音色').fontSize(TypeToken.MICRO).fontColor(ColorToken.TEXT_MUTED)
                  TextInput({ text: this.seedRealtimeVoice, placeholder: 'zh_female_vv_jupiter_bigtts' })
                    .width('100%')
                    .height(42)
                    .fontSize(TypeToken.SUB)
                    .fontColor(ColorToken.TEXT_PRIMARY)
                    .placeholderColor(ColorToken.TEXT_MUTED)
                    .backgroundColor(ColorToken.BG_INPUT)
                    .borderRadius(RadiusToken.SM)
                    .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
                    .onChange((val: string) => { this.seedRealtimeVoice = val; })
                }.width('100%').alignItems(HorizontalAlign.Start)

                if (this.lastSeedRtError.length > 0) {
                  Text(`${this.isEn() ? 'Last error: ' : '最近报错：'}${this.lastSeedRtError}`)
                    .fontSize(TypeToken.MICRO)
                    .fontColor(ColorToken.ACCENT_DANGER_SOFT)
                    .width('100%')
                    .padding(10)
                    .borderRadius(RadiusToken.SM)
                    .backgroundColor(ColorToken.ACCENT_DANGER_GLASS)
                    .border({ width: 1, color: ColorToken.ACCENT_DANGER_RIM })
                }
              } else if (this.voiceMode === 'volc') {
                // 1-tap Jarvis-style speaker presets
                Row({ space: 6 }) {
                  ForEach(SPEAKER_PRESETS, (preset: SpeakerPreset) => {
                    Text(this.isEn() ? preset.labelEn : preset.labelZh)
                      .fontSize(TypeToken.MICRO)
                      .fontWeight(this.ttsSpeaker === preset.id ? FontWeight.Medium : FontWeight.Normal)
                      .fontColor(this.ttsSpeaker === preset.id ? ColorToken.TEXT_ON_LIGHT : ColorToken.TEXT_SECONDARY)
                      .padding({ left: 10, right: 10, top: 7, bottom: 7 })
                      .borderRadius(RadiusToken.PILL)
                      .backgroundColor(this.ttsSpeaker === preset.id ? ColorToken.ACCENT_LIVE : ColorToken.BG_CARD_ELEVATED)
                      .layoutWeight(1)
                      .textAlign(TextAlign.Center)
                      .maxLines(1)
                      .onClick(() => {
                        this.selectSpeakerPreset(preset.id);
                      })
                  }, (preset: SpeakerPreset) => preset.id)
                }.width('100%')

                Column({ space: 6 }) {
                  Text('SPEAKER ID').fontSize(TypeToken.MICRO).fontColor(ColorToken.TEXT_MUTED)
                  TextInput({ text: this.ttsSpeaker, placeholder: 'zh_male_ruyayichen_uranus_bigtts' })
                    .width('100%')
                    .height(42)
                    .fontSize(TypeToken.SUB)
                    .fontColor(ColorToken.TEXT_PRIMARY)
                    .placeholderColor(ColorToken.TEXT_MUTED)
                    .backgroundColor(ColorToken.BG_INPUT)
                    .borderRadius(RadiusToken.SM)
                    .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
                    .onChange((val: string) => { this.ttsSpeaker = val; })
                }.width('100%').alignItems(HorizontalAlign.Start)
              }

              Text(this.voiceMode === 'seedrealtime'
                ? (this.isEn() ? 'Seed-Realtime end-to-end audio+video (pay-as-you-go)' : 'Seed-Realtime 端到端音视频 · 按量费用较高，按需体验')
                : (this.voiceMode === 'volc'
                  ? (this.isEn() ? 'Locked to /api/v3/plan/ · Hardware AEC loudspeaker' : '主力推荐：锁定 /api/v3/plan/ 套餐内 · 扬声器外放')
                  : (this.isEn() ? 'On-device offline speech recognition & TTS' : '仅使用手机本地离线语音识别与播报')))
                .fontSize(TypeToken.MICRO)
                .fontColor(ColorToken.TEXT_MUTED)
                .width('100%')
            }
            .width('100%')
            .padding(SpaceToken.LG)
            .borderRadius(RadiusToken.LG)
            .backgroundColor(ColorToken.BG_CARD)
            .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
            .alignItems(HorizontalAlign.Start)

            // Card 4: On-device Vision & Proactive Toggles
            Column({ space: 12 }) {
              Row({ space: 10 }) {
                this.CardBadge($r('app.media.ic_eye_cyan'), '#1E4EF2E8')
                Text(this.isEn() ? 'Vision & Proactive' : '端侧视觉与追随')
                  .fontSize(TypeToken.SUB)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ColorToken.TEXT_PRIMARY)
              }.width('100%').alignItems(VerticalAlign.Center)

              Row({ space: 12 }) {
                Column({ space: 2 }) {
                  Text(this.isEn() ? 'Eye Tracking' : '眼神追随')
                    .fontSize(TypeToken.SUB)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(ColorToken.TEXT_PRIMARY)
                  Text(this.isEn() ? 'Local NPU · Front camera tracks your face' : '免费本地 NPU · 前摄看人，自动盯住你的脸')
                    .fontSize(TypeToken.MICRO)
                    .fontColor(ColorToken.TEXT_MUTED)
                    .maxLines(2)
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Toggle({ type: ToggleType.Switch, isOn: this.eyeTrackingEnabled })
                  .selectedColor(ColorToken.ACCENT_LIVE)
                  .onChange((val: boolean) => {
                    this.setEyeTracking(val);
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Divider().color(ColorToken.GLASS_RIM_SOFT)

              Row({ space: 12 }) {
                Column({ space: 2 }) {
                  Text(this.isEn() ? 'Auto Face Follow' : '自动转头追人')
                    .fontSize(TypeToken.SUB)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(ColorToken.TEXT_PRIMARY)
                  Text(this.isEn() ? 'Turns chassis gently toward you (STOP wins)' : '偏出中心原地转向看着你（桌面安全 · 急停优先）')
                    .fontSize(TypeToken.MICRO)
                    .fontColor(ColorToken.TEXT_MUTED)
                    .maxLines(2)
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Toggle({ type: ToggleType.Switch, isOn: this.autoFollowEnabled })
                  .selectedColor(ColorToken.ACCENT_CLOUD)
                  .onChange((val: boolean) => {
                    this.setAutoFollow(val);
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Divider().color(ColorToken.GLASS_RIM_SOFT)

              Row({ space: 12 }) {
                Column({ space: 2 }) {
                  Text(this.isEn() ? 'Proactive Companion' : '主动互动')
                    .fontSize(TypeToken.SUB)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(ColorToken.TEXT_PRIMARY)
                  Text(this.isEn() ? 'Greets you back · Scene comments · Micro-life' : '人回来主动打招呼 · 画面变化搭话 · 闲置微动作')
                    .fontSize(TypeToken.MICRO)
                    .fontColor(ColorToken.TEXT_MUTED)
                    .maxLines(2)
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Toggle({ type: ToggleType.Switch, isOn: this.proactiveEnabled })
                  .selectedColor(ColorToken.EYE_AMBER)
                  .onChange((val: boolean) => {
                    this.proactiveEnabled = val;
                    this.proactive.reset(Date.now());
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
            .width('100%')
            .padding(SpaceToken.LG)
            .borderRadius(RadiusToken.LG)
            .backgroundColor(ColorToken.BG_CARD)
            .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
            .alignItems(HorizontalAlign.Start)

            // Card 5: OpenAI-compatible LLM Config
            Column({ space: 10 }) {
              Row({ space: 10 }) {
                this.CardBadge($r('app.media.ic_key_amber'), '#1EFFC44D')
                Text(this.isEn() ? 'Cloud LLM API' : '云端大模型接口')
                  .fontSize(TypeToken.SUB)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ColorToken.TEXT_PRIMARY)
              }.width('100%').alignItems(VerticalAlign.Center)

              Column({ space: 6 }) {
                Text('BASE URL').fontSize(TypeToken.MICRO).fontColor(ColorToken.TEXT_MUTED)
                TextInput({ text: this.llmBaseUrl, placeholder: 'https://api.openai.com/v1' })
                  .width('100%')
                  .height(42)
                  .fontSize(TypeToken.SUB)
                  .fontColor(ColorToken.TEXT_PRIMARY)
                  .placeholderColor(ColorToken.TEXT_MUTED)
                  .backgroundColor(ColorToken.BG_INPUT)
                  .borderRadius(RadiusToken.SM)
                  .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
                  .onChange((val: string) => { this.llmBaseUrl = val; })
              }.width('100%').alignItems(HorizontalAlign.Start)

              Column({ space: 6 }) {
                Text('MODEL').fontSize(TypeToken.MICRO).fontColor(ColorToken.TEXT_MUTED)
                TextInput({ text: this.llmModel, placeholder: 'deepseek-v4.1-flash-1214' })
                  .width('100%')
                  .height(42)
                  .fontSize(TypeToken.SUB)
                  .fontColor(ColorToken.TEXT_PRIMARY)
                  .placeholderColor(ColorToken.TEXT_MUTED)
                  .backgroundColor(ColorToken.BG_INPUT)
                  .borderRadius(RadiusToken.SM)
                  .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
                  .onChange((val: string) => { this.llmModel = val; })
              }.width('100%').alignItems(HorizontalAlign.Start)

              Column({ space: 6 }) {
                Text(this.isEn() ? 'API KEY (LOCAL ONLY)' : 'API KEY（仅存本机）').fontSize(TypeToken.MICRO).fontColor(ColorToken.TEXT_MUTED)
                TextInput({ text: this.llmApiKey, placeholder: 'sk-...' })
                  .type(InputType.Password)
                  .width('100%')
                  .height(42)
                  .fontSize(TypeToken.SUB)
                  .fontColor(ColorToken.TEXT_PRIMARY)
                  .placeholderColor(ColorToken.TEXT_MUTED)
                  .backgroundColor(ColorToken.BG_INPUT)
                  .borderRadius(RadiusToken.SM)
                  .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
                  .onChange((val: string) => { this.llmApiKey = val; })
              }.width('100%').alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .padding(SpaceToken.LG)
            .borderRadius(RadiusToken.LG)
            .backgroundColor(ColorToken.BG_CARD)
            .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
            .alignItems(HorizontalAlign.Start)
          } else {
            // Tab 1: Interactive Directional D-Pad (ZERO grey-out, latest-wins preemption!)
            Column({ space: SpaceToken.MD }) {
              Row({ space: 10 }) {
                this.CardBadge($r('app.media.ic_target_mint'), '#1E38E59E')
                Text(this.isEn() ? 'Directional Remote' : '快速方向遥控')
                  .fontSize(TypeToken.SUB)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ColorToken.TEXT_PRIMARY)
              }.width('100%').alignItems(VerticalAlign.Center)

              Column({ space: 10 }) {
                // Up
                Stack() {
                  Image($r('app.media.ic_dir_up')).width(22).height(22).objectFit(ImageFit.Contain)
                }
                .width(72).height(52).borderRadius(16)
                .backgroundColor(ColorToken.BG_CARD_ELEVATED)
                .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
                .alignContent(Alignment.Center)
                .onClick(() => { this.runDirectStep({ skill: 'move_forward', distanceMm: 200 }); })

                // Left / Stop / Right
                Row({ space: 12 }) {
                  Stack() {
                    Image($r('app.media.ic_dir_left')).width(22).height(22).objectFit(ImageFit.Contain)
                  }
                  .width(72).height(52).borderRadius(16)
                  .backgroundColor(ColorToken.BG_CARD_ELEVATED)
                  .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
                  .alignContent(Alignment.Center)
                  .onClick(() => { this.runDirectStep({ skill: 'rotate', direction: 'LEFT', angleDeg: 45 }); })

                  Stack() {
                    Image($r('app.media.ic_stop_soft')).width(18).height(18).objectFit(ImageFit.Contain)
                  }
                  .width(56).height(56).borderRadius(28)
                  .backgroundColor(ColorToken.ACCENT_DANGER_GLASS)
                  .border({ width: 1.2, color: ColorToken.ACCENT_DANGER_RIM })
                  .alignContent(Alignment.Center)
                  .onClick(() => { this.localStop(); })

                  Stack() {
                    Image($r('app.media.ic_dir_right')).width(22).height(22).objectFit(ImageFit.Contain)
                  }
                  .width(72).height(52).borderRadius(16)
                  .backgroundColor(ColorToken.BG_CARD_ELEVATED)
                  .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
                  .alignContent(Alignment.Center)
                  .onClick(() => { this.runDirectStep({ skill: 'rotate', direction: 'RIGHT', angleDeg: 45 }); })
                }.alignItems(VerticalAlign.Center)

                // Down
                Stack() {
                  Image($r('app.media.ic_dir_down')).width(22).height(22).objectFit(ImageFit.Contain)
                }
                .width(72).height(52).borderRadius(16)
                .backgroundColor(ColorToken.BG_CARD_ELEVATED)
                .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
                .alignContent(Alignment.Center)
                .onClick(() => { this.runDirectStep({ skill: 'move_backward', distanceMm: 200 }); })
              }
              .width('100%')
              .padding({ top: 6, bottom: 6 })
              .alignItems(HorizontalAlign.Center)
            }
            .width('100%')
            .padding(SpaceToken.LG)
            .borderRadius(RadiusToken.LG)
            .backgroundColor(ColorToken.BG_CARD)
            .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
            .alignItems(HorizontalAlign.Start)

            // Preset action grid (fluid, zero grey-out while busy!)
            Column({ space: SpaceToken.SM }) {
              Row({ space: 10 }) {
                this.CardBadge($r('app.media.ic_music_pink'), '#1EFF7EA8')
                Text(this.isEn() ? 'Preset Actions' : '全部预设动作')
                  .fontSize(TypeToken.SUB)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ColorToken.TEXT_PRIMARY)
              }.width('100%').alignItems(VerticalAlign.Center).margin({ bottom: 4 })

              Row({ space: SpaceToken.SM }) {
                Button(this.isEn() ? 'Wave' : '挥手').layoutWeight(1).height(42).fontSize(TypeToken.SUB)
                  .fontColor(ColorToken.TEXT_PRIMARY).backgroundColor(ColorToken.BG_CARD_ELEVATED).borderRadius(RadiusToken.SM)
                  .onClick(() => { this.runDirectStep({ skill: 'wave' }); })
                Button(this.isEn() ? 'Shake' : '握手').layoutWeight(1).height(42).fontSize(TypeToken.SUB)
                  .fontColor(ColorToken.TEXT_PRIMARY).backgroundColor(ColorToken.BG_CARD_ELEVATED).borderRadius(RadiusToken.SM)
                  .onClick(() => { this.runDirectStep({ skill: 'handshake' }); })
                Button(this.isEn() ? 'Greet' : '打招呼').layoutWeight(1).height(42).fontSize(TypeToken.SUB)
                  .fontColor(ColorToken.TEXT_PRIMARY).backgroundColor(ColorToken.BG_CARD_ELEVATED).borderRadius(RadiusToken.SM)
                  .onClick(() => { this.runDirectStep({ skill: 'greeting' }); })
              }.width('100%')

              Row({ space: SpaceToken.SM }) {
                Button(this.isEn() ? 'Dance' : '跳舞').layoutWeight(1).height(42).fontSize(TypeToken.SUB)
                  .fontColor(ColorToken.TEXT_PRIMARY).backgroundColor(ColorToken.BG_CARD_ELEVATED).borderRadius(RadiusToken.SM)
                  .onClick(() => { this.runDirectStep({ skill: 'dance' }); })
                Button(this.isEn() ? 'Spin' : '转圈').layoutWeight(1).height(42).fontSize(TypeToken.SUB)
                  .fontColor(ColorToken.TEXT_PRIMARY).backgroundColor(ColorToken.BG_CARD_ELEVATED).borderRadius(RadiusToken.SM)
                  .onClick(() => { this.runDirectStep({ skill: 'spin' }); })
                Button(this.isEn() ? 'Open Arms' : '张臂').layoutWeight(1).height(42).fontSize(TypeToken.SUB)
                  .fontColor(ColorToken.TEXT_PRIMARY).backgroundColor(ColorToken.BG_CARD_ELEVATED).borderRadius(RadiusToken.SM)
                  .onClick(() => { this.runDirectStep({ skill: 'open_arms' }); })
              }.width('100%')

              Row({ space: SpaceToken.SM }) {
                Button(this.isEn() ? 'Home' : '复位').layoutWeight(1).height(42).fontSize(TypeToken.SUB)
                  .fontColor(ColorToken.TEXT_PRIMARY).backgroundColor(ColorToken.BG_CARD_ELEVATED).borderRadius(RadiusToken.SM)
                  .onClick(() => { this.runDirectStep({ skill: 'home' }); })
                Button(this.isEn() ? 'Fwd 300' : '前进 300').layoutWeight(1).height(42).fontSize(TypeToken.SUB)
                  .fontColor(ColorToken.TEXT_PRIMARY).backgroundColor(ColorToken.BG_CARD_ELEVATED).borderRadius(RadiusToken.SM)
                  .onClick(() => { this.runDirectStep({ skill: 'move_forward', distanceMm: 300 }); })
                Button(this.isEn() ? 'Back 200' : '后退 200').layoutWeight(1).height(42).fontSize(TypeToken.SUB)
                  .fontColor(ColorToken.TEXT_PRIMARY).backgroundColor(ColorToken.BG_CARD_ELEVATED).borderRadius(RadiusToken.SM)
                  .onClick(() => { this.runDirectStep({ skill: 'move_backward', distanceMm: 200 }); })
              }.width('100%')

              Divider().color(ColorToken.GLASS_RIM_SOFT).margin({ top: 4, bottom: 4 })

              Row({ space: 12 }) {
                Column({ space: 2 }) {
                  Text(this.isEn() ? 'Wheels lifted off ground' : '已架空，双轮悬空')
                    .fontSize(TypeToken.SUB)
                    .fontColor(ColorToken.TEXT_PRIMARY)
                  Text(this.isEn() ? 'Safe for 2s motor bench test' : '确认安全后可做 2 秒试转')
                    .fontSize(TypeToken.MICRO)
                    .fontColor(ColorToken.TEXT_MUTED)
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)

                Toggle({ type: ToggleType.Switch, isOn: this.lifted })
                  .selectedColor(ColorToken.EYE_AMBER)
                  .onChange((val: boolean) => { this.lifted = val; })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Button(this.isEn() ? '2s Wheel Bench Test' : '双轮试转（最多 2 秒）')
                .width('100%')
                .height(42)
                .fontSize(TypeToken.SUB)
                .fontColor(this.lifted && this.ready ? ColorToken.TEXT_PRIMARY : ColorToken.TEXT_MUTED)
                .backgroundColor(ColorToken.BG_CARD_ELEVATED)
                .borderRadius(RadiusToken.SM)
                .enabled(this.lifted && this.ready)
                .onClick(() => { this.robotClient?.driveTest(); })
            }
            .width('100%')
            .padding(SpaceToken.LG)
            .borderRadius(RadiusToken.LG)
            .backgroundColor(ColorToken.BG_CARD)
            .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
            .alignItems(HorizontalAlign.Start)

            // Runtime & BLE Log Card
            Column({ space: SpaceToken.SM }) {
              Row({ space: 10 }) {
                this.CardBadge($r('app.media.ic_terminal_slate'), '#1E94A3B8')
                Text(this.isEn() ? 'Runtime & BLE Logs' : '运行与 BLE 回执日志')
                  .fontSize(TypeToken.SUB)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ColorToken.TEXT_PRIMARY)
                Blank()
                Text(`${this.trace.length}`)
                  .fontSize(TypeToken.MICRO)
                  .fontColor(ColorToken.TEXT_MUTED)
              }.width('100%').alignItems(VerticalAlign.Center)

              Column({ space: 4 }) {
                if (this.trace.length === 0) {
                  Text(this.isEn() ? 'No logs yet' : '暂无通信记录')
                    .fontFamily('monospace')
                    .fontSize(TypeToken.CAPTION)
                    .fontColor(ColorToken.TEXT_MUTED)
                } else {
                  ForEach(this.trace, (line: string, index: number) => {
                    Text(line)
                      .fontFamily('monospace')
                      .fontSize(TypeToken.MICRO)
                      .fontColor(line.startsWith('<') ? ColorToken.ACCENT_LIVE :
                        (line.startsWith('!') || line.includes('err') ? ColorToken.ACCENT_DANGER_SOFT : ColorToken.TEXT_SECONDARY))
                      .width('100%')
                  }, (line: string, index: number) => `t-${index}-${line}`)
                }
              }.width('100%').alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .padding(SpaceToken.LG)
            .borderRadius(RadiusToken.LG)
            .backgroundColor(ColorToken.BG_INPUT)
            .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
          }
        }
        .width('100%')
        .padding({ bottom: SpaceToken.LG })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      // Pinned footer save button on Tab 0
      if (this.consoleTab === 0) {
        Button(this.isEn() ? 'Save Configuration' : '保存接口配置')
          .width('100%')
          .height(48)
          .fontSize(TypeToken.BODY)
          .fontWeight(FontWeight.Bold)
          .fontColor(ColorToken.TEXT_ON_LIGHT)
          .backgroundColor(ColorToken.TEXT_PRIMARY)
          .borderRadius(RadiusToken.PILL)
          .onClick(() => {
            this.persistConfig(false);
          })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: SpaceToken.LG, right: SpaceToken.LG, top: SpaceToken.SM, bottom: SpaceToken.XL })
    .backgroundColor(ColorToken.BG_SHEET)
  }

  build() {
    Stack() {
      // Full-screen atmospheric OLED mood gradient wash
      Column()
        .width('100%')
        .height('100%')
        .radialGradient({
          center: ['50%', '42%'],
          radius: '78%',
          colors: [
            [backdropWash(this.currentMood()), 0.0],
            [ColorToken.BG_DEEP, 1.0]
          ]
        })
        .animation({ duration: 900, curve: Curve.EaseInOut })

      Column() {
        // 1. Flagship Top Bar (minimal centered pill during voice call mode!)
        if (this.listening) {
          Row() {
            Row({ space: 7 }) {
              Circle()
                .width(7)
                .height(7)
                .fill(this.ready ? ColorToken.ACCENT_LIVE : ColorToken.EYE_AMBER)
              Text(this.ready && this.batteryMv > 0
                ? `Spark · ${(this.batteryMv / 1000).toFixed(1)}V`
                : 'Spark · LIVE')
                .fontSize(TypeToken.CAPTION)
                .fontWeight(FontWeight.Medium)
                .fontColor(ColorToken.TEXT_PRIMARY)
            }
            .padding({ left: 14, right: 14, top: 7, bottom: 7 })
            .borderRadius(RadiusToken.PILL)
            .backgroundColor('#AA141925')
            .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ top: 14, bottom: 4 })
        } else {
          Row({ space: SpaceToken.SM }) {
            Column({ space: 3 }) {
              Text('XIAO Robot Lab')
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .letterSpacing(0.2)
                .fontColor(ColorToken.TEXT_PRIMARY)

              Row({ space: 5 }) {
                Circle()
                  .width(6.5)
                  .height(6.5)
                  .fill(this.voiceMode === 'seedrealtime' ? ColorToken.EYE_AMBER :
                    (this.plannerMode === 'llm' ? ColorToken.ACCENT_CLOUD : ColorToken.ACCENT_LIVE))
                Text(this.voiceMode === 'seedrealtime'
                  ? 'Seed-Realtime'
                  : (this.plannerMode === 'llm' ? this.llmModel : (this.isEn() ? 'Local Rules' : '离线规则')))
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(ColorToken.TEXT_SECONDARY)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .onClick(() => {
                this.consoleTab = 0;
                this.showConsoleSheet = true;
              })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            // Connection status capsule
            Row({ space: 6 }) {
              Circle()
                .width(7)
                .height(7)
                .fill(this.ready ? ColorToken.ACCENT_LIVE :
                  (this.connecting ? ColorToken.EYE_AMBER : ColorToken.TEXT_MUTED))
              Text(this.ready
                ? (this.batteryMv > 0 ? `${(this.batteryMv / 1000).toFixed(1)}V` : (this.isEn() ? 'Ready' : '已连接'))
                : (this.connecting ? (this.isEn() ? 'Linking' : '连接中') : (this.isEn() ? 'Connect' : '连接')))
                .fontSize(TypeToken.CAPTION)
                .fontWeight(FontWeight.Medium)
                .fontColor(ColorToken.TEXT_PRIMARY)
            }
            .height(38)
            .padding({ left: 15, right: 15 })
            .borderRadius(RadiusToken.PILL)
            .backgroundColor(this.ready ? ColorToken.ACCENT_LIVE_GLASS : ColorToken.BG_CARD_ELEVATED)
            .border({
              width: 1,
              color: this.ready ? ColorToken.ACCENT_LIVE_RIM : ColorToken.GLASS_RIM_TOP
            })
            .onClick(() => {
              this.showDeviceSheet = true;
            })
            .bindSheet($$this.showDeviceSheet, this.DeviceSheetContent(), {
              height: SheetSize.FIT_CONTENT,
              dragBar: true,
              showClose: false,
              backgroundColor: ColorToken.BG_SHEET
            })

            // Crisp SVG sliders icon button
            Stack() {
              Image($r('app.media.ic_sliders'))
                .width(18)
                .height(18)
                .objectFit(ImageFit.Contain)
            }
            .width(38)
            .height(38)
            .borderRadius(19)
            .backgroundColor(ColorToken.BG_CARD_ELEVATED)
            .border({ width: 1, color: ColorToken.GLASS_RIM_TOP })
            .alignContent(Alignment.Center)
            .onClick(() => {
              this.showConsoleSheet = true;
            })
            .bindSheet($$this.showConsoleSheet, this.ConsoleSheetContent(), {
              height: SheetSize.LARGE,
              dragBar: true,
              showClose: false,
              backgroundColor: ColorToken.BG_SHEET
            })
          }
          .width('100%')
          .padding({ left: SpaceToken.XL, right: SpaceToken.XL, top: 14, bottom: 4 })
        }

        // 2. Hero Sculpted Portrait Face Stage + Floating FaceTime-style PiP Preview
        Stack() {
          Column() {
            RobotFace({
              mood: this.currentMood(),
              lang: this.appLanguage,
              subtitle: this.listening ? '' : this.status,
              replyText: this.listening ? '' : this.replyText,
              voiceStage: this.listening,
              externalFaceActive: this.eyeTrackingEnabled && this.faceDetected,
              externalGazeX: this.faceGazeX,
              externalGazeY: this.faceGazeY,
              onPet: () => {
                this.handlePet();
              }
            })

            if (!this.listening && this.planRows.length > 0) {
              Column({ space: 8 }) {
                ForEach(this.planRows, (item: PlanRowItem, index: number) => {
                  Row({ space: SpaceToken.SM }) {
                    Circle()
                      .width(7)
                      .height(7)
                      .fill(item.state === 'ok' ? ColorToken.ACCENT_LIVE :
                        (item.state === 'fail' ? ColorToken.ACCENT_DANGER : ColorToken.ACCENT_CLOUD))
                    Text(item.label)
                      .fontSize(TypeToken.SUB)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(ColorToken.TEXT_PRIMARY)
                    Blank()
                    Text(item.detail)
                      .fontSize(TypeToken.CAPTION)
                      .fontFamily('monospace')
                      .fontColor(item.state === 'ok' ? ColorToken.ACCENT_LIVE :
                        (item.state === 'fail' ? ColorToken.ACCENT_DANGER_SOFT : ColorToken.TEXT_SECONDARY))
                  }
                  .width('100%')
                }, (item: PlanRowItem, index: number) => `row-${index}-${item.label}-${item.state}-${item.detail}`)
              }
              .width('88%')
              .margin({ top: 18 })
              .padding({ left: 18, right: 18, top: 14, bottom: 14 })
              .borderRadius(RadiusToken.LG)
              .backgroundColor(ColorToken.BG_CARD)
              .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
              .transition(TransitionEffect.OPACITY.animation({ curve: curves.springMotion(0.4, 0.78) }))
            }
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)

          // Floating rounded video-call PiP (tap to flip front <-> back!)
          if (this.listening && this.videoPreviewOn) {
            Stack() {
              XComponent({
                id: 'xiao_cam_pip',
                type: XComponentType.SURFACE,
                controller: this.previewController
              })
                .width('100%')
                .height('100%')
                .onLoad(() => {
                  this.onPipSurfaceReady();
                })
                .onDestroy(() => {
                  this.onPipSurfaceDestroy();
                })

              Stack() {
                Image($r('app.media.ic_switch_cam'))
                  .width(14)
                  .height(14)
                  .objectFit(ImageFit.Contain)
              }
              .width(26)
              .height(26)
              .borderRadius(13)
              .backgroundColor('#9906080D')
              .border({ width: 1, color: '#44FFFFFF' })
              .alignContent(Alignment.Center)
              .margin({ right: 6, bottom: 6 })
            }
            .width(108)
            .height(144)
            .borderRadius(20)
            .clip(true)
            .alignContent(Alignment.BottomEnd)
            .backgroundColor('#CC0E121B')
            .border({ width: 1.2, color: '#44FFFFFF' })
            .shadow({ radius: 18, color: '#66000000', offsetX: 0, offsetY: 6 })
            .margin({ top: 14, right: 18 })
            .onClick(() => {
              this.flipCamera();
            })
            .transition(TransitionEffect.OPACITY.animation({ curve: curves.springMotion(0.45, 0.85) }))
          }
        }
        .layoutWeight(1)
        .width('100%')
        .alignContent(Alignment.TopEnd)

        if (this.listening) {
          // 3A. Flagship 3-Button Smoked-Glass Floating Voice Call Island (100% text-free!)
          Row() {
            Row({ space: 18 }) {
              // Flip Camera
              Stack() {
                Image($r('app.media.ic_switch_cam'))
                  .width(22)
                  .height(22)
                  .objectFit(ImageFit.Contain)
              }
              .width(54)
              .height(54)
              .borderRadius(27)
              .backgroundColor('#FF1E2636')
              .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
              .alignContent(Alignment.Center)
              .onClick(() => {
                this.flipCamera();
              })

              // Center Emergency STOP
              Stack() {
                Image($r('app.media.ic_stop_white'))
                  .width(22)
                  .height(22)
                  .objectFit(ImageFit.Contain)
              }
              .width(64)
              .height(64)
              .borderRadius(32)
              .backgroundColor(this.isStopUrgent() ? ColorToken.ACCENT_DANGER : ColorToken.ACCENT_DANGER_GLASS)
              .border({
                width: 1.5,
                color: this.isStopUrgent() ? '#AAFF6B57' : ColorToken.ACCENT_DANGER_RIM
              })
              .shadow({
                radius: this.isStopUrgent() ? 24 : 0,
                color: this.isStopUrgent() ? '#88E83F35' : '#00000000',
                offsetX: 0,
                offsetY: 0
              })
              .alignContent(Alignment.Center)
              .onClick(() => {
                this.stopRobotOnly('语音界急停按钮');
              })

              // Hang Up Call
              Stack() {
                Image($r('app.media.ic_phone_hangup'))
                  .width(22)
                  .height(22)
                  .objectFit(ImageFit.Contain)
              }
              .width(54)
              .height(54)
              .borderRadius(27)
              .backgroundColor(ColorToken.ACCENT_DANGER)
              .border({ width: 1, color: '#66FF9C94' })
              .shadow({ radius: 14, color: '#55E83F35', offsetX: 0, offsetY: 0 })
              .alignContent(Alignment.Center)
              .onClick(() => {
                this.toggleVoice();
              })
            }
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .borderRadius(RadiusToken.PILL)
            .backgroundColor('#F0111622')
            .border({ width: 1, color: ColorToken.GLASS_RIM_TOP })
            .shadow({ radius: 28, color: '#88000000', offsetX: 0, offsetY: 10 })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ top: 12, bottom: 42 })
          .transition(TransitionEffect.OPACITY.animation({ curve: curves.springMotion(0.35, 0.78) }))
        } else {
          // 3B. Flagship Icon-Chip Action Carousel
          Scroll() {
            Row({ space: SpaceToken.SM }) {
              ForEach(this.quickPrompts(), (chip: QuickPrompt) => {
                Row({ space: 6 }) {
                  Image(chip.icon)
                    .width(14)
                    .height(14)
                    .objectFit(ImageFit.Contain)
                  Text(chip.label)
                    .fontSize(TypeToken.CAPTION)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(ColorToken.TEXT_PRIMARY)
                }
                .padding({ left: 12, right: 14, top: 8, bottom: 8 })
                .borderRadius(RadiusToken.PILL)
                .backgroundColor(ColorToken.BG_CARD)
                .border({ width: 1, color: ColorToken.GLASS_RIM_SOFT })
                .onClick(() => {
                  this.commandText = chip.command;
                  this.planCommand(this.ready);
                })
              }, (chip: QuickPrompt) => `${this.appLanguage}-${chip.id}`)
            }
            .padding({ left: SpaceToken.LG, right: SpaceToken.LG })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
          .margin({ bottom: SpaceToken.MD })

          // 4. Smoked-Glass Command Dock + Emerald Gradient Call FAB + STOP Pill
          Column({ space: 10 }) {
            Row({ space: 10 }) {
              // Smoked-Glass Text Capsule
              Row({ space: SpaceToken.SM }) {
                TextInput({
                  text: this.commandText,
                  placeholder: this.isEn() ? 'Ask or command Spark…' : '和 Spark 聊聊，或指挥它动…'
                })
                  .layoutWeight(1)
                  .height(46)
                  .fontSize(TypeToken.BODY)
                  .fontColor(ColorToken.TEXT_PRIMARY)
                  .placeholderColor(ColorToken.TEXT_MUTED)
                  .backgroundColor('#00000000')
                  .caretColor(ColorToken.EYE_CYAN)
                  .padding({ left: 12, right: 4 })
                  .onChange((val: string) => {
                    this.commandText = val;
                  })
                  .onSubmit(() => {
                    this.planCommand(true);
                  })

                // Crisp Send Button (subtle slate when empty, crisp white when ready)
                Stack() {
                  if (this.planning) {
                    Text('···')
                      .fontSize(14)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(ColorToken.TEXT_PRIMARY)
                  } else {
                    Image(this.commandText.trim().length > 0
                      ? $r('app.media.ic_arrow_up_dark')
                      : $r('app.media.ic_arrow_up_muted'))
                      .width(19)
                      .height(19)
                      .objectFit(ImageFit.Contain)
                  }
                }
                .width(40)
                .height(40)
                .borderRadius(20)
                .backgroundColor(this.commandText.trim().length > 0 && !this.planning
                  ? ColorToken.TEXT_PRIMARY
                  : '#FF232B3D')
                .alignContent(Alignment.Center)
                .enabled(!this.planning)
                .onClick(() => {
                  this.planCommand(true);
                })
              }
              .layoutWeight(1)
              .padding({ left: 8, right: 6, top: 4, bottom: 4 })
              .borderRadius(RadiusToken.XL)
              .backgroundColor(ColorToken.GLASS_DOCK)
              .border({
                width: 1,
                color: ColorToken.GLASS_RIM_TOP
              })

              // Flagship Emerald Gradient Call FAB
              Stack() {
                Image($r('app.media.ic_phone_dark'))
                  .width(23)
                  .height(23)
                  .objectFit(ImageFit.Contain)
              }
              .width(54)
              .height(54)
              .borderRadius(27)
              .linearGradient({
                direction: GradientDirection.RightBottom,
                colors: [
                  ['#4CF2AD', 0.0],
                  [ColorToken.ACCENT_LIVE, 0.5],
                  [ColorToken.ACCENT_LIVE_DARK, 1.0]
                ]
              })
              .shadow({ radius: 18, color: '#5038E59E', offsetX: 0, offsetY: 4 })
              .alignContent(Alignment.Center)
              .onClick(() => {
                this.toggleVoice();
              })
            }.width('100%').alignItems(VerticalAlign.Center)

            // Clean dark-crimson STOP pill (pulses bright crimson when urgent)
            Row({ space: 8 }) {
              Image(this.isStopUrgent() ? $r('app.media.ic_stop_white') : $r('app.media.ic_stop_soft'))
                .width(15)
                .height(15)
                .objectFit(ImageFit.Contain)
              Text(this.isEn() ? 'EMERGENCY STOP' : '急停 STOP')
                .fontSize(TypeToken.SUB)
                .fontWeight(FontWeight.Medium)
                .letterSpacing(0.4)
                .fontColor(this.isStopUrgent() ? ColorToken.TEXT_PRIMARY : ColorToken.ACCENT_DANGER_SOFT)
            }
            .width('100%')
            .height(46)
            .justifyContent(FlexAlign.Center)
            .borderRadius(RadiusToken.PILL)
            .backgroundColor(this.isStopUrgent() ? ColorToken.ACCENT_DANGER : ColorToken.ACCENT_DANGER_GLASS)
            .border({
              width: 1,
              color: this.isStopUrgent() ? '#88FF6B57' : ColorToken.ACCENT_DANGER_RIM
            })
            .shadow({
              radius: this.isStopUrgent() ? 22 : 0,
              color: this.isStopUrgent() ? '#80E83F35' : '#00000000',
              offsetX: 0,
              offsetY: 0
            })
            .onClick(() => {
              if (!this.stopping) {
                this.localStop();
              }
            })
            .animation({ curve: curves.springMotion(0.35, 0.72) })
          }
          .width('100%')
          .padding({ left: SpaceToken.LG, right: SpaceToken.LG, top: 4, bottom: 20 })
        }
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(ColorToken.BG_DEEP)
  }
}
