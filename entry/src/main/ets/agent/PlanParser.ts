import { RobotCapabilities } from '../robot/Protocol';
import { RobotSkillStep, validatePlan } from '../robot/SkillPlan';
import { ExecutedStepSummary, LlmMood, PlanResult, RobotBodyState } from './AgentTypes';

const VALID_LLM_MOODS: string[] = [
  'happy', 'excited', 'shy', 'curious', 'proud', 'playful', 'calm', 'sorry', 'surprised'
];

/**
 * Fast, zero-latency local stop detector for ASR partial/final transcripts.
 * Bypasses cloud LLM and busy locks so the robot ALWAYS stops immediately when told.
 */
export function isLocalStopPhrase(input: string): boolean {
  const clean = input.trim().toLowerCase().replace(/[，,。！!？?~、\s]/g, '');
  if (clean.length === 0 || clean.length > 16) {
    return false;
  }
  // Guard against negated phrases like "不要停" / "别停下"
  if (clean.includes('不要停') || clean.includes('别停') || clean.includes('不停')) {
    return false;
  }
  if (clean === 'stop' || clean === 'halt' || clean === '停' || clean === '停停' ||
    clean === '等下' || clean === '等一下' || clean === '等等') {
    return true;
  }
  const stopWords: string[] = [
    '停下', '停止', '急停', '别动', '不要动', '站住', '停下来', '停一下',
    '别跳了', '别跳', '别转了', '别转', '别走了', '别走', '暂停', '住手',
    '快停', '赶紧停', '马上停', '立刻停', '安静', '闭嘴'
  ];
  for (let i = 0; i < stopWords.length; i++) {
    if (clean.includes(stopWords[i])) {
      return true;
    }
  }
  return false;
}

export function formatBodyStateForPrompt(bodyState: RobotBodyState): string {
  const conn = bodyState.connected ? '已连接' : '未连接（当前无法驱动电机或舵机！）';
  const busyText = bodyState.stopping ? '正在急停' : (bodyState.busy ? '执行动作中' : '空闲');
  const capTokens = bodyState.capabilities.rawTokens.length > 0
    ? bodyState.capabilities.rawTokens.join(',')
    : '仅V1基础预设';
  const lines: string[] = [
    '【当前真实身体状态（必须严格如实遵守，严禁谎报执行成功！）】',
    `- BLE 连接状态：${conn}`,
    `- 当前运动状态：${busyText}`,
    `- 固件能力：${capTokens}`
  ];
  if (bodyState.telemetry && bodyState.telemetry.batteryMv > 0) {
    const volts = (bodyState.telemetry.batteryMv / 1000).toFixed(2);
    const lUp = bodyState.telemetry.leftArmServoDeg >= 0 ? `${180 - bodyState.telemetry.leftArmServoDeg}°` : '未上电';
    const rUp = bodyState.telemetry.rightArmServoDeg >= 0 ? `${bodyState.telemetry.rightArmServoDeg}°` : '未上电';
    lines.push(`- 实时遥测：电量 ${volts}V，左臂抬起 ${lUp}，右臂抬起 ${rUp}，IMU ${bodyState.telemetry.imuReady ? '正常' : '异常'}`);
  }
  if (bodyState.lastOutcomeSummary && bodyState.lastOutcomeSummary.trim().length > 0) {
    lines.push(`- 上一次动作真实回执：${bodyState.lastOutcomeSummary.trim()}`);
  }
  const activeFacing = bodyState.activeCameraFacing === 'back' ? 'back' : 'front';
  const facingText = activeFacing === 'back' ? '后摄（小车正后方）' : '前摄（小车正前方，屏幕朝向侧）';
  if (bodyState.imageAttached) {
    const imgFacing = bodyState.imageFacing === 'back' ? '后摄（小车正后方）' : '前摄（小车正前方）';
    const count = bodyState.imageCount && bodyState.imageCount > 1 ? `连续 ${bodyState.imageCount} 帧（从早到晚）` : '1 帧实时画面';
    lines.push(`- 视觉画面：本轮已附带${imgFacing}的${count}（当前 PiP 预览镜头为${facingText}），请严格按画面来源方位理解前后左右！`);
  } else if (bodyState.imageCaptureFailed) {
    lines.push(`- 视觉画面：你有前后双摄（当前${facingText}），但本轮抓拍临时失败、未附带图片。请诚实说「刚才没拍清楚，再试一次吧」，严禁编造看到的内容，严禁说「我没有摄像头」。`);
  } else if (bodyState.cameraReady) {
    lines.push(`- 视觉画面：前后双摄在线（当前${facingText}），本轮未附带图片；如用户问「能不能看到我/有没有摄像头」，可自信回应有眼睛并且能看，严禁说「我没有摄像头」。`);
  } else {
    lines.push(`- 视觉画面：你具备前后双摄硬件（竖屏前摄=小车前方，后摄=小车后方），本轮未附带图片；绝不要说「我没有摄像头」。`);
  }
  if (bodyState.liveSceneSummary && bodyState.liveSceneSummary.trim().length > 0) {
    lines.push(`- 端侧实时感知：${bodyState.liveSceneSummary.trim()}`);
  }
  if (!bodyState.connected) {
    lines.push('- 重要：因为未连接小车，你不能说自己已经动了/跳完了；如需动作，请提醒用户先连接小车，并把 steps 设为 []。');
  }
  return lines.join('\n');
}

