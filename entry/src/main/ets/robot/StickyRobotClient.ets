import { BusinessError } from '@kit.BasicServicesKit';
import { ble, constant } from '@kit.ConnectivityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  ROBOT_ACTION_DANCE,
  ROBOT_ACTION_GREETING,
  ROBOT_ACTION_HANDSHAKE,
  ROBOT_ACTION_HOME,
  ROBOT_ACTION_OPEN_ARMS,
  ROBOT_ACTION_SPIN,
  ROBOT_ACTION_WAVE,
  ROBOT_CAP_QUERY_FRAME,
  ROBOT_DRIVE_HEARTBEAT_MS,
  ROBOT_HELLO_FRAME,
  ROBOT_MEASURED_HEARTBEAT_MS,
  ROBOT_SERVICE_UUID,
  ROBOT_TELEMETRY_QUERY_FRAME,
  ROBOT_VALUE_UUID,
  RobotCapabilities,
  RobotTelemetry,
  buildActionFrame,
  buildArmPoseFrame,
  buildDriveFrame,
  buildMoveMmFrame,
  buildPingFrame,
  buildStopFrame,
  buildTurnDegFrame,
  describeResultCode,
  nextSequence,
  parseFrame,
  v1FallbackCapabilities
} from './Protocol';
import { ExecutedStepSummary } from '../agent/AgentTypes';
import { RobotSkillStep, describeStep, validatePlan } from './SkillPlan';

const LOG_DOMAIN = 0xD001;
const LOG_TAG = 'XiaoRobotBench';

export type ActionState =
  | 'Accepted'
  | 'Completed'
  | 'Rejected'
  | 'Cancelled'
  | 'TimedOut'
  | 'Failed'
  | 'Unknown';

export interface ActionOutcome {
  state: ActionState;
  seq: number;
  code?: number;
  measuredMm?: number;
  measuredDeg?: number;
  rawFrame?: string;
  message: string;
}

export interface StepProgress {
  index: number;
  total: number;
  description: string;
  outcome: ActionOutcome;
}

export interface PlanExecutionReport {
  ok: boolean;
  completedSteps: number;
  totalSteps: number;
  cancelled: boolean;
  failedStepDesc?: string;
  reason: string;
  steps: ExecutedStepSummary[];
}

export interface ClientCallbacks {
  onStatus: (status: string) => void;
  onLog: (line: string) => void;
  onReady: (ready: boolean, capabilities: RobotCapabilities, reason?: string) => void;
  onBusy: (busy: boolean, stopping: boolean) => void;
  onTelemetry?: (telemetry: RobotTelemetry) => void;
  onStepProgress?: (progress: StepProgress) => void;
}

export class StickyRobotClient {
  private callbacks: ClientCallbacks;
  private client?: ble.GattClientDevice;
  private characteristic?: ble.BLECharacteristic;
  private inFlight?: Promise<void>;
  private replyTimer: number = -1;
  private heartbeatTimer: number = -1;
  private capTimer: number = -1;
  private telemetryTimer: number = -1;
  private lastTelemetry?: RobotTelemetry;
  private sessionId: number = 0;
  private sequence: number = 0;
  private pendingSeq: number = 0;
  private connecting: boolean = false;
  private queryingCaps: boolean = false;
  private ready: boolean = false;
  private busy: boolean = false;
  private stopping: boolean = false;
  private driving: boolean = false;
  private planCancelled: boolean = false;
  private capabilities: RobotCapabilities = v1FallbackCapabilities();
  private activeResolver?: (outcome: ActionOutcome) => void;
  private activeOnAccepted?: () => void;
  private activeIsMove: boolean = false;
  private activeIsTurn: boolean = false;

  constructor(callbacks: ClientCallbacks) {
    this.callbacks = callbacks;
  }

  public isReady(): boolean {
    return this.ready;
  }

  public isBusy(): boolean {
    return this.busy;
  }

  public isStopping(): boolean {
    return this.stopping;
  }

  public getCapabilities(): RobotCapabilities {
    return this.capabilities;
  }

  public getTelemetry(): RobotTelemetry | undefined {
    return this.lastTelemetry;
  }

  public queryTelemetry(): void {
    if (!this.ready || !this.capabilities.hasTelemetry || this.busy || this.stopping) {
      return;
    }
    this.write(ROBOT_TELEMETRY_QUERY_FRAME, undefined, this.sessionId, true).catch(() => {
    });
  }

