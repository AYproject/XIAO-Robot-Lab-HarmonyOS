export type SearchPosition = 'left' | 'center' | 'right';

export interface SearchVerdict {
  found: boolean;
  position: SearchPosition;
  confidence: number;
  note: string;
}

const NON_OBJECT_TARGETS: string[] = [
  '话题', '乐子', '理由', '借口', '机会', '感觉', '工作', '灵感', '时间', '朋友', '麻烦', '事'
];

/**
 * Extract the physical object target from a natural Chinese visual-search command.
 * Examples:
 *   "帮我找一下水杯" -> "水杯"
 *   "找找我的钥匙"   -> "钥匙"
 *   "水杯在哪儿"     -> "水杯"
 *   "跳个舞吧"       -> undefined
 */
export function detectSearchTarget(input: string): string | undefined {
  const clean = input.trim().replace(/[，,。！!？?~、；;]/g, ' ').replace(/\s+/g, ' ').trim();
  if (clean.length === 0 || clean.length > 36) {
    return undefined;
  }

  let candidate: string | undefined;
  const verbMatch = clean.match(/(?:帮我找|替我找|给我找|去找|找一下|找找|找一找|寻找|搜一下|搜索)\s*(?:一下|一找|个|下)?\s*(.+)$/);
  if (verbMatch && verbMatch[1]) {
    candidate = verbMatch[1];
  } else {
    const whereMatch = clean.match(/^(?:我的|那个|这儿的|桌上的)?(.{1,10}?)(?:在哪儿|在哪里|在哪|放哪了|放哪儿了|去哪了)/);
    if (whereMatch && whereMatch[1]) {
      candidate = whereMatch[1];
    }
  }

  if (!candidate) {
    return undefined;
  }

  let target = candidate
    .replace(/(?:在哪里|在哪儿|在哪|放哪了|放哪儿了|去哪了|吗|呢|呀|啊|吧|嘛|啦)+$/g, '')
    .replace(/^(?:一下|一找|我的|那个|这个|那只|这只|那把|这把|那瓶|这瓶|一只|一个|一条|台|下)+/g, '')
    .trim();

  if (target.length === 0 || target.length > 10) {
    return undefined;
  }
  for (let i = 0; i < NON_OBJECT_TARGETS.length; i++) {
    if (target.includes(NON_OBJECT_TARGETS[i])) {
      return undefined;
    }
  }
  if (/^(我|你|他|她|它)$/.test(target)) {
    return undefined;
  }
  return target;
}

export function buildSearchSystemPrompt(target: string): string {
  return [
    `你是一台正在原地环视寻物的机甲小车视觉模块，当前寻找的目标是：「${target}」。`,
    '请仔细检查附带的摄像头实时画面中是否清晰出现了该目标（忽略画面模糊噪声，宁可漏报不要误报）。',
    '只输出一个严格 JSON 对象，不要 markdown，不要额外文字：',
    '{"found":true或false,"position":"left"|"center"|"right","confidence":0到1之间的小数,"note":"12字以内简短描述位置或画面内容"}',
    '说明：position 表示目标在画面中的水平位置（left=左侧, center=中间, right=右侧）；没找到时 found=false, confidence=0。'
  ].join('\n');
}

interface RawSearchVerdict {
  found?: boolean;
  position?: string;
  confidence?: number;
  note?: string;
}

export function parseSearchVerdictJson(rawText: string): SearchVerdict {
  const start = rawText.indexOf('{');
  const end = rawText.lastIndexOf('}');
  if (start < 0 || end <= start) {
    return { found: false, position: 'center', confidence: 0, note: '' };
  }
  let parsed: RawSearchVerdict;
  try {
    parsed = JSON.parse(rawText.substring(start, end + 1)) as RawSearchVerdict;
  } catch (_) {
    return { found: false, position: 'center', confidence: 0, note: '' };
  }
  const found = parsed.found === true;
  let position: SearchPosition = 'center';
  if (parsed.position === 'left' || parsed.position === 'right' || parsed.position === 'center') {
    position = parsed.position;
  }
  const conf = typeof parsed.confidence === 'number' && !isNaN(parsed.confidence)
    ? Math.max(0, Math.min(1, parsed.confidence))
    : (found ? 0.6 : 0);
  const note = typeof parsed.note === 'string' ? parsed.note.trim().slice(0, 28) : '';
  return { found: found, position: position, confidence: conf, note: note };
}

export function isConfirmedSearchHit(verdict: SearchVerdict, minConfidence: number = 0.55): boolean {
  return verdict.found && verdict.confidence >= minConfidence;
}

export interface SearchCenterMove {
  direction: 'LEFT' | 'RIGHT';
  angleDeg: number;
}

/** Gentle centering step (robot POV: target on un-mirrored photo LEFT => robot turns LEFT). */
export function fineCenterAngleForPosition(position: SearchPosition): SearchCenterMove | undefined {
  if (position === 'left') {
    return { direction: 'LEFT', angleDeg: 15 };
  }
  if (position === 'right') {
    return { direction: 'RIGHT', angleDeg: 15 };
  }
  return undefined;
}