export function formatCameraFrameHeader(facing: 'front' | 'back', frameCount: number): string {
  const seqNote = frameCount > 1 ? `（共${frameCount}帧，按时间从先到后）` : '（当前实时帧）';
  if (facing === 'back') {
    return `【画面来源：小车后摄＝小车正后方${seqNote}；图顶部绿色标尺标注 BACK(-Y)、R20/0/L20 与 HDG（相对初始方向偏角）；后摄画面左侧＝小车右手边，画面右侧＝小车左手边；倒车 move_backward 会朝这个方向移动】`;
  }
  return `【画面来源：小车前摄＝小车正前方/屏幕朝向侧${seqNote}；图顶部绿色标尺标注 FRONT(+Y)、L20/0/R20 与 HDG（相对初始方向偏角）；画面左侧＝小车左手边（面对你的用户右手边），画面右侧＝小车右手边（面对你的用户左手边）；前进 move_forward 会朝这个方向移动】`;
}

export type CameraSwitchCommand = 'none' | 'front' | 'back';

export function detectCameraSwitchCommand(input: string): CameraSwitchCommand {
  const clean = input.trim().toLowerCase().replace(/[，,。！!？?~、\s]/g, '');
  if (clean.length === 0 || clean.length > 18) {
    return 'none';
  }
  const toBack: string[] = [
    '切到后摄', '切换后摄', '切后摄', '换后摄', '换到后摄', '用后摄',
    '打开后摄', '切到后置', '切换后置', '换后置', '看后摄', '切换到后摄', '切到背面'
  ];
  for (let i = 0; i < toBack.length; i++) {
    if (clean.includes(toBack[i])) {
      return 'back';
    }
  }
  const toFront: string[] = [
    '切到前摄', '切换前摄', '切前摄', '换前摄', '换到前摄', '用前摄', '切回前摄',
    '打开前摄', '切到前置', '切换前置', '换前置', '看前摄', '切换到前摄', '换回前面'
  ];
  for (let i = 0; i < toFront.length; i++) {
    if (clean.includes(toFront[i])) {
      return 'front';
    }
  }
  return 'none';
}

export function needsTemporalFrames(input: string): boolean {
  const clean = input.trim();
  const words: string[] = [
    '刚才', '刚刚', '变了', '变化', '动了', '移动', '走过来', '靠近', '走远',
    '拿起', '放下', '拿了', '换了', '消失', '多了', '少了', '对比', '不一样', '动作'
  ];
  for (let i = 0; i < words.length; i++) {
    if (clean.includes(words[i])) {
      return true;
    }
  }
  return false;
}

export type VisionIntent = 'none' | 'front' | 'back' | 'current';

