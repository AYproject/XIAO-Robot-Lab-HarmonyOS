export type FollowDirection = 'LEFT' | 'RIGHT';

export interface FollowTurnCommand {
  direction: FollowDirection;
  angleDeg: number;
}

export interface FollowInput {
  enabled: boolean;
  connected: boolean;
  busy: boolean;
  stopping: boolean;
  planning: boolean;
  searching: boolean;
  faceDetected: boolean;
  /** Normalized [-1, 1] in mirrored screen view (+X = screen right = robot LEFT). */
  normX: number;
  nowMs: number;
}

export interface FollowConfig {
  /** Dead-zone around center before chassis rotates. */
  deadZoneX: number;
  /** Consecutive off-center frames required before issuing a turn. */
  minConsecutiveFrames: number;
  /** Minimum delay between chassis follow turns (ms). */
  cooldownMs: number;
  /** Turn proportional gain (deg per unit normX). */
  gainDeg: number;
  minTurnDeg: number;
  maxTurnDeg: number;
  /** Stop auto-follow after this many consecutive failed turns (prevents motor hammering). */
  maxConsecutiveFailures: number;
}

export function defaultFollowConfig(): FollowConfig {
  return {
    deadZoneX: 0.28,
    minConsecutiveFrames: 2,
    cooldownMs: 1400,
    gainDeg: 32,
    minTurnDeg: 12,
    maxTurnDeg: 30,
    maxConsecutiveFailures: 2
  };
}

/**
 * Pure closed-loop visual face-following controller (desk-safe: rotate in place only).
 * Mirrors X convention from VisionService.runTrackingTick:
 *   normX > 0 => user is on the RIGHT side of screen (robot's LEFT) => rotate LEFT.
 *   normX < 0 => user is on the LEFT side of screen (robot's RIGHT) => rotate RIGHT.
 */
export class VisualFollowController {
  private cfg: FollowConfig;
  private consecutiveOffCenter: number = 0;
  private lastDirection?: FollowDirection;
  private lastTurnAtMs: number = 0;
  private consecutiveFailures: number = 0;

  constructor(config?: FollowConfig) {
    this.cfg = config ?? defaultFollowConfig();
  }

  public reset(): void {
    this.consecutiveOffCenter = 0;
    this.lastDirection = undefined;
    this.consecutiveFailures = 0;
  }

  public markTurnSent(nowMs: number): void {
    this.lastTurnAtMs = nowMs;
    this.consecutiveOffCenter = 0;
  }

  public recordTurnSuccess(): void {
    this.consecutiveFailures = 0;
  }

  /** Returns true when failure limit is reached and caller should pause auto-follow. */
  public recordTurnFailure(): boolean {
    this.consecutiveFailures += 1;
    this.consecutiveOffCenter = 0;
    return this.consecutiveFailures >= this.cfg.maxConsecutiveFailures;
  }

  public evaluate(input: FollowInput): FollowTurnCommand | undefined {
    if (!input.enabled || !input.connected || input.busy ||
      input.stopping || input.planning || input.searching) {
      this.consecutiveOffCenter = 0;
      return undefined;
    }
    if (!input.faceDetected) {
      this.consecutiveOffCenter = 0;
      this.lastDirection = undefined;
      return undefined;
    }
    if (input.nowMs - this.lastTurnAtMs < this.cfg.cooldownMs) {
      return undefined;
    }
    const absX = Math.abs(input.normX);
    if (absX < this.cfg.deadZoneX) {
      this.consecutiveOffCenter = 0;
      this.lastDirection = undefined;
      return undefined;
    }

    const direction: FollowDirection = input.normX > 0 ? 'LEFT' : 'RIGHT';
    if (this.lastDirection === direction) {
      this.consecutiveOffCenter += 1;
    } else {
      this.lastDirection = direction;
      this.consecutiveOffCenter = 1;
    }

    if (this.consecutiveOffCenter < this.cfg.minConsecutiveFrames) {
      return undefined;
    }

    const rawDeg = Math.round(absX * this.cfg.gainDeg);
    const angleDeg = Math.max(this.cfg.minTurnDeg, Math.min(this.cfg.maxTurnDeg, rawDeg));
    return { direction: direction, angleDeg: angleDeg };
  }
}

export type FollowVoiceCommand = 'start' | 'stop' | 'none';

export function detectFollowCommand(input: string): FollowVoiceCommand {
  const clean = input.trim().toLowerCase().replace(/[，,。！!？?~、\s]/g, '');
  if (clean.length === 0 || clean.length > 20) {
    return 'none';
  }
  const stopWords: string[] = [
    '别追了', '别追', '不要追', '停止追人', '关闭追人', '取消追人',
    '别跟着', '不要跟着', '取消跟随', '关闭跟随', '停止跟随', '不跟了'
  ];
  for (let i = 0; i < stopWords.length; i++) {
    if (clean.includes(stopWords[i])) {
      return 'stop';
    }
  }
  const startWords: string[] = [
    '跟着我', '追着我', '追我', '看着我转', '跟我转', '开启追人', '打开追人',
    '开启跟随', '打开跟随', '跟随模式', '追人模式', '眼睛追我'
  ];
  for (let i = 0; i < startWords.length; i++) {
    if (clean.includes(startWords[i])) {
      return 'start';
    }
  }
  return 'none';
}
