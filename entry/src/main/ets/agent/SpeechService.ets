import { audio } from '@kit.AudioKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { speechRecognizer, textToSpeech } from '@kit.CoreSpeechKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const LOG_DOMAIN = 0xD001;
const LOG_TAG = 'XiaoRobotSpeech';
const CHUNK_BYTES = 1280;

export interface AsrCallbacks {
  onPartial: (text: string) => void;
  onFinal: (text: string) => void;
  onError: (message: string) => void;
}

export class SpeechService {
  private asrEngine?: speechRecognizer.SpeechRecognitionEngine;
  private ttsEngine?: textToSpeech.TextToSpeechEngine;
  private capturer?: audio.AudioCapturer;
  private pcmBuffer: Uint8Array = new Uint8Array(0);
  private sessionId: string = '';
  private listening: boolean = false;
  private ttsCounter: number = 0;

  private log(message: string): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, '%{public}s', message);
  }

  public isListening(): boolean {
    return this.listening;
  }

  private async ensureTts(): Promise<textToSpeech.TextToSpeechEngine | undefined> {
    if (this.ttsEngine) {
      return this.ttsEngine;
    }
    try {
      const engine = await textToSpeech.createEngine({
        language: 'zh-CN',
        person: 0,
        online: 1,
        extraParams: {
          style: 'interaction-broadcast',
          locate: 'CN',
          name: 'XiaoRobotTts'
        }
      });
      engine.setListener({
        onStart: (requestId: string) => {
          this.log(`TTS start ${requestId}`);
        },
        onComplete: (requestId: string) => {
          this.log(`TTS done ${requestId}`);
        },
        onStop: (requestId: string) => {
          this.log(`TTS stop ${requestId}`);
        },
        onError: (requestId: string, errorCode: number, errorMessage: string) => {
          this.log(`TTS err ${requestId}: ${errorCode} ${errorMessage}`);
        }
      });
      this.ttsEngine = engine;
      return engine;
    } catch (error) {
      const err = error as BusinessError;
      this.log(`TTS init failed: ${err.code ?? ''} ${err.message}`);
      return undefined;
    }
  }

  public async speak(text: string): Promise<void> {
    const trimmed = text.trim();
    if (trimmed.length === 0) {
      return;
    }
    const engine = await this.ensureTts();
    if (!engine) {
      return;
    }
    try {
      if (engine.isBusy()) {
        engine.stop();
      }
      this.ttsCounter += 1;
      engine.speak(trimmed, {
        requestId: `req${this.ttsCounter}`,
        extraParams: {
          style: 'interaction-broadcast',
          locate: 'CN',
          name: 'XiaoRobotTts'
        }
      });
    } catch (error) {
      const err = error as BusinessError;
      this.log(`TTS speak failed: ${err.code ?? ''} ${err.message}`);
    }
  }

  public stopSpeaking(): void {
    try {
      this.ttsEngine?.stop();
    } catch (_) {
      // Ignore stop errors when idle.
    }
  }

  private async ensureAsr(): Promise<speechRecognizer.SpeechRecognitionEngine> {
    if (this.asrEngine) {
      return this.asrEngine;
    }
    const engine = await speechRecognizer.createEngine({
      language: 'zh-CN',
      online: 1,
      extraParams: {
        locate: 'CN',
        recognizerMode: 'short'
      }
    });
    this.asrEngine = engine;
    return engine;
  }

  private appendAndFlushPcm(data: ArrayBuffer): void {
    if (!this.listening || !this.asrEngine) {
      return;
    }
    const incoming = new Uint8Array(data);
    const merged = new Uint8Array(this.pcmBuffer.length + incoming.length);
    merged.set(this.pcmBuffer, 0);
    merged.set(incoming, this.pcmBuffer.length);

    let offset = 0;
    while (offset + CHUNK_BYTES <= merged.length) {
      const slice = merged.slice(offset, offset + CHUNK_BYTES);
      try {
        this.asrEngine.writeAudio(this.sessionId, slice);
      } catch (error) {
        const err = error as BusinessError;
        this.log(`ASR writeAudio error: ${err.code ?? ''} ${err.message}`);
      }
      offset += CHUNK_BYTES;
    }
    this.pcmBuffer = merged.slice(offset);
  }

  public async startListening(callbacks: AsrCallbacks): Promise<void> {
    if (this.listening) {
      return;
    }
    this.stopSpeaking();
    let engine: speechRecognizer.SpeechRecognitionEngine;
    try {
      engine = await this.ensureAsr();
    } catch (error) {
      const err = error as BusinessError;
      callbacks.onError(`离线语音识别不可用 (${err.code ?? ''} ${err.message})`);
      return;
    }

    this.sessionId = `s${Date.now()}`;
    this.pcmBuffer = new Uint8Array(0);
    this.listening = true;

    let lastText = '';
    engine.setListener({
      onStart: () => {
        this.log('ASR started');
      },
      onEvent: () => {
      },
      onResult: (_sid: string, result: speechRecognizer.SpeechRecognitionResult) => {
        lastText = result.result;
        if (result.isFinal) {
          callbacks.onFinal(result.result);
        } else {
          callbacks.onPartial(result.result);
        }
      },
      onComplete: () => {
        this.log('ASR complete');
        if (lastText.length > 0) {
          callbacks.onFinal(lastText);
        }
      },
      onError: (_sid: string, errorCode: number, errorMessage: string) => {
        this.log(`ASR error: ${errorCode} ${errorMessage}`);
        this.listening = false;
        callbacks.onError(`识别失败 (${errorCode}) ${errorMessage}`);
      }
    });

    try {
      engine.startListening({
        sessionId: this.sessionId,
        audioInfo: {
          audioType: 'pcm',
          sampleRate: 16000,
          soundChannel: 1,
          sampleBit: 16
        }
      });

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
      capturer.on('readData', (buffer: ArrayBuffer) => {
        this.appendAndFlushPcm(buffer);
      });
      await capturer.start();
    } catch (error) {
      const err = error as BusinessError;
      this.listening = false;
      await this.stopListening();
      callbacks.onError(`启动麦克风失败 (${err.code ?? ''} ${err.message})`);
    }
  }

  public async stopListening(): Promise<void> {
    const wasListening = this.listening;
    this.listening = false;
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
    if (wasListening && this.asrEngine && this.sessionId.length > 0) {
      try {
        this.asrEngine.finish(this.sessionId);
      } catch (_) {
      }
    }
    this.pcmBuffer = new Uint8Array(0);
  }

  public shutdown(): void {
    this.listening = false;
    this.stopSpeaking();
    const cap = this.capturer;
    this.capturer = undefined;
    if (cap) {
      cap.release().catch(() => {
      });
    }
    try {
      this.asrEngine?.shutdown();
    } catch (_) {
    }
    this.asrEngine = undefined;
    try {
      this.ttsEngine?.shutdown();
    } catch (_) {
    }
    this.ttsEngine = undefined;
  }
}