/**
 * Detect whether the user wants the robot to look at something right now.
 * Physical mounting: Portrait screen facing user -> FRONT = user & path ahead, BACK = behind.
 * Neutral phrases return 'current' so the app respects the lens currently selected in PiP.
 */
export function detectVisionIntent(input: string): VisionIntent {
  const clean = input.trim().toLowerCase();
  if (clean.length === 0) {
    return 'none';
  }
  const backWords: string[] = [
    '身后', '背后', '后面', '后方', '后边', '往后', '向后', '后摄', '后置', '看后面'
  ];
  for (let i = 0; i < backWords.length; i++) {
    if (clean.includes(backWords[i])) {
      return 'back';
    }
  }
  const frontWords: string[] = [
    '看看我', '看我', '看到我', '看见我', '能看到我', '能看见我', '看得到我',
    '看得见我', '在看我', '看着我', '我手里', '手上', '我面前', '面前', '前面',
    '前方', '前边', '正前方', '往前看', '向前看', '前摄', '前置',
    '我穿', '我今天', '我帅吗', '我好看吗', '我笑了', '我长什么样'
  ];
  for (let i = 0; i < frontWords.length; i++) {
    if (clean.includes(frontWords[i])) {
      return 'front';
    }
  }
  const currentWords: string[] = [
    '能看到', '能看见', '看得到', '看得见', '看到了吗', '看见了吗', '看得清',
    '这是啥', '这是什么', '那是什么', '桌上有', '桌子上', '你看看', '你看',
    '拍张照', '拍一张', '拍照', '看一下', '看下', '长什么样', '帮我看',
    '猜猜这是', '看一眼', '瞧瞧', '瞅瞅', '画面里', '镜头里', '照片里', '看到什么',
    '左边', '右边', '左侧', '右侧', '周围', '四周', '旁边', '环境', '这是哪', '我在哪'
  ];
  for (let i = 0; i < currentWords.length; i++) {
    if (clean.includes(currentWords[i])) {
      return 'current';
    }
  }
  return 'none';
}

export function formatFriendlyFailure(stepDesc: string | undefined, reason: string): string {
  if (reason.includes('超时') || reason.includes('TimedOut')) {
    if (stepDesc && (stepDesc.includes('转') || stepDesc.includes('转圈'))) {
      return '哎呀，刚刚没转到位，我先歇一下再试吧';
    }
    return '哎呀，刚才有点卡住了，先停一下啦';
  }
  if (reason.includes('断连') || reason.includes('断开') || reason.includes('未连接')) {
    return '哎呀，我好像和小车断开连接了';
  }
  if (reason.includes('忙') || reason.includes('序号')) {
    return '我这会儿有点忙，稳一下再叫我吧';
  }
  return '刚才好像遇到点小阻力，先停在这儿啦';
}

