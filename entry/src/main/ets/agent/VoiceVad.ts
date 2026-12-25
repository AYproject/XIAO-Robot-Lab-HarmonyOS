/**
 * Lightweight adaptive energy VAD (pure TS) for hands-free dialogue & barge-in.
 * Designed to sit directly behind HarmonyOS hardware AEC (SOURCE_TYPE_VOICE_COMMUNICATION).
 */

export type VadEvent = 'none' | 'speech_start' | 'speech_end' | 'barge_in';

export interface VadOptions {
  minSpeechRms: number;
  bargeInMultiplier: number;
  noiseMultiplier: number;
  speechTriggerMs: number;
  silenceEndMs: number;
}

export function defaultVadOptions(): VadOptions {
  return {
    minSpeechRms: 680,
    bargeInMultiplier: 2.8,
    noiseMultiplier: 3.2,
    speechTriggerMs: 160,
    silenceEndMs: 850
  };
}

export function computePcm16Rms(pcmBytes: Uint8Array): number {
  const sampleCount = Math.floor(pcmBytes.length / 2);
  if (sampleCount <= 0) {
    return 0;
  }
  let sumSq = 0;
  for (let i = 0; i < sampleCount; i++) {
    const lo = pcmBytes[i * 2];
    const hi = pcmBytes[i * 2 + 1];
    let sample = (hi << 8) | lo;
    if (sample >= 0x8000) {
      sample -= 0x10000;
    }
    sumSq += sample * sample;
  }
  return Math.sqrt(sumSq / sampleCount);
}

export class AdaptiveVad {
  private opts: VadOptions;
  private noiseFloor: number = 140;
  private speaking: boolean = false;
  private voiceAccumMs: number = 0;
  private silenceAccumMs: number = 0;
  private lastRms: number = 0;

  constructor(opts: VadOptions = defaultVadOptions()) {
    this.opts = opts;
  }

  public reset(): void {
    this.speaking = false;
    this.voiceAccumMs = 0;
    this.silenceAccumMs = 0;
  }

  public isSpeaking(): boolean {
    return this.speaking;
  }

  public getLastRms(): number {
    return this.lastRms;
  }

  public processFrame(pcmBytes: Uint8Array, frameMs: number, ttsPlaying: boolean): VadEvent {
    const rms = computePcm16Rms(pcmBytes);
    this.lastRms = rms;
    const baseThreshold = Math.max(this.opts.minSpeechRms, this.noiseFloor * this.opts.noiseMultiplier);
    const activeThreshold = ttsPlaying ? baseThreshold * this.opts.bargeInMultiplier : baseThreshold;
    const isVoice = rms >= activeThreshold;

    if (!this.speaking) {
      if (isVoice) {
        this.voiceAccumMs += frameMs;
        if (this.voiceAccumMs >= (ttsPlaying ? this.opts.speechTriggerMs + 80 : this.opts.speechTriggerMs)) {
          this.speaking = true;
          this.voiceAccumMs = 0;
          this.silenceAccumMs = 0;
          return ttsPlaying ? 'barge_in' : 'speech_start';
        }
      } else {
        this.voiceAccumMs = 0;
        // Slowly adapt ambient noise floor when genuinely silent
        if (!ttsPlaying && rms < baseThreshold) {
          this.noiseFloor = this.noiseFloor * 0.94 + rms * 0.06;
          if (this.noiseFloor < 60) {
            this.noiseFloor = 60;
          }
        }
      }
      return 'none';
    }

    // Currently in active speech
    if (isVoice || rms >= baseThreshold * 0.72) {
      this.silenceAccumMs = 0;
    } else {
      this.silenceAccumMs += frameMs;
      if (this.silenceAccumMs >= this.opts.silenceEndMs) {
        this.speaking = false;
        this.silenceAccumMs = 0;
        return 'speech_end';
      }
    }
    return 'none';
  }
}
