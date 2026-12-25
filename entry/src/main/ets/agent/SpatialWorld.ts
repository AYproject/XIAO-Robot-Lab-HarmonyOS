/**
 * Pure-TS egocentric spatial world model for XIAO Robot Phone.
 * Tracks cumulative relative heading (odometry dead-reckoning from real BLE feedback),
 * monocular face distance & bearing estimation, and an 8-sector landmark memory ring.
 *
 * Sign conventions (matches Sticky IMU / chassis_action.c):
 * - relHeadingDeg in (-180, 180]:
 *     0°   = initial heading (where user started facing the screen/front camera)
 *     < 0° = turned LEFT (CCW viewed from above)
 *     > 0° = turned RIGHT (CW viewed from above)
 * - Front camera (0°):
 *     un-mirrored image LEFT  = robot's LEFT  (negative bearing)
 *     un-mirrored image RIGHT = robot's RIGHT (positive bearing)
 * - Back camera (180°):
 *     un-mirrored image LEFT  = robot's RIGHT
 *     un-mirrored image RIGHT = robot's LEFT
 */

export type SpatialDirection = 'LEFT' | 'RIGHT';

export interface RelativeTurn {
  direction: SpatialDirection;
  angleDeg: number;
}

export interface LandmarkEntry {
  label: string;
  headingDeg: number;
  sector: number;
  distanceCm?: number;
  note?: string;
  updatedAtMs: number;
}

export interface SpatialSnapshot {
  relHeadingDeg: number;
  posXMm: number;
  posYMm: number;
  lastUserBearingDeg?: number;
  lastUserDistanceCm?: number;
  landmarks: LandmarkEntry[];
}

const SECTOR_NAMES: string[] = [
  '正前', '右前', '正右', '右后', '正后', '左后', '正左', '左前'
];

export function normalizeHeadingDeg(deg: number): number {
  let h = deg % 360;
  if (h > 180) {
    h -= 360;
  } else if (h <= -180) {
    h += 360;
  }
  return Math.round(h);
}

export function sectorIndexForHeading(headingDeg: number): number {
  const norm = ((headingDeg % 360) + 360) % 360;
  return Math.floor((norm + 22.5) / 45) % 8;
}

export function sectorName(sector: number): string {
  const idx = ((sector % 8) + 8) % 8;
  return SECTOR_NAMES[idx];
}

export function shortestTurnBetween(fromDeg: number, toDeg: number): RelativeTurn | undefined {
  const delta = normalizeHeadingDeg(toDeg - fromDeg);
  if (Math.abs(delta) < 6) {
    return undefined;
  }
  return {
    direction: delta < 0 ? 'LEFT' : 'RIGHT',
    angleDeg: Math.min(180, Math.abs(delta))
  };
}

/**
 * Rough monocular distance estimate from front-camera human face bounding-box width ratio.
 * Typical adult face width ~15 cm; Pura 70 Ultra portrait HFOV ~64°–68° (use 66° default).
 * Rounded to nearest 5 cm for honest uncertainty reporting.
 */
export function estimateFaceDistanceCm(faceWidthRatio: number, hfovDeg: number = 66): number | undefined {
  if (!isFinite(faceWidthRatio) || faceWidthRatio <= 0.04 || faceWidthRatio >= 0.98) {
    return undefined;
  }
  const halfRad = (hfovDeg * Math.PI) / 360;
  const rawCm = (15.0 / faceWidthRatio) / (2 * Math.tan(halfRad));
  const clamped = Math.max(20, Math.min(260, rawCm));
  return Math.round(clamped / 5) * 5;
}

/**
 * Convert mirrored-screen normX in [-1, 1] (+X = screen right = robot LEFT)
 * into robot ego bearing in degrees (LEFT = negative, RIGHT = positive).
 */
export function estimateFaceBearingDeg(normX: number, hfovDeg: number = 66): number {
  const clamped = Math.max(-1, Math.min(1, normX));
  return Math.round(-clamped * (hfovDeg * 0.5));
}

export function formatBearingPhrase(bearingDeg: number): string {
  if (Math.abs(bearingDeg) <= 6) {
    return '正前方';
  }
  return bearingDeg < 0 ? `左前方约 ${Math.abs(bearingDeg)}°` : `右前方约 ${bearingDeg}°`;
}

export class SpatialMemory {
  private relHeadingDeg: number = 0;
  private posXMm: number = 0;
  private posYMm: number = 0;
  private lastUserBearingDeg?: number;
  private lastUserDistanceCm?: number;
  private landmarks: LandmarkEntry[] = [];

  public resetOrigin(): void {
    this.relHeadingDeg = 0;
    this.posXMm = 0;
    this.posYMm = 0;
    this.lastUserBearingDeg = undefined;
    this.lastUserDistanceCm = undefined;
    this.landmarks = [];
  }

  public getHeadingDeg(): number {
    return this.relHeadingDeg;
  }

  public recordTurn(direction: SpatialDirection, angleDeg: number): void {
    const signed = direction === 'LEFT' ? -Math.abs(angleDeg) : Math.abs(angleDeg);
    this.relHeadingDeg = normalizeHeadingDeg(this.relHeadingDeg + signed);
  }

  public recordMove(signedMm: number): void {
    const rad = (this.relHeadingDeg * Math.PI) / 180;
    this.posXMm = Math.round(this.posXMm + signedMm * Math.sin(rad));
    this.posYMm = Math.round(this.posYMm + signedMm * Math.cos(rad));
  }