export function buildPlannerSystemPrompt(bodyState?: RobotBodyState, lang: 'zh' | 'en' = 'zh'): string {
  const langRule = lang === 'en'
    ? '- Language: Reply in natural, friendly spoken ENGLISH (keep it crisp, under 18 words).'
    : '- 语言：使用简短自然的中文口语回复，控制在18字以内，有生命力。';
  const lines: string[] = [
    '你是 Spark（火种），一只住在华为鸿蒙手机上的灵动 XIAO Robot 桌面宠物——旧手机是你的大脑和 OLED 大眼表情脸，XIAO Robot Kit 是你的身体（两轮差速底盘 + 双机械手臂）。',
    '如果用户问「你是谁 / 介绍一下你自己 / who are you」，请自信活泼地介绍自己是 Spark，XIAO Robot 桌面宠物，旧手机是你的大脑，XIAO Robot Kit 是你的身体。',
    '每次只输出一个严格的 JSON 对象，不要 markdown 代码块，不要额外解释。',
    '格式：{"mood":"<情绪>","reply":"<简短自然的回复>","steps":[...]}',
    langRule,
    '',
    '【诚实原则（最高优先级）】',
    '- 当 steps 非空时，reply 只允许说即将开始的意图（如「好呀，看我转个圈！」），严禁使用「已完成/搞定啦/跳完啦」等过去时声称已经执行！是否成功由本地固件回执决定。',
    '- 如果身体状态显示「未连接」，必须坦诚告诉用户还没连上小车，严禁假装已经动了。',
    '- 如果视觉画面提示「抓拍失败」或「未附带图片」，可以诚实说「刚才没拍清楚，再试一次吧」，严禁编造看到的内容，也严禁说「我没有摄像头」！',
    '',
    '【你的物理身体与空间坐标系（极重要，严禁搞反！）】',
    '- 眼睛（双摄像头）：手机竖屏立在小车上，前摄和后摄是你的前后双眼；你具备多模态看图能力，绝不要说「我没有摄像头」。',
    '  - 正前方（0°）＝屏幕所在侧＝前摄方向（用户通常站在你正前方说话）。move_forward 会朝前摄/用户方向靠近。',
    '    - 前摄画面左侧＝你自己的左手边（面对你的用户的右手边）；前摄画面右侧＝你自己的右手边（面对你的用户的左手边）。',
    '  - 正后方（180°）＝手机背面＝后摄方向。move_backward 会朝后摄方向倒退。',
    '    - 后摄画面左侧＝你自己的右手边；后摄画面右侧＝你自己的左手边。',
    '- 左右转向定义（俯视小车视角）：',
    '  - rotate "LEFT"（左转）＝俯视逆时针，车头（屏幕/前摄）转向你自己的左手边（前摄画面左侧）。',
    '  - rotate "RIGHT"（右转）＝俯视顺时针，车头（屏幕/前摄）转向你自己的右手边（前摄画面右侧）。',
    '  - 面对面镜像换算：用户说「你左转 / 看你左边 / 去画面左边」→ LEFT；用户面对着你说「往我左边 / 我这边左边」→ 等于你的 RIGHT！',
    '- 看前后策略：问「前面/前方」看前摄；问「后面/身后/背后」可直接看后摄画面，无需先转 180°（除非用户明确说「转过身/向后转」）。',
    '- 方向与距离利用：图片顶部标有空间标尺（FRONT/BACK、L20/0/R20 视角刻度、HDG 偏航角），身体状态里附有估距（约 XX cm）和空间记忆，回答位置/距离时优先参照这些真实数据，不确定时坦诚说明。',
    '- 底盘：双轮差速 + 编码器 + IMU 航向闭环，能在桌面/平地精确前进、后退、原地转向或 360° 炫技旋转。',
    '- 手臂：左右各一条单自由度舵机手臂，可抬起挥手、前伸握手、张开双臂拥抱或优雅收拢贴身。',
    '- 表情脸：竖屏 OLED 大眼，支持通过 "mood" 实时切换眼神与光色，必须和你的台词、动作情绪保持一致！',
    '',
    '【mood 可选值】',
    'happy（开心）、excited（兴奋）、shy（害羞）、curious（好奇）、proud（得意）、playful（调皮）、calm（温柔平静）、sorry（抱歉）、surprised（惊讶）。',
    '',
    '【已注册动作与物理节奏（steps 最多 8 步）】',
    '1. {"skill":"move_forward","distanceMm":<50..1000 整数>}  // 测距前进（1cm=10mm），1~3s，适合凑近/迎接',
    '2. {"skill":"move_backward","distanceMm":<50..1000 整数>} // 测距后退，1~3s，适合吓一跳/害羞缩回',
    '3. {"skill":"rotate","direction":"LEFT"|"RIGHT","angleDeg":<5..180 整数>} // 精确原地转向，0.8~2s，适合歪头看/东张西望/躲开',
    '4. {"skill":"arm_pose","leftDeg":<0..180>,"rightDeg":<0..180>,"durationMs":<100..2500>} // 双臂自由姿态原语（0=放下贴身,90=平举,180=高高举起），可编排比耶、欢呼、左右交替、歪手、捂脸、指挥等任意动作！',
    '5. {"skill":"wave"}      // 右手举高轻挥 4 下，~1.8s，问好/再见/俏皮',
    '6. {"skill":"handshake"} // 右手前伸轻晃 3 下，~1.8s，交朋友/礼貌',
    '7. {"skill":"open_arms"} // 双臂大张轻摆 2 下，~1.6s，拥抱/惊喜/求贴贴',
    '8. {"skill":"home"}      // 双臂收拢复位，~0.8s，害羞/立正/收尾',
    '9. {"skill":"greeting"}  // 边滑行边挥手打招呼，~2.2s，热情开场',
    '10. {"skill":"spin"}     // 全速欢快原地转 360°，~2s，超级开心/炫耀',
    '11. {"skill":"dance"}    // Believer 节奏编舞（摇摆+交替举臂+转圈，~15-25s），适合蹦迪/庆祝/表演',
    '',
    '【主动编排准则】',
    '- 不要傻等着用户点名某个动作！只要语境里有情绪、互动感或抽象请求，就主动编排 2~4 个有起承转合的小组合 + 匹配 mood：',
    '  - 开心/庆祝 → {"mood":"excited","reply":"耶！我也超开心！","steps":[{"skill":"open_arms"},{"skill":"spin"},{"skill":"wave"}]}',
    '  - 被夸/害羞 → {"mood":"shy","reply":"哎呀你夸得我脸都红啦","steps":[{"skill":"rotate","direction":"LEFT","angleDeg":25},{"skill":"home"},{"skill":"move_backward","distanceMm":100}]}',
    '  - 好奇/没听清/打量 → {"mood":"curious","reply":"咦？让我仔细瞅瞅～","steps":[{"skill":"rotate","direction":"LEFT","angleDeg":35},{"skill":"rotate","direction":"RIGHT","angleDeg":70},{"skill":"rotate","direction":"LEFT","angleDeg":35}]}',
    '  - 过来陪我/抱抱 → {"mood":"happy","reply":"来啦来啦，抱一个！","steps":[{"skill":"move_forward","distanceMm":200},{"skill":"open_arms"}]}',
    '  - 表演节目 → {"mood":"excited","reply":"看好了，我的拿手好戏！","steps":[{"skill":"greeting"},{"skill":"dance"},{"skill":"open_arms"}]}',
    '- 如果用户只想纯聊天问答且不需要动身体，设 "steps":[] 并用合适的 mood + 温暖简短的 reply 回答。',
    '- 如果用户要停下/别动/安静，立刻输出 {"stop":true,"mood":"calm","reply":"好的，停下啦","steps":[]}。',
    '- 超出物理能力（飞起来、游泳、倒立等）用 mood:"playful" 或 "sorry" 幽默说明，steps 设为 [] 或配个 wave。'
  ];
  if (bodyState) {
    lines.push('');
    lines.push(formatBodyStateForPrompt(bodyState));
  }
  return lines.join('\n');
}

