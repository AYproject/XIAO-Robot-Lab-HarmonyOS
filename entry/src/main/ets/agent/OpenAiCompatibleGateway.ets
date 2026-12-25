import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { RobotCapabilities } from '../robot/Protocol';
import { AppLanguage } from '../theme/Tokens';
import { ChatTurn, LlmConfig, PlannerMode, PlanResult, RobotBodyState, VoiceMode, defaultLlmConfig } from './AgentTypes';
import { buildPlannerSystemPrompt, formatCameraFrameHeader, parseModelPlanJson } from './PlanParser';

const LOG_DOMAIN = 0xD001;
const LOG_TAG = 'XiaoLLM';

const PREFS_NAME = 'xiao_robot_llm_config';
const KEY_APP_LANG = 'app_language';
const KEY_MODE = 'mode';
const KEY_BASE_URL = 'base_url';
const KEY_MODEL = 'model';
const KEY_API_KEY = 'api_key';
const KEY_VOICE_MODE = 'voice_mode';
const KEY_TTS_SPEAKER = 'tts_speaker';
const KEY_SEED_RT_API_KEY = 'seed_rt_api_key';
const KEY_SEED_RT_RESOURCE_ID = 'seed_rt_resource_id';
const KEY_SEED_RT_VOICE = 'seed_rt_voice';

interface ContentTextPart {
  type: 'text';
  text: string;
}

interface ContentImageUrl {
  url: string;
}

interface ContentImagePart {
  type: 'image_url';
  image_url: ContentImageUrl;
}

type MessageContent = string | Array<ContentTextPart | ContentImagePart>;

interface ChatMessage {
  role: string;
  content: MessageContent;
}

interface ChatResponseFormat {
  type: string;
}

interface ChatRequest {
  model: string;
  temperature: number;
  response_format?: ChatResponseFormat;
  messages: ChatMessage[];
}

interface ChatChoiceMessage {
  content?: string;
}

interface ChatChoice {
  message?: ChatChoiceMessage;
}

interface ChatResponse {
  choices?: ChatChoice[];
  error?: ChatErrorBody;
}

interface ChatErrorBody {
  message?: string;
}

export async function loadLlmConfig(context: common.UIAbilityContext): Promise<LlmConfig> {
  const defaults = defaultLlmConfig();
  try {
    const store = await preferences.getPreferences(context, PREFS_NAME);
    const langRaw = (await store.get(KEY_APP_LANG, defaults.appLanguage)) as string;
    const appLanguage: AppLanguage = langRaw === 'en' ? 'en' : 'zh';
    const modeRaw = (await store.get(KEY_MODE, defaults.mode)) as string;
    const mode: PlannerMode = modeRaw === 'llm' ? 'llm' : 'local';
    const baseUrl = (await store.get(KEY_BASE_URL, defaults.baseUrl)) as string;
    const model = (await store.get(KEY_MODEL, defaults.model)) as string;
    const apiKey = (await store.get(KEY_API_KEY, defaults.apiKey)) as string;
    const voiceRaw = (await store.get(KEY_VOICE_MODE, defaults.voiceMode)) as string;
    const voiceMode: VoiceMode = voiceRaw === 'local'
      ? 'local'
      : (voiceRaw === 'seedrealtime' ? 'seedrealtime' : 'volc');
    const ttsSpeaker = (await store.get(KEY_TTS_SPEAKER, defaults.ttsSpeaker)) as string;
    const seedRealtimeApiKey = (await store.get(KEY_SEED_RT_API_KEY, defaults.seedRealtimeApiKey)) as string;
    const seedRealtimeResourceId = (await store.get(KEY_SEED_RT_RESOURCE_ID, defaults.seedRealtimeResourceId)) as string;
    const seedRealtimeVoice = (await store.get(KEY_SEED_RT_VOICE, defaults.seedRealtimeVoice)) as string;
    return {
      appLanguage: appLanguage,
      mode: mode,
      baseUrl: baseUrl.trim().length > 0 ? baseUrl.trim() : defaults.baseUrl,
      model: model.trim().length > 0 ? model.trim() : defaults.model,
      apiKey: apiKey.trim(),
      timeoutMs: defaults.timeoutMs,
      voiceMode: voiceMode,
      ttsSpeaker: ttsSpeaker.trim().length > 0 ? ttsSpeaker.trim() : defaults.ttsSpeaker,
      seedRealtimeApiKey: seedRealtimeApiKey.trim(),
      seedRealtimeResourceId: seedRealtimeResourceId.trim(),
      seedRealtimeVoice: seedRealtimeVoice.trim().length > 0 ? seedRealtimeVoice.trim() : defaults.seedRealtimeVoice
    };
  } catch (_) {
    return defaults;
  }
}