  public recordUserObservation(normX: number, faceWidthRatio: number | undefined): void {
    const relBearing = estimateFaceBearingDeg(normX);
    this.lastUserBearingDeg = normalizeHeadingDeg(this.relHeadingDeg + relBearing);
    if (faceWidthRatio !== undefined) {
      const dist = estimateFaceDistanceCm(faceWidthRatio);
      if (dist !== undefined) {
        this.lastUserDistanceCm = dist;
      }
    }
  }

  public rememberLandmark(
    label: string,
    offsetBearingDeg: number,
    nowMs: number,
    distanceCm?: number,
    note?: string
  ): LandmarkEntry {
    const clean = label.trim();
    const absHeading = normalizeHeadingDeg(this.relHeadingDeg + offsetBearingDeg);
    const entry: LandmarkEntry = {
      label: clean,
      headingDeg: absHeading,
      sector: sectorIndexForHeading(absHeading),
      distanceCm: distanceCm,
      note: note,
      updatedAtMs: nowMs
    };
    const next = this.landmarks.filter(l => l.label !== clean);
    next.push(entry);
    this.landmarks = next.slice(-12);
    return entry;
  }

  public recallLandmark(query: string): { entry: LandmarkEntry; turn: RelativeTurn | undefined } | undefined {
    const clean = query.trim();
    if (clean.length === 0) {
      return undefined;
    }
    const found = this.landmarks.find(l => clean.includes(l.label) || l.label.includes(clean));
    if (!found) {
      return undefined;
    }
    return {
      entry: found,
      turn: shortestTurnBetween(this.relHeadingDeg, found.headingDeg)
    };
  }

  public returnToOriginTurn(): RelativeTurn | undefined {
    return shortestTurnBetween(this.relHeadingDeg, 0);
  }

  public turnToUserTurn(): RelativeTurn | undefined {
    if (this.lastUserBearingDeg === undefined) {
      return this.returnToOriginTurn();
    }
    return shortestTurnBetween(this.relHeadingDeg, this.lastUserBearingDeg);
  }

  public snapshot(): SpatialSnapshot {
    return {
      relHeadingDeg: this.relHeadingDeg,
      posXMm: this.posXMm,
      posYMm: this.posYMm,
      lastUserBearingDeg: this.lastUserBearingDeg,
      lastUserDistanceCm: this.lastUserDistanceCm,
      landmarks: this.landmarks.slice()
    };
  }

  public formatForPrompt(
    activeFacing: 'front' | 'back',
    faceDetected: boolean,
    faceNormX: number,
    faceWidthRatio: number | undefined,
    nowMs: number
  ): string {
    const parts: string[] = [];
    const lensLabel = activeFacing === 'back' ? '后摄（小车正后方）' : '前摄（小车正前方）';
    parts.push(`镜头=${lensLabel}`);

    if (Math.abs(this.relHeadingDeg) <= 5) {
      parts.push('车头朝向=初始正前方(0°)');
    } else if (this.relHeadingDeg < 0) {
      parts.push(`车头相对初始方向偏左 ${Math.abs(this.relHeadingDeg)}°`);
    } else {
      parts.push(`车头相对初始方向偏右 ${this.relHeadingDeg}°`);
    }

    if (faceDetected && activeFacing === 'front') {
      const b = estimateFaceBearingDeg(faceNormX);
      const d = faceWidthRatio !== undefined ? estimateFaceDistanceCm(faceWidthRatio) : undefined;
      parts.push(`前方人脸=${formatBearingPhrase(b)}${d !== undefined ? `，估距约 ${d} cm` : ''}`);
    } else if (this.lastUserBearingDeg !== undefined) {
      const toUser = shortestTurnBetween(this.relHeadingDeg, this.lastUserBearingDeg);
      if (toUser) {
        const dirText = toUser.direction === 'LEFT' ? '左转' : '右转';
        parts.push(`上次看到用户需${dirText}约 ${toUser.angleDeg}°`);
      }
    }

    const freshLandmarks = this.landmarks.filter(l => (nowMs - l.updatedAtMs) <= 10 * 60 * 1000);
    if (freshLandmarks.length > 0) {
      const descs = freshLandmarks.slice(-3).map(l => {
        const t = shortestTurnBetween(this.relHeadingDeg, l.headingDeg);
        const dirHint = t ? `${t.direction === 'LEFT' ? '左转' : '右转'}${t.angleDeg}°` : '就在正前';
        return `${l.label}(${sectorName(l.sector)}/${dirHint})`;
      });
      parts.push(`空间记忆=[${descs.join('，')}]`);
    }
    return parts.join('；');
  }
}

export function isReturnToOriginCommand(input: string): boolean {
  const clean = input.trim().toLowerCase().replace(/[，,。！!？?~、\s]/g, '');
  if (clean.length === 0 || clean.length > 14) {
    return false;
  }
  const phrases: string[] = [
    '回正', '转回来', '转回正面', '回到原点', '回到初始方向', '面对我', '朝向我', '转回来看我'
  ];
  for (let i = 0; i < phrases.length; i++) {
    if (clean.includes(phrases[i])) {
      return true;
    }
  }
  return false;
}

export function detectLandmarkRecallQuery(input: string): string | undefined {
  const clean = input.trim();
  const match = clean.match(/(?:刚才的?|那个)?(.{1,8}?)(?:在哪儿|在哪里|在哪|什么方向|哪个方向)/);
  if (!match || !match[1]) {
    return undefined;
  }
  return match[1].replace(/^(?:刚才|那个|我的|一下|请问)/g, '').trim();
}
