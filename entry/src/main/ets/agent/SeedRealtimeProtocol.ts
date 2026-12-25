import { RobotSkillStep } from '../robot/SkillPlan';
import { RobotBodyState } from './AgentTypes';

/**
 * Pure-TS protocol helpers for Volcengine Doubao-Seed-Realtime-1.0
 * Endpoint: wss://openspeech.bytedance.com/api/v3/realtime
 * Docs: https://docs.volcengine.com/docs/doubao-voice/seedrealtime
 *
 * Key protocol invariants:
 * - Plain JSON text frames in both directions (no binary header unlike /realtime/dialogue).
 * - Auth header: X-Api-Key only (from 控制台 > API Key 管理).
 * - Uplink audio: 16 kHz mono s16le PCM ("pcm"), 20 ms / 640 bytes per packet.
 * - Downlink audio: 24 kHz mono s16le ("pcm_s16le") — note "pcm" is 32-bit float LE!
 * - Video frames: base64 JPEG via input_image_buffer.append, <= 2 FPS (we use 1 FPS).
 * - Tools MUST use flat OpenAI-Realtime shape: { type: "function", name, description, parameters }.
 * - `extension` MUST be a top-level sibling of `session` in session.create / session.update.
 */

export const SEEDREALTIME_WS_URL = 'wss://openspeech.bytedance.com/api/v3/realtime';
export const SEEDREALTIME_MODEL = '1.3.0.0';
export const SEEDREALTIME_DEFAULT_VOICE = 'zh_female_vv_jupiter_bigtts';
export const SEEDREALTIME_INPUT_RATE = 16000;
export const SEEDREALTIME_OUTPUT_RATE = 24000;
export const SEEDREALTIME_FRAME_BYTES = 640; // 20 ms @ 16 kHz mono s16le
export const SEEDREALTIME_VIDEO_FPS = 1;

export interface SeedFunctionCall {
  callId: string;
  name: string;
  argumentsJson: string;
}

export interface SeedToolResult {
  callId: string;
  text: string;
}

export interface SeedParsedEvent {
  kind:
    | 'session_created'
    | 'session_updated'
    | 'session_closed'
    | 'response_created'
    | 'response_canceled'
    | 'response_done'
    | 'asr_delta'
    | 'asr_completed'
    | 'output_text_delta'
    | 'output_text_done'
    | 'output_audio_delta'
    | 'output_audio_done'
    | 'function_call_delta'
    | 'function_call_done'
    | 'error'
    | 'other';
  eventType: string;
  sessionId?: string;
  text?: string;
  audioBase64?: string;
  callId?: string;
  argsDelta?: string;
  calls?: SeedFunctionCall[];
  errorCode?: number;
  errorMessage?: string;
}

interface RawSeedToolSchema {
  type: 'function';
  name: string;
  description: string;
  parameters: Record<string, Object>;
}

