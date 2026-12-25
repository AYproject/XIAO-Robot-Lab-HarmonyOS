import { util } from '@kit.ArkTS';
import { audio } from '@kit.AudioKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { http, webSocket } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { RobotBodyState } from './AgentTypes';
import { isLocalStopPhrase } from './PlanParser';
import {
  SEEDREALTIME_FRAME_BYTES,
  SEEDREALTIME_WS_URL,
  SeedCallTracker,
  SeedFunctionCall,
  SeedToolResult,
  buildSeedAudioAppend,
  buildSeedCancelResponse,
  buildSeedFunctionOutputs,
  buildSeedImageAppend,
  buildSeedInstructions,
  buildSeedMute,
  buildSeedSessionClose,
  buildSeedSessionCreate,
  buildSeedSessionUpdate,
  buildSeedUnmute,
  parseSeedRealtimeEvent
} from './SeedRealtimeProtocol';

const LOG_DOMAIN = 0xD001;
const LOG_TAG = 'XiaoSeedRT';

export interface SeedRealtimeCallbacks {
  onSessionReady: (sessionId?: string) => void;
  onSpeakingChange: (speaking: boolean) => void;
  onBargeIn: () => void;
  onLocalStop: (reason: string) => void;
  onToolCalls: (calls: SeedFunctionCall[]) => Promise<SeedToolResult[]>;
  onStatus: (text: string) => void;
  onError: (message: string) => void;
}

/**
 * End-to-end full-duplex audio + video WebSocket client for Volcengine
 * Doubao-Seed-Realtime-1.0 (wss://openspeech.bytedance.com/api/v3/realtime).
 *
 * Reuses HarmonyOS hardware AEC/NS/AGC + loudspeaker communication routing
 * proven on Pura 70 Ultra, streams 16 kHz PCM in 20 ms / 640-byte packets,
 * streams upright 512px JPEG frames at <= 1 FPS, plays 24 kHz pcm_s16le,
 * flushes playback immediately on response.canceled, and executes flat tool calls.
 */
export class SeedRealtimeClient {
  private socket?: webSocket.WebSocket;
  private capturer?: audio.AudioCapturer;
  private renderer?: audio.AudioRenderer;
  private callbacks?: SeedRealtimeCallbacks;
  private base64: util.Base64Helper = new util.Base64Helper();
  private callTracker: SeedCallTracker = new SeedCallTracker();

  private active: boolean = false;
  private sessionReady: boolean = false;
  private speaking: boolean = false;
  private speakerRouted: boolean = false;
  private rendererStarted: boolean = false;
  private wsEpoch: number = 0;
  private playEpoch: number = 0;
  private voice: string = '';
  private sessionId?: string;
  private lastImageSentMs: number = 0;
  private frameSeq: number = 0;

  private micBuffer: Uint8Array = new Uint8Array(0);
  private writeChain: Promise<void> = Promise.resolve();
  private sendChain: Promise<void> = Promise.resolve();
  private lastStopTriggerAt: number = 0;