  private emitLog(message: string): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, '%{public}s', message);
    this.callbacks.onLog(message);
  }

  private describeError(error: BusinessError): string {
    return `${error.code ?? ''} ${error.message}`.trim();
  }

  private clearTimers(): void {
    clearTimeout(this.replyTimer);
    clearTimeout(this.capTimer);
    clearInterval(this.heartbeatTimer);
    clearInterval(this.telemetryTimer);
    this.replyTimer = -1;
    this.capTimer = -1;
    this.heartbeatTimer = -1;
    this.telemetryTimer = -1;
  }

  private resolvePending(outcome: ActionOutcome): void {
    const resolver = this.activeResolver;
    this.activeResolver = undefined;
    this.activeOnAccepted = undefined;
    this.activeIsMove = false;
    this.activeIsTurn = false;
    if (resolver) {
      resolver(outcome);
    }
  }

  public connect(device: ble.ScanResult): void {
    this.disconnect('重连前重置会话');
    this.sessionId += 1;
    const mySession = this.sessionId;
    this.connecting = true;
    this.queryingCaps = false;
    this.sequence = 0;
    this.capabilities = v1FallbackCapabilities();
    this.callbacks.onStatus(`正在连接 ${device.deviceName}`);
    try {
      const client = ble.createGattClientDevice(device.deviceId);
      this.client = client;
      client.on('BLEConnectionStateChange', (event) => {
        if (this.sessionId !== mySession || client !== this.client) {
          return;
        }
        if (event.state === constant.ProfileConnectionState.STATE_CONNECTED) {
          this.subscribe(client, mySession);
        } else if (event.state === constant.ProfileConnectionState.STATE_DISCONNECTED) {
          this.disconnect('BLE 已断开');
        }
      });
      client.on('BLECharacteristicChange', (value) => {
        if (this.sessionId === mySession && client === this.client &&
          value.characteristicUuid.toLowerCase() === ROBOT_VALUE_UUID) {
          this.receiveFrame(value.characteristicValue, mySession);
        }
      });
      this.replyTimer = setTimeout(() => {
        if (this.sessionId === mySession) {
          this.disconnect('连接或 V1 握手超时');
        }
      }, 8000);
      client.connect();
    } catch (error) {
      this.emitLog(this.describeError(error as BusinessError));
      this.disconnect('连接失败');
    }
  }

  private async subscribe(client: ble.GattClientDevice, mySession: number): Promise<void> {
    try {
      const services = await client.getServices();
      if (this.sessionId !== mySession || client !== this.client) {
        return;
      }
      const service = services.find((item) => item.serviceUuid.toLowerCase() === ROBOT_SERVICE_UUID);
      const value = service?.characteristics.find(
        (item) => item.characteristicUuid.toLowerCase() === ROBOT_VALUE_UUID
      );
      if (!value) {
        this.disconnect('未找到 Sticky 机器人特征值');
        return;
      }
      this.characteristic = value;
      await client.setCharacteristicChangeNotification(value, true);
      if (this.sessionId === mySession && client === this.client) {
        await this.write(ROBOT_HELLO_FRAME, undefined, mySession);
      }
    } catch (error) {
      if (this.sessionId === mySession && client === this.client) {
        this.emitLog(this.describeError(error as BusinessError));
        this.disconnect('服务发现或订阅失败');
      }
    }
  }

  private finalizeReady(caps: RobotCapabilities): void {
    clearTimeout(this.capTimer);
    this.capTimer = -1;
    this.queryingCaps = false;
    this.connecting = false;
    this.ready = true;
    this.capabilities = caps;
    let capLabel = 'Sticky V1 (仅预设)';
    if (caps.hasArmPose && caps.hasTelemetry) {
      capLabel = 'V1+M2 (全原语+遥测)';
    } else if (caps.hasDistanceMove && caps.hasTurnDeg) {
      capLabel = 'V1+M1 (DM,TD,WV)';
    }
    this.callbacks.onReady(true, caps);
    this.callbacks.onStatus(`已连接 · ${capLabel}`);
    if (caps.hasTelemetry) {
      clearInterval(this.telemetryTimer);
      this.queryTelemetry();
      this.telemetryTimer = setInterval(() => {
        if (this.ready && !this.busy && !this.inFlight && !this.stopping) {
          this.queryTelemetry();
        }
      }, 2500);
    }
  }

  private receiveFrame(bytes: ArrayBuffer, mySession: number): void {
    if (this.sessionId !== mySession) {
      return;
    }
    const view = new Uint8Array(bytes);
    let raw = '';
    for (let i = 0; i < view.length; i++) {
      raw += String.fromCharCode(view[i]);
    }
    const isTelemetry = raw.startsWith('I|');
    if (!isTelemetry) {
      this.emitLog(`< ${raw}`);
    }
    const parsed = parseFrame(raw);

    if (parsed.kind === 'version' && this.connecting) {
      clearTimeout(this.replyTimer);
      this.replyTimer = -1;
      if (parsed.version !== '1') {
        this.disconnect(`协议版本不兼容: ${parsed.version}`);
        return;
      }
      // Negotiate optional M1 measured-action capabilities after V|1.
      this.queryingCaps = true;
      this.capTimer = setTimeout(() => {
        if (this.sessionId === mySession && this.queryingCaps) {
          this.finalizeReady(v1FallbackCapabilities());
        }
      }, 1000);
      this.write(ROBOT_CAP_QUERY_FRAME, undefined, mySession).catch(() => {
        if (this.sessionId === mySession && this.queryingCaps) {
          this.finalizeReady(v1FallbackCapabilities());
        }
      });
      return;
    }

    if (this.queryingCaps) {
      if (parsed.kind === 'capabilities') {
        this.finalizeReady(parsed.capabilities);
        return;
      }
      if (parsed.kind === 'error' && parsed.seq === 0) {
        this.finalizeReady(v1FallbackCapabilities());
        return;
      }
    }

    if (parsed.kind === 'telemetry') {
      this.lastTelemetry = parsed.telemetry;
      if (this.callbacks.onTelemetry) {
        this.callbacks.onTelemetry(parsed.telemetry);
      }
      return;
    }

    if (!this.busy) {
      return;
    }

    if (parsed.kind === 'ack' && parsed.seq === this.pendingSeq) {
      const cb = this.activeOnAccepted;
      this.activeOnAccepted = undefined;
      if (cb) {
        cb();
      }
      return;
    }

    if ((parsed.kind !== 'finish' && parsed.kind !== 'error') || parsed.seq !== this.pendingSeq) {
      return;
    }

    clearTimeout(this.replyTimer);
    clearInterval(this.heartbeatTimer);
    this.replyTimer = -1;
    this.heartbeatTimer = -1;

    const wasStopping = this.stopping;
    const wasDriving = this.driving;
    const wasMove = this.activeIsMove;
    const wasTurn = this.activeIsTurn;
    const seq = this.pendingSeq;

    this.busy = false;
    this.stopping = false;
    this.driving = false;
    this.pendingSeq = 0;
    this.callbacks.onBusy(false, false);

    const complete = parsed.kind === 'finish' && parsed.code === 0;
    let state: ActionState = 'Failed';
    if (parsed.kind === 'error') {
      state = 'Rejected';
    } else if (parsed.code === 0) {
      state = 'Completed';
    } else if (parsed.code === 1) {
      state = 'Cancelled';
    } else if (parsed.code === 2) {
      state = 'TimedOut';
    }

    const outcome: ActionOutcome = {
      state: state,
      seq: seq,
      code: parsed.code,
      rawFrame: raw,
      message: describeResultCode(parsed.code)
    };
    if (parsed.kind === 'finish' && parsed.measurement !== undefined) {
      if (wasMove) {
        outcome.measuredMm = parsed.measurement;
      } else if (wasTurn) {
        outcome.measuredDeg = parsed.measurement;
      }
    }

    if (wasStopping) {
      this.callbacks.onStatus(complete ? '停车已确认' : '停车未确认');
      if (!complete) {
        this.disconnect('停车未确认，BLE 已关闭');
      }
    } else if (wasDriving) {
      this.callbacks.onStatus(`试转结束 · ${raw}`);
    } else if (wasMove && outcome.measuredMm !== undefined) {
      this.callbacks.onStatus(`移动${outcome.message} · 实测 ${outcome.measuredMm} mm`);
    } else if (wasTurn && outcome.measuredDeg !== undefined) {
      this.callbacks.onStatus(`转向${outcome.message} · 实测 ${outcome.measuredDeg}°`);
    } else {
      this.callbacks.onStatus(complete ? '动作完成' : `动作结束 · ${raw}`);
    }
    this.resolvePending(outcome);
  }

  private async write(
    frame: string,
    expectedSeq: number | undefined,
    mySession: number,
    silent: boolean = false
  ): Promise<void> {
    const client = this.client;
    const value = this.characteristic;
    if (!client || !value || this.sessionId !== mySession) {
      return;
    }
    if (this.inFlight) {
      try {
        await this.inFlight;
      } catch (_) {
        // Always let STOP or follow-up writes proceed.
      }
    }
    if (this.sessionId !== mySession || client !== this.client ||
      (expectedSeq !== undefined && expectedSeq !== this.pendingSeq)) {
      return;
    }
    const data = new Uint8Array(frame.length);
    for (let i = 0; i < frame.length; i++) {
      data[i] = frame.charCodeAt(i);
    }
    const command: ble.BLECharacteristic = {
      serviceUuid: value.serviceUuid,
      characteristicUuid: value.characteristicUuid,
      characteristicValue: data.buffer,
      descriptors: []
    };
    if (!silent) {
      this.emitLog(`> ${frame}`);
    }
    const writePromise = client.writeCharacteristicValue(command, ble.GattWriteType.WRITE);
    this.inFlight = writePromise;
    try {
      await writePromise;
    } finally {
      if (this.inFlight === writePromise) {
        this.inFlight = undefined;
      }
    }
  }

  public async wave(): Promise<ActionOutcome> {
    return this.sendSingleAction(
      (seq) => buildActionFrame(seq, ROBOT_ACTION_WAVE),
      '等待挥手回执',
      9000,
      false,
      false,
      false
    );
  }

  public async executeStep(step: RobotSkillStep, onAccepted?: () => void): Promise<ActionOutcome> {
    if (step.skill === 'move_forward') {
      const timeoutMs = Math.min(22000, Math.max(5500, Math.abs(step.distanceMm) * 20 + 4500));
      return this.sendSingleAction(
        (seq) => buildMoveMmFrame(seq, step.distanceMm),
        `执行前进 ${step.distanceMm} mm`,
        timeoutMs,
        true,
        false,
        true,
        onAccepted
      );
    }
    if (step.skill === 'move_backward') {
      const timeoutMs = Math.min(22000, Math.max(5500, Math.abs(step.distanceMm) * 20 + 4500));
      return this.sendSingleAction(
        (seq) => buildMoveMmFrame(seq, -step.distanceMm),
        `执行后退 ${step.distanceMm} mm`,
        timeoutMs,
        true,
        false,
        true,
        onAccepted
      );
    }
    if (step.skill === 'rotate') {
      const timeoutMs = Math.min(17000, Math.max(5500, step.angleDeg * 50 + 4500));
      const label = step.direction === 'LEFT' ? '左转' : '右转';
      return this.sendSingleAction(
        (seq) => buildTurnDegFrame(seq, step.direction, step.angleDeg),
        `执行${label} ${step.angleDeg}°`,
        timeoutMs,
        false,
        true,
        true,
        onAccepted
      );
    }
    if (step.skill === 'arm_pose') {
      // Translate symmetric LLM degrees (0=down, 180=up) to carrier servo angles (L inverted!).
      const leftServoDeg = 180 - step.leftDeg;
      const rightServoDeg = step.rightDeg;
      const timeoutMs = Math.max(3000, step.durationMs + 2500);
      return this.sendSingleAction(
        (seq) => buildArmPoseFrame(seq, leftServoDeg, rightServoDeg, step.durationMs),
        `摆臂 L${step.leftDeg}°/R${step.rightDeg}°`,
        timeoutMs,
        false,
        false,
        false,
        onAccepted
      );
    }
    let actionId = ROBOT_ACTION_WAVE;
    let timeoutMs = 9500;
    let label = '挥手';
    if (step.skill === 'handshake') {
      actionId = ROBOT_ACTION_HANDSHAKE;
      label = '握手';
    } else if (step.skill === 'open_arms') {
      actionId = ROBOT_ACTION_OPEN_ARMS;
      label = '张开双臂';
    } else if (step.skill === 'home') {
      actionId = ROBOT_ACTION_HOME;
      label = '收臂复位';
    } else if (step.skill === 'greeting') {
      actionId = ROBOT_ACTION_GREETING;
      label = '打招呼';
    } else if (step.skill === 'spin') {
      actionId = ROBOT_ACTION_SPIN;
      timeoutMs = 18000;
      label = '转圈';
    } else if (step.skill === 'dance') {
      actionId = ROBOT_ACTION_DANCE;
      timeoutMs = 42000;
      label = '跳舞';
    }
    return this.sendSingleAction(
      (seq) => buildActionFrame(seq, actionId),
      `执行${label}`,
      timeoutMs,
      false,
      false,
      false,
      onAccepted
    );
  }

  public async runPlan(
    steps: RobotSkillStep[],
    onFirstStepAccepted?: () => void
  ): Promise<PlanExecutionReport> {
    if (!this.ready) {
      this.emitLog('! runPlan rejected: BLE not ready');
      return {
        ok: false,
        completedSteps: 0,
        totalSteps: steps.length,
        cancelled: false,
        reason: '未连接小车',
        steps: []
      };
    }
    if (this.busy) {
      this.emitLog('! runPlan rejected: robot busy');
      return {
        ok: false,
        completedSteps: 0,
        totalSteps: steps.length,
        cancelled: false,
        reason: '小车正忙，请稍候或先急停',
        steps: []
      };
    }
    const validation = validatePlan(steps, this.capabilities);
    if (!validation.valid) {
      const reason = validation.reason ?? '计划非法';
      this.callbacks.onStatus(`计划校验拒绝：${reason}`);
      this.emitLog(`! plan rejected: ${reason}`);
      return {
        ok: false,
        completedSteps: 0,
        totalSteps: steps.length,
        cancelled: false,
        reason: reason,
        steps: []
      };
    }

    this.planCancelled = false;
    const summaries: ExecutedStepSummary[] = [];
    let completed = 0;

    for (let i = 0; i < steps.length; i++) {
      if (this.planCancelled) {
        return {
          ok: false,
          completedSteps: completed,
          totalSteps: steps.length,
          cancelled: true,
          reason: '已取消',
          steps: summaries
        };
      }
      if (!this.ready) {
        return {
          ok: false,
          completedSteps: completed,
          totalSteps: steps.length,
          cancelled: false,
          reason: '执行前 BLE 已断开',
          steps: summaries
        };
      }
      const step = steps[i];
      const desc = describeStep(step);
      this.emitLog(`* step ${i + 1}/${steps.length}: ${desc}`);
      const outcome = await this.executeStep(step, i === 0 ? onFirstStepAccepted : undefined);
      const isOk = outcome.state === 'Completed';
      summaries.push({
        description: desc,
        completed: isOk,
        message: outcome.message,
        measuredMm: outcome.measuredMm,
        measuredDeg: outcome.measuredDeg
      });
      if (this.callbacks.onStepProgress) {
        this.callbacks.onStepProgress({
          index: i,
          total: steps.length,
          description: desc,
          outcome: outcome
        });
      }
      if (!isOk) {
        const isCancelled = outcome.state === 'Cancelled' || this.planCancelled;
        if (!isCancelled) {
          this.callbacks.onStatus(`计划中止于第 ${i + 1} 步（${desc}）：${outcome.message}`);
        }
        return {
          ok: false,
          completedSteps: completed,
          totalSteps: steps.length,
          cancelled: isCancelled,
          failedStepDesc: desc,
          reason: outcome.message,
          steps: summaries
        };
      }
      completed += 1;
    }

    this.callbacks.onStatus(`计划完成（共 ${steps.length} 步）`);
    return {
      ok: true,
      completedSteps: completed,
      totalSteps: steps.length,
      cancelled: false,
      reason: '完成',
      steps: summaries
    };
  }

  private async sendSingleAction(
    buildFrame: (seq: number) => string,
    statusText: string,
    timeoutMs: number,
    isMove: boolean,
    isTurn: boolean,
    withLeaseHeartbeat: boolean,
    onAccepted?: () => void
  ): Promise<ActionOutcome> {
    if (!this.ready || this.busy) {
      return { state: 'Rejected', seq: 0, message: !this.ready ? '未连接小车' : '小车正忙' };
    }
    const mySession = this.sessionId;
    clearTimeout(this.replyTimer);
    clearInterval(this.heartbeatTimer);
    this.sequence = nextSequence(this.sequence);
    const seq = this.sequence;
    this.pendingSeq = seq;
    this.busy = true;
    this.stopping = false;
    this.driving = false;
    this.activeIsMove = isMove;
    this.activeIsTurn = isTurn;
    this.activeOnAccepted = onAccepted;
    this.callbacks.onBusy(true, false);
    this.callbacks.onStatus(statusText);

    const outcomePromise = new Promise<ActionOutcome>((resolve) => {
      this.activeResolver = resolve;
    });

    this.replyTimer = setTimeout(() => {
      if (this.sessionId === mySession && this.pendingSeq === seq && this.busy) {
        this.disconnect('动作终态超时，BLE 已关闭');
      }
    }, timeoutMs);

    try {
      await this.write(buildFrame(seq), seq, mySession);
      if (withLeaseHeartbeat && this.sessionId === mySession && this.pendingSeq === seq && this.busy) {
        this.heartbeatTimer = setInterval(() => {
          if (this.sessionId !== mySession || this.pendingSeq !== seq || !this.busy || this.stopping) {
            clearInterval(this.heartbeatTimer);
            this.heartbeatTimer = -1;
            return;
          }
          this.write(buildPingFrame(seq), seq, mySession).catch(() => {
            // Lease watchdog on MCU will stop safely if writes stop arriving.
          });
        }, ROBOT_MEASURED_HEARTBEAT_MS);
      }
    } catch (error) {
      if (this.sessionId === mySession && this.pendingSeq === seq) {
        this.emitLog(this.describeError(error as BusinessError));
        this.disconnect('写入失败，BLE 已关闭');
      }
    }

    return outcomePromise;
  }

  public async stop(): Promise<void> {
    this.planCancelled = true;
    if (!this.ready || this.stopping) {
      return;
    }
    const mySession = this.sessionId;
    clearTimeout(this.replyTimer);
    clearInterval(this.heartbeatTimer);
    this.heartbeatTimer = -1;
    // Cancel any running step promise locally before issuing STOP.
    this.resolvePending({ state: 'Cancelled', seq: this.pendingSeq, message: '本地 STOP 取消' });

    this.busy = true;
    this.stopping = true;
    this.driving = false;
    this.sequence = nextSequence(this.sequence);
    const seq = this.sequence;
    this.pendingSeq = seq;
    this.callbacks.onBusy(true, true);
    this.callbacks.onStatus('等待停车回执');

    // Allow headroom above sticky_remote.c worst-case sequential cancel (3 * 500 ms = 1500 ms).
    this.replyTimer = setTimeout(() => {
      if (this.sessionId === mySession && this.pendingSeq === seq) {
        this.disconnect('停车未确认，BLE 已关闭');
      }
    }, 2400);

    try {
      await this.write(buildStopFrame(seq), seq, mySession);
    } catch (error) {
      if (this.sessionId === mySession && this.pendingSeq === seq) {
        this.emitLog(this.describeError(error as BusinessError));
        this.disconnect('停车写入失败，BLE 已关闭');
      }
    }
  }

  public async driveTest(): Promise<void> {
    if (!this.ready || this.busy) {
      return;
    }
    const mySession = this.sessionId;
    this.sequence = nextSequence(this.sequence);
    const seq = this.sequence;
    this.pendingSeq = seq;
    this.busy = true;
    this.stopping = false;
    this.driving = true;
    this.callbacks.onBusy(true, false);
    this.callbacks.onStatus('架空试转中');

    this.replyTimer = setTimeout(() => {
      if (this.sessionId === mySession && this.pendingSeq === seq && this.busy) {
        this.stop();
      }
    }, 2000);

    try {
      while (this.sessionId === mySession && this.pendingSeq === seq && this.busy) {
        await this.write(buildDriveFrame(seq, 70, 70), seq, mySession);
        await new Promise<void>((resolve) => {
          setTimeout(resolve, ROBOT_DRIVE_HEARTBEAT_MS);
        });
      }
    } catch (error) {
      if (this.sessionId === mySession && this.pendingSeq === seq) {
        this.emitLog(this.describeError(error as BusinessError));
        this.disconnect('试转写入失败，BLE 已关闭');
      }
    }
  }

  public disconnect(message: string): void {
    this.planCancelled = true;
    this.sessionId += 1;
    const client = this.client;
    this.client = undefined;
    this.characteristic = undefined;
    this.inFlight = undefined;
    this.clearTimers();
    this.connecting = false;
    this.queryingCaps = false;
    this.ready = false;
    this.busy = false;
    this.stopping = false;
    this.driving = false;
    this.pendingSeq = 0;
    this.capabilities = v1FallbackCapabilities();
    this.lastTelemetry = undefined;
    this.callbacks.onBusy(false, false);
    this.callbacks.onReady(false, this.capabilities, message);
    this.callbacks.onStatus(message);
    this.resolvePending({ state: 'Unknown', seq: 0, message: message });
    if (client) {
      try {
        client.disconnect();
      } catch (error) {
        this.emitLog(this.describeError(error as BusinessError));
      }
      try {
        client.close();
      } catch (error) {
        this.emitLog(this.describeError(error as BusinessError));
      }
    }
  }
}