export function buildSeedRobotTools(): RawSeedToolSchema[] {
  return [
    {
      type: 'function',
      name: 'move_forward',
      description: '让小车朝正前方（屏幕/前摄方向，也就是面向用户方向）测距直行。',
      parameters: {
        type: 'object',
        properties: {
          distanceMm: { type: 'integer', description: '前进距离毫米数，50..1000（1厘米=10毫米）' }
        },
        required: ['distanceMm']
      }
    },
    {
      type: 'function',
      name: 'move_backward',
      description: '让小车朝正后方（手机背面/后摄方向）测距倒退。',
      parameters: {
        type: 'object',
        properties: {
          distanceMm: { type: 'integer', description: '后退距离毫米数，50..1000' }
        },
        required: ['distanceMm']
      }
    },
    {
      type: 'function',
      name: 'rotate',
      description: '让小车原地精确旋转。LEFT=俯视逆时针（车头转向小车自己左手边/前摄画面左侧）；RIGHT=俯视顺时针（车头转向小车自己右手边/前摄画面右侧）。',
      parameters: {
        type: 'object',
        properties: {
          direction: { type: 'string', enum: ['LEFT', 'RIGHT'], description: '转向方向' },
          angleDeg: { type: 'integer', description: '旋转角度，5..180' }
        },
        required: ['direction', 'angleDeg']
      }
    },
    {
      type: 'function',
      name: 'arm_pose',
      description: '控制小车左右双臂摆到指定姿态（0=放下贴身, 90=平举, 180=高高举起）。',
      parameters: {
        type: 'object',
        properties: {
          leftDeg: { type: 'integer', description: '左臂角度 0..180' },
          rightDeg: { type: 'integer', description: '右臂角度 0..180' },
          durationMs: { type: 'integer', description: '动作时长毫秒 100..2500' }
        },
        required: ['leftDeg', 'rightDeg', 'durationMs']
      }
    },
    {
      type: 'function',
      name: 'play_action',
      description: '执行小车内置动作：wave(挥手), handshake(握手), open_arms(张开双臂拥抱), home(收臂复位), greeting(边走边挥手打招呼), spin(原地转360°), dance(跳舞)。',
      parameters: {
        type: 'object',
        properties: {
          skill: {
            type: 'string',
            enum: ['wave', 'handshake', 'open_arms', 'home', 'greeting', 'spin', 'dance']
          }
        },
        required: ['skill']
      }
    },
    {
      type: 'function',
      name: 'switch_camera',
      description: '切换实时视频画面镜头：front=前摄（看小车正前方和用户），back=后摄（看小车正后方）。',
      parameters: {
        type: 'object',
        properties: {
          facing: { type: 'string', enum: ['front', 'back'] }
        },
        required: ['facing']
      }
    },
    {
      type: 'function',
      name: 'set_face_follow',
      description: '开启或关闭端侧人脸追随转向（跟着我/别追了）。',
      parameters: {
        type: 'object',
        properties: {
          enabled: { type: 'boolean' }
        },
        required: ['enabled']
      }
    },
    {
      type: 'function',
      name: 'stop_robot',
      description: '立刻急停小车所有电机和动作。',
      parameters: {
        type: 'object',
        properties: {}
      }
    }
  ];
}

export function buildSeedInstructions(bodyState: RobotBodyState): string {
  const facing = bodyState.activeCameraFacing === 'back' ? 'back' : 'front';
  const facingNote = facing === 'back'
    ? '当前视频流来自【后摄＝小车正后方】；画面左侧是小车右手边，画面右侧是小车左手边。'
    : '当前视频流来自【前摄＝小车正前方/屏幕朝向侧】；画面左侧是小车左手边（面对你的用户右手边），画面右侧是小车右手边（面对你的用户左手边）。';
  const connNote = bodyState.connected
    ? '小车 BLE 已连接，可正常调用动作工具。'
    : '小车 BLE 当前未连接，绝不要声称自己已经动了，如用户要动作请提醒先连接小车。';
  return [
    '你是 XIAO，一只住在华为手机上的灵动桌面机甲小车伙伴——屏幕是你的大眼表情脸，下方是双轮差速底盘和两条机械手臂。',
    '说话要自然简短、像真人好友视频聊天一样有温度，不要长篇大论。',
    '【空间坐标系（极重要，严禁搞反）】',
    `- ${facingNote}`,
    '- move_forward 朝前摄/屏幕方向靠近用户；move_backward 朝后摄方向倒退。',
    '- rotate LEFT = 俯视逆时针（车头转向小车左手边）；RIGHT = 俯视顺时针（车头转向小车右手边）。',
    '- 面对面换算：用户说「你左转」用 LEFT；用户面对着你说「往我左边」等于你的 RIGHT！',
    '- 用户想看身后/背后时，可直接调用 switch_camera(facing="back") 切换后摄，不用先转 180°。',
    `- 【诚实原则】${connNote} 调用动作工具后，必须依据 tool 返回结果如实说话，失败时温柔说明不要谎报成功。`
  ].join('\n');
}

function nextEventId(): string {
  const rand = Math.floor(Math.random() * 0xFFFFFFFF).toString(16).padStart(8, '0');
  return `evt_${Date.now().toString(36)}_${rand}`;
}