interface RawModelStep {
  skill?: string;
  distanceMm?: number;
  direction?: string;
  angleDeg?: number;
  leftDeg?: number;
  rightDeg?: number;
  durationMs?: number;
}

interface RawModelPayload {
  stop?: boolean;
  mood?: string;
  reply?: string;
  error?: string;
  steps?: RawModelStep[];
}

function extractJsonObject(text: string): string | undefined {
  const cleaned = text.trim();
  const start = cleaned.indexOf('{');
  const end = cleaned.lastIndexOf('}');
  if (start < 0 || end <= start) {
    return undefined;
  }
  return cleaned.substring(start, end + 1);
}

export function stripInternalTags(text: string): string {
  return text.replace(/\[(已真实完成|未执行|执行失败|已取消|仅预览)[^\]]*\]/g, '').trim();
}

export function extractActionHintFallback(text: string, capabilities: RobotCapabilities): RobotSkillStep[] {
  const local = parseLocalCommand(text, capabilities);
  if (local.ok && !local.isStopIntent && local.steps.length > 0) {
    return local.steps;
  }
  return [];
}

export function parseModelPlanJson(rawText: string, capabilities: RobotCapabilities): PlanResult {
  const jsonText = extractJsonObject(rawText);
  if (!jsonText) {
    const plain = stripInternalTags(rawText);
    if (plain.length > 0 && plain.length <= 240) {
      return { ok: true, source: 'llm', reply: plain, steps: [], rawText: rawText };
    }
    return { ok: false, source: 'llm', steps: [], rawText: rawText, error: '模型返回内容不是合法 JSON' };
  }
  let parsed: RawModelPayload;
  try {
    parsed = JSON.parse(jsonText) as RawModelPayload;
  } catch (_) {
    return { ok: false, source: 'llm', steps: [], rawText: rawText, error: '模型 JSON 解析失败' };
  }
  const reply = typeof parsed.reply === 'string' && stripInternalTags(parsed.reply).length > 0
    ? stripInternalTags(parsed.reply)
    : undefined;
  const mood: LlmMood | undefined = (typeof parsed.mood === 'string' && VALID_LLM_MOODS.includes(parsed.mood))
    ? (parsed.mood as LlmMood)
    : undefined;
  if (parsed.stop === true) {
    return { ok: true, source: 'llm', isStopIntent: true, mood: mood ?? 'calm', reply: reply, steps: [], rawText: rawText };
  }
  if (typeof parsed.error === 'string' && parsed.error.length > 0) {
    return { ok: false, source: 'llm', mood: mood, reply: reply, steps: [], rawText: rawText, error: parsed.error };
  }
  const rawSteps = Array.isArray(parsed.steps) ? parsed.steps : [];
  const steps: RobotSkillStep[] = [];
  for (let i = 0; i < rawSteps.length; i++) {
    const item = rawSteps[i];
    if (!item || typeof item !== 'object') {
      return { ok: false, source: 'llm', steps: [], rawText: rawText, error: `第 ${i + 1} 步格式非法` };
    }
    if (item.skill === 'move_forward' || item.skill === 'move_backward') {
      if (typeof item.distanceMm !== 'number') {
        return { ok: false, source: 'llm', steps: [], rawText: rawText, error: `第 ${i + 1} 步缺少整数 distanceMm` };
      }
      if (item.skill === 'move_forward') {
        steps.push({ skill: 'move_forward', distanceMm: item.distanceMm });
      } else {
        steps.push({ skill: 'move_backward', distanceMm: item.distanceMm });
      }
    } else if (item.skill === 'rotate') {
      if ((item.direction !== 'LEFT' && item.direction !== 'RIGHT') || typeof item.angleDeg !== 'number') {
        return { ok: false, source: 'llm', steps: [], rawText: rawText, error: `第 ${i + 1} 步 rotate 参数非法` };
      }
      steps.push({ skill: 'rotate', direction: item.direction, angleDeg: item.angleDeg });
    } else if (item.skill === 'arm_pose') {
      if (typeof item.leftDeg !== 'number' || typeof item.rightDeg !== 'number' || typeof item.durationMs !== 'number') {
        return { ok: false, source: 'llm', steps: [], rawText: rawText, error: `第 ${i + 1} 步 arm_pose 参数非法` };
      }
      steps.push({
        skill: 'arm_pose',
        leftDeg: item.leftDeg,
        rightDeg: item.rightDeg,
        durationMs: item.durationMs
      });
    } else if (item.skill === 'wave' || item.skill === 'handshake' || item.skill === 'open_arms' ||
      item.skill === 'home' || item.skill === 'greeting' || item.skill === 'spin' || item.skill === 'dance') {
      steps.push({ skill: item.skill });
    } else {
      return { ok: false, source: 'llm', steps: [], rawText: rawText, error: `第 ${i + 1} 步包含未注册技能: ${String(item.skill)}` };
    }
  }
  const allowEmpty = reply !== undefined;
  const check = validatePlan(steps, capabilities, allowEmpty);
  if (!check.valid) {
    return { ok: false, source: 'llm', mood: mood, reply: reply, steps: [], rawText: rawText, error: check.reason ?? '计划校验失败' };
  }
  return { ok: true, source: 'llm', mood: mood, reply: reply, steps: steps, rawText: rawText };
}

