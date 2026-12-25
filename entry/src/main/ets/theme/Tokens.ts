/**
 * Flagship OLED Companion Tokens for XIAO Robot Lab (Spark)
 * - Deep velvet OLED obsidian canvas so glowing eyes feel physically embedded
 * - Opaque elevated surfaces (#0E121B / #141925) for crisp sheets with zero bleed-through
 * - Dual-tone mood auras and high-contrast HarmonyOS typography
 */

export type AppLanguage = 'zh' | 'en';

export type RobotMood =
  | 'offline'
  | 'idle'
  | 'listening'
  | 'thinking'
  | 'speaking'
  | 'moving'
  | 'waving'
  | 'dancing'
  | 'shy'
  | 'curious'
  | 'excited'
  | 'ready_plan'
  | 'done'
  | 'oops'
  | 'stopped'
  | 'error';

export class ColorToken {
  static readonly BG_DEEP: string = '#030408';
  static readonly BG_SHEET: string = '#0E121B';
  static readonly BG_CARD: string = '#141925';
  static readonly BG_CARD_ELEVATED: string = '#1B2231';
  static readonly BG_INPUT: string = '#0A0E17';

  static readonly GLASS_THIN: string = '#141925';
  static readonly GLASS_REGULAR: string = '#1B2231';
  static readonly GLASS_DARK: string = '#0A0E17';
  static readonly GLASS_DOCK: string = '#F2101521';
  static readonly GLASS_RIM_TOP: string = '#2EFFFFFF';
  static readonly GLASS_RIM_SOFT: string = '#18FFFFFF';

  static readonly TEXT_PRIMARY: string = '#F6F8FC';
  static readonly TEXT_SECONDARY: string = '#B4BED0';
  static readonly TEXT_MUTED: string = '#7C88A0';
  static readonly TEXT_ON_LIGHT: string = '#080B12';

  // Expressive sculpted eye palette inspired by LOOI / EMO / Spark
  static readonly EYE_CYAN: string = '#4EF2E8';
  static readonly EYE_MINT: string = '#38E59E';
  static readonly EYE_SLEEP: string = '#6A86BD';
  static readonly EYE_AMBER: string = '#FFC44D';
  static readonly EYE_THINK: string = '#6AA8FF';
  static readonly EYE_PINK: string = '#FF7EA8';
  static readonly EYE_DANGER: string = '#FF554D';
  static readonly EYE_OOPS: string = '#FF9E66';

  static readonly ACCENT_LIVE: string = '#38E59E';
  static readonly ACCENT_LIVE_DARK: string = '#1DC982';
  static readonly ACCENT_CLOUD: string = '#52B8FF';
  static readonly ACCENT_CLOUD_GLASS: string = '#2452B8FF';
  static readonly ACCENT_CLOUD_RIM: string = '#6652B8FF';
  static readonly ACCENT_LIVE_GLASS: string = '#2238E59E';
  static readonly ACCENT_LIVE_RIM: string = '#5838E59E';
  static readonly ACCENT_AMBER_GLASS: string = '#22FFC44D';
  static readonly ACCENT_AMBER_RIM: string = '#66FFC44D';
  static readonly ACCENT_PINK_GLASS: string = '#22FF7EA8';
  static readonly ACCENT_DANGER: string = '#E83F35';
  static readonly ACCENT_DANGER_SOFT: string = '#FF9C94';
  static readonly ACCENT_DANGER_GLASS: string = '#2CE83F35';
  static readonly ACCENT_DANGER_RIM: string = '#5CE83F35';
}

export class SpaceToken {
  static readonly XS: number = 4;
  static readonly SM: number = 8;
  static readonly MD: number = 12;
  static readonly LG: number = 16;
  static readonly XL: number = 22;
  static readonly XXL: number = 28;
}

export class RadiusToken {
  static readonly SM: number = 12;
  static readonly MD: number = 16;
  static readonly LG: number = 22;
  static readonly XL: number = 28;
  static readonly PILL: number = 999;
}

export class TypeToken {
  static readonly HERO: number = 22;
  static readonly TITLE: number = 18;
  static readonly BODY: number = 15;
  static readonly SUB: number = 13;
  static readonly CAPTION: number = 12;
  static readonly MICRO: number = 11;
}

export function eyeColor(mood: RobotMood): string {
  switch (mood) {
    case 'offline':
      return ColorToken.EYE_SLEEP;
    case 'listening':
      return ColorToken.EYE_AMBER;
    case 'speaking':
      return ColorToken.EYE_CYAN;
    case 'thinking':
      return ColorToken.EYE_THINK;
    case 'dancing':
    case 'shy':
      return ColorToken.EYE_PINK;
    case 'excited':
      return ColorToken.EYE_AMBER;
    case 'curious':
      return ColorToken.EYE_THINK;
    case 'oops':
      return ColorToken.EYE_OOPS;
    case 'stopped':
    case 'error':
      return ColorToken.EYE_DANGER;
    case 'waving':
    case 'done':
    case 'ready_plan':
      return ColorToken.EYE_MINT;
    default:
      return ColorToken.EYE_CYAN;
  }
}