export function buildSeedSessionCreate(
  voice: string,
  instructions: string,
  tools: RawSeedToolSchema[] = buildSeedRobotTools(),
  sessionId?: string
): string {
  const sessionObj: Record<string, Object> = {
    model: SEEDREALTIME_MODEL,
    instructions: instructions,
    audio: {
      input: {
        format: { type: 'pcm', rate: SEEDREALTIME_INPUT_RATE }
      },
      output: {
        format: { type: 'pcm_s16le', rate: SEEDREALTIME_OUTPUT_RATE },
        voice: voice.trim().length > 0 ? voice.trim() : SEEDREALTIME_DEFAULT_VOICE,
        speed: 0,
        loudness: 0
      }
    },
    tools: tools
  };
  if (sessionId && sessionId.trim().length > 0) {
    sessionObj['id'] = sessionId.trim();
  }
  const payload: Record<string, Object> = {
    type: 'session.create',
    event_id: nextEventId(),
    session: sessionObj,
    extension: {
      video: {
        frame_format: 'JPEG',
        frame_rate: SEEDREALTIME_VIDEO_FPS
      }
    }
  };
  return JSON.stringify(payload);
}

export function buildSeedSessionUpdate(voice: string, instructions: string): string {
  const payload: Record<string, Object> = {
    type: 'session.update',
    event_id: nextEventId(),
    session: {
      model: SEEDREALTIME_MODEL,
      instructions: instructions,
      audio: {
        input: { format: { type: 'pcm', rate: SEEDREALTIME_INPUT_RATE } },
        output: {
          format: { type: 'pcm_s16le', rate: SEEDREALTIME_OUTPUT_RATE },
          voice: voice.trim().length > 0 ? voice.trim() : SEEDREALTIME_DEFAULT_VOICE,
          speed: 0,
          loudness: 0
        }
      },
      tools: buildSeedRobotTools()
    },
    extension: {
      video: {
        frame_format: 'JPEG',
        frame_rate: SEEDREALTIME_VIDEO_FPS
      }
    }
  };
  return JSON.stringify(payload);
}

export function buildSeedAudioAppend(base64Pcm: string): string {
  return JSON.stringify({
    type: 'input_audio_buffer.append',
    event_id: nextEventId(),
    audio: base64Pcm
  });
}

export function buildSeedImageAppend(base64Jpeg: string, frameId?: string): string {
  const obj: Record<string, Object> = {
    type: 'input_image_buffer.append',
    event_id: nextEventId(),
    image: base64Jpeg
  };
  if (frameId && frameId.length > 0) {
    obj['frame_id'] = frameId;
  }
  return JSON.stringify(obj);
}

export function buildSeedMute(): string {
  return JSON.stringify({ type: 'input_audio_mute.commit', event_id: nextEventId() });
}

export function buildSeedUnmute(): string {
  return JSON.stringify({ type: 'input_audio_unmute.commit', event_id: nextEventId() });
}

export function buildSeedCancelResponse(): string {
  return JSON.stringify({ type: 'response.cancel', event_id: nextEventId() });
}

export function buildSeedSessionClose(): string {
  return JSON.stringify({ type: 'session.close', event_id: nextEventId() });
}

export function buildSeedFunctionOutputs(results: SeedToolResult[]): string {
  const items = results.map(r => {
    return {
      call_id: r.callId,
      role: 'tool',
      content: [{ type: 'input_text', text: r.text }]
    };
  });
  return JSON.stringify({
    type: 'conversation.item.create',
    event_id: nextEventId(),
    items: items
  });
}

function readStringField(obj: Record<string, Object> | undefined, key: string): string | undefined {
  if (!obj) {
    return undefined;
  }
  const val = obj[key];
  return typeof val === 'string' ? val : undefined;
}

function readObjectField(obj: Record<string, Object> | undefined, key: string): Record<string, Object> | undefined {
  if (!obj) {
    return undefined;
  }
  const val = obj[key];
  if (val && typeof val === 'object' && !Array.isArray(val)) {
    return val as Record<string, Object>;
  }
  return undefined;
}

