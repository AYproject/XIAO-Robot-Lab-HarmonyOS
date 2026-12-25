import { audio } from '@kit.AudioKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { http, webSocket } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  VOLC_ASR_RESOURCE_ID,
  VOLC_ASR_WS_URL,
  VOLC_TTS_DEFAULT_SPEAKER,
  VOLC_TTS_HTTP_URL,
  VOLC_TTS_RESOURCE_ID,
  VOLC_TTS_SAMPLE_RATE,
  buildAsrStartPayload,
  buildTtsRequestBody,
  encodeAsrAudioChunk,
  encodeAsrFullClientRequest,
  parseAsrResult,
  parseTtsJsonLine,
  parseVolcAsrHeader
} from './VolcSpeechProtocol';
import { AdaptiveVad } from './VoiceVad';

const LOG_DOMAIN = 0xD001;
const LOG_TAG = 'XiaoVolcVoice';
const CAPTURE_CHUNK_BYTES = 1280; // 40 ms at 16 kHz, 16-bit mono
const CAPTURE_CHUNK_MS = 40;

export interface LiveVoiceCallbacks {
  onPartialText: (text: string) => void;
  onUtteranceReady: (text: string) => void;
  onBargeIn: () => void;
  onSpeakingChange: (speaking: boolean) => void;
  onStatus: (text: string) => void;
  onError: (message: string) => void;
}

/**
 * Scheme A Live Duplex Voice Engine:
 * - Hardware AEC/NS/AGC via SOURCE_TYPE_VOICE_COMMUNICATION + STREAM_USAGE_VOICE_COMMUNICATION
 * - Adaptive energy VAD for hands-free utterance segmentation and instant barge-in
 * - Volcengine Coding Plan Seed ASR 2.0 (WSS /api/v3/plan/sauc/bigmodel_async)
 * - Volcengine Coding Plan Seed TTS 2.0 (HTTPS stream /api/v3/plan/tts/unidirectional)
 */
export class VolcVoiceClient {
  private capturer?: audio.AudioCapturer;
  private renderer?: audio.AudioRenderer;
  private asrSocket?: webSocket.WebSocket;
  private ttsHttp?: http.HttpRequest;
  private vad: AdaptiveVad = new AdaptiveVad();
  private encoder: util.TextEncoder = new util.TextEncoder();
  private decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
  private base64: util.Base64Helper = new util.Base64Helper();

  private active: boolean = false;
  private asrReady: boolean = false;
  private asrConnected: boolean = false;
  private speaking: boolean = false;
  private speakerRouted: boolean = false;
  private apiKey: string = '';
  private speaker: string = VOLC_TTS_DEFAULT_SPEAKER;
  private callbacks?: LiveVoiceCallbacks;

  private pcmBuffer: Uint8Array = new Uint8Array(0);
  private preRollChunks: Uint8Array[] = [];
  private pendingChunks: Uint8Array[] = [];
  private latestTranscript: string = '';
  private lastEmittedTranscript: string = '';
  private lastTextChangeAt: number = 0;
  private ttsStartedAt: number = 0;
  private ttsEpoch: number = 0;
  private endGraceTimer: number = -1;
  private reconnectTimer: number = -1;
  private asrEpoch: number = 0;
  private ttsWriteChain: Promise<void> = Promise.resolve();
  private ttsLineBuffer: string = '';

