import { preferences } from '@kit.ArkData';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { Constants } from '../common/Constants';
import { ChatMessage, PluginItem, ChatSession } from '../model/Models';
import { FeatureCard } from '../model/FeatureCard';

// 本地存储：preferences 存键值设置、会话整表写应用私有目录 sessions.json，全部读写统一走这一个出口。
export class Store {
  private static prefs: preferences.Preferences | null = null;
  private static ctx: common.UIAbilityContext | null = null;
  private static systemFontScale: number = 1;
  private static fontCallbackReady: boolean = false;
  private static fontOverrideActive: boolean = false;
  private static fontInitialized: boolean = false;
  private static readonly SESSION_FILE: string = 'sessions.json';
  private static readonly ARCHIVE_FILE: string = 'archived_sessions.json';

  static init(context: common.UIAbilityContext): void {
    Store.ctx = context;
    if (Store.prefs === null) {
      Store.prefs = preferences.getPreferencesSync(context, { name: Constants.STORE_NAME });
    }
  }

  private static ensure(): preferences.Preferences {
    if (Store.prefs === null) {
      throw new Error('Store 未初始化，请在 EntryAbility.onCreate 中调用 Store.init');
    }
    return Store.prefs;
  }

  // 坑：put 只改内存排队，flush 才真正写盘，每个写方法都紧跟一次 flush
  static putString(key: string, value: string): void {
    const p = Store.ensure();
    p.putSync(key, value);
    p.flush();
  }

  static getString(key: string, def: string = ''): string {
    const p = Store.ensure();
    return p.getSync(key, def) as string;
  }

  // ---------- 分区一：API 配置（接口地址 + 密钥，设置页可改） ----------

  // 未填 Key 时返回空字符串，由界面提示用户在「接口配置」中填写。
  static get apiKey(): string {
    return Store.getString(Constants.KEY_API_KEY);
  }

  static set apiKey(v: string) {
    Store.putString(Constants.KEY_API_KEY, v);
  }

  static get apiBase(): string {
    const v = Store.getString(Constants.KEY_API_BASE);
    return v.length > 0 ? v : Constants.API_BASE;
  }

  static set apiBase(v: string) {
    Store.putString(Constants.KEY_API_BASE, v);
  }

  // ---------- 分区二：主题开关（'1' = 深色，'0' / 缺省 = 浅色） ----------
  static get themeDark(): boolean {
    return Store.getString(Constants.KEY_THEME) === '1';
  }

  static set themeDark(v: boolean) {
    Store.themeMode = v ? 'dark' : 'light';
  }

  static get themeMode(): string {
    const v = Store.getString(Constants.KEY_THEME_MODE);
    if (v === 'system' || v === 'light' || v === 'dark') {
      return v;
    }
    return Store.getString(Constants.KEY_THEME) === '1' ? 'dark' : 'system';
  }

  static set themeMode(v: string) {
    const mode = v === 'light' || v === 'dark' ? v : 'system';
    Store.putString(Constants.KEY_THEME_MODE, mode);
    Store.putString(Constants.KEY_THEME, mode === 'dark' ? '1' : '0');
    AppStorage.setOrCreate('themeMode', mode);
  }

  // ---------- 分区三·五：CoT 三模式显示 ----------
  // ---------- 分区三·五：聊天字号 ----------
  private static clampFontScale(v: number): number {
    if (isNaN(v) || v <= 0) {
      return 1;
    }
    return Math.min(1.3, Math.max(0.85, v));
  }

  static get fontScale(): number {
    return Store.clampFontScale(Number(Store.getString(Constants.KEY_FONT_SCALE, '1')));
  }

  static set fontScale(v: number) {
    const clamped = Store.clampFontScale(v);
    Store.putString(Constants.KEY_FONT_SCALE, clamped.toFixed(2));
    AppStorage.setOrCreate('fontScale', clamped);
    Store.applyFontScale();
  }

  static get fontFollowSystem(): boolean {
    return Store.getString(Constants.KEY_FONT_FOLLOW, '1') !== '0';
  }

  static set fontFollowSystem(v: boolean) {
    Store.putString(Constants.KEY_FONT_FOLLOW, v ? '1' : '0');
    AppStorage.setOrCreate('fontFollowSystem', v);
    Store.applyFontScale();
  }

  // 应用级字号：所有 fp 文本和 SymbolGlyph 一起缩放；自定义图标/线条用 uiScale 同步。
  // API24 的 onSystemConfigurationUpdated 在自定义字号覆盖后仍给系统字号，用于真实跟随；
  // 更老版本在 never-overridden 的跟随模式仍由 configuration.json 原生跟随。
  static initFontScale(): void {
    if (Store.fontInitialized || Store.ctx === null) {
      return;
    }
    Store.fontInitialized = true;
    const sys = Store.ctx.config.fontSizeScale;
    Store.systemFontScale = Store.clampFontScale(sys !== undefined ? sys : 1);
    Store.registerSystemFontCallback();
    Store.applyFontScale();
  }