function extractText(raw: Record<string, Object>): string {
  const direct = readStringField(raw, 'delta') ?? readStringField(raw, 'text') ?? readStringField(raw, 'transcript');
  if (direct !== undefined) {
    return direct;
  }
  const data = readObjectField(raw, 'data');
  return readStringField(data, 'text') ?? readStringField(data, 'delta') ?? '';
}

function extractAudioBase64(raw: Record<string, Object>): string | undefined {
  const direct = readStringField(raw, 'delta') ?? readStringField(raw, 'audio');
  if (direct && direct.length > 0) {
    return direct;
  }
  const data = readObjectField(raw, 'data');
  return readStringField(data, 'audio') ?? readStringField(data, 'delta');
}

export function parseSeedRealtimeEvent(jsonText: string): SeedParsedEvent {
  let raw: Record<string, Object>;
  try {
    raw = JSON.parse(jsonText) as Record<string, Object>;
  } catch (_) {
    return { kind: 'other', eventType: 'invalid_json' };
  }
  const eventType = readStringField(raw, 'type') ?? '';
  switch (eventType) {
    case 'session.created': {
      const sess = readObjectField(raw, 'session');
      return {
        kind: 'session_created',
        eventType: eventType,
        sessionId: readStringField(sess, 'id') ?? readStringField(raw, 'session_id') ?? readStringField(raw, 'id')
      };
    }
    case 'session.updated':
      return { kind: 'session_updated', eventType: eventType };
    case 'session.closed':
      return { kind: 'session_closed', eventType: eventType };
    case 'response.created':
      return { kind: 'response_created', eventType: eventType };
    case 'response.canceled':
      return { kind: 'response_canceled', eventType: eventType };
    case 'response.done':
      return { kind: 'response_done', eventType: eventType };
    case 'conversation.item.input_audio_transcription.delta':
      return { kind: 'asr_delta', eventType: eventType, text: extractText(raw) };
    case 'conversation.item.input_audio_transcription.completed':
      return { kind: 'asr_completed', eventType: eventType, text: extractText(raw) };
    case 'response.output_text.delta':
      return { kind: 'output_text_delta', eventType: eventType, text: extractText(raw) };
    case 'response.output_text.done':
      return { kind: 'output_text_done', eventType: eventType, text: extractText(raw) };
    case 'response.output_audio.delta':
      return { kind: 'output_audio_delta', eventType: eventType, audioBase64: extractAudioBase64(raw) };
    case 'response.output_audio.done':
      return { kind: 'output_audio_done', eventType: eventType };
    case 'response.function_call_arguments.delta':
      return {
        kind: 'function_call_delta',
        eventType: eventType,
        callId: readStringField(raw, 'call_id') ?? readStringField(raw, 'id') ?? '',
        argsDelta: readStringField(raw, 'delta') ?? readStringField(raw, 'arguments') ?? ''
      };
    case 'response.function_call_arguments.done': {
      const listRaw = raw['items'] ?? raw['item'] ?? raw['output'];
      const calls: SeedFunctionCall[] = [];
      if (Array.isArray(listRaw)) {
        for (let i = 0; i < listRaw.length; i++) {
          const entry = listRaw[i] as Record<string, Object>;
          if (!entry || typeof entry !== 'object') {
            continue;
          }
          const fnObj = readObjectField(entry, 'function');
          const callId = readStringField(entry, 'call_id') ?? readStringField(entry, 'id') ?? '';
          const name = readStringField(entry, 'name') ?? readStringField(fnObj, 'name') ?? '';
          const argsRaw = entry['arguments'] ?? (fnObj ? fnObj['arguments'] : undefined);
          let argsStr = '';
          if (typeof argsRaw === 'string') {
            argsStr = argsRaw;
          } else if (argsRaw && typeof argsRaw === 'object') {
            argsStr = JSON.stringify(argsRaw);
          }
          calls.push({ callId: callId, name: name, argumentsJson: argsStr });
        }
      }
      return { kind: 'function_call_done', eventType: eventType, calls: calls };
    }
    case 'error': {
      const errObj = readObjectField(raw, 'error');
      const codeVal = errObj ? errObj['code'] : (raw['code'] ?? raw['status_code']);
      const msg = readStringField(errObj, 'message') ?? readStringField(raw, 'message') ?? readStringField(raw, 'msg') ?? jsonText.slice(0, 200);
      return {
        kind: 'error',
        eventType: eventType,
        errorCode: typeof codeVal === 'number' ? codeVal : undefined,
        errorMessage: msg
      };
    }
    default:
      return { kind: 'other', eventType: eventType };
  }
}

