import { RobotCapabilities, RobotTelemetry } from '../robot/Protocol';
import { RobotSkillStep } from '../robot/SkillPlan';
import { AppLanguage } from '../theme/Tokens';

export type PlannerMode = 'local' | 'llm';
export type VoiceMode = 'local' | 'volc' | 'seedrealtime';
export type LlmMood =
  | 'happy'
  | 'excited'
  | 'shy'
  | 'curious'
  | 'proud'
  | 'playful'
  | 'calm'
  | 'sorry'
  | 'surprised';

export interface ChatTurn {
  role: 'user' | 'assistant';
  content: string;
}

export interface RobotBodyState {
  connected: boolean;
  busy: boolean;
  stopping: boolean;
  capabilities: RobotCapabilities;
  telemetry?: RobotTelemetry;
  lastOutcomeSummary?: string;
  cameraReady?: boolean;
  activeCameraFacing?: 'front' | 'back';
  imageAttached?: boolean;
  imageCount?: number;
  imageFacing?: 'front' | 'back';
  imageCaptureFailed?: boolean;
  liveSceneSummary?: string;
}

export interface LlmConfig {
  appLanguage: AppLanguage;
  mode: PlannerMode;
  baseUrl: string;
  model: string;
  apiKey: string;
  timeoutMs: number;
  voiceMode: VoiceMode;
  ttsSpeaker: string;
  seedRealtimeApiKey: string;
  seedRealtimeResourceId: string;
  seedRealtimeVoice: string;
}

export function defaultLlmConfig(): LlmConfig {
  return {
    appLanguage: 'zh',
    mode: 'local',
    baseUrl: 'https://api.openai.com/v1',
    model: 'gpt-4o-mini',
    apiKey: '',
    timeoutMs: 12000,
    voiceMode: 'volc',
    ttsSpeaker: 'zh_male_ruyayichen_uranus_bigtts',
    seedRealtimeApiKey: '',
    seedRealtimeResourceId: '',
    seedRealtimeVoice: 'zh_female_vv_jupiter_bigtts'
  };
}

export interface PlanResult {
  ok: boolean;
  source: 'local' | 'llm';
  isStopIntent?: boolean;
  mood?: LlmMood;
  reply?: string;
  steps: RobotSkillStep[];
  rawText?: string;
  error?: string;
}

export interface ExecutedStepSummary {
  description: string;
  completed: boolean;
  message: string;
  measuredMm?: number;
  measuredDeg?: number;
}