  private log(msg: string): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, '%{public}s', msg);
  }

  public isActive(): boolean {
    return this.active;
  }

  public isSessionReady(): boolean {
    return this.active && this.sessionReady;
  }

  private generateConnectId(): string {
    const a = Date.now().toString(16);
    const b = Math.floor(Math.random() * 0xFFFFFFFF).toString(16).padStart(8, '0');
    return `xiao-sr-${a}-${b}`;
  }

  public async start(
    apiKey: string,
    resourceId: string,
    voice: string,
    bodyState: RobotBodyState,
    callbacks: SeedRealtimeCallbacks
  ): Promise<boolean> {
    await this.stop();
    const key = apiKey.trim();
    if (key.length === 0) {
      callbacks.onError('请先填写 Seed-Realtime API Key');
      return false;
    }

    this.callbacks = callbacks;
    this.voice = voice.trim();
    this.active = true;
    this.sessionReady = false;
    this.speaking = false;
    this.micBuffer = new Uint8Array(0);
    this.lastImageSentMs = 0;
    this.callTracker.resetAll();

    try {
      await this.enableLoudspeakerRoute();
      await this.ensureRenderer();
      await this.openSocket(key, resourceId.trim(), bodyState);
      await this.startCapturer();
      callbacks.onStatus('正在连接 Seed-Realtime…');
      return true;
    } catch (error) {
      const err = error as BusinessError;
      this.log(`start failed: ${err.code ?? ''} ${err.message}`);
      await this.stop();
      callbacks.onError(`Seed-Realtime 启动失败 (${err.code ?? ''} ${err.message})`);
      return false;
    }
  }

  public updateInstructions(bodyState: RobotBodyState): void {
    if (!this.active || !this.sessionReady) {
      return;
    }
    this.enqueueSend(buildSeedSessionUpdate(this.voice, buildSeedInstructions(bodyState)));
  }

  public sendVideoFrameBase64(b64Jpeg: string): void {
    if (!this.active || !this.sessionReady || b64Jpeg.length === 0) {
      return;
    }
    const now = Date.now();
    // Stay strictly under the gateway 2 FPS ceiling (use 1 FPS).
    if (now - this.lastImageSentMs < 950) {
      return;
    }
    this.lastImageSentMs = now;
    this.frameSeq += 1;
    this.enqueueSend(buildSeedImageAppend(b64Jpeg, `f${this.frameSeq}`));
  }

  public cancelCurrentResponse(): void {
    if (!this.active || !this.sessionReady) {
      return;
    }
    this.flushPlayback();
    this.enqueueSend(buildSeedCancelResponse());
  }

  public setMuted(muted: boolean): void {
    if (!this.active || !this.sessionReady) {
      return;
    }
    this.enqueueSend(muted ? buildSeedMute() : buildSeedUnmute());
  }

  private enqueueSend(jsonText: string): void {
    const ws = this.socket;
    const myEpoch = this.wsEpoch;
    if (!ws || !this.active) {
      return;
    }
    this.sendChain = this.sendChain.then(async () => {
      if (!this.active || myEpoch !== this.wsEpoch || !this.socket) {
        return;
      }
      try {
        await this.socket.send(jsonText);
      } catch (error) {
        const err = error as BusinessError;
        this.log(`WS send err: ${err.code ?? ''} ${err.message}`);
      }
    });
  }

  private async openSocket(
    apiKey: string,
    resourceId: string,
    bodyState: RobotBodyState
  ): Promise<void> {
    this.wsEpoch += 1;
    const myEpoch = this.wsEpoch;
    const ws = webSocket.createWebSocket();
    this.socket = ws;

    ws.on('open', () => {
      if (myEpoch !== this.wsEpoch || !this.active) {
        return;
      }
      this.log('Seed-Realtime WS opened');
      const instructions = buildSeedInstructions(bodyState);
      const createJson = buildSeedSessionCreate(this.voice, instructions);
      this.enqueueSend(createJson);
    });

    ws.on('message', (err: BusinessError, value: string | ArrayBuffer) => {
      if (myEpoch !== this.wsEpoch || !this.active) {
        return;
      }
      if (err) {
        this.log(`WS msg err: ${err.code ?? ''} ${err.message}`);
        return;
      }
      if (typeof value === 'string') {
        this.handleServerJson(value, myEpoch);
      }
    });

    ws.on('close', (err: BusinessError, value: webSocket.CloseResult) => {
      if (myEpoch !== this.wsEpoch) {
        return;
      }
      this.log(`Seed-Realtime WS closed code=${value ? value.code : -1} reason=${value ? value.reason : ''}`);
      this.sessionReady = false;
      this.setSpeaking(false);
    });

    ws.on('error', (err: BusinessError) => {
      if (myEpoch !== this.wsEpoch) {
        return;
      }
      this.log(`Seed-Realtime WS error: ${err.code ?? ''} ${err.message} keyLen=${apiKey.length} resId=${resourceId || '<empty>'}`);
      if (!this.sessionReady) {
        this.probeHandshakeError(apiKey, resourceId, myEpoch);
      } else {
        this.callbacks?.onError(`Seed-Realtime 连接异常 (${err.code ?? ''} ${err.message})`);
      }
    });

    this.log(`connecting Seed-Realtime keyLen=${apiKey.length} resId=${resourceId || '<empty>'}`);
    const headers: Record<string, string> = {
      'X-Api-Key': apiKey
    };
    if (resourceId.length > 0) {
      headers['X-Api-Resource-Id'] = resourceId;
    }
    await ws.connect(SEEDREALTIME_WS_URL, { header: headers });
  }

  private async probeHandshakeError(apiKey: string, resourceId: string, myEpoch: number): Promise<void> {
    const httpUrl = SEEDREALTIME_WS_URL.replace(/^wss:\/\//, 'https://');
    const client = http.createHttp();
    try {
      const headers: Record<string, string> = {
        'X-Api-Key': apiKey
      };
      if (resourceId.length > 0) {
        headers['X-Api-Resource-Id'] = resourceId;
      }
      const res = await client.request(httpUrl, {
        method: http.RequestMethod.GET,
        header: headers,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 5000,
        readTimeout: 5000
      });
      if (myEpoch !== this.wsEpoch) {
        return;
      }
      const body = typeof res.result === 'string' ? res.result : String(res.result ?? '');
      this.log(`Seed-Realtime handshake probe http=${res.responseCode} body=${body.slice(0, 260)}`);
      this.callbacks?.onError(`Seed-Realtime 握手失败 HTTP ${res.responseCode}: ${body.slice(0, 140)}`);
    } catch (probeErr) {
      const pe = probeErr as BusinessError;
      this.log(`Seed-Realtime probe failed: ${pe.code ?? ''} ${pe.message}`);
      this.callbacks?.onError(`Seed-Realtime 握手失败 (WS 200)`);
    } finally {
      client.destroy();
    }
  }

  private setSpeaking(next: boolean): void {
    if (this.speaking === next) {
      return;
    }
    this.speaking = next;
    this.callbacks?.onSpeakingChange(next);
  }

  private handleServerJson(jsonText: string, myEpoch: number): void {
    const ev = parseSeedRealtimeEvent(jsonText);
    switch (ev.kind) {
      case 'session_created':
        this.sessionReady = true;
        this.sessionId = ev.sessionId;
        this.log(`session.created id=${ev.sessionId ?? ''}`);
        this.callbacks?.onSessionReady(ev.sessionId);
        this.callbacks?.onStatus('');
        break;
      case 'session_updated':
        this.log('session.updated');
        break;
      case 'response_created':
        this.callTracker.resetBuffers();
        this.setSpeaking(true);
        break;
      case 'response_canceled':
        this.log('response.canceled -> flush playback');
        this.flushPlayback();
        this.setSpeaking(false);
        this.callbacks?.onBargeIn();
        break;
      case 'response_done':
        this.setSpeaking(false);
        break;
      case 'asr_delta':
      case 'asr_completed':
        if (ev.text && ev.text.length > 0) {
          this.log(`ASR(${ev.kind}): ${ev.text}`);
          if (isLocalStopPhrase(ev.text)) {
            const now = Date.now();
            if (now - this.lastStopTriggerAt > 1200) {
              this.lastStopTriggerAt = now;
              this.flushPlayback();
              this.callbacks?.onLocalStop(`SeedRT停词: ${ev.text}`);
            }
          }
        }
        break;
      case 'output_audio_delta':
        if (ev.audioBase64 && ev.audioBase64.length > 0) {
          this.enqueueAudioBase64(ev.audioBase64);
        }
        break;
      case 'function_call_delta':
        if (ev.callId && ev.argsDelta) {
          this.callTracker.pushDelta(ev.callId, ev.argsDelta);
        }
        break;
      case 'function_call_done':
        if (ev.calls && ev.calls.length > 0) {
          const uniqueCalls = this.callTracker.takeUniqueCalls(ev.calls);
          if (uniqueCalls.length > 0) {
            this.log(`tool calls: ${uniqueCalls.map(c => c.name).join(',')}`);
            this.executeAndReplyTools(uniqueCalls, myEpoch);
          }
        }
        break;
      case 'error':
        this.log(`server error code=${ev.errorCode ?? -1} msg=${ev.errorMessage ?? ''}`);
        this.callbacks?.onError(`Seed-Realtime 错误 (${ev.errorCode ?? -1}): ${ev.errorMessage ?? ''}`);
        break;
      default:
        break;
    }
  }

  private async executeAndReplyTools(calls: SeedFunctionCall[], myEpoch: number): Promise<void> {
    if (!this.callbacks) {
      return;
    }
    try {
      const results = await this.callbacks.onToolCalls(calls);
      if (!this.active || myEpoch !== this.wsEpoch || results.length === 0) {
        return;
      }
      this.enqueueSend(buildSeedFunctionOutputs(results));
    } catch (error) {
      const err = error as BusinessError;
      this.log(`tool exec err: ${err.message}`);
    }
  }

  private onMicData(buf: ArrayBuffer): void {
    if (!this.active || !this.sessionReady || buf.byteLength === 0) {
      return;
    }
    const incoming = new Uint8Array(buf);
    const merged = new Uint8Array(this.micBuffer.length + incoming.length);
    merged.set(this.micBuffer, 0);
    merged.set(incoming, this.micBuffer.length);

    let offset = 0;
    while (offset + SEEDREALTIME_FRAME_BYTES <= merged.length) {
      const slice = merged.slice(offset, offset + SEEDREALTIME_FRAME_BYTES);
      const b64 = this.base64.encodeToStringSync(slice);
      this.enqueueSend(buildSeedAudioAppend(b64));
      offset += SEEDREALTIME_FRAME_BYTES;
    }
    this.micBuffer = merged.slice(offset);
  }

  private enqueueAudioBase64(b64: string): void {
    const myPlayEpoch = this.playEpoch;
    let decoded: Uint8Array;
    try {
      decoded = this.base64.decodeSync(b64);
    } catch (_) {
      return;
    }
    if (decoded.byteLength === 0) {
      return;
    }
    const alignedCopy = decoded.slice().buffer;
    this.writeChain = this.writeChain.then(async () => {
      if (!this.active || myPlayEpoch !== this.playEpoch) {
        return;
      }
      const r = await this.ensureRenderer();
      if (!this.active || myPlayEpoch !== this.playEpoch) {
        return;
      }
      if (!this.rendererStarted) {
        try {
          await r.start();
          await r.setVolume(1.0);
          this.rendererStarted = true;
        } catch (error) {
          const err = error as BusinessError;
          this.log(`renderer start err: ${err.code ?? ''} ${err.message}`);
          return;
        }
      }
      try {
        await r.write(alignedCopy);
      } catch (_) {
      }
    });
  }

  private flushPlayback(): void {
    this.playEpoch += 1;
    const r = this.renderer;
    if (!r || !this.rendererStarted) {
      return;
    }
    this.rendererStarted = false;
    try {
      r.flush().catch(() => {
      });
      r.stop().catch(() => {
      });
    } catch (_) {
    }
  }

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
      this.log(`AudioSession fallback: ${err.code ?? ''} ${err.message}`);
    }
    try {
      const routingMgr = audio.getAudioManager().getRoutingManager();
      await routingMgr.setCommunicationDevice(audio.CommunicationDeviceType.SPEAKER, true);
      this.log('RoutingManager SPEAKER ok');
    } catch (_) {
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

  public async stop(): Promise<void> {
    const wasActive = this.active;
    this.active = false;
    this.sessionReady = false;
    this.setSpeaking(false);
    this.flushPlayback();

    const ws = this.socket;
    this.socket = undefined;
    if (ws && wasActive) {
      try {
        await ws.send(buildSeedSessionClose());
      } catch (_) {
      }
    }
    this.wsEpoch += 1;
    if (ws) {
      try {
        await ws.close();
      } catch (_) {
      }
    }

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

    const ren = this.renderer;
    this.renderer = undefined;
    this.rendererStarted = false;
    if (ren) {
      try {
        await ren.release();
      } catch (_) {
      }
    }
    this.micBuffer = new Uint8Array(0);
    await this.restoreAudioRoute();
  }

  public shutdown(): void {
    this.stop().catch(() => {
    });
  }
}