  static onAbilityConfigurationUpdate(fontSizeScale: number | undefined): void {
    if (fontSizeScale === undefined) {
      return;
    }
    if (!Store.fontCallbackReady && Store.fontFollowSystem && !Store.fontOverrideActive) {
      Store.systemFontScale = Store.clampFontScale(fontSizeScale);
      AppStorage.setOrCreate('uiScale', Store.systemFontScale);
    }
  }

  private static registerSystemFontCallback(): void {
    if (Store.fontCallbackReady || Store.ctx === null) {
      return;
    }
    try {
      const app = Store.ctx.getApplicationContext();
      if (typeof app.onSystemConfigurationUpdated !== 'function') {
        return;
      }
      app.onSystemConfigurationUpdated({
        onFontSizeScaleUpdated: (fontSizeScale: number) => {
          Store.systemFontScale = Store.clampFontScale(fontSizeScale);
          if (Store.fontFollowSystem) {
            Store.applyFontScale();
          }
        }
      });
      Store.fontCallbackReady = true;
    } catch (e) {
      console.warn(`知星轨 字体配置订阅失败: ${e}`);
    }
  }

  private static applyFontScale(): void {
    const follow = Store.fontFollowSystem;
    const effect = Store.clampFontScale(follow ? Store.systemFontScale : Store.fontScale);
    if (Store.ctx !== null) {
      try {
        const app = Store.ctx.getApplicationContext();
        if (typeof app.setFontSizeScale === 'function') {
          // 跟随系统且从未覆盖时让原生跟随继续生效；自定义过字号或已有系统回调时走应用级覆盖。
          if (!follow || Store.fontCallbackReady || Store.fontOverrideActive) {
            app.setFontSizeScale(effect);
            Store.fontOverrideActive = true;
          }
        }
      } catch (e) {
        console.warn(`知星轨 应用字号设置失败: ${e}`);
      }
    }
    AppStorage.setOrCreate('uiScale', effect);
  }

  // ---------- 分区三·三：应用语言 ----------
  static get appLanguage(): string {
    const v = Store.getString(Constants.KEY_APP_LANGUAGE, 'zh');
    return v === 'en' ? 'en' : 'zh';
  }

  static set appLanguage(v: string) {
    const lang = v === 'en' ? 'en' : 'zh';
    Store.putString(Constants.KEY_APP_LANGUAGE, lang);
    AppStorage.setOrCreate('appLanguage', lang);
  }

  // ---------- 分区三·四：图片提示词 ----------
  static get imagePrompt(): boolean {
    return Store.getString(Constants.KEY_IMAGE_PROMPT, '1') !== '0';
  }

  static set imagePrompt(v: boolean) {
    Store.putString(Constants.KEY_IMAGE_PROMPT, v ? '1' : '0');
    AppStorage.setOrCreate('imagePrompt', v);
  }

  static get cotDisplayMode(): string {
    const v = Store.getString(Constants.KEY_COT_MODE, 'brief');
    return v === 'minimal' || v === 'normal' ? v : 'brief';
  }

  static set cotDisplayMode(v: string) {
    Store.putString(Constants.KEY_COT_MODE, v === 'minimal' || v === 'normal' ? v : 'brief');
  }

  // ---------- 分区三·六：答完自动朗读 ----------
  static get presetPrompt(): string {
    return Store.getString(Constants.KEY_PRESET_PROMPT);
  }

  static set presetPrompt(v: string) {
    Store.putString(Constants.KEY_PRESET_PROMPT, v);
  }

  static get thinkingPrompt(): string {
    return Store.getString(Constants.KEY_THINKING_PROMPT);
  }

  static set thinkingPrompt(v: string) {
    Store.putString(Constants.KEY_THINKING_PROMPT, v);
  }

  static get roleCard(): string {
    return Store.getString(Constants.KEY_ROLE_CARD);
  }

  static set roleCard(v: string) {
    Store.putString(Constants.KEY_ROLE_CARD, v);
  }

  static get presetMode(): string {
    const v = Store.getString(Constants.KEY_PRESET_MODE, 'none');
    return v === 'thinking' || v === 'role' ? v : 'none';
  }

  static set presetMode(v: string) {
    Store.putString(Constants.KEY_PRESET_MODE, v === 'thinking' || v === 'role' ? v : 'none');
  }