export function eyeColorDeep(mood: RobotMood): string {
  switch (mood) {
    case 'offline':
      return '#4A6396';
    case 'listening':
    case 'excited':
      return '#E89B24';
    case 'speaking':
    case 'idle':
    case 'moving':
      return '#1AC9C0';
    case 'thinking':
    case 'curious':
      return '#427AE6';
    case 'dancing':
    case 'shy':
      return '#E85284';
    case 'oops':
      return '#E0753A';
    case 'stopped':
    case 'error':
      return '#CC342D';
    case 'waving':
    case 'done':
    case 'ready_plan':
      return '#1EBD7E';
    default:
      return '#1AC9C0';
  }
}

export function eyeGlow(mood: RobotMood): string {
  switch (mood) {
    case 'offline':
      return '#345272A8';
    case 'listening':
      return '#42FFC44D';
    case 'speaking':
      return '#484EF2E8';
    case 'thinking':
      return '#486AA8FF';
    case 'dancing':
    case 'shy':
      return '#42FF7EA8';
    case 'excited':
      return '#48FFC44D';
    case 'curious':
      return '#446AA8FF';
    case 'oops':
      return '#3EFF9E66';
    case 'stopped':
    case 'error':
      return '#48FF554D';
    case 'waving':
    case 'done':
    case 'ready_plan':
      return '#4238E59E';
    default:
      return '#424EF2E8';
  }
}

export function secondaryAura(mood: RobotMood): string {
  switch (mood) {
    case 'offline':
      return '#1A394C7A';
    case 'listening':
      return '#22FF8C3B';
    case 'speaking':
      return '#2452B8FF';
    case 'thinking':
      return '#289C6EFF';
    case 'dancing':
    case 'shy':
      return '#24FFC44D';
    case 'excited':
      return '#26FF7EA8';
    case 'curious':
      return '#244EF2E8';
    case 'stopped':
    case 'error':
      return '#22FF8C66';
    case 'waving':
    case 'done':
    case 'ready_plan':
      return '#244EF2E8';
    default:
      return '#1F52B8FF';
  }
}

export function backdropWash(mood: RobotMood): string {
  switch (mood) {
    case 'offline':
      return '#121A2E4D';
    case 'listening':
    case 'excited':
      return '#182C2108';
    case 'thinking':
    case 'curious':
      return '#181A2E52';
    case 'dancing':
    case 'shy':
      return '#18331628';
    case 'stopped':
    case 'error':
      return '#1A381414';
    case 'waving':
    case 'done':
    case 'ready_plan':
      return '#160C2E24';
    default:
      return '#140E2733';
  }
}

export function moodLabel(mood: RobotMood, lang: AppLanguage = 'zh'): string {
  if (lang === 'en') {
    switch (mood) {
      case 'offline':
        return 'Sleeping';
      case 'idle':
        return "I'm here";
      case 'listening':
        return 'Listening';
      case 'thinking':
        return 'Thinking';
      case 'speaking':
        return '';
      case 'moving':
        return 'On my way';
      case 'waving':
        return 'Hi there~';
      case 'dancing':
        return "Let's dance!";
      case 'shy':
        return 'Aw, shy~';
      case 'curious':
        return 'Ooh, what is it?';
      case 'excited':
        return 'Yay, so happy!';
      case 'ready_plan':
        return 'Ready';
      case 'done':
        return 'All done!';
      case 'oops':
        return 'Hold on~';
      case 'stopped':
        return 'Stopped';
      case 'error':
        return 'Oops';
    }
  }
  switch (mood) {
    case 'offline':
      return '呼呼大睡中';
    case 'idle':
      return '我在呢';
    case 'listening':
      return '我在听';
    case 'thinking':
      return '思考中';
    case 'speaking':
      return '';
    case 'moving':
      return '出发啦';
    case 'waving':
      return '嗨～';
    case 'dancing':
      return '摇摆起来！';
    case 'shy':
      return '哎呀好害羞';
    case 'curious':
      return '咦，这是啥？';
    case 'excited':
      return '耶，超开心！';
    case 'ready_plan':
      return '准备就绪';
    case 'done':
      return '搞定啦！';
    case 'oops':
      return '稍等一下～';
    case 'stopped':
      return '已急停';
    case 'error':
      return '哎呀，出错了';
  }
}