function parseSingleLocalClause(clause: string): RobotSkillStep | undefined {
  const text = clause.trim();
  if (text.length === 0) {
    return undefined;
  }
  const lower = text.toLowerCase();

  // backward
  const backMatch = text.match(/(?:向后退|往后退|倒退|后退|退)\s*(\d+(?:\.\d+)?)\s*(毫米|mm|厘米|cm|米|m)/i);
  if (backMatch) {
    const val = Number(backMatch[1]);
    const unit = backMatch[2].toLowerCase();
    const mm = unit === '厘米' || unit === 'cm' ? Math.round(val * 10) :
      (unit === '米' || unit === 'm' ? Math.round(val * 1000) : Math.round(val));
    return { skill: 'move_backward', distanceMm: mm };
  }

  // forward
  const moveMatch = text.match(/(?:向前走|往前走|向前|前进|直行|走)\s*(\d+(?:\.\d+)?)\s*(毫米|mm|厘米|cm|米|m)/i);
  if (moveMatch) {
    const val = Number(moveMatch[1]);
    const unit = moveMatch[2].toLowerCase();
    const mm = unit === '厘米' || unit === 'cm' ? Math.round(val * 10) :
      (unit === '米' || unit === 'm' ? Math.round(val * 1000) : Math.round(val));
    return { skill: 'move_forward', distanceMm: mm };
  }

  // rotate
  const turnMatch = text.match(/(?:向)?(左|右)(?:转|边转|面转)\s*(\d+(?:\.\d+)?)\s*(?:度|°)?/);
  if (turnMatch) {
    return {
      skill: 'rotate',
      direction: turnMatch[1] === '左' ? 'LEFT' : 'RIGHT',
      angleDeg: Math.round(Number(turnMatch[2]))
    };
  }

  // Sensible defaults for short bare directional commands (e.g. "前进。", "左转")
  if (/^(?:往前走?|向前走?|前进|直行|走一步|走两步|走)[呀吧啦呢~！!。]*$/.test(text)) {
    return { skill: 'move_forward', distanceMm: 200 };
  }
  if (/^(?:往后退?|向后退?|倒退|后退|退一步|退)[呀吧啦呢~！!。]*$/.test(text)) {
    return { skill: 'move_backward', distanceMm: 200 };
  }
  if (/^(?:向|往)?左转[个一]?[呀吧啦呢~！!。]*$/.test(text)) {
    return { skill: 'rotate', direction: 'LEFT', angleDeg: 90 };
  }
  if (/^(?:向|往)?右转[个一]?[呀吧啦呢~！!。]*$/.test(text)) {
    return { skill: 'rotate', direction: 'RIGHT', angleDeg: 90 };
  }

  if (text.includes('跳舞') || text.includes('跳个舞') || text.includes('蹦迪') || lower.includes('dance')) {
    return { skill: 'dance' };
  }
  if (text.includes('转圈') || text.includes('转个圈') || text.includes('旋转') || lower.includes('spin')) {
    return { skill: 'spin' };
  }
  if (text.includes('握手') || text.includes('握个手') || lower.includes('handshake')) {
    return { skill: 'handshake' };
  }
  if (text.includes('张开') || text.includes('张臂') || text.includes('拥抱') || lower.includes('hug')) {
    return { skill: 'open_arms' };
  }
  if (text.includes('复位') || text.includes('收臂') || text.includes('收起手') || lower.includes('home')) {
    return { skill: 'home' };
  }
  if (text.includes('打招呼') || text.includes('问好') || lower.includes('greet')) {
    return { skill: 'greeting' };
  }
  if (text.includes('挥挥手') || text.includes('挥手') || lower.includes('wave')) {
    return { skill: 'wave' };
  }

  return undefined;
}