export async function saveLlmConfig(context: common.UIAbilityContext, config: LlmConfig): Promise<void> {
  const store = await preferences.getPreferences(context, PREFS_NAME);
  await store.put(KEY_APP_LANG, config.appLanguage);
  await store.put(KEY_MODE, config.mode);
  await store.put(KEY_BASE_URL, config.baseUrl.trim());
  await store.put(KEY_MODEL, config.model.trim());
  await store.put(KEY_API_KEY, config.apiKey.trim());
  await store.put(KEY_VOICE_MODE, config.voiceMode);
  await store.put(KEY_TTS_SPEAKER, config.ttsSpeaker.trim());
  await store.put(KEY_SEED_RT_API_KEY, config.seedRealtimeApiKey.trim());
  await store.put(KEY_SEED_RT_RESOURCE_ID, config.seedRealtimeResourceId.trim());
  await store.put(KEY_SEED_RT_VOICE, config.seedRealtimeVoice.trim());
  await store.flush();
}

function buildCompletionsUrl(baseUrl: string): string {
  const normalized = baseUrl.trim().replace(/\/+$/, '');
  if (normalized.endsWith('/chat/completions')) {
    return normalized;
  }
  return `${normalized}/chat/completions`;
}

export async function planWithOpenAiGateway(
  config: LlmConfig,
  userText: string,
  capabilities: RobotCapabilities,
  history: ChatTurn[] = [],
  bodyState?: RobotBodyState,
  imageDataUrls?: string[]
): Promise<PlanResult> {
  if (config.baseUrl.trim().length === 0 || config.model.trim().length === 0) {
    return { ok: false, source: 'llm', steps: [], error: '请先填写 LLM Base URL 和 Model' };
  }
  if (config.apiKey.trim().length === 0) {
    return { ok: false, source: 'llm', steps: [], error: '请先填写本地 API Key（或切回本地规则模式）' };
  }

  const messages: ChatMessage[] = [{ role: 'system', content: buildPlannerSystemPrompt(bodyState, config.appLanguage) }];
  const recent = history.slice(Math.max(0, history.length - 6));
  for (let i = 0; i < recent.length; i++) {
    messages.push({ role: recent[i].role, content: recent[i].content });
  }
  const imgs = imageDataUrls ? imageDataUrls.filter(u => u.length > 0) : [];
  if (imgs.length > 0) {
    const imgFacing: 'front' | 'back' = bodyState?.imageFacing === 'back' ? 'back' : 'front';
    const header = formatCameraFrameHeader(imgFacing, imgs.length);
    const parts: Array<ContentTextPart | ContentImagePart> = [
      { type: 'text', text: `${header}\n用户说：${userText.trim()}` }
    ];
    for (let i = 0; i < imgs.length; i++) {
      parts.push({ type: 'image_url', image_url: { url: imgs[i] } });
    }
    messages.push({ role: 'user', content: parts });
  } else {
    messages.push({ role: 'user', content: userText.trim() });
  }

  const url = buildCompletionsUrl(config.baseUrl);
  const effectiveTimeoutMs = imgs.length > 0
    ? Math.max(config.timeoutMs, 20000)
    : config.timeoutMs;
  const bodyObj: ChatRequest = {
    model: config.model.trim(),
    temperature: 0.45,
    response_format: { type: 'json_object' },
    messages: messages
  };
  const totalImgChars = imgs.reduce((sum, u) => sum + u.length, 0);
  hilog.info(
    LOG_DOMAIN,
    LOG_TAG,
    'req model=%{public}s images=%{public}d imgChars=%{public}d turns=%{public}d',
    bodyObj.model,
    imgs.length,
    totalImgChars,
    recent.length
  );

  const sendOnce = async (reqBody: ChatRequest): Promise<http.HttpResponse> => {
    const client = http.createHttp();
    try {
      return await client.request(url, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
          'Authorization': `Bearer ${config.apiKey.trim()}`
        },
        extraData: JSON.stringify(reqBody),
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: effectiveTimeoutMs,
        readTimeout: effectiveTimeoutMs
      });
    } finally {
      client.destroy();
    }
  };

  try {
    let response = await sendOnce(bodyObj);
    // Fallback cleanly if a custom OpenAI-compatible provider rejects response_format
    if (response.responseCode === 400 || response.responseCode === 422) {
      const firstBody = typeof response.result === 'string'
        ? response.result
        : String(response.result ?? '');
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'http=%{public}d retry w/o response_format body=%{public}s',
        response.responseCode, firstBody.slice(0, 260));
      const retryBody: ChatRequest = {
        model: bodyObj.model,
        temperature: bodyObj.temperature,
        messages: bodyObj.messages
      };
      response = await sendOnce(retryBody);
    }

    const rawBody = typeof response.result === 'string'
      ? response.result
      : String(response.result ?? '');

    if (response.responseCode < 200 || response.responseCode >= 300) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'http=%{public}d fail body=%{public}s',
        response.responseCode, rawBody.slice(0, 260));
      return {
        ok: false,
        source: 'llm',
        steps: [],
        rawText: rawBody,
        error: `LLM HTTP ${response.responseCode}`
      };
    }

    let payload: ChatResponse;
    try {
      payload = JSON.parse(rawBody) as ChatResponse;
    } catch (_) {
      return { ok: false, source: 'llm', steps: [], rawText: rawBody, error: 'LLM 响应非合法 JSON' };
    }

    const content = payload.choices && payload.choices.length > 0 && payload.choices[0].message
      ? (payload.choices[0].message?.content ?? '')
      : '';
    if (content.length === 0) {
      const apiErr = payload.error?.message ?? 'LLM 返回空内容';
      return { ok: false, source: 'llm', steps: [], rawText: rawBody, error: apiErr };
    }
    const parsed = parseModelPlanJson(content, capabilities);
    hilog.info(LOG_DOMAIN, LOG_TAG, 'ok=%{public}s steps=%{public}d images=%{public}d content=%{public}s',
      String(parsed.ok), parsed.steps.length, imgs.length, content.slice(0, 140));
    return parsed;
  } catch (error) {
    const err = error as BusinessError;
    return {
      ok: false,
      source: 'llm',
      steps: [],
      error: `LLM 请求失败: ${err.code ?? ''} ${err.message}`.trim()
    };
  }
}