  static loadFeatureCards(): FeatureCard[] {
    const raw = Store.getString(Constants.KEY_FEATURE_CARDS);
    if (raw.length === 0) {
      return Store.migrateLegacyFeatureCards();
    }
    try {
      const arr = JSON.parse(raw) as FeatureCard[];
      return arr.filter((card: FeatureCard): boolean => {
        return typeof card.id === 'string' && card.id.length > 0 &&
          typeof card.name === 'string' && typeof card.prompt === 'string' &&
          (card.kind === 'thinking' || card.kind === 'role');
      }).map((card: FeatureCard): FeatureCard => {
        return FeatureCard.fromPlain(card);
      });
    } catch (e) {
      console.error(`知星轨 loadFeatureCards parse failed: ${e}`);
      return [];
    }
  }

  static saveFeatureCards(list: FeatureCard[]): void {
    Store.putString(Constants.KEY_FEATURE_CARDS, JSON.stringify(list));
  }

  private static migrateLegacyFeatureCards(): FeatureCard[] {
    const cards: FeatureCard[] = [];
    const thinking = Store.thinkingPrompt.trim();
    const role = Store.roleCard.trim();
    if (thinking.length > 0) {
      cards.push(FeatureCard.create('legacy_thinking', 'thinking', '继承的思考提示词', thinking));
    }
    if (role.length > 0) {
      cards.push(FeatureCard.create('legacy_role', 'role', '继承的角色卡', role));
    }
    Store.saveFeatureCards(cards);
    const oldMode = Store.presetMode;
    Store.activeFeatureId = oldMode === 'thinking' && thinking.length > 0 ? 'legacy_thinking'
      : oldMode === 'role' && role.length > 0 ? 'legacy_role' : '';
    return cards;
  }

  static get activeFeatureId(): string {
    return Store.getString(Constants.KEY_ACTIVE_FEATURE_ID);
  }

  static set activeFeatureId(v: string) {
    Store.putString(Constants.KEY_ACTIVE_FEATURE_ID, v);
  }

  static get autoRead(): boolean {
    return Store.getString(Constants.KEY_AUTO_READ) === '1';
  }

  static set autoRead(v: boolean) {
    Store.putString(Constants.KEY_AUTO_READ, v ? '1' : '0');
  }

  // ---------- 分区三·七：关键操作触感反馈 ----------
  static get hapticEnabled(): boolean {
    return Store.getString(Constants.KEY_HAPTIC) !== '0';
  }

  static set hapticEnabled(v: boolean) {
    Store.putString(Constants.KEY_HAPTIC, v ? '1' : '0');
  }

  // ---------- 分区三·八：生成中又发消息怎么办 ----------
  static get sendBusyMode(): string {
    const v = Store.getString(Constants.KEY_SEND_BUSY);
    return v === 'cut' ? 'cut' : 'queue';
  }

  static set sendBusyMode(v: string) {
    Store.putString(Constants.KEY_SEND_BUSY, v === 'cut' ? 'cut' : 'queue');
  }

  // 冷启动落点：'new'（默认，保持当前行为）/ 'last'（打开上次会话）。
  static get startupMode(): string {
    return Store.getString(Constants.KEY_STARTUP_MODE) === 'last' ? 'last' : 'new';
  }

  static set startupMode(v: string) {
    Store.putString(Constants.KEY_STARTUP_MODE, v === 'last' ? 'last' : 'new');
  }

  // ---------- 分区四：朗读音色（TTS person id，默认 0 = 系统默认音色） ----------
  static get ttsPerson(): number {
    const v = Store.getString(Constants.KEY_TTS_PERSON);
    const n = Number(v);
    return v.length > 0 && !isNaN(n) ? n : 0;
  }

  static set ttsPerson(v: number) {
    Store.putString(Constants.KEY_TTS_PERSON, `${v}`);
  }

  // ---------- 分区五：多会话（整个会话列表一次性 JSON 存 / 取） ----------

  // 保存全部会话：整表 JSON 序列化后写应用私有目录 sessions.json
  static saveSessions(list: ChatSession[]): void {
    const ctx = Store.ctx;
    if (ctx === null) {
      Store.putString(Constants.KEY_SESSIONS, JSON.stringify(list));
      return;
    }
    const text = JSON.stringify(list);
    const path = `${ctx.filesDir}/${Store.SESSION_FILE}`;
    const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    const buf = util.TextEncoder.create().encodeInto(text);
    fs.writeSync(f.fd, buf.buffer as ArrayBuffer);
    fs.closeSync(f);
  }