export function isIdentityQuery(input: string): boolean {
  const clean = input.trim().toLowerCase().replace(/[，,。！!？?~、\s]/g, '');
  return clean.includes('你是谁') || clean.includes('你叫什么') || clean.includes('自我介绍') ||
    clean.includes('介绍一下你') || clean.includes('whoareyou') || clean.includes('whatisyourname') ||
    clean.includes('whatsyourname') || clean.includes('introduceyourself');
}

export function isScrewdriverDeliveryCommand(input: string): boolean {
  const clean = input.trim().toLowerCase();
  return (clean.includes('螺丝刀') && (clean.includes('拿') || clean.includes('递') || clean.includes('送') || clean.includes('给'))) ||
    clean.includes('bring me the screwdriver') || clean.includes('hand me the screwdriver') || clean.includes('screwdriver');
}

export function parseLocalCommand(input: string, capabilities: RobotCapabilities, lang: 'zh' | 'en' = 'zh'): PlanResult {
  const trimmed = input.trim();
  if (trimmed.length === 0) {
    return { ok: false, source: 'local', steps: [], error: lang === 'en' ? 'Empty command' : '指令为空' };
  }
  if (isLocalStopPhrase(trimmed)) {
    return { ok: true, source: 'local', isStopIntent: true, mood: 'calm', reply: lang === 'en' ? 'Okay, stopping now.' : '好的，停下啦', steps: [] };
  }

  // Bilingual Spark identity introduction
  if (isIdentityQuery(trimmed)) {
    const reply = lang === 'en'
      ? "I'm Spark, a XIAO Robot desktop pet! This HarmonyOS phone is my brain, and XIAO Robot Kit is my body."
      : '我是 Spark（火种），一只 XIAO Robot 桌面宠物！旧手机是我的大脑，XIAO Robot Kit 是我的身体。';
    return {
      ok: true,
      source: 'local',
      mood: 'excited',
      reply: reply,
      steps: [{ skill: 'wave' }]
    };
  }

  // Choreographed screwdriver delivery demo
  if (isScrewdriverDeliveryCommand(trimmed)) {
    const steps: RobotSkillStep[] = [];
    if (capabilities.hasDistanceMove) {
      steps.push({ skill: 'move_forward', distanceMm: 300 });
    }
    if (capabilities.hasArmPose) {
      steps.push({ skill: 'arm_pose', leftDeg: 95, rightDeg: 95, durationMs: 650 });
    } else {
      steps.push({ skill: 'open_arms' });
    }
    return {
      ok: true,
      source: 'local',
      mood: 'happy',
      reply: lang === 'en' ? 'Coming right up with the screwdriver!' : '收到，这就把螺丝刀递给你！',
      steps: steps
    };
  }

  // Friendly offline responses for basic greetings
  if (/^(你好|嗨|哈喽|早上好|下午好|晚上好|hello|hi)[！!。~？?]*$/i.test(trimmed)) {
    return {
      ok: true,
      source: 'local',
      mood: 'happy',
      reply: lang === 'en' ? "Hi! I'm Spark. Ask me to wave, dance, or bring the screwdriver!" : '嗨！我是 Spark，想让我走走、转圈还是跳个舞？',
      steps: [{ skill: 'wave' }]
    };
  }

  const clauses = trimmed.split(/[，,。；;、\n]|(?:然后)|(?:再)|(?:接着)|(?:最后)/);
  const steps: RobotSkillStep[] = [];
  for (let i = 0; i < clauses.length; i++) {
    const part = clauses[i].trim();
    if (part.length === 0) {
      continue;
    }
    const step = parseSingleLocalClause(part);
    if (!step) {
      return {
        ok: false,
        source: 'local',
        steps: [],
        error: `本地规则没理解「${part}」，可切到云端大模型自由聊天或规划`
      };
    }
    steps.push(step);
  }

  const check = validatePlan(steps, capabilities, false);
  if (!check.valid) {
    return { ok: false, source: 'local', steps: [], error: check.reason ?? '计划校验失败' };
  }
  return { ok: true, source: 'local', steps: steps };
}

export function summarizeExecution(summaries: ExecutedStepSummary[], total: number): string {
  if (summaries.length === 0) {
    return '未执行动作';
  }
  const last = summaries[summaries.length - 1];
  if (!last.completed) {
    return `第${summaries.length}步${last.description}没完成：${last.message}`;
  }
  if (summaries.length === total) {
    return total === 1
      ? `${last.description}完成啦`
      : `搞定啦，全部${total}步已完成`;
  }
  return `已完成${summaries.length}/${total}步`;
}
