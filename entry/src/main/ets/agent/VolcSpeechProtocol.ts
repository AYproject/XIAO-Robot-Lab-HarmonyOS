/**
 * Volcengine Coding Plan Speech Endpoints & Binary Protocol Helpers (pure TS).
 * Strictly uses /api/v3/plan/... endpoints per Coding Plan billing rules.
 */

export const VOLC_TTS_HTTP_URL = 'https://openspeech.bytedance.com/api/v3/plan/tts/unidirectional';
export const VOLC_TTS_RESOURCE_ID = 'seed-tts-2.0';
export const VOLC_TTS_DEFAULT_SPEAKER = 'zh_female_vv_uranus_bigtts';
export const VOLC_TTS_SAMPLE_RATE = 24000;

export const VOLC_ASR_WS_URL = 'wss://openspeech.bytedance.com/api/v3/plan/sauc/bigmodel_async';
export const VOLC_ASR_RESOURCE_ID = 'volc.seedasr.sauc.duration';
export const VOLC_ASR_SAMPLE_RATE = 16000;

export const VOLC_PROTO_VERSION = 0x01;
export const VOLC_HEADER_WORDS = 0x01; // 4 bytes
export const VOLC_MSG_FULL_CLIENT_REQ = 0x01;
export const VOLC_MSG_AUDIO_ONLY_REQ = 0x02;
export const VOLC_MSG_FULL_SERVER_RESP = 0x09;
export const VOLC_MSG_SERVER_ERROR = 0x0f;

export const VOLC_FLAG_NONE = 0x00;
export const VOLC_FLAG_POS_SEQ = 0x01;
export const VOLC_FLAG_LAST_AUDIO = 0x02;
export const VOLC_FLAG_NEG_WITH_SEQ = 0x03;

export const VOLC_SER_NONE = 0x00;
export const VOLC_SER_JSON = 0x01;
export const VOLC_COMP_NONE = 0x00;
export const VOLC_COMP_GZIP = 0x01;

export interface VolcAsrConfigJson {
  user: VolcAsrUser;
  audio: VolcAsrAudio;
  request: VolcAsrRequest;
}

export interface VolcAsrUser {
  uid: string;
}

export interface VolcAsrAudio {
  format: string;
  codec: string;
  rate: number;
  bits: number;
  channel: number;
}

export interface VolcAsrRequest {
  model_name: string;
  enable_itn: boolean;
  enable_punc: boolean;
  enable_ddc: boolean;
  show_utterances: boolean;
  result_type: string;
  end_window_size: number;
}

export interface VolcAsrParsedResponse {
  kind: 'result' | 'error' | 'unknown';
  compressed?: boolean;
  sequence?: number;
  isFinal?: boolean;
  errorCode?: number;
  text?: string;
  rawJson?: string;
  rawBytes?: Uint8Array;
}

export interface VolcTtsChunk {
  code: number;
  message: string;
  audioBase64: string;
}

export function buildAsrStartPayload(uid: string = 'xiao-robot-phone'): string {
  const payload: VolcAsrConfigJson = {
    user: { uid: uid },
    audio: {
      format: 'pcm',
      codec: 'raw',
      rate: VOLC_ASR_SAMPLE_RATE,
      bits: 16,
      channel: 1
    },
    request: {
      model_name: 'bigmodel',
      enable_itn: true,
      enable_punc: true,
      enable_ddc: true,
      show_utterances: true,
      result_type: 'full',
      end_window_size: 480
    }
  };
  return JSON.stringify(payload);
}

export function buildTtsRequestBody(text: string, speaker: string = VOLC_TTS_DEFAULT_SPEAKER): string {
  return JSON.stringify({
    user: { uid: 'xiao-robot-phone' },
    req_params: {
      text: text,
      speaker: speaker.trim().length > 0 ? speaker.trim() : VOLC_TTS_DEFAULT_SPEAKER,
      audio_params: {
        format: 'pcm',
        sample_rate: VOLC_TTS_SAMPLE_RATE
      }
    }
  });
}

function writeUint32BE(target: Uint8Array, offset: number, value: number): void {
  const v = value >>> 0;
  target[offset] = (v >>> 24) & 0xff;
  target[offset + 1] = (v >>> 16) & 0xff;
  target[offset + 2] = (v >>> 8) & 0xff;
  target[offset + 3] = v & 0xff;
}

function readUint32BE(source: Uint8Array, offset: number): number {
  return (
    ((source[offset] << 24) >>> 0) |
    (source[offset + 1] << 16) |
    (source[offset + 2] << 8) |
    source[offset + 3]
  ) >>> 0;
}

function readInt32BE(source: Uint8Array, offset: number): number {
  return (
    (source[offset] << 24) |
    (source[offset + 1] << 16) |
    (source[offset + 2] << 8) |
    source[offset + 3]
  );
}

export function encodeVolcAsrFrame(
  msgType: number,
  flags: number,
  serialization: number,
  compression: number,
  payload: Uint8Array
): Uint8Array {
  const frame = new Uint8Array(8 + payload.length);
  frame[0] = ((VOLC_PROTO_VERSION & 0x0f) << 4) | (VOLC_HEADER_WORDS & 0x0f);
  frame[1] = ((msgType & 0x0f) << 4) | (flags & 0x0f);
  frame[2] = ((serialization & 0x0f) << 4) | (compression & 0x0f);
  frame[3] = 0x00;
  writeUint32BE(frame, 4, payload.length);
  frame.set(payload, 8);
  return frame;
}

