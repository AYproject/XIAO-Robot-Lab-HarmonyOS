export const ROBOT_SERVICE_UUID = 'a2f39c10-7e4b-4d21-8a61-0f3bc9d15001';
export const ROBOT_VALUE_UUID = 'a2f39c11-7e4b-4d21-8a61-0f3bc9d15001';

export const ROBOT_HELLO_FRAME = 'RV1';
export const ROBOT_CAP_QUERY_FRAME = 'RC';
export const ROBOT_TELEMETRY_QUERY_FRAME = 'Q';
export const ROBOT_FRAME_MAX_BYTES = 20;
export const ROBOT_DRIVE_LIMIT = 90;
export const ROBOT_DRIVE_HEARTBEAT_MS = 120;
export const ROBOT_MEASURED_HEARTBEAT_MS = 250;
export const ROBOT_MOVE_MAX_MM = 2000;
export const ROBOT_TURN_MIN_DEG = 1;
export const ROBOT_TURN_MAX_DEG = 360;
export const ROBOT_ARM_POSE_MIN_MS = 100;
export const ROBOT_ARM_POSE_MAX_MS = 2500;

export const ROBOT_ACTION_WAVE = 1;
export const ROBOT_ACTION_HANDSHAKE = 2;
export const ROBOT_ACTION_OPEN_ARMS = 3;
export const ROBOT_ACTION_HOME = 4;
export const ROBOT_ACTION_GREETING = 5;
export const ROBOT_ACTION_SPIN = 6;
export const ROBOT_ACTION_DANCE = 7;
export const ROBOT_ACTION_STEP_FORWARD = 8;
export const ROBOT_ACTION_STEP_BACKWARD = 9;
export const ROBOT_ACTION_STEP_LEFT = 10;
export const ROBOT_ACTION_STEP_RIGHT = 11;

export type TurnDirection = 'LEFT' | 'RIGHT';

export interface RobotCapabilities {
  version: number;
  hasDistanceMove: boolean;
  hasTurnDeg: boolean;
  hasWave: boolean;
  hasArmPose: boolean;
  hasTelemetry: boolean;
  rawTokens: string[];
}

export interface RobotTelemetry {
  stateCode: number;
  batteryMv: number;
  leftArmServoDeg: number;
  rightArmServoDeg: number;
  imuReady: boolean;
}

export interface TelemetryFrame {
  kind: 'telemetry';
  telemetry: RobotTelemetry;
}

export interface VersionFrame {
  kind: 'version';
  version: string;
}

export interface CapabilitiesFrame {
  kind: 'capabilities';
  capabilities: RobotCapabilities;
}

export interface AckFrame {
  kind: 'ack';
  seq: number;
}

export interface FinishFrame {
  kind: 'finish';
  seq: number;
  code: number;
  measurement?: number;
}

export interface ErrorFrame {
  kind: 'error';
  seq: number;
  code: number;
}

export interface UnknownFrame {
  kind: 'unknown';
  raw: string;
}

export type ParsedFrame =
  | VersionFrame
  | CapabilitiesFrame
  | TelemetryFrame
  | AckFrame
  | FinishFrame
  | ErrorFrame
  | UnknownFrame;

export function nextSequence(current: number): number {
  return (current % 65535) + 1;
}

export function buildDriveFrame(seq: number, left: number, right: number): string {
  return `D|${seq}|${left}|${right}`;
}

export function buildActionFrame(seq: number, actionId: number): string {
  return `A|${seq}|${actionId}`;
}

export function buildStopFrame(seq: number): string {
  return `S|${seq}`;
}

export function buildPingFrame(seq: number): string {
  return `P|${seq}`;
}

export function buildMoveMmFrame(seq: number, distanceMm: number): string {
  return `M|${seq}|${distanceMm}`;
}

export function buildTurnDegFrame(seq: number, direction: TurnDirection, angleDeg: number): string {
  const dirCode = direction === 'LEFT' ? 'L' : 'R';
  return `T|${seq}|${dirCode}|${angleDeg}`;
}

export function buildArmPoseFrame(
  seq: number,
  leftServoDeg: number,
  rightServoDeg: number,
  durationMs: number
): string {
  return `G|${seq}|${leftServoDeg}|${rightServoDeg}|${durationMs}`;
}

export function v1FallbackCapabilities(): RobotCapabilities {
  return {
    version: 0,
    hasDistanceMove: false,
    hasTurnDeg: false,
    hasWave: true,
    hasArmPose: false,
    hasTelemetry: false,
    rawTokens: []
  };
}

export function parseFrame(raw: string): ParsedFrame {
  const trimmed = raw.trim();
  const fields = trimmed.split('|');
  if (fields.length === 2 && fields[0] === 'V') {
    return { kind: 'version', version: fields[1] };
  }
  if (fields.length >= 3 && fields[0] === 'C') {
    const version = Number(fields[1]);
    const tokens = fields[2].length > 0 ? fields[2].split(',') : [];
    return {
      kind: 'capabilities',
      capabilities: {
        version: isNaN(version) ? 0 : version,
        hasDistanceMove: tokens.includes('DM'),
        hasTurnDeg: tokens.includes('TD'),
        hasWave: tokens.includes('WV'),
        hasArmPose: tokens.includes('AP'),
        hasTelemetry: tokens.includes('TM'),
        rawTokens: tokens
      }
    };
  }
  if (fields.length === 6 && fields[0] === 'I') {
    const stateCode = Number(fields[1]);
    const batteryMv = Number(fields[2]);
    const leftDeg = Number(fields[3]);
    const rightDeg = Number(fields[4]);
    const imuFlag = Number(fields[5]);
    if (!isNaN(stateCode) && !isNaN(batteryMv) && !isNaN(leftDeg) && !isNaN(rightDeg) && !isNaN(imuFlag)) {
      return {
        kind: 'telemetry',
        telemetry: {
          stateCode: stateCode,
          batteryMv: batteryMv,
          leftArmServoDeg: leftDeg,
          rightArmServoDeg: rightDeg,
          imuReady: imuFlag === 1
        }
      };
    }
  }
  if (fields.length === 2 && fields[0] === 'K') {
    const seq = Number(fields[1]);
    if (!isNaN(seq)) {
      return { kind: 'ack', seq: seq };
    }
  }
  if ((fields.length === 3 || fields.length === 4) && fields[0] === 'F') {
    const seq = Number(fields[1]);
    const code = Number(fields[2]);
    if (!isNaN(seq) && !isNaN(code)) {
      const frame: FinishFrame = { kind: 'finish', seq: seq, code: code };
      if (fields.length === 4) {
        const val = Number(fields[3]);
        if (!isNaN(val)) {
          frame.measurement = val;
        }
      }
      return frame;
    }
  }
  if (fields.length === 3 && fields[0] === 'E') {
    const seq = Number(fields[1]);
    const code = Number(fields[2]);
    if (!isNaN(seq) && !isNaN(code)) {
      return { kind: 'error', seq: seq, code: code };
    }
  }
  return { kind: 'unknown', raw: trimmed };
}

export function describeResultCode(code: number): string {
  switch (code) {
    case 0:
      return '完成';
    case 1:
      return '已取消';
    case 2:
      return '超时';
    case 3:
      return '执行失败';
    case 4:
      return '忙或序号过期';
    case 5:
      return '参数非法';
    default:
      return `未知(${code})`;
  }
}
