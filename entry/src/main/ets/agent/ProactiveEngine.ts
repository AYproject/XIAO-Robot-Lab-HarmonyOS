/**
 * Pure-TS proactive companion trigger engine for XIAO Robot Phone.
 * Philosophy: 90% free local micro-life (gentle glances / arm wiggle),
 *             10% rare high-value spoken moments (strict cooldowns, never chatty).
 */

export type ProactiveEventKind =
  | 'none'
  | 'user_returned'
  | 'user_approached'
  | 'scene_changed'
  | 'idle_curious'
  | 'low_battery';

export interface ProactiveInput {
  enabled: boolean;
  connected: boolean;
  busy: boolean;
  stopping: boolean;
  planning: boolean;
  searching: boolean;
  speaking: boolean;
  faceTrackingOn: boolean;
  faceDetected: boolean;
  faceDistanceCm?: number;
  sceneDiffScore: number;
  batteryMv: number;
  lastUserInteractionAtMs: number;
  nowMs: number;
}

export interface ProactiveDecision {
  kind: ProactiveEventKind;
  reason: string;
}

export interface ProactiveConfig {
  /** Face absent duration before re-appearance counts as "user returned". */
  userAbsentThresholdMs: number;
  /** Minimum gap between any two proactive spoken utterances. */
  minSpokenGapMs: number;
  /** Minimum gap between idle local micro-actions (zero cloud cost). */
  idleMicroGapMs: number;
  /** Scene change diff threshold (0..1 fraction of luminance grid change). */
  sceneDiffThreshold: number;
  sceneChangeCooldownMs: number;
  lowBatteryMv: number;
  lowBatteryCooldownMs: number;
}

export function defaultProactiveConfig(): ProactiveConfig {
  return {
    userAbsentThresholdMs: 20000,
    minSpokenGapMs: 32000,
    idleMicroGapMs: 38000,
    sceneDiffThreshold: 0.16,
    sceneChangeCooldownMs: 48000,
    lowBatteryMv: 6800,
    lowBatteryCooldownMs: 300000
  };
}

/**
 * Compute mean normalized difference [0, 1] between two equal-length luma grids (0..255).
 */
export function compareLumaGrids(prev: number[], next: number[]): number {
  const n = Math.min(prev.length, next.length);
  if (n === 0) {
    return 0;
  }
  let totalDiff = 0;
  let strongCells = 0;
  for (let i = 0; i < n; i++) {
    const d = Math.abs(prev[i] - next[i]);
    totalDiff += d;
    if (d >= 26) {
      strongCells += 1;
    }
  }
  const meanNorm = totalDiff / (n * 255);
  const ratioChanged = strongCells / n;
  return Math.max(meanNorm, ratioChanged * 0.6);
}

export class ProactiveEngine {
  private cfg: ProactiveConfig;
  private lastFaceSeenAtMs: number = 0;
  private wasFacePresent: boolean = false;
  private lastFaceDistCm?: number;
  private lastSpokenAtMs: number = 0;
  private lastMicroAtMs: number = 0;
  private lastSceneTriggerAtMs: number = 0;
  private lastLowBatAtMs: number = 0;

  constructor(config?: ProactiveConfig) {
    this.cfg = config ?? defaultProactiveConfig();
  }

  public reset(nowMs: number = 0): void {
    this.lastFaceSeenAtMs = nowMs;
    this.wasFacePresent = false;
    this.lastFaceDistCm = undefined;
    this.lastSpokenAtMs = nowMs;
    this.lastMicroAtMs = nowMs;
    this.lastSceneTriggerAtMs = nowMs;
    this.lastLowBatAtMs = 0;
  }

  public markSpoken(nowMs: number): void {
    this.lastSpokenAtMs = nowMs;
  }

  public markMicroAction(nowMs: number): void {
    this.lastMicroAtMs = nowMs;
  }

  public evaluate(input: ProactiveInput): ProactiveDecision {
    const canSpeak = input.nowMs - this.lastSpokenAtMs >= this.cfg.minSpokenGapMs &&
      input.nowMs - input.lastUserInteractionAtMs >= 10000;

    // Update face presence tracking even while busy so return transitions are accurate.
    const prevPresent = this.wasFacePresent;
    const prevSeenMs = this.lastFaceSeenAtMs;
    const prevDist = this.lastFaceDistCm;

    if (input.faceTrackingOn) {
      if (input.faceDetected) {
        this.wasFacePresent = true;
        this.lastFaceSeenAtMs = input.nowMs;
        if (input.faceDistanceCm !== undefined) {
          this.lastFaceDistCm = input.faceDistanceCm;
        }
      } else {
        this.wasFacePresent = false;
        this.lastFaceDistCm = undefined;
      }
    }

    if (!input.enabled || input.busy || input.stopping || input.planning ||
      input.searching || input.speaking) {
      return { kind: 'none', reason: '' };
    }

    // 1. Low battery reminder (rare, high value)
    if (input.connected && input.batteryMv > 0 && input.batteryMv < this.cfg.lowBatteryMv &&
      (this.lastLowBatAtMs === 0 || input.nowMs - this.lastLowBatAtMs >= this.cfg.lowBatteryCooldownMs)) {
      this.lastLowBatAtMs = input.nowMs;
      this.lastSpokenAtMs = input.nowMs;
      this.lastMicroAtMs = input.nowMs;
      return { kind: 'low_battery', reason: `电池电压偏低 ${(input.batteryMv / 1000).toFixed(2)}V` };
    }

    // 2. User returned after being absent >= 20s
    if (input.faceTrackingOn && input.faceDetected && !prevPresent && prevSeenMs > 0 &&
      input.nowMs - prevSeenMs >= this.cfg.userAbsentThresholdMs && canSpeak) {
      this.lastSpokenAtMs = input.nowMs;
      this.lastMicroAtMs = input.nowMs;
      return { kind: 'user_returned', reason: '用户重新出现在前摄画面中' };
    }

    // 3. User leaned very close quickly
    if (input.faceTrackingOn && input.faceDetected && prevDist !== undefined &&
      input.faceDistanceCm !== undefined && input.faceDistanceCm <= 45 &&
      prevDist - input.faceDistanceCm >= 20 && canSpeak) {
      this.lastSpokenAtMs = input.nowMs;
      this.lastMicroAtMs = input.nowMs;
      return { kind: 'user_approached', reason: `用户凑近到约 ${input.faceDistanceCm} cm` };
    }

    // 4. Meaningful scene change on live buffer (wakes VLM to glance & optionally comment)
    if (input.sceneDiffScore >= this.cfg.sceneDiffThreshold &&
      input.nowMs - this.lastSceneTriggerAtMs >= this.cfg.sceneChangeCooldownMs && canSpeak) {
      this.lastSceneTriggerAtMs = input.nowMs;
      this.lastSpokenAtMs = input.nowMs;
      this.lastMicroAtMs = input.nowMs;
      return { kind: 'scene_changed', reason: `画面显著变化 score=${input.sceneDiffScore.toFixed(2)}` };
    }

    // 5. Zero-cloud idle micro-life (gentle glance / arm wiggle when quiet)
    if (input.connected &&
      input.nowMs - input.lastUserInteractionAtMs >= this.cfg.idleMicroGapMs &&
      input.nowMs - this.lastMicroAtMs >= this.cfg.idleMicroGapMs) {
      this.lastMicroAtMs = input.nowMs;
      return { kind: 'idle_curious', reason: '安静较久，做个小动作保持灵动' };
    }

    return { kind: 'none', reason: '' };
  }
}
