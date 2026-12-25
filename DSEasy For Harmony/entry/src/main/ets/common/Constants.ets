// Constants：全局常量表——接口地址、模型名、偏好存储键名只在这里定义，业务代码不写字面量。
export class Constants {
  // ---------- 分区一：接口地址（全 App 唯一的网络出口） ----------
  static readonly API_BASE: string = 'https://api.deepseek.com';
  static readonly CHAT_COMPLETIONS: string = '/chat/completions';
  static readonly MESSAGES: string = '/anthropic/v1/messages';

  static readonly FILES: string = '/anthropic/v1/files';
  static readonly TTS: string = '/v1/tools/tts';
  static readonly ASR: string = '/v1/tools/asr';

  // ---------- 分区二：模型清单（三个模型 = 三种「厨师」） ----------
  // 唯一模型：chat/reasoner 旧名都是别名、实际都落到 flash，思考由 thinking 参数控制，flash 也支持看图。
  static readonly MODEL_MAIN: string = 'deepseek-flash';

  // ---------- 用量估算（只用于「消耗面板」展示，不影响计费） ----------
  static readonly PRICE_HIT_PEAK: number = 0.04;
  static readonly PRICE_HIT_OFF: number = 0.02;
  static readonly PRICE_MISS_PEAK: number = 2;
  static readonly PRICE_MISS_OFF: number = 1;
  static readonly PRICE_OUT_PEAK: number = 8;
  static readonly PRICE_OUT_OFF: number = 4;

  static readonly PRICE_CACHE_HIT: number = 0.04;
  static readonly PRICE_CACHE_MISS: number = 2;
  static readonly PRICE_OUTPUT: number = 8;
  // 坑：之前写 128000，但 deepseek-flash 实际上下文 1M，写小会把长对话算成超 100%。
  static readonly CONTEXT_WINDOW: number = 1000000;

  static isPeakNow(): boolean {
    const d = new Date();
    const day = d.getDay();
    if (day === 0 || day === 6) {
      return false;   // 周末全天空闲
    }
    const h = d.getHours();
    return (h >= 9 && h < 12) || (h >= 14 && h < 18);
  }

  // ---------- 分区四：本地存储（preferences）键名 ----------
  // 铁律：存储键与模型/接口字符串一旦发布就不能改——改了老数据锁死在旧抽屉；模型名拼错编译不报错、运行才炸。

  static readonly STORE_NAME: string = 'zhixinggui_store';
  static readonly KEY_API_KEY: string = 'deepseek_api_key';
  static readonly KEY_API_BASE: string = 'deepseek_api_base';
  // 坑：旧版遗留键，只用于老数据一次性迁移、迁移完即清空，别往它写新数据。
  static readonly KEY_MESSAGES: string = 'chat_messages';
  static readonly KEY_PLUGINS: string = 'enabled_plugins';
  static readonly KEY_SESSIONS: string = 'chat_sessions';
  static readonly KEY_ARCHIVED_SESSIONS: string = 'archived_sessions';
  static readonly KEY_CURRENT_SESSION: string = 'current_session_id';
  static readonly KEY_THEME: string = 'theme_dark';
  static readonly KEY_THEME_MODE: string = 'theme_mode';
  static readonly KEY_SYSTEM_LAYOUT: string = 'system_layout';
  static readonly KEY_IMPORT_MODE: string = 'import_mode';
  static readonly KEY_IMPORT_STATS: string = 'import_stats';
  static readonly KEY_COT_AUTO: string = 'cot_auto_open';
  static readonly KEY_COT_MODE: string = 'cot_display_mode';
  static readonly KEY_FONT_SCALE: string = 'font_scale';
  static readonly KEY_FONT_FOLLOW: string = 'font_follow_system';
  static readonly KEY_IMAGE_PROMPT: string = 'image_prompt_enabled';
  static readonly KEY_APP_LANGUAGE: string = 'app_language';
  static readonly KEY_AUTO_READ: string = 'auto_read';
  static readonly KEY_HAPTIC: string = 'haptic_enabled';
  static readonly KEY_PRESET_PROMPT: string = 'preset_prompt';
  static readonly KEY_THINKING_PROMPT: string = 'thinking_prompt';
  static readonly KEY_ROLE_CARD: string = 'role_card';
  static readonly KEY_PRESET_MODE: string = 'preset_optional_mode';
  static readonly KEY_FEATURE_CARDS: string = 'preset_feature_cards';
  static readonly KEY_ACTIVE_FEATURE_ID: string = 'preset_active_feature_id';
  static readonly KEY_SEND_BUSY: string = 'send_busy_mode';
  static readonly KEY_DEEP_THINK: string = 'deep_think_on';
  static readonly KEY_WEB_SEARCH: string = 'web_search_on';
  static readonly KEY_TOOL_FRONT: string = 'tool_front';
  static readonly KEY_TTS_PERSON: string = 'tts_person';
  static readonly KEY_STARTUP_MODE: string = 'startup_mode';

  // ---------- 布局微调（嫌哪里太宽/太挤，改这里） ----------

  static readonly INPUT_GAP_KEYBOARD: number = 10;
}