/**
 * Buffers streaming function_call_arguments.delta and deduplicates call_ids
 * (Seed-Realtime may re-emit a call_id before receiving the tool result).
 */
export class SeedCallTracker {
  private buffers: Map<string, string> = new Map<string, string>();
  private delivered: Set<string> = new Set<string>();

  public resetBuffers(): void {
    this.buffers.clear();
  }

  public resetAll(): void {
    this.buffers.clear();
    this.delivered.clear();
  }

  public pushDelta(callId: string, delta: string): void {
    if (callId.length === 0 || delta.length === 0) {
      return;
    }
    const prev = this.buffers.get(callId) ?? '';
    this.buffers.set(callId, prev + delta);
  }

  public takeUniqueCalls(calls: SeedFunctionCall[]): SeedFunctionCall[] {
    if (this.delivered.size > 256) {
      this.delivered.clear();
    }
    const out: SeedFunctionCall[] = [];
    for (let i = 0; i < calls.length; i++) {
      const c = calls[i];
      let args = c.argumentsJson;
      if (args.trim().length === 0 && c.callId.length > 0) {
        const buffered = this.buffers.get(c.callId);
        if (buffered && buffered.trim().length > 0) {
          args = buffered;
        }
      }
      if (c.callId.length > 0) {
        if (this.delivered.has(c.callId)) {
          continue;
        }
        this.delivered.add(c.callId);
      }
      out.push({ callId: c.callId, name: c.name, argumentsJson: args });
    }
    return out;
  }
}

export function toolCallToRobotStep(name: string, argsJson: string): RobotSkillStep | undefined {
  let args: Record<string, Object> = {};
  if (argsJson.trim().length > 0) {
    try {
      args = JSON.parse(argsJson) as Record<string, Object>;
    } catch (_) {
      return undefined;
    }
  }
  switch (name) {
    case 'move_forward': {
      const mm = Math.round(Number(args['distanceMm']));
      if (isNaN(mm) || mm < 50 || mm > 1000) {
        return undefined;
      }
      return { skill: 'move_forward', distanceMm: mm };
    }
    case 'move_backward': {
      const mm = Math.round(Number(args['distanceMm']));
      if (isNaN(mm) || mm < 50 || mm > 1000) {
        return undefined;
      }
      return { skill: 'move_backward', distanceMm: mm };
    }
    case 'rotate': {
      const dir = readStringField(args, 'direction');
      const deg = Math.round(Number(args['angleDeg']));
      if ((dir !== 'LEFT' && dir !== 'RIGHT') || isNaN(deg) || deg < 5 || deg > 180) {
        return undefined;
      }
      return { skill: 'rotate', direction: dir === 'LEFT' ? 'LEFT' : 'RIGHT', angleDeg: deg };
    }
    case 'arm_pose': {
      const l = Math.round(Number(args['leftDeg']));
      const r = Math.round(Number(args['rightDeg']));
      const ms = Math.round(Number(args['durationMs']));
      if (isNaN(l) || isNaN(r) || isNaN(ms) || l < 0 || l > 180 || r < 0 || r > 180 || ms < 100 || ms > 2500) {
        return undefined;
      }
      return { skill: 'arm_pose', leftDeg: l, rightDeg: r, durationMs: ms };
    }
    case 'play_action': {
      const skill = readStringField(args, 'skill');
      if (skill === 'wave' || skill === 'handshake' || skill === 'open_arms' ||
        skill === 'home' || skill === 'greeting' || skill === 'spin' || skill === 'dance') {
        return { skill: skill };
      }
      return undefined;
    }
    default:
      return undefined;
  }
}