  // 归档会话（删除的对话）：独立文件，避免和正常会话列表混在一起。
  static saveArchivedSessions(list: ChatSession[]): void {
    const ctx = Store.ctx;
    if (ctx === null) {
      Store.putString(Constants.KEY_ARCHIVED_SESSIONS, JSON.stringify(list));
      return;
    }
    try {
      const text = JSON.stringify(list);
      const path = `${ctx.filesDir}/${Store.ARCHIVE_FILE}`;
      const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      const buf = util.TextEncoder.create().encodeInto(text);
      fs.writeSync(f.fd, buf.buffer as ArrayBuffer);
      fs.closeSync(f);
    } catch (e) {
      console.error(`知星轨 saveArchivedSessions failed: ${e}`);
    }
  }

  // 读取归档会话：文件优先，老版本降级 preferences；损坏返回空列表。
  static loadArchivedSessions(): ChatSession[] {
    const ctx = Store.ctx;
    if (ctx !== null) {
      const path = `${ctx.filesDir}/${Store.ARCHIVE_FILE}`;
      try {
        if (fs.accessSync(path)) {
          const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
          const size = fs.statSync(f.fd).size;
          const buf = new ArrayBuffer(size);
          fs.readSync(f.fd, buf);
          fs.closeSync(f);
          const text = util.TextDecoder.create('utf-8', { ignoreBOM: true })
            .decodeToString(new Uint8Array(buf));
          const arr = JSON.parse(text) as object[];
          return arr.map((o: object): ChatSession => ChatSession.fromPlain(o));
        }
      } catch (e) {
        console.error(`知星轨 loadArchivedSessions(file) failed: ${e}`);
      }
    }
    const raw: string = Store.getString(Constants.KEY_ARCHIVED_SESSIONS);
    if (raw.length > 0) {
      try {
        const arr = JSON.parse(raw) as object[];
        return arr.map((o: object): ChatSession => ChatSession.fromPlain(o));
      } catch (e) {
        console.error(`知星轨 loadArchivedSessions parse failed: ${e}`);
      }
    }
    return [];
  }

  // 读取全部会话：优先 sessions.json，老键（chat_sessions / chat_messages）自动迁移，损坏返回空列表
  static loadSessions(): ChatSession[] {
    const ctx = Store.ctx;
    if (ctx !== null) {
      const path = `${ctx.filesDir}/${Store.SESSION_FILE}`;
      try {
        if (fs.accessSync(path)) {
          const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
          const size = fs.statSync(f.fd).size;
          const buf = new ArrayBuffer(size);
          fs.readSync(f.fd, buf);
          fs.closeSync(f);
          const text = util.TextDecoder.create('utf-8', { ignoreBOM: true })
            .decodeToString(new Uint8Array(buf));
          const arr = JSON.parse(text) as object[];
          return arr.map((o: object): ChatSession => ChatSession.fromPlain(o));
        }
      } catch (e) {
        console.error(`知星轨 loadSessions(file) failed: ${e}`);
      }
    }
    const raw: string = Store.getString(Constants.KEY_SESSIONS);
    if (raw.length > 0) {
      try {
        const arr = JSON.parse(raw) as object[];
        return arr.map((o: object): ChatSession => ChatSession.fromPlain(o));
      } catch (e) {
        console.error(`知星轨 loadSessions parse failed: ${e}`);
        return [];
      }
    }
    const legacy: string = Store.getString(Constants.KEY_MESSAGES);
    if (legacy.length > 0) {
      try {
        const arr = JSON.parse(legacy) as object[];
        if (arr.length > 0) {
          const s = ChatSession.create();
          s.title = '迁移的历史会话';
          s.messages = arr.map((o: object): ChatMessage => ChatMessage.fromPlain(o));
          Store.saveSessions([s]);
          Store.putString(Constants.KEY_MESSAGES, '');
          return [s];
        }
      } catch (e) {
        console.error(`知星轨 legacy messages migrate failed: ${e}`);
      }
    }
    return [];
  }

  static get currentSessionId(): string {
    return Store.getString(Constants.KEY_CURRENT_SESSION);
  }

  static set currentSessionId(v: string) {
    Store.putString(Constants.KEY_CURRENT_SESSION, v);
  }

  // ---------- 分区六：插件开关（默认全关，用户点亮才算启用） ----------

  static savePlugins(list: PluginItem[]): void {
    Store.putString(Constants.KEY_PLUGINS, JSON.stringify(list));
  }

  static loadPlugins(): PluginItem[] {
    const raw: string = Store.getString(Constants.KEY_PLUGINS);
    if (raw.length === 0) {
      return [];
    }
    try {
      return JSON.parse(raw) as PluginItem[];
    } catch (e) {
      console.error(`知星轨 loadPlugins parse failed: ${e}`);
      return [];
    }
  }
}