/**
 * Lightweight single-frame multimodal JSON query for closed-loop visual search.
 * Reuses the existing locally stored OpenAI-compatible config and API Key.
 */
export async function askVisionJson(
  config: LlmConfig,
  systemPrompt: string,
  userPrompt: string,
  imageDataUrl: string,
  tag: string = 'vision_json'
): Promise<string | undefined> {
  if (config.baseUrl.trim().length === 0 || config.model.trim().length === 0 ||
    config.apiKey.trim().length === 0 || imageDataUrl.length === 0) {
    return undefined;
  }
  const messages: ChatMessage[] = [
    { role: 'system', content: systemPrompt },
    {
      role: 'user',
      content: [
        { type: 'text', text: userPrompt },
        { type: 'image_url', image_url: { url: imageDataUrl } }
      ]
    }
  ];
  const url = buildCompletionsUrl(config.baseUrl);
  const timeoutMs = Math.max(config.timeoutMs, 15000);
  const bodyObj: ChatRequest = {
    model: config.model.trim(),
    temperature: 0.2,
    response_format: { type: 'json_object' },
    messages: messages
  };
  hilog.info(LOG_DOMAIN, LOG_TAG, 'tag=%{public}s req model=%{public}s imgChars=%{public}d',
    tag, bodyObj.model, imageDataUrl.length);

  const sendOnce = async (reqBody: ChatRequest): Promise<http.HttpResponse> => {
    const client = http.createHttp();
    try {
      return await client.request(url, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
          'Authorization': `Bearer ${config.apiKey.trim()}`
        },
        extraData: JSON.stringify(reqBody),
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: timeoutMs,
        readTimeout: timeoutMs
      });
    } finally {
      client.destroy();
    }
  };

  try {
    let response = await sendOnce(bodyObj);
    if (response.responseCode === 400 || response.responseCode === 422) {
      const retryBody: ChatRequest = {
        model: bodyObj.model,
        temperature: bodyObj.temperature,
        messages: bodyObj.messages
      };
      response = await sendOnce(retryBody);
    }
    const rawBody = typeof response.result === 'string' ? response.result : String(response.result ?? '');
    if (response.responseCode < 200 || response.responseCode >= 300) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'tag=%{public}s http=%{public}d body=%{public}s',
        tag, response.responseCode, rawBody.slice(0, 220));
      return undefined;
    }
    const payload = JSON.parse(rawBody) as ChatResponse;
    const content = payload.choices && payload.choices.length > 0 && payload.choices[0].message
      ? (payload.choices[0].message?.content ?? '')
      : '';
    hilog.info(LOG_DOMAIN, LOG_TAG, 'tag=%{public}s content=%{public}s', tag, content.slice(0, 140));
    return content.length > 0 ? content : undefined;
  } catch (error) {
    const err = error as BusinessError;
    hilog.error(LOG_DOMAIN, LOG_TAG, 'tag=%{public}s err=%{public}s %{public}s',
      tag, String(err.code ?? ''), err.message ?? '');
    return undefined;
  }
}