  private log(msg: string): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, '%{public}s', msg);
  }

  public isActive(): boolean {
    return this.active;
  }

  public isSpeaking(): boolean {
    return this.speaking;
  }

  public async startLiveSession(
    apiKey: string,
    speaker: string,
    callbacks: LiveVoiceCallbacks
  ): Promise<boolean> {
    if (this.active) {
      return true;
    }
    this.apiKey = apiKey.trim();
    this.speaker = speaker.trim().length > 0 ? speaker.trim() : VOLC_TTS_DEFAULT_SPEAKER;
    this.callbacks = callbacks;
    this.vad.reset();
    this.pcmBuffer = new Uint8Array(0);
    this.preRollChunks = [];
    this.pendingChunks = [];
    this.latestTranscript = '';
    this.lastEmittedTranscript = '';
    this.lastTextChangeAt = 0;

    if (this.apiKey.length === 0) {
      callbacks.onError('请先填写火山引擎 API Key');
      return false;
    }

    this.active = true;
    try {
      await this.enableLoudspeakerRoute();
      await this.ensureRenderer();
      await this.startCapturer();
      await this.openAsrSocket();
      callbacks.onStatus('我在听');
      return true;
    } catch (error) {
      const err = error as BusinessError;
      this.log(`startLiveSession failed: ${err.code ?? ''} ${err.message}`);
      await this.stopLiveSession();
      callbacks.onError(`实时语音启动失败 (${err.code ?? ''} ${err.message})`);
      return false;
    }
  }

  /**
   * Route VOICE_COMMUNICATION loudly through the main bottom loudspeaker (外放)
   * while keeping HarmonyOS hardware AEC/NS/AGC fully active.
   */
  private async enableLoudspeakerRoute(): Promise<void> {
    if (this.speakerRouted) {
      return;
    }
    try {
      const audioMgr = audio.getAudioManager();
      const sessionMgr = audioMgr.getSessionManager();
      sessionMgr.setAudioSessionScene(audio.AudioSessionScene.AUDIO_SESSION_SCENE_VOICE_COMMUNICATION);
      await sessionMgr.activateAudioSession({
        concurrencyMode: audio.AudioConcurrencyMode.CONCURRENCY_DEFAULT
      });
      await sessionMgr.setDefaultOutputDevice(audio.DeviceType.SPEAKER);
      this.speakerRouted = true;
      this.log(`AudioSession speaker active=${sessionMgr.getDefaultOutputDevice()}`);
    } catch (error) {
      const err = error as BusinessError;
      this.log(`AudioSession speaker route fallback: ${err.code ?? ''} ${err.message}`);
    }
    try {
      const routingMgr = audio.getAudioManager().getRoutingManager();
      await routingMgr.setCommunicationDevice(audio.CommunicationDeviceType.SPEAKER, true);
      this.log('RoutingManager setCommunicationDevice(SPEAKER, true) ok');
    } catch (error) {
      const err = error as BusinessError;
      this.log(`RoutingManager fallback ignored: ${err.code ?? ''} ${err.message}`);
    }
  }

  private async restoreAudioRoute(): Promise<void> {
    if (!this.speakerRouted) {
      return;
    }
    this.speakerRouted = false;
    try {
      const sessionMgr = audio.getAudioManager().getSessionManager();
      await sessionMgr.setDefaultOutputDevice(audio.DeviceType.DEFAULT);
      await sessionMgr.deactivateAudioSession();
    } catch (_) {
    }
    try {
      const routingMgr = audio.getAudioManager().getRoutingManager();
      await routingMgr.setCommunicationDevice(audio.CommunicationDeviceType.SPEAKER, false);
    } catch (_) {
    }
  }

  private async ensureRenderer(): Promise<audio.AudioRenderer> {
    if (this.renderer) {
      return this.renderer;
    }
    const renderer = await audio.createAudioRenderer({
      streamInfo: {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_24000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      },
      rendererInfo: {
        usage: audio.StreamUsage.STREAM_USAGE_VOICE_COMMUNICATION,
        rendererFlags: 0
      }
    });
    this.renderer = renderer;
    return renderer;
  }

  private async startCapturer(): Promise<void> {
    const capturer = await audio.createAudioCapturer({
      streamInfo: {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      },
      capturerInfo: {
        source: audio.SourceType.SOURCE_TYPE_VOICE_COMMUNICATION,
        capturerFlags: 0
      }
    });
    this.capturer = capturer;
    capturer.on('readData', (buf: ArrayBuffer) => {
      this.onMicData(buf);
    });
    await capturer.start();
  }

  private handleAsrJsonText(jsonText: string): void {
    const parsed = parseAsrResult(jsonText);
    if (parsed.text.length === 0 && parsed.utteranceText.length === 0) {
      return;
    }
    const textNow = parsed.text.length > 0 ? parsed.text : parsed.utteranceText;
    if (textNow !== this.latestTranscript) {
      this.latestTranscript = textNow;
      this.lastTextChangeAt = Date.now();
      this.callbacks?.onPartialText(textNow);
    }

    // Primary neural endpointing from Volcengine Seed ASR 2.0 (definite utterance!)
    if (parsed.hasDefiniteUtterance && parsed.utteranceText.length > 0) {
      this.commitUtterance(parsed.utteranceText, 'definite');
      return;
    }

    // Fallback debounce if server stops revising partial text for 650 ms (snappier turn-taking)
    clearTimeout(this.endGraceTimer);
    const snapshot = textNow;
    this.endGraceTimer = setTimeout(() => {
      if (this.active && this.latestTranscript === snapshot && snapshot.length > 0) {
        this.commitUtterance(snapshot, 'idle');
      }
    }, 650);
  }

  private commitUtterance(text: string, source: string): void {
    clearTimeout(this.endGraceTimer);
    const finalText = text.trim();
    this.latestTranscript = '';
    this.lastTextChangeAt = 0;
    if (!this.active || finalText.length === 0 || finalText === this.lastEmittedTranscript) {
      return;
    }
    this.lastEmittedTranscript = finalText;
    this.log(`ASR commit(${source}): "${finalText}"`);
    this.callbacks?.onUtteranceReady(finalText);
    // Reset utterance tracking cleanly on a fresh WS so next turn starts with empty context
    // while avoiding closing before commit finishes.
    if (source === 'definite' || source === 'idle') {
      this.lastEmittedTranscript = '';
      this.openAsrSocket().catch(() => {
      });
    }
  }

  private scheduleAsrReconnect(delayMs: number): void {
    if (!this.active) {
      return;
    }
    clearTimeout(this.reconnectTimer);
    this.reconnectTimer = setTimeout(() => {
      if (this.active && !this.asrConnected) {
        this.openAsrSocket().catch(() => {
        });
      }
    }, delayMs);
  }

  private async openAsrSocket(): Promise<void> {
    this.closeAsrSocket();
    this.asrEpoch += 1;
    const myAsrEpoch = this.asrEpoch;
    const ws = webSocket.createWebSocket();
    this.asrSocket = ws;
    this.asrReady = false;
    this.asrConnected = false;
    this.latestTranscript = '';
    this.lastTextChangeAt = 0;

    ws.on('open', () => {
      if (myAsrEpoch !== this.asrEpoch) {
        return;
      }
      this.log('Volc ASR WS opened');
      this.asrConnected = true;
      const startBytes = this.encoder.encodeInto(buildAsrStartPayload('xiao-robot-phone'));
      const frame = encodeAsrFullClientRequest(startBytes);
      ws.send(frame.buffer).then(() => {
        if (myAsrEpoch === this.asrEpoch) {
          this.asrReady = true;
          this.flushPendingAudio();
        }
      }).catch((err: BusinessError) => {
        this.log(`ASR start frame failed: ${err.code ?? ''} ${err.message}`);
      });
    });

    ws.on('message', (err: BusinessError, value: string | ArrayBuffer) => {
      if (myAsrEpoch !== this.asrEpoch) {
        return;
      }
      if (err) {
        this.log(`ASR msg err: ${err.code ?? ''} ${err.message}`);
        return;
      }
      if (typeof value === 'string') {
        this.handleAsrJsonText(value);
        return;
      }
      const parsed = parseVolcAsrHeader(new Uint8Array(value));
      if (parsed.kind === 'error') {
        this.log(`ASR server error code=${parsed.errorCode ?? -1}`);
        // 45000081 is idle packet wait timeout; recover silently instead of alarming the user
        if (parsed.errorCode === 45000081) {
          this.scheduleAsrReconnect(200);
          return;
        }
        this.callbacks?.onError(`豆包 ASR 错误 (${parsed.errorCode ?? -1})`);
        return;
      }
      if (parsed.kind === 'result' && parsed.rawBytes && parsed.rawBytes.length > 0) {
        if (parsed.compressed) {
          this.log('ASR response is gzip-compressed; skipping raw decode');
          return;
        }
        const jsonText = this.decoder.decodeToString(parsed.rawBytes);
        this.handleAsrJsonText(jsonText);
      }
    });

    ws.on('close', () => {
      if (myAsrEpoch !== this.asrEpoch) {
        return;
      }
      this.log('Volc ASR WS closed');
      this.asrReady = false;
      this.asrConnected = false;
      this.scheduleAsrReconnect(250);
    });

    ws.on('error', (err: BusinessError) => {
      if (myAsrEpoch !== this.asrEpoch) {
        return;
      }
      this.log(`Volc ASR WS error: ${err.code ?? ''} ${err.message}`);
      this.asrReady = false;
      this.asrConnected = false;
      if (this.active) {
        this.scheduleAsrReconnect(600);
      }
    });

    const connectId = `xiao-${Date.now()}`;
    await ws.connect(VOLC_ASR_WS_URL, {
      header: {
        'X-Api-Key': this.apiKey,
        'X-Api-Resource-Id': VOLC_ASR_RESOURCE_ID,
        'X-Api-Connect-Id': connectId
      }
    });
  }

  private closeAsrSocket(): void {
    const ws = this.asrSocket;
    this.asrSocket = undefined;
    this.asrReady = false;
    this.asrConnected = false;
    if (ws) {
      ws.close().catch(() => {
      });
    }
  }

  private onMicData(buffer: ArrayBuffer): void {
    if (!this.active) {
      return;
    }
    const incoming = new Uint8Array(buffer);
    const merged = new Uint8Array(this.pcmBuffer.length + incoming.length);
    merged.set(this.pcmBuffer, 0);
    merged.set(incoming, this.pcmBuffer.length);

    let offset = 0;
    while (offset + CAPTURE_CHUNK_BYTES <= merged.length) {
      const chunk = merged.slice(offset, offset + CAPTURE_CHUNK_BYTES);
      offset += CAPTURE_CHUNK_BYTES;
      this.processMicChunk(chunk);
    }
    this.pcmBuffer = merged.slice(offset);
  }

  private sendOrQueueAudioChunk(chunk: Uint8Array): void {
    if (this.asrSocket && this.asrReady) {
      const audioFrame = encodeAsrAudioChunk(chunk, false);
      this.asrSocket.send(audioFrame.buffer).catch(() => {
      });
      return;
    }
    this.pendingChunks.push(chunk);
    if (this.pendingChunks.length > 30) {
      this.pendingChunks.shift();
    }
  }

  private flushPendingAudio(): void {
    if (!this.asrSocket || !this.asrReady || this.pendingChunks.length === 0) {
      return;
    }
    const queue = this.pendingChunks;
    this.pendingChunks = [];
    for (let i = 0; i < queue.length; i++) {
      const audioFrame = encodeAsrAudioChunk(queue[i], false);
      this.asrSocket.send(audioFrame.buffer).catch(() => {
      });
    }
  }

  private flushPreRoll(): void {
    if (this.preRollChunks.length === 0) {
      return;
    }
    const pre = this.preRollChunks;
    this.preRollChunks = [];
    for (let i = 0; i < pre.length; i++) {
      this.sendOrQueueAudioChunk(pre[i]);
    }
  }

  private processMicChunk(chunk: Uint8Array): void {
    // 1. CONTINUOUS STREAMING: always send mic PCM to Seed ASR 2.0 while live!
    //    - Eliminates 45000081 idle timeout
    //    - Prevents local energy VAD from chopping "停下" during motor noise / vibration
    //    - Lets Volcengine's neural endpointing (end_window_size=700, definite=true) decide utterance boundaries
    if (this.asrSocket && this.asrReady) {
      const audioFrame = encodeAsrAudioChunk(chunk, false);
      this.asrSocket.send(audioFrame.buffer).catch(() => {
      });
    } else if (!this.asrConnected) {
      this.scheduleAsrReconnect(100);
      this.sendOrQueueAudioChunk(chunk);
    } else {
      this.sendOrQueueAudioChunk(chunk);
    }

    // 2. LOCAL VAD: used strictly for fast TTS barge-in (with 650 ms grace after TTS starts
    //    so speakerphone transient + robot chassis rumble don't self-interrupt TTS!).
    if (this.speaking && Date.now() - this.ttsStartedAt > 650) {
      const ev = this.vad.processFrame(chunk, CAPTURE_CHUNK_MS, true);
      if (ev === 'barge_in') {
        this.log(`VAD barge-in! rms=${Math.round(this.vad.getLastRms())}`);
        this.stopSpeaking();
        this.callbacks?.onBargeIn();
      }
    }
  }

  public async speak(text: string, apiKeyOverride?: string, speakerOverride?: string): Promise<'ok' | 'cancelled' | 'error'> {
    const trimmed = text.trim();
    if (trimmed.length === 0) {
      return 'cancelled';
    }
    const key = (apiKeyOverride ?? this.apiKey).trim();
    const spk = (speakerOverride ?? this.speaker).trim() || VOLC_TTS_DEFAULT_SPEAKER;
    if (key.length === 0) {
      return 'error';
    }

    this.stopSpeaking();
    const myEpoch = this.ttsEpoch;
    this.ttsLineBuffer = '';

    let renderer: audio.AudioRenderer;
    try {
      await this.enableLoudspeakerRoute();
      renderer = await this.ensureRenderer();
      if (myEpoch !== this.ttsEpoch) {
        return 'cancelled';
      }
      await renderer.setVolume(1.0);
      await renderer.start();
    } catch (error) {
      const err = error as BusinessError;
      this.log(`AudioRenderer start failed: ${err.code ?? ''} ${err.message}`);
      return myEpoch !== this.ttsEpoch ? 'cancelled' : 'error';
    }

    const req = http.createHttp();
    this.ttsHttp = req;
    this.speaking = true;
    this.ttsStartedAt = Date.now();
    this.vad.reset();
    this.callbacks?.onSpeakingChange(true);
    let receivedAudio = false;

    const handleLines = (chunkText: string, flush: boolean): void => {
      if (myEpoch !== this.ttsEpoch) {
        return;
      }
      this.ttsLineBuffer += chunkText;
      const lines = this.ttsLineBuffer.split('\n');
      this.ttsLineBuffer = flush ? '' : (lines.pop() ?? '');
      for (let i = 0; i < lines.length; i++) {
        const item = parseTtsJsonLine(lines[i]);
        if (!item) {
          continue;
        }
        if (item.code !== 0 && item.code !== 20000000) {
          this.log(`Volc TTS line err code=${item.code} msg=${item.message}`);
          continue;
        }
        if (item.audioBase64.length > 0) {
          receivedAudio = true;
          try {
            const pcm = this.base64.decodeSync(item.audioBase64);
            const buf = pcm.buffer.slice(pcm.byteOffset, pcm.byteOffset + pcm.byteLength);
            this.ttsWriteChain = this.ttsWriteChain.then(async () => {
              if (myEpoch === this.ttsEpoch && this.renderer) {
                await this.renderer.write(buf);
              }
            }).catch(() => {
            });
          } catch (_) {
            // Skip bad base64 chunk.
          }
        }
      }
    };

    req.on('dataReceive', (data: ArrayBuffer) => {
      if (myEpoch !== this.ttsEpoch) {
        return;
      }
      const textChunk = this.decoder.decodeToString(new Uint8Array(data), { stream: true });
      handleLines(textChunk, false);
    });

    try {
      const code = await req.requestInStream(VOLC_TTS_HTTP_URL, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
          'X-Api-Key': key,
          'X-Api-Resource-Id': VOLC_TTS_RESOURCE_ID
        },
        extraData: buildTtsRequestBody(trimmed, spk),
        connectTimeout: 8000,
        readTimeout: 20000
      });
      handleLines('', true);
      await this.ttsWriteChain;
      this.log(`Volc TTS finished http=${code} hasAudio=${receivedAudio}`);
      if (myEpoch !== this.ttsEpoch) {
        return 'cancelled';
      }
      return code >= 200 && code < 300 && receivedAudio ? 'ok' : 'error';
    } catch (error) {
      if (myEpoch !== this.ttsEpoch) {
        return 'cancelled';
      }
      const err = error as BusinessError;
      this.log(`Volc TTS request failed: ${err.code ?? ''} ${err.message}`);
      return 'error';
    } finally {
      if (this.ttsHttp === req) {
        this.ttsHttp = undefined;
      }
      req.destroy();
      if (myEpoch === this.ttsEpoch) {
        this.speaking = false;
        this.callbacks?.onSpeakingChange(false);
        this.renderer?.stop().catch(() => {
        });
      }
    }
  }

  public stopSpeaking(): void {
    this.ttsEpoch += 1;
    const req = this.ttsHttp;
    this.ttsHttp = undefined;
    if (req) {
      try {
        req.destroy();
      } catch (_) {
      }
    }
    this.speaking = false;
    this.callbacks?.onSpeakingChange(false);
    this.ttsLineBuffer = '';
    this.ttsWriteChain = Promise.resolve();
    if (this.renderer) {
      this.renderer.flush().catch(() => {
      });
      this.renderer.stop().catch(() => {
      });
    }
  }

  public async stopLiveSession(): Promise<void> {
    this.active = false;
    this.asrEpoch += 1;
    clearTimeout(this.endGraceTimer);
    clearTimeout(this.reconnectTimer);
    this.preRollChunks = [];
    this.pendingChunks = [];
    this.stopSpeaking();
    this.closeAsrSocket();
    const cap = this.capturer;
    this.capturer = undefined;
    if (cap) {
      try {
        await cap.stop();
      } catch (_) {
      }
      try {
        await cap.release();
      } catch (_) {
      }
    }
    this.pcmBuffer = new Uint8Array(0);
    this.vad.reset();
    await this.restoreAudioRoute();
  }

  public shutdown(): void {
    this.stopLiveSession().catch(() => {
    });
    const r = this.renderer;
    this.renderer = undefined;
    if (r) {
      r.release().catch(() => {
      });
    }
    this.restoreAudioRoute().catch(() => {
    });
  }
}