export function encodeAsrFullClientRequest(jsonBytes: Uint8Array): Uint8Array {
  return encodeVolcAsrFrame(
    VOLC_MSG_FULL_CLIENT_REQ,
    VOLC_FLAG_NONE,
    VOLC_SER_JSON,
    VOLC_COMP_NONE,
    jsonBytes
  );
}

export function encodeAsrAudioChunk(pcmBytes: Uint8Array, isLast: boolean): Uint8Array {
  return encodeVolcAsrFrame(
    VOLC_MSG_AUDIO_ONLY_REQ,
    isLast ? VOLC_FLAG_LAST_AUDIO : VOLC_FLAG_NONE,
    VOLC_SER_NONE,
    VOLC_COMP_NONE,
    pcmBytes
  );
}

export function parseVolcAsrHeader(frame: Uint8Array): VolcAsrParsedResponse {
  if (frame.length < 8) {
    return { kind: 'unknown' };
  }
  const headerSize = (frame[0] & 0x0f) * 4;
  const msgType = (frame[1] >>> 4) & 0x0f;
  const flags = frame[1] & 0x0f;
  const compression = frame[2] & 0x0f;
  let offset = headerSize;

  if (msgType === VOLC_MSG_SERVER_ERROR) {
    if (frame.length < offset + 8) {
      return { kind: 'error', errorCode: -1 };
    }
    const errCode = readUint32BE(frame, offset);
    const errSize = readUint32BE(frame, offset + 4);
    const start = offset + 8;
    const end = Math.min(frame.length, start + errSize);
    return {
      kind: 'error',
      compressed: compression === VOLC_COMP_GZIP,
      errorCode: errCode,
      rawBytes: frame.slice(start, end)
    };
  }

  if (msgType !== VOLC_MSG_FULL_SERVER_RESP) {
    return { kind: 'unknown' };
  }

  let seq: number | undefined;
  let isFinal = false;
  if ((flags & VOLC_FLAG_POS_SEQ) !== 0) {
    if (frame.length < offset + 4) {
      return { kind: 'unknown' };
    }
    seq = readInt32BE(frame, offset);
    offset += 4;
  }
  if ((flags & VOLC_FLAG_LAST_AUDIO) !== 0) {
    isFinal = true;
  }
  if (frame.length < offset + 4) {
    return { kind: 'unknown' };
  }
  const payloadSize = readUint32BE(frame, offset);
  offset += 4;
  const end = Math.min(frame.length, offset + payloadSize);
  return {
    kind: 'result',
    compressed: compression === VOLC_COMP_GZIP,
    sequence: seq,
    isFinal: isFinal,
    rawBytes: frame.slice(offset, end)
  };
}

export interface VolcAsrParsedText {
  text: string;
  hasDefiniteUtterance: boolean;
  utteranceText: string;
}

interface RawAsrUtterance {
  text?: string;
  definite?: boolean;
}

interface RawAsrResultField {
  text?: string;
  utterances?: RawAsrUtterance[];
}

interface RawAsrJsonPayload {
  result?: RawAsrResultField;
}

export function extractAsrText(jsonText: string): string {
  return parseAsrResult(jsonText).text;
}

export function parseAsrResult(jsonText: string): VolcAsrParsedText {
  try {
    const obj = JSON.parse(jsonText) as RawAsrJsonPayload;
    if (!obj.result) {
      return { text: '', hasDefiniteUtterance: false, utteranceText: '' };
    }
    const fullText = typeof obj.result.text === 'string' ? obj.result.text.trim() : '';
    let hasDefinite = false;
    let lastDefiniteText = '';
    if (Array.isArray(obj.result.utterances)) {
      for (let i = 0; i < obj.result.utterances.length; i++) {
        const u = obj.result.utterances[i];
        if (u && u.definite === true && typeof u.text === 'string' && u.text.trim().length > 0) {
          hasDefinite = true;
          lastDefiniteText = u.text.trim();
        }
      }
    }
    return {
      text: fullText,
      hasDefiniteUtterance: hasDefinite,
      utteranceText: lastDefiniteText.length > 0 ? lastDefiniteText : fullText
    };
  } catch (_) {
    return { text: '', hasDefiniteUtterance: false, utteranceText: '' };
  }
}

interface RawTtsLine {
  code?: number;
  message?: string;
  data?: string | null;
}

export function parseTtsJsonLine(line: string): VolcTtsChunk | undefined {
  const trimmed = line.trim();
  if (trimmed.length === 0) {
    return undefined;
  }
  try {
    const obj = JSON.parse(trimmed) as RawTtsLine;
    return {
      code: typeof obj.code === 'number' ? obj.code : -1,
      message: typeof obj.message === 'string' ? obj.message : '',
      audioBase64: typeof obj.data === 'string' ? obj.data : ''
    };
  } catch (_) {
    return undefined;
  }
}
