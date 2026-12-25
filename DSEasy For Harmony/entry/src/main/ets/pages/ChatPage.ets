import { ToolWave } from '../view/ToolWave';
// ChatPage：对话主界面（草稿/流式/抽屉/附件/弹层/换肤）。
// 状态、业务逻辑在上半部，@Builder 弹层群与 mainContent/build 在下半部。
import { ModernGlass, lensCore, EdgeMist } from '../view/ModernGlass';
// ---------- 分区 0：依赖导入（import） ----------
import { promptAction, router, window, display } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { util, taskpool } from '@kit.ArkTS';
import { inputMethod } from '@kit.IMEKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { textToSpeech } from '@kit.CoreSpeechKit';
import { fileManagerService } from '@kit.FileManagerServiceKit';
import { Constants } from '../common/Constants';
import { PresetPrompt } from '../common/PresetPrompt';
import { Colors, applyStoredTheme } from '../common/Theme';
import { L } from '../common/Localize';
import { Attachment, ChatMessage, ChatSession, CotStep, PluginItem, QuoteContext, SearchSource } from '../model/Models';
import { FeatureCard } from '../model/FeatureCard';
import { ApiMessage, ContentPart, DeepSeekService, SearchProgress } from '../service/DeepSeekService';
import { QuoteContextService } from '../service/QuoteContextService';
import { AttachmentService } from '../service/AttachmentService';
import { HistoryService } from '../service/HistoryService';
import { SpeechService } from '../service/SpeechService';
import { DeepSeekTts } from '../service/DeepSeekTts';
import { HapticService } from '../service/HapticService';
import { Store } from '../service/Store';
import { ImportFlow } from '../service/ImportFlow';
import { MessageItem } from '../view/MessageItem';
import { HoldVoiceOverlay } from '../view/VoiceInput';
import { ChatInputBar } from '../view/ChatInputBar';
import { SystemLayoutPicker } from '../view/SystemLayoutPicker';
import { InlineCamera } from '../view/InlineCamera';
import { ComposerAction, ComposerTools } from '../view/ComposerTools';
import { ChatTopBar } from '../view/ChatTopBar';
import { ImageEditor } from '../view/ImageEditor';
import { BackgroundKeepAlive } from '../service/BackgroundKeepAlive';
import { DeepSeekZipImport } from '../service/DeepSeekZipImport';
import { DeepSeekZipExport } from '../service/DeepSeekZipExport';
import { zipExportToUri } from '../service/ExportZipTask';

// ---------- 分区 1：常量与小组件类 ----------
const DEFAULT_PLUGINS: PluginItem[] = [];

class SessionGroup {
  label: string = '';
  list: ChatSession[] = [];
}

class ImportPending {
  static readonly FILE: string = 'pending_import.json';
  static bytes: number = 0;
  static fileName: string = '';
  static openedAt: number = 0;
  static count: number = 0;
  static messages: number = 0;
  static images: number = 0;
}

class PendingSend {
  attachments?: Attachment[];
  text: string = '';
  quotes: QuoteContext[] = [];
}

// 每个会话独立的一份流式任务：请求、逐字泵、续字缓冲都在自己身上。
// 以前这些都挂在 ChatPage 单例上，导致切换/并发会话时互相覆盖。
class StreamJob {
  sessionId: string = '';
  aiMsg: ChatMessage;
  service: DeepSeekService;
  pumpContent: string = '';
  pumpReasoning: string = '';
  pumpTimer: number = -1;
  pumpHadReasoning: boolean = false;
  pumpBodyStarted: boolean = false;
  pumpEnded: boolean = false;
  pumpStartedAt: number = 0;
  pumpTick: number = 0;
  cancelled: boolean = false;
  fileFallbackDone: boolean = false;
  searchRetried: boolean = false;
  autoTitle: boolean = false;
  wantTitle: boolean = false;

  constructor(sessionId: string, aiMsg: ChatMessage) {
    this.sessionId = sessionId;
    this.aiMsg = aiMsg;
    this.service = new DeepSeekService();
  }
}

const DAY_MS: number = 24 * 3600 * 1000;
const ARCHIVE_RETENTION_MS: number = 30 * DAY_MS;
const MODERN_PICKER_WAIT_MS: number = 160;
const LEGACY_PICKER_WAIT_MS: number = 300;

// ---------- 分区 2：页面组件与状态声明 ----------
@Component
export struct ChatPage {
  onReady: () => void = () => {};
  @StorageLink('isDark') @Watch('applySysBarColor') isDark: boolean = false;
  // ---------- 分区 2.1：会话数据（抽屉列表与聊天列表的数据源） ----------
  // ---------- 会话数据 ----------
  @State sessions: ChatSession[] = [];
  @State currentId: string = '';
  @State messages: ChatMessage[] = [];
  // ---------- 分区 2.2：对话状态 ----------
  // ---------- 对话状态 ----------
  @State thinking: boolean = Store.getString(Constants.KEY_DEEP_THINK) === '1';
  @State streaming: boolean = false;
  // ---------- 流式任务（按会话隔离；每个任务自己的逐字泵在 StreamJob 里） ----------
  @StorageLink('liveMsgId') liveMsgId: string = '';
  private streamJobs: Map<string, StreamJob> = new Map();
  private streamQueues: Map<string, PendingSend[]> = new Map();
  private userReadAway: boolean = false;
  private currentStreaming(): boolean {
    const job = this.streamJobs.get(this.currentId);
    return job !== undefined && !job.aiMsg.done && job.sessionId === this.currentId;
  }
  private listTouching: boolean = false;
  private jumpAccum: number = 0;
  private startupLayoutDone: boolean = false;
  private listDownAt: number = 0;
  private listDownX: number = 0;
  private listDownY: number = 0;
  private movedEarly: boolean = false;
  private holdLong: boolean = false;
  private selectingUntil: number = 0;
  private downAccum: number = 0;
  @State plugins: PluginItem[] = [];
  // ---------- 分区 2.3：弹层开关 ----------
  // ---------- 弹层开关（true=显示；关闭即移出组件树，见文件头说明） ----------
  @State drawerShown: boolean = false;
  @State sidebarRev: number = 0;
  private dragging: boolean = false;
  private dragBase: number = 0;
  @State @Watch('onTitleExpandedChanged') titleExpanded: boolean = false;
  @State drawerRatio: number = 0;
  @State suggestions: string[] = [];
  @State pickedSuggestion: string = '';
  @State analyzingImage: boolean = false;
  private imageAnalyzeSeq: number = 0;



  @StorageLink('backTick') @Watch('onBackTick') backTick: number = 0;
  @StorageLink('barToggleTick') @Watch('onBarToggleTick') barToggleTick: number = 0;
  @StorageLink('textSelecting') @Watch('onTextSelectingChanged') textSelecting: boolean = false;

  private hasCloseableLayer(): boolean {
    return this.composerVoice.length > 0 || this.modernCameraVisible || this.showAttach || this.drawerShown || this.titleExpanded || this.showSettings || this.showPlugins
      || this.showApi || this.showVoice || this.showData || this.showRename || this.cardPickerVisible
      || this.showEdit || this.showSourcesList || this.showUsage || this.showFeedback || this.showFontSize
      || this.showPersonalize || this.showDataPage || this.showArchivePage || this.exportBusy || this.selecting
      || this.editorUri.length > 0;
  }

  private setBarsHidden(hidden: boolean, animated: boolean): void {
    if (hidden && (this.composerVoice.length > 0 || this.showAttach)) {
      return;
    }
    const wasAtEnd = this.scroller.isAtEnd();
    const target = hidden ? 1 : 0;
    if (animated) {
      this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
        this.barsHideRatio = target;
      });
    } else {
      this.barsHideRatio = target;
    }
    this.barsVisible = !hidden;
    this.scrollAccum = 0;
    if (!hidden && wasAtEnd) {
      setTimeout(() => {
        if (!this.barsVisible || this.userReadAway) {
          return;
        }
        this.scroller.scrollEdge(Edge.Bottom);
      }, 80);
    }
  }

  onBarToggleTick(): void {
    if (this.inputFocused || this.streaming) {
      return;
    }
    this.titleExpanded = false;
    this.setBarsHidden(this.barsVisible, true);
  }

  onBackTick(): void {
    this.closeTopLayer();
    AppStorage.setOrCreate('canConsumeBack', this.hasCloseableLayer());
  }

  onTitleExpandedChanged(): void {
    AppStorage.setOrCreate('canConsumeBack', this.hasCloseableLayer());
  }
  @State private sendQueue: PendingSend[] = [];
  @State drawerRefreshing: boolean = false;
  @State selecting: boolean = false;
  @State selectedIds: string[] = [];
  @State sessionMenuId: string = '';
  @State sendBusyMode: string = Store.sendBusyMode;
  @State startupMode: string = Store.startupMode;
  private drawerW: number = 0;
  private readonly feedbackChoices: string[] = ['有害/不安全', '虚假信息', '没有帮助', '其他'];
  private landscape(): boolean {
    // 不能拿 viewportHeight 判方向：键盘 RESIZE 会把高度压到宽度以下，竖屏会被误判成横屏，
    // 抽屉宽度/位移瞬间切换，隐藏的提示词圆键就从左边飞出来。方向以屏幕旋转为准。
    const rotation = display.getDefaultDisplaySync().rotation;
    return rotation === 1 || rotation === 3;
  }

  private drawerOffset(): number {
    return this.drawerWidth() * this.drawerRatio;
  }

  private snapDrawerTo(open: boolean): void {
    if (open && Date.now() < this.drawerSuppressUntil) {
      if (this.modernLayout) {
        this.drawerRatio = 0;
      }
      return;
    }
    if (open && AppStorage.get<boolean>('editorOpen') === true) {
      this.drawerRatio = 0;
      this.dragging = false;
      return;
    }
    this.getUIContext().animateTo({
      duration: Math.round(120 + 110 * Math.abs((open ? 1 : 0) - this.drawerRatio)),
      curve: Curve.EaseOut,
      onFinish: () => {
        if (open && this.drawerShown && !this.dragging) {
          HapticService.tap();
        }
      }
    }, () => {
      if (open) {
        this.openDrawer();
      } else {
        this.finishDrawerClose();
      }
    });
  }

  private onTextSelectingChanged(): void {
    // 选区结束/取消后立即解除长按后的 10 秒保护；否则蓝框已经没了，右滑仍会被拦。
    if (!this.textSelecting) {
      this.selectingUntil = 0;
    }
  }

  private startDrawerDrag(fromChat: boolean): void {
    if (this.composerVoice || this.holdLong || Date.now() < this.selectingUntil ||
      (fromChat && (this.editorOpen || this.textSelecting ||
        (this.modernLayout && Date.now() < this.drawerSuppressUntil)))) {
      this.dragging = false;
      return;
    }
    this.dragBase = this.drawerShown ? 1 : 0;
    this.dragging = true;
  }

  private updateDrawerDrag(offsetX: number): void {
    if (!this.dragging || this.holdLong || Date.now() < this.selectingUntil) {
      return;
    }
    const dxVp = offsetX;
    const widthVp = Math.max(1, this.drawerWidth());
    const next = Math.min(1, Math.max(0, this.dragBase + dxVp / widthVp));
    if (Math.abs(next - this.drawerRatio) > 0.0005) {
      this.drawerRatio = next;
    }
  }

  private endDrawerDrag(event?: GestureEvent): void {
    if (!this.dragging) {
      return;
    }
    this.dragging = false;
    if (!event || this.holdLong || Date.now() < this.selectingUntil) {
      this.snapDrawerTo(this.dragBase > 0.5);
      return;
    }
    const open = Math.abs(event.velocityX) > 500 ? event.velocityX > 0 :
      (this.dragBase > 0.5 ? event.offsetX >= -7 : event.offsetX > 14 || this.drawerRatio > 0.35);
    this.snapDrawerTo(open);
  }

  private chatAreaWidth(): number {
    if (!this.landscape()) {
      return this.viewportWidth;
    }
    return Math.max(0, this.viewportWidth - this.drawerOffset());
  }

  private chatAreaOffset(): number {
    // 两套布局共用一条移动边界：侧栏拉开多少，聊天页就右移多少
    return this.drawerOffset();
  }

  @State viewportWidth: number = 360;
  @State viewportHeight: number = 800;
  @State showPlugins: boolean = false;
  @State showSettings: boolean = false;
  @State showApi: boolean = false;
  @State showRename: boolean = false;
  @State showEdit: boolean = false;
  @State editingId: string = '';
  @State editDraft: string = '';
  @State renamingId: string = '';
  @State renameDraft: string = '';
  @State searchDraft: string = '';
  // ---------- 分区 2.4：附件（待发送队列） ----------
  // ---------- 附件 ----------
  @State pendingAttachments: Attachment[] = [];
  @State showAttach: boolean = false;
  @StorageLink('modernCameraVisible') @Watch('cameraVisibilityChanged') modernCameraVisible: boolean = false;
  @State cameraOptions: boolean = false;
  // 加号→插件：从输入框左侧轮廓向右展开，再升起；与相机同一节奏
  @State pluginFromComposer: boolean = false;
  @State pluginWide: boolean = false;
  @State pluginTall: boolean = false;
  @State pluginContent: boolean = false;
  @State pluginClosing: boolean = false;
  @State inputBoxH: number = 0;
  @State inputBoxBottom: number = 0;
  @State showData: boolean = false;
  @State showVoice: boolean = false;
  @State showSourcesList: boolean = false;
  @State showUsage: boolean = false;
  @State showFeedback: boolean = false;
  @State feedbackMsgId: string = '';
  @State feedbackDraft: string = '';
  @State feedbackTags: string[] = [];
  @State showFontSize: boolean = false;
  @State showDataPage: boolean = false;
  @State showArchivePage: boolean = false;
  @State archiveSessions: ChatSession[] = [];
  @State archiveSelectedIds: string[] = [];
  private archivePurgeTimer: number = -1;
  @State showPersonalize: boolean = false;
  @State modernLayout: boolean = Store.getString(Constants.KEY_SYSTEM_LAYOUT) === 'modern';
  private detectSwipeBack(event: TouchEvent, close: () => void): void {
    if (event.touches.length === 0) {
      return;
    }
    if (event.type === TouchType.Down) {
      this.swipeStartX = event.touches[0].x;
    } else if (event.type === TouchType.Up) {
      const dx = event.changedTouches[0].x - this.swipeStartX;
      if (dx > 80) {
        close();
        this.drawerSuppressUntil = Date.now() + 600;
        this.drawerShown = false;
        this.dragging = false;
        this.drawerRatio = 0;
      }
    }
  }

  @State swipeStartX: number = 0;
  private drawerSuppressUntil: number = 0;
  @StorageLink('themeMode') themeMode: string = 'system';
  @StorageLink('editorOpen') editorOpen: boolean = false;
  @StorageLink('composerVoice') @Watch('onVoiceOverlay') composerVoice: string = '';
  @StorageLink('voiceOverlayCancel') voiceOverlayCancel: boolean = false;
  @State cameraCloseTick: number = 0;
  @State webSearchOn: boolean = false;
  @State exportPicking: boolean = false;
  @State exportPicked: string[] = [];
  @State exportBusy: boolean = false;
  @State exportCanceling: boolean = false;
  @State exportSizeLabels: string[] = [];
  private exportTask: taskpool.Task | null = null;
  private exportSizeCache: Map<string, number> = new Map();
  private exportSizeSeq: number = 0;
  @State showImportConfirm: boolean = false;
  @StorageLink('importPendingCount') importPendingCount: number = 0;
  private importList: ChatSession[] = [];
  private importBytes: number = 0;
  private importName: string = '';
  private importConfirmOpenedAt: number = 0;
  @StorageLink('fontScale') fontScale: number = 1;
  @StorageLink('fontFollowSystem') fontFollowSystem: boolean = true;
  @StorageLink('imagePrompt') imagePrompt: boolean = true;
  @StorageLink('appLanguage') appLanguage: string = 'zh';
  @State editorUri: string = '';
  private finishingEdit: boolean = false;
  private lastEditedPath: string = '';
  private lastEditedAt: number = 0;
  @State usageMsg: ChatMessage | null = null;
  @State sourcesView: SearchSource[] = [];
  @State sourcesShown: SearchSource[] = [];
  @State sourcesNums: number[] = [];
  @State sourcesFocused: boolean = false;
  @State inputBarH: number = 130;
  @StorageProp('statusBarH') statusBarH: number = 0;
  @StorageProp('navBarH') navBarH: number = 0;
  @StorageProp('keyboardH') keyboardH: number = 0;
  @State inputFocused: boolean = false;
  @State barsVisible: boolean = true;
  @State barsHideRatio: number = 0;
  private static readonly BARS_HIDE_DISTANCE: number = 72;
  @State showJumpBtn: boolean = false;
  @State jumpDx: number = 0;
  @State jumpDy: number = 0;
  private jumpBaseX: number = 0;
  private jumpBaseY: number = 0;
  private jumpDownX: number = 0;
  private jumpDownY: number = 0;
  private jumpDragged: boolean = false;
  private suppressBarToggle: boolean = false;
  private scrollAccum: number = 0;
  @State quoteTick: number = 0;
  @State closeKbTick: number = 0;
  @State cardPickerVisible: boolean = false;
  private cardPickerSessionId: string = '';
  @State cardPickerCurrent: string = '';
  @State drawerPromptPickerShown: boolean = false;
  @State promptSearchDraft: string = '';
  @State draftFeatureCardId: string = '';
  private lastTapAt: number = 0;
  private edgeStartX: number = 999;
  @StorageProp('ttsSpeaking') ttsSpeaking: boolean = false;
  @State autoRead: boolean = Store.autoRead;
  @State cotMode: string = Store.cotDisplayMode;
  @State hapticEnabled: boolean = Store.hapticEnabled;
  @State iconFailed: string[] = [];
  @State themeVersion: number = 0;
  @State themeSwitching: boolean = false;
  @State voiceList: textToSpeech.VoiceInfo[] = [];
  @State voiceLoading: boolean = false;
  @State ttsPerson: number = 0;
  @State apiKeyDraft: string = '';
  @State apiBaseDraft: string = '';
  private scroller: Scroller = new Scroller();
  // ---------- 分区 3：生命周期与系统栏 ----------

  private onVoiceOverlay(): void {
    if (this.composerVoice.length > 0) {
      this.showAttach = false;
      if (this.barsHideRatio > 0) {
        this.setBarsHidden(false, false);
      }
    }
    AppStorage.setOrCreate('canConsumeBack', this.hasCloseableLayer());
  }

  @StorageLink('pageShowTick') @Watch('onPageShowTick') pageShowTick: number = 0;

  private onPageShowTick(): void {
    this.purgeExpiredArchive();
    if (this.modernLayout) {
      this.applyModernPhotoEdit();
    }
    const mode = Store.getString(Constants.KEY_IMPORT_MODE);
    if (mode !== 'merge' && mode !== 'replace') {
      return;
    }
    Store.putString(Constants.KEY_IMPORT_MODE, '');
    const ctx = getContext(this) as common.UIAbilityContext;
    const path = `${ctx.cacheDir}/pending_import.json`;
    if (!fs.accessSync(path)) {
      return;
    }
    try {
      const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
      const size = fs.statSync(f.fd).size;
      const buf = new ArrayBuffer(size);
      fs.readSync(f.fd, buf);
      fs.closeSync(f);
      const text = util.TextDecoder.create('utf-8', { ignoreBOM: true })
        .decodeToString(new Uint8Array(buf));
      const arr = JSON.parse(text) as object[];
      const list = arr.map((o: object): ChatSession => ChatSession.fromPlain(o));
      fs.unlinkSync(path);
      if (mode === 'merge') {
        this.mergeImported(list);
      } else {
        this.replaceWithImported(list);
      }
    } catch (e) {
      console.error(`知星轨 确认页返回后导入失败 ${JSON.stringify(e)}`);
      promptAction.showToast({ message: '导入失败，请重试' });
    }
  }

  aboutToAppear(): void {
    const previousSessionId: string = Store.currentSessionId;
    this.startupMode = Store.startupMode;
    this.sessions = Store.loadSessions();
    this.loadArchiveSessions();
    if (this.archivePurgeTimer === -1) {
      this.archivePurgeTimer = setInterval(() => {
        this.purgeExpiredArchive();
      }, 60 * 60 * 1000);
    }
    this.plugins = DEFAULT_PLUGINS;
    if (Store.loadPlugins().length > 0) {
      Store.savePlugins(this.plugins);
      console.info('知星轨 插件清单已清空（等待重新设计）');
    }
    this.restoreToggleMemory();
    this.apiKeyDraft = Store.getString(Constants.KEY_API_KEY);
    this.apiBaseDraft = Store.apiBase;
    this.ttsPerson = Store.ttsPerson;
    AppStorage.setOrCreate('fontScale', Store.fontScale);
    AppStorage.setOrCreate('fontFollowSystem', Store.fontFollowSystem);
    console.info(`知星轨 会话数=${this.sessions.length}`);
    AppStorage.setOrCreate('imagePrompt', Store.imagePrompt);
    if (this.importPendingCount > 0) {
      this.showDataPage = true;
      AppStorage.setOrCreate('canConsumeBack', true);
      console.info(`知星轨 恢复待确认导入 会话=${this.importPendingCount}`);
    }
    AppStorage.setOrCreate('appLanguage', Store.appLanguage);
    this.currentId = '';
    this.messages = [];
    Store.currentSessionId = '';
    let staleFixed = 0;
    for (const s of this.sessions) {
      for (const m of s.messages) {
        if (!m.done) {
          m.done = true;
          staleFixed++;
        }
      }
    }
    if (staleFixed > 0) {
      console.info(`知星轨 冷启动修复未完成消息 ${staleFixed} 条`);
      Store.saveSessions(this.sessions);
    }
    if (this.startupMode === 'last' && previousSessionId.length > 0) {
      console.info(`知星轨 冷启动恢复会话=${previousSessionId}`);
      this.openSession(previousSessionId);
    } else {
      console.info(`知星轨 冷启动落点=${this.startupMode === 'last' ? '上次对话(无记录)' : '新对话'}`);
    }
    this.applySysBarColor();
    this.onReady();
  }

  // ---------- 分区 3.1：系统状态栏 / 导航条颜色 ----------
  aboutToDisappear(): void {
    this.stopAllJobs(false);
    if (this.archivePurgeTimer !== -1) {
      clearInterval(this.archivePurgeTimer);
      this.archivePurgeTimer = -1;
    }
  }

  private applySysBarColor(): void {
    try {
      const color = this.isDark ? '#FFFFFF' : '#000000';
      window.getLastWindow(getContext(this)).then((win: window.Window) => {
        win.setWindowSystemBarProperties({
          statusBarContentColor: color,
          navigationBarContentColor: color
        });
      });
    } catch (e) {
      console.error(`知星轨 设置系统栏颜色失败: ${JSON.stringify(e)}`);
    }
  }

  private showChatMist(): boolean {
    return !this.modernCameraVisible && this.messages.length > 0;
  }

  private chatCanvas(): string {
    return this.modernLayout ? ModernGlass.canvas() : Colors.chatCanvas();
  }

  private topMistHeight(): number {
    return Math.min(this.viewportHeight * 0.30, Math.max(42, this.statusBarH + 19) + 54);
  }

  private legacyLift(): number {
    return this.showAttach && !this.modernLayout ? ToolWave.lift : 0;
  }

  private bottomMistHeight(): number {
    // 底部雾化必须止于输入胶囊上边界（屏幕底到胶囊顶的距离就是 inputBarH），
    // 之前多算的 43vp 把模糊顶进了正文区，看起来像盖住了文字。
    return Math.min(this.viewportHeight * 0.46, this.inputBarH + this.legacyLift());
  }

  private inputBottomGap(): number {
    return this.keyboardH > 0 ? Constants.INPUT_GAP_KEYBOARD : this.navBarH;
  }

  private bottomSpacer(): number {
    return (this.barsVisible ? this.inputBarH + this.legacyLift() : this.navBarH) + 2;
  }

  private jumpBtnBottom(): number {
    return this.inputBarH + 16 + (this.suggestions.length > 0 ? 44 : 0);
  }

  private jumpToBottom(): void {
    this.showJumpBtn = false;
    this.userReadAway = false;
    this.suppressBarToggle = true;
    this.setBarsHidden(false, false);
    this.suppressBarToggle = true;
    this.scroller.scrollEdge(Edge.Bottom);
    setTimeout(() => {
      this.scroller.scrollEdge(Edge.Bottom);
    }, 90);
    setTimeout(() => {
      this.suppressBarToggle = false;
      this.scrollAccum = 0;
    }, 620);
  }

  // ---------- 分区 4：会话增删改查（CRUD） ----------
  private findSession(id: string): ChatSession | null {
    const s = this.sessions.find((item: ChatSession) => item.id === id);
    return s !== undefined ? s : null;
  }

  private currentTitle(): string {
    const s = this.findSession(this.currentId);
    if (s !== null && s.title.length > 0) {
      return s.title;
    }
    return this.tt('新对话');
  }

  private renameCurrentSession(): void {
    const s = this.findSession(this.currentId);
    if (s === null) {
      return;
    }
    this.renamingId = s.id;
    this.renameDraft = s.title;
    this.titleExpanded = false;
    this.showRename = true;
    AppStorage.setOrCreate('canConsumeBack', true);
  }

  private toggleAutoRead(): void {
    if (this.autoRead || this.ttsSpeaking) {
      this.autoRead = false;
      Store.autoRead = false;
      SpeechService.stopSpeaking();
      return;
    }
    this.autoRead = true;
    Store.autoRead = true;
  }

  private persistCurrent(): void {
    this.persistSession(this.currentId);
  }

  private persistSession(sessionId: string): void {
    if (sessionId.length === 0) {
      return;
    }
    let s = this.findSession(sessionId);
    if (s === null) {
      if (sessionId !== this.currentId || this.messages.length === 0) {
        return;
      }
      s = ChatSession.create();
      s.featureCardId = this.draftFeatureCardId;
      this.draftFeatureCardId = '';
      this.currentId = s.id;
      this.sessions = [s, ...this.sessions];
    }
    const msgs = s.id === this.currentId ? this.messages : s.messages;
    if (msgs.length === 0) {
      return;
    }
    s.messages = msgs;
    s.updatedAt = Date.now();
    if (s.title.length === 0) {
      const firstUser = msgs.find((m: ChatMessage) => m.role === 'user');
      s.title = firstUser !== undefined
        ? (firstUser.content.length > 20 ? firstUser.content.substring(0, 20) : firstUser.content)
        : this.tt('新对话');
    }
    this.sessions = [...this.sessions];
    Store.saveSessions(this.sessions);
    if (s.id === this.currentId) {
      Store.currentSessionId = this.currentId;
    }
  }

  private applyServerTitle(sessionId: string, allowOverwrite: boolean, title: string): void {
    const t = title.trim();
    if (t.length === 0) {
      return;
    }
    const s = this.findSession(sessionId);
    if (s === null || s.titleLocked) {
      return;
    }
    if (s.title.length > 0 && !allowOverwrite) {
      return;
    }
    s.title = t.length > 20 ? t.substring(0, 20) : t;
    Store.saveSessions(this.sessions);
    this.sessions = [...this.sessions];
    this.sidebarRev++;
    console.info(`知星轨 服务端标题 ${s.title}`);
  }

  // ---------- 分区 4.1：自动起标题 ----------
  // ---------- 分区 4.2：新建 / 打开 / 删除 / 置顶 ----------
  private newChat(): void {
    this.restoreToggleMemory();
    // 切到新对话不打断正在后台生成的会话；它继续跑，收尾按自己的 sessionId 落盘。
    this.persistCurrent();
    this.currentId = '';
    this.draftFeatureCardId = '';
    this.messages = [];
    this.sendQueue = [];
    Store.currentSessionId = '';
    this.syncCurrentStreaming();
    if (!this.landscape()) {
      this.closeDrawer();
    }
    this.titleExpanded = false;
  }

  private openSession(id: string): void {
    // 普通切换不写 sessions.json：18MB 整表序列化会阻塞 160ms+；当前会话在发送/流结束时已保存。
    // 只有流式输出中才需要先落盘，避免丢失半截回答。
    if (this.streaming) {
      this.persistCurrent();
    }
    const s = this.findSession(id);
    if (s !== null) {
      this.currentId = s.id;
      this.messages = s.messages;
      const activeJob = this.streamJobs.get(s.id);
      let fixed = 0;
      for (const m of this.messages) {
        if (activeJob !== undefined && m === activeJob.aiMsg) {
          continue;
        }
        if (!m.done) {
          m.done = true;
          fixed++;
        }
      }
      if (fixed > 0) {
        console.info(`知星轨 修复未完成消息 ${fixed} 条`);
        this.persistCurrent();
      }
      if (s.unread) {
        s.unread = false;
        this.sessions = [...this.sessions];
        this.sidebarRev++;
      }
      this.draftFeatureCardId = '';
      Store.currentSessionId = s.id;
      this.sendQueue = this.queueForSession(s.id);
      this.syncCurrentStreaming();
    }
    if (!this.landscape()) {
      this.closeDrawer();
    }
    this.titleExpanded = false;
  }

  // ---------- 分区 4.5：侧栏多选 ----------

  private openSessionMenu(id: string): void {
    this.sessionMenuId = id;
    HapticService.selection();
  }

  private handleSessionMenuAction(action: string): void {
    const id = this.sessionMenuId;
    this.sessionMenuId = '';
    if (id.length === 0) {
      return;
    }
    if (action === 'rename') {
      this.beginRename(id);
    } else if (action === 'pin') {
      this.togglePin(id);
    } else if (action === 'select') {
      this.enterSelectMode(id);
    } else if (action === 'delete') {
      this.confirmDeleteSession(id);
    }
  }

  private beginRename(id: string): void {
    const s = this.findSession(id);
    this.renamingId = id;
    this.renameDraft = s !== null ? s.title : '';
    if (!this.landscape()) {
      this.drawerShown = false;
      this.drawerRatio = 0;
    }
    this.showRename = true;
    AppStorage.setOrCreate('canConsumeBack', true);
  }

  private confirmDeleteSession(id: string): void {
    const s = this.findSession(id);
    if (s === null) {
      return;
    }
    promptAction.showDialog({
      title: this.tt('删除这个对话？'),
      message: this.tt('删除后会进入归档，30 天内可以复原。'),
      buttons: [
        { text: '取消', color: '#8A8F99' },
        { text: '删除', color: '#E5484D' }
      ]
    }).then((res) => {
      if (res.index === 1) {
        this.deleteSession(id);
      }
    });
  }

  private enterSelectMode(id: string): void {
    this.selecting = true;
    this.selectedIds = [id];
    HapticService.selection();
    console.info(`知星轨 多选 进入 首条=${id}`);
  }

  private exitSelectMode(): void {
    this.selecting = false;
    this.selectedIds = [];
  }

  private isSelected(id: string): boolean {
    return this.selectedIds.indexOf(id) >= 0;
  }

  private toggleSelect(id: string): void {
    if (this.isSelected(id)) {
      this.selectedIds = this.selectedIds.filter((x: string) => x !== id);
      if (this.selectedIds.length === 0) {
        this.exitSelectMode();
      }
    } else {
      this.selectedIds = [...this.selectedIds, id];
    }
    HapticService.tap();
  }

  private selectedSessions(): ChatSession[] {
    return this.sessions.filter((s: ChatSession) => this.isSelected(s.id));
  }

  private allSelectedPinned(): boolean {
    const list = this.selectedSessions();
    if (list.length === 0) {
      return false;
    }
    for (const s of list) {
      if (s.pinned !== true) {
        return false;
      }
    }
    return true;
  }

  private confirmPinSelected(): void {
    const list = this.selectedSessions();
    const count = list.length;
    if (count === 0) {
      return;
    }
    const willUnpin = this.allSelectedPinned();
    promptAction.showDialog({
      title: willUnpin ? '取消置顶？' : '置顶这些对话？',
      message: willUnpin
        ? `将把选中的 ${count} 个对话取消置顶。`
        : `将把选中的 ${count} 个对话置顶，置顶的对话会排在最前面。`,
      buttons: [
        { text: '取消', color: '#8A8F99' },
        { text: willUnpin ? '取消置顶' : '置顶', color: '#4D6BFE' }
      ]
    }).then((res) => {
      if (res.index !== 1) {
        return;
      }
      for (const s of list) {
        s.pinned = !willUnpin;
      }
      Store.saveSessions(this.sessions);
      this.sessions = [...this.sessions];
      this.sidebarRev++;
      HapticService.tap();
      console.info(`知星轨 多选 置顶=${!willUnpin} 条数=${count}`);
      this.exitSelectMode();
    });
  }

  private confirmDeleteSelected(): void {
    const list = this.selectedSessions();
    const count = list.length;
    if (count === 0) {
      return;
    }
    promptAction.showDialog({
      title: count === 1 ? this.tt('删除这个对话？') : `${this.tt('删除这')} ${count} ${this.tt('个对话？')}`,
      message: this.tt('删除后会进入归档，30 天内可以复原。'),
      buttons: [
        { text: '取消', color: '#8A8F99' },
        { text: '删除', color: '#E5484D' }
      ]
    }).then((res) => {
      if (res.index !== 1) {
        return;
      }
      this.deleteSelectedNow();
    });
  }

  private stopJobsForSessionIds(ids: string[]): void {
    for (const id of ids) {
      const job = this.streamJobs.get(id);
      if (job !== undefined) {
        this.stopJob(job, false);
      }
      this.streamQueues.delete(id);
    }
  }

  private deleteSelectedNow(): void {
    const ids = this.selectedIds.slice(0);
    if (ids.length === 0) {
      return;
    }
    HapticService.warning();
    const moving = this.sessions.filter((s: ChatSession) => ids.indexOf(s.id) >= 0);
    this.stopJobsForSessionIds(ids);
    this.moveSessionsToArchive(moving);
    this.sessions = this.sessions.filter((s: ChatSession) => ids.indexOf(s.id) < 0);
    Store.saveSessions(this.sessions);
    if (ids.indexOf(this.currentId) >= 0) {
      this.currentId = '';
      this.messages = [];
      this.sendQueue = [];
      Store.currentSessionId = '';
      this.syncCurrentStreaming();
    }
    console.info(`知星轨 多选 删除 条数=${ids.length} 归档=${moving.length}`);
    this.exitSelectMode();
    this.sidebarRev++;
    promptAction.showToast({ message: this.tt('已移入归档，30 天内可复原') });
  }

  private deleteSession(id: string): void {
    const s = this.findSession(id);
    HapticService.warning();
    this.stopJobsForSessionIds([id]);
    if (s !== null) {
      this.moveSessionsToArchive([s]);
    }
    this.sessions = this.sessions.filter((x: ChatSession) => x.id !== id);
    Store.saveSessions(this.sessions);
    if (this.currentId === id) {
      this.currentId = '';
      this.messages = [];
      this.sendQueue = [];
      Store.currentSessionId = '';
      this.syncCurrentStreaming();
    }
    promptAction.showToast({ message: this.tt('已移入归档，30 天内可复原') });
  }

  private sortArchiveSessions(): void {
    this.archiveSessions = [...this.archiveSessions].sort((a: ChatSession, b: ChatSession): number =>
      b.deletedAt - a.deletedAt);
  }

  private loadArchiveSessions(): void {
    this.archiveSessions = Store.loadArchivedSessions();
    this.sortArchiveSessions();
    this.purgeExpiredArchive();
  }

  private purgeExpiredArchive(): void {
    const now = Date.now();
    const kept = this.archiveSessions.filter((s: ChatSession): boolean =>
      s.deletedAt > 0 && now - s.deletedAt < ARCHIVE_RETENTION_MS);
    if (kept.length === this.archiveSessions.length) {
      return;
    }
    const removed = this.archiveSessions.length - kept.length;
    this.archiveSessions = kept;
    if (this.archiveSelectedIds.length > 0) {
      const keepIds = kept.map((s: ChatSession): string => s.id);
      this.archiveSelectedIds = this.archiveSelectedIds.filter((id: string): boolean => keepIds.indexOf(id) >= 0);
    }
    Store.saveArchivedSessions(kept);
    console.info(`知星轨 归档过期清理 删除=${removed} 剩余=${kept.length}`);
  }

  private moveSessionsToArchive(list: ChatSession[]): void {
    if (list.length === 0) {
      return;
    }
    const now = Date.now();
    const ids: string[] = [];
    for (const s of list) {
      s.deletedAt = now;
      ids.push(s.id);
    }
    const kept = this.archiveSessions.filter((a: ChatSession): boolean => ids.indexOf(a.id) < 0);
    this.archiveSessions = [...list, ...kept];
    this.sortArchiveSessions();
    Store.saveArchivedSessions(this.archiveSessions);
    console.info(`知星轨 移入归档 条数=${list.length} 归档总数=${this.archiveSessions.length}`);
  }

  private openArchivePage(): void {
    this.loadArchiveSessions();
    this.archiveSelectedIds = [];
    this.showArchivePage = true;
    AppStorage.setOrCreate('canConsumeBack', true);
  }

  private closeArchivePage(): void {
    this.showArchivePage = false;
    this.archiveSelectedIds = [];
    AppStorage.setOrCreate('canConsumeBack', this.hasCloseableLayer());
  }

  private toggleArchiveSelect(id: string): void {
    if (this.archiveSelectedIds.indexOf(id) >= 0) {
      this.archiveSelectedIds = this.archiveSelectedIds.filter((x: string): boolean => x !== id);
    } else {
      this.archiveSelectedIds = [...this.archiveSelectedIds, id];
    }
    HapticService.tap();
  }

  private allArchiveSelected(): boolean {
    return this.archiveSessions.length > 0 && this.archiveSelectedIds.length === this.archiveSessions.length;
  }

  private toggleArchiveSelectAll(): void {
    if (this.allArchiveSelected()) {
      this.archiveSelectedIds = [];
    } else {
      this.archiveSelectedIds = this.archiveSessions.map((s: ChatSession): string => s.id);
    }
    HapticService.tap();
  }

  private restoreSelectedArchive(): void {
    if (this.archiveSelectedIds.length === 0) {
      return;
    }
    const ids = this.archiveSelectedIds.slice(0);
    const moving = this.archiveSessions.filter((s: ChatSession): boolean => ids.indexOf(s.id) >= 0);
    const remaining = this.archiveSessions.filter((s: ChatSession): boolean => ids.indexOf(s.id) < 0);
    const activeIds = this.sessions.map((s: ChatSession): string => s.id);
    const restored: ChatSession[] = [];
    for (const s of moving) {
      if (activeIds.indexOf(s.id) < 0) {
        s.deletedAt = 0;
        s.unread = false;
        restored.push(s);
        activeIds.push(s.id);
      }
    }
    this.archiveSessions = remaining;
    this.archiveSelectedIds = [];
    Store.saveArchivedSessions(remaining);
    if (restored.length > 0) {
      this.sessions = [...this.sessions, ...restored];
      Store.saveSessions(this.sessions);
      this.sidebarRev++;
    }
    HapticService.success();
    promptAction.showToast({ message: `${this.tt('已复原')} ${restored.length} ${this.tt('个对话')}` });
    console.info(`知星轨 归档复原 条数=${restored.length} 剩余=${remaining.length}`);
  }

  private archiveDateLabel(ms: number): string {
    const d = new Date(ms);
    const two = (n: number): string => n < 10 ? `0${n}` : `${n}`;
    return `${d.getMonth() + 1}-${two(d.getDate())} ${two(d.getHours())}:${two(d.getMinutes())}`;
  }

  private archiveMetaText(s: ChatSession): string {
    const left = Math.max(1, Math.ceil((s.deletedAt + ARCHIVE_RETENTION_MS - Date.now()) / DAY_MS));
    const when = this.archiveDateLabel(s.deletedAt);
    if (this.appLanguage === 'en') {
      return `Deleted ${when} · ${left} days left`;
    }
    return `删除于 ${when} · 剩余 ${left} 天`;
  }

  private togglePin(id: string): void {
    const s = this.findSession(id);
    if (s !== null) {
      HapticService.tap();
      s.pinned = !s.pinned;
      Store.saveSessions(this.sessions);
      this.sessions = [...this.sessions];
    }
  }

  // ---------- 分区 5：抽屉分组与插件开关 ----------
  private messageTalksAt(m: ChatMessage): number {
    if (m.createdAt > 0) {
      return m.createdAt;
    }
    // 兼容没有 createdAt 的旧消息：只有毫秒时间戳级的前缀才当时间，导入源序号（2015 等）忽略。
    const cut = m.id.indexOf('_');
    if (cut > 0) {
      const n = Number(m.id.substring(0, cut));
      if (!isNaN(n) && n > 1000000000000) {
        return n;
      }
    }
    return 0;
  }

  private lastTalkAt(s: ChatSession): number {
    // 不能从消息 id 取时间：DeepSeek 导入消息的 id 前缀是源库序号（1、2、2015…），
    // 曾把 C++ 那条 1812 条消息的会话算成 1970 年。以消息 createdAt 为准，其次才是会话时间兜底。
    let latest = 0;
    for (const m of s.messages) {
      const mt = this.messageTalksAt(m);
      if (mt > latest) {
        latest = mt;
      }
      for (const b of m.branches) {
        const bt = this.messageTalksAt(b);
        if (bt > latest) {
          latest = bt;
        }
      }
    }
    if (latest > 0) {
      return latest;
    }
    if (s.updatedAt > 0) {
      return s.updatedAt;
    }
    return s.createdAt;
  }

  private sessionGroups(): SessionGroup[] {
    const keyword = this.searchDraft.trim();
    const list = this.sessions.filter((s: ChatSession) => {
      if (keyword.length === 0) {
        return true;
      }
      if (s.title.indexOf(keyword) >= 0) {
        return true;
      }
      const hit = s.messages.find((m: ChatMessage) => m.content.indexOf(keyword) >= 0);
      return hit !== undefined;
    });
    const now = new Date();
    const startOfToday = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
    const pinned: ChatSession[] = [];
    const today: ChatSession[] = [];
    const yesterday: ChatSession[] = [];
    const week: ChatSession[] = [];
    const earlier: ChatSession[] = [];
    list.forEach((s: ChatSession) => {
      if (s.pinned) {
        pinned.push(s);
      } else if (this.lastTalkAt(s) >= startOfToday) {
        today.push(s);
      } else if (this.lastTalkAt(s) >= startOfToday - DAY_MS) {
        yesterday.push(s);
      } else if (this.lastTalkAt(s) >= startOfToday - 7 * DAY_MS) {
        week.push(s);
      } else {
        earlier.push(s);
      }
    });
    const cmp = (a: ChatSession, b: ChatSession): number => this.lastTalkAt(b) - this.lastTalkAt(a);
    pinned.sort(cmp);
    today.sort(cmp);
    yesterday.sort(cmp);
    week.sort(cmp);
    earlier.sort(cmp);
    const out: SessionGroup[] = [];
    const addGroup = (label: string, items: ChatSession[]): void => {
      if (items.length > 0) {
        const g = new SessionGroup();
        g.label = label;
        g.list = items;
        out.push(g);
      }
    };
    addGroup(this.tt('置顶'), pinned);
    addGroup(this.tt('今天'), today);
    addGroup(this.tt('昨天'), yesterday);
    addGroup(this.tt('7 天内'), week);
    addGroup(this.tt('更早'), earlier);
    return out;
  }

  private currentModel(): string {
    return Constants.MODEL_MAIN;
  }

  private autoSpeak(msg: ChatMessage): void {
    SpeechService.speak(msg.content, () => {
    }, (err: string) => {
      console.warn(`知星轨 自动朗读失败: ${err}`);
      promptAction.showToast({ message: err });
    });
  }

  private restoreToggleMemory(): void {
    this.webSearchOn = Store.getString(Constants.KEY_WEB_SEARCH) === '1';
  }

  private isWebSearchOn(): boolean {
    return this.webSearchOn;
  }

  private setDeepThink(on: boolean): void {
    this.thinking = on;
    Store.putString(Constants.KEY_DEEP_THINK, on ? '1' : '0');
    if (on) {
      Store.putString(Constants.KEY_TOOL_FRONT, 'atom');
    }
  }

  private toggleWebSearch(on: boolean): void {
    Store.putString(Constants.KEY_WEB_SEARCH, on ? '1' : '0');
    this.webSearchOn = on;
    if (on) {
      Store.putString(Constants.KEY_TOOL_FRONT, 'globe');
    }
  }

  private enabledPluginHint(): string {
    const names = this.plugins.filter((p: PluginItem) => p.enabled).map((p: PluginItem) => p.name);
    return names.length > 0 ? `（已启用插件：${names.join('、')}）` : '';
  }

  // ---------- 分区 6：把一条消息翻译成接口要的格式 ----------
  private async buildApiContent(m: ChatMessage, allowFileId: boolean = false): Promise<string | ContentPart[]> {
    let text = QuoteContextService.expand(m.quotes, m.content, true);
    if (m.role === 'assistant') {
      text = ChatMessage.stripCitationMarks(text, m.sources.length);
    }
    const fileTexts: string[] = [];
    const unreadable: string[] = [];
    for (const a of m.attachments) {
      if (a.kind === 'file' && a.text.length > 0) {
        fileTexts.push(`【附件：${a.name}】\n${a.text}`);
      } else if (a.kind === 'file' && a.serverId.length === 0) {
        // 后台上传可能还没结束；发送前兜底等一次，避免文档静默丢失。
        if (!(await AttachmentService.ensureUploaded(a))) {
          unreadable.push(a.name);
        }
      }
    }
    if (unreadable.length > 0) {
      fileTexts.push(`【附件未能读取：${unreadable.join('、')}】`);
    }
    if (fileTexts.length > 0) {
      text = `${fileTexts.join('\n\n')}\n\n${text}`;
    }
    const docs: Attachment[] = m.attachments.filter((a: Attachment) =>
      a.kind === 'file' && a.serverId.length > 0);
    const images: Attachment[] = m.attachments.filter((a: Attachment) => a.kind === 'image');
    if (images.length === 0 && docs.length > 0 && allowFileId) {
      const docParts: ContentPart[] = [];
      for (const d of docs) {
        docParts.push({ type: 'document', source: { type: 'file', file_id: d.serverId } });
      }
      docParts.push({ type: 'text', text: text.length > 0 ? text : '请阅读并总结这个文件' });
      return docParts;
    }
    if (images.length === 0) {
      return text;
    }
    const parts: ContentPart[] = [];
    if (allowFileId) {
      for (const d of docs) {
        parts.push({ type: 'document', source: { type: 'file', file_id: d.serverId } });
      }
    }
    for (const a of images) {
      if (allowFileId && a.serverId.length > 0) {
        parts.push({ type: 'image', source: { type: 'file', file_id: a.serverId } });
        continue;
      }
      const url = await AttachmentService.readImageAsDataUrl(a.uri);
      if (url !== null) {
        parts.push({ type: 'image_url', image_url: { url: url } });
      }
    }
    if (parts.length === 0) {
      return text;
    }
    if (text.length > 0) {
      parts.push({ type: 'text', text: text });
    }
    return parts;
  }

  // ---------- 分区 7：发消息与流式生成（本文件的核心） ----------
  // ---------- 分区 7.5：逐字泵（打字机 + 节流） ----------

  private static readonly PUMP_INTERVAL: number = 40;

  private clearJobTimer(job: StreamJob): void {
    if (job.pumpTimer !== -1) {
      clearInterval(job.pumpTimer);
      job.pumpTimer = -1;
    }
  }

  private syncCurrentStreaming(): void {
    if (this.currentId.length === 0) {
      this.streaming = false;
      this.liveMsgId = '';
      return;
    }
    const job = this.streamJobs.get(this.currentId);
    this.streaming = job !== undefined && !job.aiMsg.done;
    this.liveMsgId = job !== undefined ? job.aiMsg.id : '';
  }

  private refreshBackgroundKeepAlive(): void {
    try {
      if (this.streamJobs.size > 0) {
        BackgroundKeepAlive.start(getContext(this) as common.UIAbilityContext);
      } else {
        BackgroundKeepAlive.stop(getContext(this) as common.UIAbilityContext);
      }
    } catch (e) {
      console.warn(`知星轨 后台保活切换失败: ${JSON.stringify(e)}`);
    }
  }

  private startJobPump(job: StreamJob): void {
    this.clearJobTimer(job);
    job.pumpStartedAt = Date.now();
    job.pumpTick = 0;
    job.pumpContent = '';
    job.pumpReasoning = '';
    job.pumpHadReasoning = false;
    job.pumpBodyStarted = false;
    job.pumpEnded = false;
    job.aiMsg.done = false;
    job.pumpTimer = setInterval(() => {
      this.tickJobPump(job);
    }, ChatPage.PUMP_INTERVAL);
  }

  private tickJobPump(job: StreamJob): void {
    if (job.cancelled || this.streamJobs.get(job.sessionId) !== job) {
      this.clearJobTimer(job);
      return;
    }
    const msg = job.aiMsg;
    msg.thinkSeconds = Math.max(0, Math.floor((Date.now() - job.pumpStartedAt) / 1000));
    let wrote = false;
    if (job.pumpReasoning.length > 0) {
      const n = Math.max(1, Math.ceil(job.pumpReasoning.length / 6));
      msg.reasoning += job.pumpReasoning.slice(0, n);
      this.appendCotText(msg, job.pumpReasoning.slice(0, n));
      job.pumpReasoning = job.pumpReasoning.slice(n);
      job.pumpHadReasoning = true;
      wrote = true;
    } else if (job.pumpContent.length > 0) {
      const n = Math.max(1, Math.ceil(job.pumpContent.length / 6));
      msg.content += job.pumpContent.slice(0, n);
      job.pumpContent = job.pumpContent.slice(n);
      wrote = true;
      if (job.pumpHadReasoning && !job.pumpBodyStarted) {
        job.pumpBodyStarted = true;
        if (job.sessionId === this.currentId) {
          this.userReadAway = true;
          this.showJumpBtn = true;
          this.jumpAccum = 0;
          console.info('知星轨 正文开始，视角冻结（不再自动贴底）');
        }
      }
    }
    if (!wrote) {
      if (job.pumpEnded) {
        this.finishJob(job);
      }
      return;
    }
    job.pumpTick++;
    if (job.pumpTick % 3 === 0 && !this.userReadAway && job.sessionId === this.currentId) {
      this.scroller.scrollEdge(Edge.Bottom);
    }
  }

  private finishJob(job: StreamJob): void {
    if (job.cancelled || this.streamJobs.get(job.sessionId) !== job) {
      return;
    }
    job.aiMsg.done = true;
    this.clearJobTimer(job);
    this.streamJobs.delete(job.sessionId);
    this.syncCurrentStreaming();
    this.refreshBackgroundKeepAlive();
    const isCurrent = job.sessionId === this.currentId;
    if (isCurrent) {
      if (!this.userReadAway) {
        this.scroller.scrollEdge(Edge.Bottom);
      }
      setTimeout(() => {
        if (!this.showJumpBtn) {
          return;
        }
        if (this.scroller.isAtEnd()) {
          this.showJumpBtn = false;
        }
      }, 140);
    }
    if (isCurrent) {
      AppStorage.setOrCreate('toolStatus', '');
    }
    const svc = job.service;
    job.aiMsg.cotOpen = Store.cotDisplayMode === 'normal';
    if (job.aiMsg.reasoning.length > 0) {
      job.aiMsg.thinkSeconds = Math.max(1, Math.round((Date.now() - job.pumpStartedAt) / 1000));
    }
    job.aiMsg.usageHit = svc.usageHit;
    job.aiMsg.usageMiss = svc.usageMiss;
    job.aiMsg.usageOut = svc.usageOut;
    console.info(`知星轨 用量 命中=${job.aiMsg.usageHit} 未命中=${job.aiMsg.usageMiss} 输出=${job.aiMsg.usageOut}`);
    this.persistSession(job.sessionId);
    this.applyServerTitle(job.sessionId, job.wantTitle, svc.messagesTitle);
    if (job.autoTitle && svc.messagesTitle.trim().length === 0) {
      this.requestAutoTitleFor(job.sessionId);
    }
    if (job.sessionId !== this.currentId) {
      this.markSessionUnread(job.sessionId);
    }
    this.processQueuedAfterJob(job.sessionId);
    console.info(`知星轨 收尾 会话=${job.sessionId} 正文=${job.aiMsg.content.length}字`);
    if (isCurrent && Store.autoRead && job.aiMsg.content.length > 0) {
      this.autoSpeak(job.aiMsg);
    }
  }

  private flushJobContent(job: StreamJob): void {
    const msg = job.aiMsg;
    if (job.pumpReasoning.length > 0) {
      this.appendCotText(msg, job.pumpReasoning);
      msg.reasoning += job.pumpReasoning;
      job.pumpReasoning = '';
    }
    if (job.pumpContent.length > 0) {
      msg.content += job.pumpContent;
      job.pumpContent = '';
    }
  }

  private stopJob(job: StreamJob, persist: boolean): void {
    if (job.cancelled) {
      return;
    }
    job.cancelled = true;
    job.service.cancel();
    this.clearJobTimer(job);
    this.flushJobContent(job);
    job.aiMsg.done = true;
    if (this.streamJobs.get(job.sessionId) === job) {
      this.streamJobs.delete(job.sessionId);
    }
    this.syncCurrentStreaming();
    this.refreshBackgroundKeepAlive();
    if (persist) {
      this.persistSession(job.sessionId);
    }
  }

  private stopAllJobs(persist: boolean): void {
    const jobs: StreamJob[] = [];
    this.streamJobs.forEach((job: StreamJob) => {
      jobs.push(job);
    });
    for (const job of jobs) {
      this.stopJob(job, persist);
    }
  }

  private queueForSession(sessionId: string): PendingSend[] {
    const q = this.streamQueues.get(sessionId);
    return q !== undefined ? q : [];
  }

  private setSessionQueue(sessionId: string, q: PendingSend[]): void {
    if (q.length === 0) {
      this.streamQueues.delete(sessionId);
    } else {
      this.streamQueues.set(sessionId, q);
    }
    if (sessionId === this.currentId) {
      this.sendQueue = q;
    }
  }

  private processQueuedAfterJob(sessionId: string): void {
    const q = this.queueForSession(sessionId);
    if (q.length === 0) {
      return;
    }
    setTimeout(() => {
      const cur = this.queueForSession(sessionId);
      if (cur.length === 0) {
        return;
      }
      const item = cur[0];
      this.setSessionQueue(sessionId, cur.slice(1));
      if (this.streamJobs.has(sessionId)) {
        // 用户在这 200ms 里又发了新消息：这条回到队首，不抢跑。
        this.setSessionQueue(sessionId, [item, ...this.queueForSession(sessionId)]);
        return;
      }
      this.beginSendInSession(sessionId, item.text, item.quotes, item.attachments);
    }, 200);
  }

  private requestAutoTitleFor(sessionId: string): void {
    const s = this.findSession(sessionId);
    if (s === null || s.titleLocked) {
      return;
    }
    const firstUser = s.messages.find((m: ChatMessage) => m.role === 'user');
    if (firstUser === undefined) {
      return;
    }
    const history: ApiMessage[] = [{
      role: 'user',
      content: `为下面这段提问起一个不超过12个字的简短会话标题，只输出标题本身：\n${firstUser.content}`
    }];
    let title = '';
    const svc = new DeepSeekService();
    svc.chatStream(history, Constants.MODEL_MAIN,
      (c: string) => {
        title += c;
      },
      () => {
        const t = title.trim().split('\n')[0];
        if (t.length > 0) {
          s.title = t.length > 20 ? t.substring(0, 20) : t;
          Store.saveSessions(this.sessions);
          this.sessions = [...this.sessions];
          this.sidebarRev++;
        }
      },
      () => {
      });
  }

  private static looksLikeFailure(text: string): boolean {
    if (text.length === 0 || text.length > 80) {
      return false;
    }
    return text.indexOf('请重试') >= 0
      || text.indexOf('请求发起失败') >= 0
      || text.indexOf('接口返回') >= 0
      || text.indexOf('连接中断') >= 0
      || text.indexOf('上下文太长') >= 0;
  }

  private static pickRecentHistory(all: ChatMessage[]): ChatMessage[] {
    const picked: ChatMessage[] = [];
    let chars = 0;
    for (let i = 0; i < all.length; i++) {
      const m = all[i];
      if (m.role !== 'user') {
        continue;
      }
      const next = i + 1 < all.length ? all[i + 1] : undefined;
      const answered = next !== undefined && next.role === 'assistant'
        && !ChatPage.looksLikeFailure(next.content !== undefined ? next.content : '');
      if (answered && next !== undefined) {
        picked.push(m);
        picked.push(next);
        chars += m.content.length + next.content.length;
        i++;
      } else if (i === all.length - 1) {
        picked.push(m);
        chars += m.content.length;
      }
    }
    console.info(`知星轨 历史全量 共=${all.length}条 发送=${picked.length}条 约=${chars}字`);
    return picked;
  }

  private hasServerIdsForSession(sessionId: string): boolean {
    const s = this.findSession(sessionId);
    const msgs = s !== null ? (s.id === this.currentId ? this.messages : s.messages) : this.messages;
    for (const m of msgs) {
      for (const a of m.attachments) {
        if (a.serverId.length > 0) {
          return true;
        }
      }
    }
    return false;
  }

  private clearServerIdsForSession(sessionId: string): number {
    const s = this.findSession(sessionId);
    const msgs = s !== null ? (s.id === this.currentId ? this.messages : s.messages) : this.messages;
    let n = 0;
    for (const m of msgs) {
      for (const a of m.attachments) {
        if (a.serverId.length > 0) {
          a.serverId = '';
          n++;
        }
      }
    }
    if (sessionId === this.currentId) {
      for (const a of this.pendingAttachments) {
        if (a.serverId.length > 0) {
          a.serverId = '';
          n++;
        }
      }
    }
    this.persistSession(sessionId);
    return n;
  }

  private startStreamSafe(
    historyBase: ChatMessage[],
    aiMsg: ChatMessage,
    sessionId: string,
    wantTitle: boolean = false,
    autoTitle: boolean = false
  ): void {
    this.startStream(historyBase, aiMsg, sessionId, wantTitle, autoTitle).catch((error: Error) => {
      console.error(`知星轨 流启动失败 会话=${sessionId}: ${error.message}`);
      const job = this.streamJobs.get(sessionId);
      if (job !== undefined) {
        job.cancelled = true;
        job.service.cancel();
        this.clearJobTimer(job);
        if (this.streamJobs.get(sessionId) === job) {
          this.streamJobs.delete(sessionId);
        }
      }
      aiMsg.done = true;
      if (aiMsg.content.length === 0) {
        aiMsg.content = '请求准备失败，请重试';
      }
      this.syncCurrentStreaming();
      this.refreshBackgroundKeepAlive();
      this.persistSession(sessionId);
      if (sessionId === this.currentId) {
        AppStorage.setOrCreate('toolStatus', '');
        promptAction.showToast({ message: '请求准备失败，请重试' });
      } else {
        this.markSessionUnread(sessionId);
      }
    });
  }

  private async startStream(
    historyBase: ChatMessage[],
    aiMsg: ChatMessage,
    sessionId: string,
    wantTitle: boolean = false,
    autoTitle: boolean = false
  ): Promise<void> {
    if (this.streamJobs.has(sessionId)) {
      console.warn(`知星轨 已存在流任务，跳过重复启动 会话=${sessionId}`);
      return;
    }
    const serverSearch = this.isWebSearchOn();
    const thinking = this.thinking;
    const hint = this.enabledPluginHint();
    const langRule = this.appLanguage === 'en'
      ? 'Always answer in English, regardless of the language the user writes in, unless the user explicitly asks you to switch language.'
      : '始终使用简体中文回答，无论用户用哪种语言提问；除非用户明确要求切换语言。';
    const preset = `${PresetPrompt.buildFor(hint, this.sessionCardId(sessionId))}\n\n${langRule}`;
    const latestReminder = this.latestReminderText();
    const job = new StreamJob(sessionId, aiMsg);
    job.wantTitle = wantTitle;
    job.autoTitle = autoTitle;
    this.streamJobs.set(sessionId, job);
    if (sessionId === this.currentId) {
      this.userReadAway = false;
      this.scroller.scrollEdge(Edge.Bottom);
    }
    this.syncCurrentStreaming();
    this.refreshBackgroundKeepAlive();
    this.startJobPump(job);

    const historyBaseAll = historyBase;
    const history: ApiMessage[] = [];
    const hasImageContext = historyBaseAll.some((m: ChatMessage) =>
      m.attachments.some((a: Attachment) => a.kind === 'image'));
    const hasDocContext = historyBaseAll.some((m: ChatMessage) =>
      m.attachments.some((a: Attachment) => a.kind === 'file' &&
        (a.serverId.length > 0 || (a.text.length === 0 && a.uri.length > 0))));
    const useMessages = serverSearch || hasImageContext || hasDocContext;
    const recent = ChatPage.pickRecentHistory(historyBaseAll);
    for (const m of recent) {
      history.push({ role: m.role, content: await this.buildApiContent(m, useMessages) });
    }
    let historyChars = 0;
    for (const h of history) {
      if (typeof h.content === 'string') {
        historyChars += (h.content as string).length;
      }
    }
    console.info(`知星轨 请求体 会话=${sessionId} 消息=${history.length}条 字符=${historyChars}`);
    if (history.length > 0 && typeof history[0].content === 'string') {
      const sys = history[0].content as string;
      let fp = 0;
      for (let i = 0; i < sys.length; i++) {
        fp = (fp * 31 + sys.charCodeAt(i)) % 1000000007;
      }
      console.info(`知星轨 前缀指纹=${fp} system长度=${sys.length}`);
    }
    const quoted = historyBaseAll.filter((m: ChatMessage) => m.quotes.length > 0);
    if (quoted.length > 0) {
      const last = quoted[quoted.length - 1];
      const expanded = QuoteContextService.expand(last.quotes, last.content, true);
      console.info(`知星轨 引用请求 引用=${last.quotes.length}条 上下文=${expanded.length}字 滑窗=true`);
    }
    if (!useMessages) {
      history.unshift({ role: 'system', content: `${preset}\n\nlatest_reminder: ${latestReminder}` });
    }
    console.info(`知星轨 预填提示词 自定义=${Store.presetPrompt.length > 0} 长度=${preset.length} 搜索=${serverSearch}`);
    console.info(`知星轨 latest_reminder ${latestReminder}`);
    const hasImage = historyBaseAll.some((m: ChatMessage) =>
      m.attachments.some((a: Attachment) => a.kind === 'image'));
    const model = hasImage ? Constants.MODEL_MAIN : this.currentModel();
    aiMsg.model = model;

    const handleDelta = (content: string, reasoning: string): void => {
      if (job.cancelled) {
        return;
      }
      job.pumpContent += content;
      job.pumpReasoning += reasoning;
    };
    const handleDone = (): void => {
      if (job.cancelled) {
        return;
      }
      if (sessionId === this.currentId) {
        AppStorage.setOrCreate('toolStatus', '');
      }
      job.pumpEnded = true;
    };
    const failJob = (err: string): void => {
      if (job.cancelled) {
        return;
      }
      job.cancelled = true;
      job.service.cancel();
      this.clearJobTimer(job);
      job.aiMsg.done = true;
      job.aiMsg.content = err;
      if (this.streamJobs.get(sessionId) === job) {
        this.streamJobs.delete(sessionId);
      }
      this.syncCurrentStreaming();
      this.refreshBackgroundKeepAlive();
      this.persistSession(sessionId);
      if (sessionId === this.currentId) {
        AppStorage.setOrCreate('toolStatus', '');
        promptAction.showToast({ message: err });
      } else {
        this.markSessionUnread(sessionId);
      }
    };
    const handleError = (err: string): void => {
      failJob(err);
    };

    if (useMessages) {
      aiMsg.sources = [];
      aiMsg.browsedPages = 0;
      aiMsg.browseTried = false;
      if (serverSearch && sessionId === this.currentId) {
        AppStorage.setOrCreate('toolStatus', '正在准备联网搜索…');
      }
      const retriedHandleError = (err: string): void => {
        if (job.cancelled) {
          return;
        }
        const looksLikeFileIssue = err === DeepSeekService.FILES_EXPIRED
          || (err.indexOf('返回 400') >= 0 && this.hasServerIdsForSession(sessionId));
        if (looksLikeFileIssue && !job.fileFallbackDone) {
          job.fileFallbackDone = true;
          const cleared = this.clearServerIdsForSession(sessionId);
          console.info(`知星轨 文件引用失效，已清理 ${cleared} 个 id，改用内联图片重试 会话=${sessionId}`);
          job.searchRetried = false;
          const retryRecent: ChatMessage[] = recent;
          void (async () => {
            const rebuilt: ApiMessage[] = [];
            for (const m of retryRecent) {
              rebuilt.push({ role: m.role, content: await this.buildApiContent(m, true) });
            }
            job.service.messagesSearchStream(
              rebuilt, model, preset, latestReminder, handleDelta,
              (progress: SearchProgress) => {
                this.applySearchProgress(aiMsg, progress, sessionId);
              },
              handleDone, retriedHandleError, thinking, wantTitle, serverSearch
            );
          })();
          return;
        }
        if (err.indexOf('搜索连接中断') < 0) {
          handleError(err);
          return;
        }
        if (job.searchRetried) {
          job.searchRetried = false;
          handleError('这个对话的上下文太长，服务端中断了。已自动精简重试仍未成功，建议新建一个对话继续。');
          return;
        }
        job.searchRetried = true;
        console.info(`知星轨 搜索断流，用精简历史重试一次 会话=${sessionId}`);
        if (sessionId === this.currentId) {
          promptAction.showToast({ message: '连接中断，已用更短的上下文重试' });
        }
        let cut = Math.max(0, history.length - 6);
        while (cut < history.length && history[cut].role !== 'user') {
          cut++;
        }
        const shortHistory = history.slice(cut);
        job.service.messagesSearchStream(
          shortHistory, model, preset, latestReminder, handleDelta,
          (progress: SearchProgress) => {
            this.applySearchProgress(aiMsg, progress, sessionId);
          },
          handleDone, handleError, thinking, wantTitle, serverSearch
        );
      };
      job.searchRetried = false;
      job.service.messagesSearchStream(
        history,
        model,
        preset,
        latestReminder,
        handleDelta,
        (progress: SearchProgress) => {
          this.applySearchProgress(aiMsg, progress, sessionId);
        },
        handleDone,
        retriedHandleError,
        thinking,
        wantTitle,
        serverSearch
      );
    } else {
      job.service.chatStream(history, model, handleDelta, handleDone, handleError, thinking);
    }
  }

  private requireApiKey(): boolean {
    if (Store.apiKey.length > 0) {
      return true;
    }
    HapticService.warning();
    promptAction.showToast({ message: this.tt('请先在接口设置中填入 DeepSeek API Key') });
    this.showAttach = false;
    this.showApi = true;
    return false;
  }

  private async send(text: string, quotes: QuoteContext[] = [], queuedAttachments?: Attachment[]): Promise<void> {
    if (!this.requireApiKey()) {
      return;
    }
    let attachments = queuedAttachments;
    if (attachments === undefined) {
      this.showAttach = false;
      this.suggestions = [];
      if (this.modernLayout) {
        attachments = this.pendingAttachments;
        this.pendingAttachments = [];
        if (attachments.some((a: Attachment) => a.kind === 'image')) {
          this.imageAnalyzeSeq++;
          this.analyzingImage = false;
          this.pickedSuggestion = '';
        }
      }
      if (attachments === undefined) {
        attachments = this.pendingAttachments;
        this.pendingAttachments = [];
      }
    }
    const frozenQuotes = quotes.map((q: QuoteContext): QuoteContext => q.copy());
    let sid = this.currentId;
    if (sid.length === 0) {
      const s = ChatSession.create();
      s.featureCardId = this.draftFeatureCardId;
      this.draftFeatureCardId = '';
      this.currentId = s.id;
      this.messages = s.messages;
      this.sessions = [s, ...this.sessions];
      Store.currentSessionId = s.id;
      sid = s.id;
      this.syncCurrentStreaming();
    }
    const existing = this.streamJobs.get(sid);
    if (existing !== undefined) {
      if (Store.sendBusyMode === 'cut') {
        // 只截断当前会话；别的会话后台生成不受影响。
        this.stopJob(existing, true);
        setTimeout(() => {
          if (!this.streamJobs.has(sid)) {
            this.beginSendInSession(sid, text, frozenQuotes, attachments);
          }
        }, 40);
        return;
      }
      const pending = new PendingSend();
      pending.text = text;
      pending.quotes = frozenQuotes;
      pending.attachments = attachments;
      const q = this.queueForSession(sid);
      this.setSessionQueue(sid, [...q, pending]);
      promptAction.showToast({ message: `已排队，当前回答结束后自动发送（共 ${this.queueForSession(sid).length} 条）` });
      return;
    }
    this.beginSendInSession(sid, text, frozenQuotes, attachments);
  }

  private beginSendInSession(sessionId: string, text: string, quotes: QuoteContext[], attachments?: Attachment[]): void {
    if (this.streamJobs.has(sessionId)) {
      return;
    }
    const s = this.findSession(sessionId);
    if (s === null) {
      return;
    }
    const isCurrent = sessionId === this.currentId;
    const target = isCurrent ? this.messages : s.messages;
    const userMsg = ChatMessage.create('user', text);
    userMsg.quotes = quotes;
    userMsg.attachments = attachments !== undefined ? attachments : [];
    const aiMsg = ChatMessage.create('assistant', '', this.currentModel());
    aiMsg.cotOpen = Store.cotDisplayMode === 'normal';
    const next = [...target, userMsg, aiMsg];
    if (isCurrent) {
      this.messages = next;
    }
    s.messages = next;
    s.updatedAt = Date.now();
    const firstExchange = next.length === 2;
    const wantServerTitle = firstExchange && s.titleLocked !== true;
    this.persistSession(sessionId);
    if (isCurrent) {
      this.scroller.scrollEdge(Edge.Bottom);
    }
    this.startStreamSafe(next.slice(0, next.length - 1), aiMsg, sessionId, wantServerTitle, firstExchange);
  }

  // ---------- 分区 8：分支、重新生成、编辑 ----------
  private clearMessageSelection(): void {
    this.selectingUntil = 0;
    AppStorage.setOrCreate('textSelecting', false);
    const cur = AppStorage.get<number>('selectionReset');
    AppStorage.setOrCreate('selectionReset', (cur !== undefined ? cur : 0) + 1);
  }

  private withdrawMessage(msg: ChatMessage): void {
    this.clearMessageSelection();
    if (this.streaming) {
      promptAction.showToast({ message: this.tt('正在生成，完成后再撤回') });
      return;
    }
    const idx = this.messages.findIndex((m: ChatMessage) => m.id === msg.id);
    if (idx < 0 || this.messages[idx].role !== 'user') {
      return;
    }
    this.getUIContext().getFocusController().clearFocus();
    promptAction.showDialog({
      title: this.tt('撤回这条消息？'),
      message: this.tt('撤回后，这条消息和对应的回答会一起移除，后续上下文也不再包含它们。'),
      buttons: [
        { text: this.tt('取消'), color: '#8A8F99' },
        { text: this.tt('撤回'), color: '#E5484D' }
      ]
    }).then((res) => {
      if (res.index === 1) {
        this.removeExchange(msg.id);
      }
    }).catch((error: Error) => {
      console.warn(`知星轨 撤回确认框失败: ${error.message}`);
    });
  }

  private removeExchange(userId: string): void {
    if (this.streaming) {
      promptAction.showToast({ message: this.tt('正在生成，完成后再撤回') });
      return;
    }
    const idx = this.messages.findIndex((m: ChatMessage) => m.id === userId);
    if (idx < 0 || this.messages[idx].role !== 'user') {
      return;
    }
    let end = idx + 1;
    while (end < this.messages.length && this.messages[end].role === 'assistant') {
      end++;
    }
    const removed = this.messages.slice(idx, end);
    const next = this.messages.slice(0, idx).concat(this.messages.slice(end));
    const usageId = this.usageMsg !== null ? this.usageMsg.id : '';
    if (usageId.length > 0 && removed.some((m: ChatMessage) => m.id === usageId)) {
      this.usageMsg = null;
      this.showUsage = false;
    }
    if (this.feedbackMsgId.length > 0 && removed.some((m: ChatMessage) => m.id === this.feedbackMsgId)) {
      this.feedbackMsgId = '';
    }
    if (this.editingId.length > 0 && removed.some((m: ChatMessage) => m.id === this.editingId)) {
      this.showEdit = false;
      this.editingId = '';
    }
    if (this.ttsSpeaking && removed.some((m: ChatMessage) => m.role === 'assistant')) {
      SpeechService.stopSpeaking();
    }
    this.messages = next;
    const s = this.findSession(this.currentId);
    if (s !== null) {
      s.messages = next;
      s.updatedAt = Date.now();
      this.sessions = [...this.sessions];
      Store.saveSessions(this.sessions);
      Store.currentSessionId = this.currentId;
    }
    HapticService.warning();
    promptAction.showToast({ message: this.tt('已撤回') });
    console.info(`知星轨 撤回 会话=${this.currentId} 位置=${idx} 删除=${end - idx}条 剩余=${next.length}条`);
  }

  private regenerate(msg: ChatMessage): void {
    console.info(`知星轨 收到重新生成请求 streaming=${this.streaming} id=${msg.id}`);
    if (this.streaming) {
      return;
    }
    const idx = this.messages.findIndex((m: ChatMessage) => m.id === msg.id);
    if (idx < 0) {
      return;
    }
    const base = this.messages.slice(0, idx);
    msg.branches = [...msg.branches, msg.snapshot()];
    msg.content = '';
    msg.reasoning = '';
    msg.cotSteps = [];
    msg.done = false;
    msg.sources = [];
    msg.browsedPages = 0;
    msg.browseTried = false;
    msg.thinkSeconds = 0;
    msg.cotOpen = Store.cotDisplayMode === 'normal';
    msg.model = this.currentModel();
    msg.branchIdx = msg.branches.length;
    this.startStreamSafe(base, msg, this.currentId);
  }

  private switchBranch(msg: ChatMessage, idx: number): void {
    const clamped = Math.max(0, Math.min(idx, msg.branches.length));
    msg.branchIdx = clamped;
  }

  private editMessage(msg: ChatMessage): void {
    if (this.streaming) {
      return;
    }
    this.editingId = msg.id;
    this.editDraft = msg.content;
    this.showEdit = true;
    AppStorage.setOrCreate('canConsumeBack', true);
  }

  private confirmEdit(): void {
    const text = this.editDraft.trim();
    this.showEdit = false;
    if (text.length === 0 || this.streaming) {
      return;
    }
    const idx = this.messages.findIndex((m: ChatMessage) => m.id === this.editingId);
    if (idx < 0) {
      return;
    }
    const userMsg = this.messages[idx];
    if (userMsg.content === text) {
      return;
    }
    userMsg.branches = [...userMsg.branches, userMsg.snapshot()];
    userMsg.content = text;
    userMsg.branchIdx = userMsg.branches.length;

    const base = this.messages.slice(0, idx + 1);
    const aiMsg = ChatMessage.create('assistant', '', this.currentModel());
    aiMsg.cotOpen = Store.cotDisplayMode === 'normal';
    if (idx + 1 < this.messages.length && this.messages[idx + 1].role === 'assistant') {
      aiMsg.branches = [this.messages[idx + 1].snapshot()];
      aiMsg.branchIdx = 1;
    }
    this.messages = [...base, aiMsg];
    this.persistCurrent();
    this.startStreamSafe(base, aiMsg, this.currentId);
  }

  private stopStreaming(): void {
    const job = this.streamJobs.get(this.currentId);
    if (job === undefined) {
      this.syncCurrentStreaming();
      return;
    }
    // 只停当前会话；其它会话的后台流继续。
    this.stopJob(job, true);
  }

  private pickerCards(kind: string): FeatureCard[] {
    return Store.loadFeatureCards().filter((c: FeatureCard): boolean => c.kind === kind);
  }

  private tt(zh: string): string {
    return this.appLanguage === 'en' ? L(zh) : zh;
  }

  @Builder
  pickerSection(title: string, first: boolean) {
    Column() {
      if (!first) {
        Divider()
          .color(Colors.divider())
          .margin({ left: 20, right: 20, top: 6, bottom: 6 })
      }
      Text(title)
        .fontSize(13)
        .fontColor(Colors.textSecondary())
        .width('100%')
        .padding({ left: 20, right: 20, top: first ? 0 : 4, bottom: 6 })
    }
    .width('100%')
  }

  @Builder
  pickerRow(label: string, cardId: string) {
    Row() {
      Text(label)
        .fontSize(15)
        .fontColor(Colors.textPrimary())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (this.cardPickerCurrent === cardId) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(16)
          .fontColor([Colors.brand()])
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 12, bottom: 12 })
    .borderRadius(10)
    .backgroundColor(this.cardPickerCurrent === cardId ? Colors.sessionActive() : Color.Transparent)
    .clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick(() => {
      this.applyCardToSession(this.cardPickerSessionId, cardId);
    })
  }

  @Builder
  cardPickerSheet() {
    Column({ space: 0 }) {
      Text(this.tt('这个对话使用'))
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor(Colors.textPrimary())
        .width('100%')
        .padding({ left: 20, right: 20, top: 18, bottom: 4 })
      Text(this.tt('只影响这个对话；新对话默认只有系统提示词'))
        .fontSize(12)
        .fontColor(Colors.textSecondary())
        .width('100%')
        .padding({ left: 20, right: 20, bottom: 10 })

      Scroll() {
        Column({ space: 2 }) {
          this.pickerSection('系统提示词', true)
          this.pickerRow('仅系统提示词', '')

          if (this.pickerCards('thinking').length > 0) {
            this.pickerSection('思考提示词', false)
            ForEach(this.pickerCards('thinking'), (c: FeatureCard) => {
              this.pickerRow(c.name.length > 0 ? c.name : '未命名思考提示词', c.id)
            }, (c: FeatureCard) => `${this.isDark ? 'd' : 'l'}_t_${c.id}`)
          }

          if (this.pickerCards('role').length > 0) {
            this.pickerSection('角色卡', false)
            ForEach(this.pickerCards('role'), (c: FeatureCard) => {
              this.pickerRow(c.name.length > 0 ? c.name : '未命名角色卡', c.id)
            }, (c: FeatureCard) => `${this.isDark ? 'd' : 'l'}_r_${c.id}`)
          }

          if (Store.loadFeatureCards().length === 0) {
            Text(this.tt('还没有提示词卡，去「设置 → 预填提示词」里新建或导入'))
              .fontSize(12)
              .fontColor(Colors.textSecondary())
              .width('100%')
              .padding({ left: 20, right: 20, top: 14, bottom: 14 })
          }
        }
        .width('100%')
        .padding({ bottom: 12 })
      }
      .constraintSize({ maxHeight: 380 })
      .scrollBar(BarState.Off)
      .width('100%')
    }
    .width('100%')
  }

  // ---------- 分区 9：左侧抽屉（会话列表） ----------
  // ---------- 抽屉 ----------

  @Builder
  sessionActionMenu() {
    Column() {
      this.sessionActionRow($r('sys.symbol.pencil_line'), '重命名', Colors.textPrimary(), 'rename', true)
      this.sessionActionRow($r('sys.symbol.pin'),
        this.findSession(this.sessionMenuId)?.pinned === true ? '取消置顶' : '置顶',
        Colors.textPrimary(), 'pin', true)
      this.sessionActionRow($r('sys.symbol.list_bullet'), '多选', Colors.textPrimary(), 'select', true)
      this.sessionActionRow($r('sys.symbol.trash'), '删除', Colors.record(), 'delete', false)
    }
    .id('sessionActionMenu')
    .width(208)
    .padding({ top: 6, bottom: 6 })
    .backgroundColor(Colors.standardFill())
    .border(Colors.standardEdge())
    .borderRadius(18)
    .shadow(Colors.standardShadow())
  }

  @Builder
  sessionActionRow(icon: Resource, label: string, tint: string, action: string, divider: boolean) {
    Column() {
      Row({ space: 14 }) {
        SymbolGlyph(icon)
          .fontSize(20)
          .fontColor([tint])
        Text(label)
          .fontSize(16)
          .fontColor(tint)
      }
      .id(`sessionAction_${action}`)
      .width('100%')
      .height(52)
      .padding({ left: 18, right: 18 })
      .alignItems(VerticalAlign.Center)
      .clickEffect({ level: ClickEffectLevel.LIGHT })
      .onClick(() => {
        this.handleSessionMenuAction(action);
      })
      if (divider) {
        Divider()
          .color(Colors.divider())
          .margin({ left: 18, right: 18 })
      }
    }
    .width('100%')
  }

  private showUndeveloped(name: string): void {
    promptAction.showDialog({
      title: name,
      message: '尚未开发，敬请期待。',
      buttons: [{ text: '知道了', color: '#4D6BFE' }]
    });
  }

  private confirmDsh(): void {
    promptAction.showDialog({
      title: '进入 DSH 模式？',
      message: '手机版 DSH 尚未开发完成。',
      buttons: [
        { text: '取消', color: '#8A8F99' },
        { text: '进入', color: '#4D6BFE' }
      ]
    }).then((res) => {
      if (res.index === 1) {
        this.showUndeveloped('手机版 DSH');
      }
    });
  }

  private appendCotText(msg: ChatMessage, chunk: string): void {
    if (chunk.length === 0) {
      return;
    }
    const last = msg.cotSteps.length > 0 ? msg.cotSteps[msg.cotSteps.length - 1] : null;
    if (last !== null && last.kind === 'think') {
      last.text += chunk;
      msg.cotSteps = msg.cotSteps.slice(0);
    } else {
      const step = new CotStep();
      step.kind = 'think';
      step.text = chunk;
      msg.cotSteps = msg.cotSteps.concat([step]);
    }
  }

  private pushCotEvent(msg: ChatMessage, kind: string, count: number): void {
    for (let i = msg.cotSteps.length - 1; i >= 0; i--) {
      const prev = msg.cotSteps[i];
      if (prev.kind === 'think') {
        continue;
      }
      if (prev.kind === kind) {
        prev.count = count;
        msg.cotSteps = msg.cotSteps.slice(0);
        return;
      }
      break;
    }
    const step = new CotStep();
    step.kind = kind;
    step.count = count;
    msg.cotSteps = msg.cotSteps.concat([step]);
  }

  private markSessionUnread(id: string): void {
    const s = this.findSession(id);
    if (s === null) {
      return;
    }
    s.unread = true;
    this.sessions = [...this.sessions];
    this.sidebarRev++;
    console.info(`知星轨 侧栏蓝点 ${s.title.length > 0 ? s.title : s.id}`);
  }

  private applySearchProgress(msg: ChatMessage, progress: SearchProgress, sessionId: string): void {
    const beforeSources = msg.sources.length;
    const beforePages = msg.browsedPages;
    msg.sources = progress.sources.slice(0);
    msg.browsedPages = progress.browsedPages;
    msg.browseTried = progress.browseTried;
    if (msg.sources.length > beforeSources) {
      this.pushCotEvent(msg, 'search', msg.sources.length);
    }
    if (msg.browsedPages !== beforePages) {
      this.pushCotEvent(msg, 'browse', msg.browsedPages);
    }
    if (sessionId === this.currentId) {
      AppStorage.setOrCreate('toolStatus', progress.status);
    }
  }

  private openDrawer(): void {
    this.composerVoice = '';
    if (AppStorage.get<boolean>('editorOpen') === true) {
      return;
    }
    AppStorage.setOrCreate('textSelecting', false);
    // 打开侧栏是交互路径：不再在这里同步保存整表 sessions.json（此前远古每次打开都会
    // 整表序列化+写 ~11MB，松手吸附卡约 100ms）；发送/流式完成/会话切换的保存点不变。
    if (!this.modernLayout || this.inputFocused || this.keyboardH > 0) {
      this.closeKbTick++;
    }
    this.drawerShown = true;
    this.drawerRatio = 1;
    AppStorage.setOrCreate('canConsumeBack', true);
  }

  private closeDrawer(): void {
    if (this.modernLayout && this.drawerRatio > 0) {
      this.snapDrawerTo(false);
    } else {
      this.finishDrawerClose();
    }
  }

  private finishDrawerClose(): void {
    this.drawerShown = false;
    this.drawerRatio = 0;
    this.drawerPromptPickerShown = false;
    this.promptSearchDraft = '';
    if (this.modernLayout && this.keyboardH <= 0 && !this.inputFocused) {
      return;
    }
    this.closeKbTick = this.closeKbTick + 1;
    inputMethod.getController().stopInputSession().catch((e: BusinessError) => {
      console.info(`知星轨 侧栏收键盘 skipped: ${e.code}`);
    });
  }

  private closeDrawerPromptPicker(): void {
    const wasShown = this.drawerPromptPickerShown;
    this.drawerPromptPickerShown = false;
    this.promptSearchDraft = '';
    if (wasShown) {
      inputMethod.getController().stopInputSession().catch((e: BusinessError) => {
        console.info(`知星轨 提示词搜索收键盘 skipped: ${e.code}`);
      });
    }
  }

  private toggleDrawerPromptPicker(): void {
    HapticService.selection();
    if (this.drawerPromptPickerShown) {
      this.closeDrawerPromptPicker();
      return;
    }
    this.promptSearchDraft = '';
    this.closeKbTick = this.closeKbTick + 1;
    inputMethod.getController().stopInputSession().catch((e: BusinessError) => {
      console.info(`知星轨 提示词展开收键盘 skipped: ${e.code}`);
    });
    this.drawerPromptPickerShown = true;
    console.info(`知星轨 侧栏提示词展开 session=${this.currentId || '新对话'} 当前=${this.sessionCardId(this.currentId)}`);
  }

  private sessionCardId(id: string): string {
    if (id.length === 0) {
      return this.draftFeatureCardId;
    }
    const s = this.findSession(id);
    return s !== null ? s.featureCardId : '';
  }

  private drawerPromptCards(): FeatureCard[] {
    const keyword = this.promptSearchDraft.trim().toLowerCase();
    const cards = Store.loadFeatureCards();
    if (keyword.length === 0) {
      return cards;
    }
    return cards.filter((c: FeatureCard): boolean => {
      const kind = c.kind === 'role' ? '角色卡' : '思考提示词';
      const haystack = `${c.name} ${kind} ${c.tags} ${c.summary()}`.toLowerCase();
      return haystack.includes(keyword);
    });
  }

  private cardName(id: string): string {
    if (id.length === 0) {
      return '仅系统提示词';
    }
    const cards = Store.loadFeatureCards();
    for (const c of cards) {
      if (c.id === id) {
        return c.name;
      }
    }
    return '已删除的卡';
  }

  private openCardPicker(id: string): void {
    this.cardPickerSessionId = id;
    this.cardPickerCurrent = this.sessionCardId(id);
    this.closeDrawer();
    this.cardPickerVisible = true;
    AppStorage.setOrCreate('canConsumeBack', true);
  }

  private applyCardToSession(id: string, cardId: string): void {
    this.cardPickerVisible = false;
    this.closeDrawerPromptPicker();
    if (id.length === 0) {
      if (this.draftFeatureCardId !== cardId) {
        this.draftFeatureCardId = cardId;
        console.info(`知星轨 新对话选卡 id=${cardId} 名称=${this.cardName(cardId)}`);
        promptAction.showToast({ message: `新对话将使用「${this.cardName(cardId)}」` });
      }
      return;
    }
    const s = this.findSession(id);
    if (s === null || s.featureCardId === cardId) {
      return;
    }
    const count = s.messages.length;
    if (count === 0) {
      s.featureCardId = cardId;
      Store.saveSessions(this.sessions);
      this.sessions = [...this.sessions];
      console.info(`知星轨 会话选卡 session=${id} id=${cardId} 名称=${this.cardName(cardId)}`);
      promptAction.showToast({ message: '已切换为「' + this.cardName(cardId) + '」' });
      return;
    }
    promptAction.showDialog({
      title: '切换提示词？',
      message: `只影响之后的回答，已有 ${count} 条消息不变。`,
      buttons: [
        { text: '取消', color: Colors.textSecondary() },
        { text: '切换', color: Colors.brand() }
      ]
    }).then((res) => {
      console.info(`知星轨 角色卡 确认弹层 index=${res.index}`);
      if (res.index === 1) {
        s.featureCardId = cardId;
        Store.saveSessions(this.sessions);
        this.sessions = [...this.sessions];
        console.info(`知星轨 会话选卡 session=${id} id=${cardId} 名称=${this.cardName(cardId)}`);
        promptAction.showToast({ message: '已切换为「' + this.cardName(cardId) + '」，只影响之后的回答' });
      }
    });
  }

  private promptCardsOf(kind: string): FeatureCard[] {
    return this.drawerPromptCards().filter((c: FeatureCard): boolean => c.kind === kind);
  }

  @Builder
  drawerPromptSection(title: string, first: boolean) {
    Column() {
      if (!first) {
        Divider()
          .strokeWidth(0.6)
          .color(Colors.border())
          .margin({ top: 6, bottom: 2 })
      }
      Text(title)
        .fontSize(12)
        .fontColor(Colors.textSecondary())
        .width('100%')
        .padding({ left: 2, top: 4, bottom: 2 })
    }
    .width('100%')
  }

  @Builder
  drawerPromptOption(cardId: string, name: string, detail: string, selected: boolean) {
    Row({ space: 10 }) {
      Column({ space: 3 }) {
        Text(name)
          .fontSize(15)
          .fontWeight(selected ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(selected ? Colors.brand() : Colors.textPrimary())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (detail.length > 0) {
          Text(detail)
            .fontSize(11)
            .fontColor(Colors.textSecondary())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (selected) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(18)
          .fontColor([Colors.brand()])
      }
    }
    .id(`drawerPromptOption_${cardId.length > 0 ? cardId : 'system'}`)
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .borderRadius(12)
    .backgroundColor(selected ? Colors.sessionActive() : Color.Transparent)
    .clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick(() => {
      this.applyCardToSession(this.currentId, cardId);
    })
  }

  @Builder
  drawerPromptPicker() {
    Column({ space: 8 }) {
      Column({ space: 2 }) {
        Text(this.tt('选择提示词'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(Colors.textPrimary())
          .width('100%')
        Text(`当前：${this.cardName(this.sessionCardId(this.currentId))} · 仅这个对话生效`)
          .fontSize(11)
          .fontColor(Colors.textSecondary())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding({ left: 4, right: 4 })

      Scroll() {
        Column({ space: 2 }) {
          this.drawerPromptSection('系统提示词', true)
          this.drawerPromptOption('', '仅系统提示词', '',
            this.sessionCardId(this.currentId).length === 0)

          if (this.promptCardsOf('thinking').length > 0) {
            this.drawerPromptSection('思考提示词', false)
            ForEach(this.promptCardsOf('thinking'), (c: FeatureCard) => {
              this.drawerPromptOption(c.id, c.name, '', this.sessionCardId(this.currentId) === c.id)
            }, (c: FeatureCard) => `${this.isDark ? 'd' : 'l'}_t_${c.id}`)
          }

          if (this.promptCardsOf('role').length > 0) {
            this.drawerPromptSection('角色卡', false)
            ForEach(this.promptCardsOf('role'), (c: FeatureCard) => {
              this.drawerPromptOption(c.id, c.name, '', this.sessionCardId(this.currentId) === c.id)
            }, (c: FeatureCard) => `${this.isDark ? 'd' : 'l'}_r_${c.id}`)
          }
          if (this.drawerPromptCards().length === 0) {
            Text(this.promptSearchDraft.trim().length > 0 ? '没有匹配的提示词' : '还没有特征卡，去「设置 → 预填提示词」里创建')
              .id('drawerPromptEmpty')
              .fontSize(12)
              .fontColor(Colors.textSecondary())
              .width('100%')
              .padding({ left: 12, right: 12, top: 16, bottom: 12 })
          }
        }
        .width('100%')
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .id('drawerPromptPickerCard')
    .width('100%')
    .height(this.landscape() ? 210 : 310)
    .padding(12)
    .backgroundColor(Color.Transparent)
    // 展开时滑入；收起立即移除内容，避免面板缩窄过程中把提示词卡片挤成竖向白条
    .transition(TransitionEffect.asymmetric(
      TransitionEffect.move(TransitionEdge.BOTTOM).animation({ duration: 180, curve: Curve.EaseOut }),
      TransitionEffect.IDENTITY))
  }

  @Builder
  drawerFeature(icon: Resource, title: string, key: string) {
    Row({ space: 14 }) {
      SymbolGlyph(icon)
        .fontSize(20)
        .fontColor([Colors.textPrimary()])
      Text(title)
        .fontSize(16)
        .fontColor(Colors.textPrimary())
    }
    .id(`drawerFeature_${key}`)
    .width('100%')
    .height(50)
    .padding({ left: 22, right: 22 })
    .borderRadius(12)
    .clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick(() => {
      this.showUndeveloped(title);
    })
  }

  private drawerWidth(): number {
    if (this.landscape()) {
      return Math.max(220, Math.min(340, this.viewportWidth / 3));
    }
    return this.viewportWidth * (this.modernLayout ? 0.85 : 0.8);
  }

  private drawerSearchWidth(): number {
    const contentWidth = Math.max(0, this.drawerWidth() - 32);
    if (!this.drawerPromptPickerShown) {
      return Math.max(0, contentWidth - 50);
    }
    return Math.max(96, Math.min(132, contentWidth * 0.42));
  }

  private drawerPromptAssemblyWidth(): number {
    if (!this.drawerPromptPickerShown) {
      return 40;
    }
    return Math.max(0, this.drawerWidth() - 32 - 10 - this.drawerSearchWidth());
  }

  private drawerCloseWidth(): number {
    return Math.max(0, this.viewportWidth - this.drawerWidth());
  }

  @Styles
  standardControl() {
    .backgroundColor(Colors.standardFill())
    .border(Colors.standardEdge())
    .shadow(Colors.standardShadow())
  }

  @Builder
  drawerPanel() {
    Column() {
      Row() {
        if (this.selecting) {
          Text(`已选择 ${this.selectedIds.length} 个对话`)
            .id('drawerSelectCount')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(Colors.textPrimary())

          Blank()

          Stack() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(16)
              .fontColor([Colors.textPrimary()])
          }
          .id('drawerSelectExit')
          .width(40)
          .height(40)
          .borderRadius(20)
          .backgroundColor(Colors.glassChip())
          .shadow({ radius: 12, color: Colors.glassShadow(), offsetY: 3 })
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            this.exitSelectMode();
          })
        } else {
        Button() {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.square_grid_2x2'))
              .fontSize(17)
              .fontColor([Colors.textPrimary()])
            Text(this.tt('手机版 DSH'))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(Colors.textPrimary())
          }
          .height(40)
          .padding({ left: 14, right: 14 })
          .borderRadius(20)
          .clip(true)
          .backgroundColor(Color.Transparent)
          .backgroundEffect({
            radius: Colors.glassRadiusThin(),
            saturation: Colors.liquidSaturation(),
            brightness: Colors.liquidBrightness(),
            color: Colors.liquidTint(),
            adaptiveColor: AdaptiveColor.DEFAULT
          })
          .border({ width: 1, color: Colors.liquidEdge() })
          .shadow({ radius: 16, color: Colors.liquidShadow(), offsetY: 4 })
        }
        .id('drawerDsh')
        .type(ButtonType.Normal)
        .height(40)
        .padding(0)
        .backgroundColor(Color.Transparent)
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.confirmDsh();
        })

        Blank()

        Row() {
          SymbolGlyph($r('sys.symbol.gearshape'))
            .fontSize(20)
            .fontColor([Colors.textPrimary()])
        }
        .id('drawerSettings')
        .width(40)
        .height(40)
        .justifyContent(FlexAlign.Center)
        .borderRadius(20)
        .backgroundColor(Colors.glassChip())
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.closeDrawer();
          this.showSettings = true;
          AppStorage.setOrCreate('canConsumeBack', true);
        })
        }
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: this.statusBarH + 12, bottom: 20 })

      Stack({ alignContent: Alignment.Bottom }) {
        Refresh({ refreshing: $$this.drawerRefreshing }) {
          List({ space: 2 }) {
            ListItem() {
              Column() {
                Column({ space: 4 }) {
                  this.drawerFeature($r('sys.symbol.square_grid_2x2'), '插件', 'plugins')
                  this.drawerFeature($r('sys.symbol.drop'), '养鱼', 'fish')
                  this.drawerFeature($r('sys.symbol.link'), '远程控制', 'remote')
                }
                .id('drawerFeatureSection')
                .width('100%')
                .padding({ bottom: 14 })

                Divider().color(Colors.divider())
              }
              .width('100%')
            }

            ForEach(this.sessionGroups(), (g: SessionGroup) => {
              ListItem() {
                Text(g.label)
                  .fontSize(12)
                  .fontColor(Colors.textSecondary())
                  .width('100%')
                  .padding({ left: 20, top: 12, bottom: 4 })
              }
              ForEach(g.list, (s: ChatSession) => {
                ListItem() {
                  Row() {
                    Column({ space: 2 }) {
                      Row({ space: 6 }) {
                        if (this.selecting) {
                          Stack() {
                            if (this.isSelected(s.id)) {
                              SymbolGlyph($r('sys.symbol.checkmark'))
                                .fontSize(12)
                                .fontColor([Color.White])
                            }
                          }
                          .id(`sessionCheck_${s.id}`)
                          .width(20)
                          .height(20)
                          .borderRadius(10)
                          .backgroundColor(this.isSelected(s.id) ? Colors.brand() : Color.Transparent)
                          .border({ width: this.isSelected(s.id) ? 0 : 1.5, color: Colors.border() })
                        }
                        Text(s.title.length > 0 ? s.title : '新对话')
                          .fontSize(15)
                          .fontColor(s.id === this.currentId ? Colors.brand() : Colors.textPrimary())
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .layoutWeight(1)
                        if (s.unread) {
                          Circle()
                            .id(`sessionUnread_${s.id}`)
                            .width(7)
                            .height(7)
                            .fill(Colors.brand())
                        }
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Center)
                      if (s.featureCardId.length > 0) {
                        Text(this.cardName(s.featureCardId))
                          .fontSize(11)
                          .fontColor(Colors.textSecondary())
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .width('100%')
                      }
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)

                    if (s.id === this.currentId && !this.selecting) {
                      Row({ space: 3 }) {
                        Circle().width(4).height(4).fill(Colors.textSecondary())
                        Circle().width(4).height(4).fill(Colors.textSecondary())
                        Circle().width(4).height(4).fill(Colors.textSecondary())
                      }
                      .id(`sessionMore_${s.id}`)
                      .width(32)
                      .height(32)
                      .justifyContent(FlexAlign.Center)
                      .borderRadius(16)
                      .clickEffect({ level: ClickEffectLevel.LIGHT })
                      .accessibilityText('更多操作')
                      .onClick(() => {
                        this.openSessionMenu(s.id);
                      })
                    }
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)
                  .padding({ left: 20, right: 20, top: 14, bottom: 14 })
                  .borderRadius(10)
                  .backgroundColor(s.id === this.currentId ? Colors.sessionActive() : Color.Transparent)
                  .clickEffect({ level: ClickEffectLevel.LIGHT })
                  .onClick(() => {
                    if (this.selecting) {
                      this.toggleSelect(s.id);
                    } else {
                      this.openSession(s.id);
                    }
                  })
                }
                .gesture(LongPressGesture({ repeat: false, duration: 420 })
                  .onAction(() => {
                    if (!this.selecting) {
                      this.openSessionMenu(s.id);
                    }
                  }))
                .bindPopup(this.sessionMenuId === s.id, {
                  builder: this.sessionActionMenu,
                  placement: Placement.Bottom,
                  popupColor: Color.Transparent,
                  enableArrow: false,
                  autoCancel: true,
                  mask: false,
                  onStateChange: (e) => {
                    if (!e.isVisible && this.sessionMenuId === s.id) {
                      this.sessionMenuId = '';
                    }
                  }
                })
              }, (s: ChatSession) => `${this.isDark ? 'd' : 'l'}_${s.id}_${s.unread ? 1 : 0}_${this.selecting ? 1 : 0}_${this.isSelected(s.id) ? 1 : 0}_${this.sidebarRev}`)
            }, (g: SessionGroup) => `${this.isDark ? 'd' : 'l'}_${g.label}_${g.list.length}_${this.sidebarRev}`)
            ListItem() {
              Column()
                .id('drawerSessionEndSpace')
                .height(78 + this.navBarH)
            }
          }
          .id('drawerSessionList')
          .width('100%')
          .height('100%')
        }
        .onRefreshing(() => {
          const loaded = Store.loadSessions();
          loaded.sort((a: ChatSession, b: ChatSession): number => this.lastTalkAt(b) - this.lastTalkAt(a));
          this.sessions = loaded;
          this.sidebarRev++;
          console.info(`知星轨 侧栏刷新 ${loaded.length} 条 首条=${loaded.length > 0 ? loaded[0].title : '空'}`);
          setTimeout(() => {
            this.drawerRefreshing = false;
          }, 450);
        })
        .padding({ left: 10, right: 10, bottom: 6 })
        .width('100%')
        .height('100%')

        if (this.selecting) {
          Row() {
            Row({ space: 8 }) {
              Stack() {
                SymbolGlyph($r('sys.symbol.pin'))
                  .fontSize(18)
                  .fontColor([Colors.textPrimary()])
                if (this.allSelectedPinned()) {
                  Column()
                    .id('drawerUnpinSlash')
                    .width(1.6)
                    .height(19)
                    .backgroundColor(Colors.textPrimary())
                    .rotate({ angle: 135 })
                    .translate({ x: 1, y: -1 })
                }
              }
              .width(24)
              .height(24)
              Text(this.allSelectedPinned() ? '取消置顶' : '置顶')
                .fontSize(16)
                .fontColor(Colors.textPrimary())
            }
            .id('drawerSelectPin')
            .layoutWeight(1)
            .height(56)
            .justifyContent(FlexAlign.Center)
            .clickEffect({ level: ClickEffectLevel.LIGHT })
            .onClick(() => {
              this.confirmPinSelected();
            })

            Divider()
              .vertical(true)
              .height(24)
              .color(Colors.divider())

            Row({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.trash'))
                .fontSize(18)
                .fontColor(['#E5484D'])
              Text(this.tt('删除'))
                .fontSize(16)
                .fontColor('#E5484D')
            }
            .id('drawerSelectDelete')
            .layoutWeight(1)
            .height(56)
            .justifyContent(FlexAlign.Center)
            .clickEffect({ level: ClickEffectLevel.LIGHT })
            .onClick(() => {
              this.confirmDeleteSelected();
            })
          }
          .id('drawerSelectBar')
          .width('100%')
          .height(56)
          .borderRadius(18)
          .standardControl()
          .margin({ bottom: 14 + this.navBarH })
          .zIndex(3)
        }

        Row({ space: 10 }) {
          Row({ space: 7 }) {
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(16)
              .fontColor([Colors.standardHint()])
            TextInput({
              placeholder: this.drawerPromptPickerShown ? '搜索' : '搜索对话内容…',
              text: this.drawerPromptPickerShown ? this.promptSearchDraft : this.searchDraft
            })
              .id('drawerSearchInput')
              .layoutWeight(1)
              .height(36)
              .padding(0)
              .fontSize(this.drawerPromptPickerShown ? 12 : 14)
              .fontColor(Colors.textPrimary())
              .placeholderColor(Colors.standardHint())
              .caretColor(Colors.brand())
              .backgroundColor(Color.Transparent)
              .onChange((v: string) => {
                if (this.drawerPromptPickerShown) {
                  this.promptSearchDraft = v;
                } else {
                  this.searchDraft = v;
                }
              })
          }
          .id('drawerSearchFrame')
          .width(this.drawerSearchWidth())
          .height(40)
          .padding({ left: 12, right: 12 })
          .borderRadius(20)
          .clip(true)
          .standardControl()
          // 点搜索框任意位置（包括放大镜图标/边缘）都能拉起输入法，避免提示词面板展开时只能点中很窄的输入区
          .onClick(() => {
            this.getUIContext().getFocusController().requestFocus('drawerSearchInput');
          })
          .animation({ duration: 220, curve: Curve.EaseOut })

          Column() {
            if (this.drawerPromptPickerShown) {
              this.drawerPromptPicker()
            }
            Row({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.doc_text'))
                .fontSize(18)
                .fontColor([this.drawerPromptPickerShown ? Colors.brand() : Colors.textPrimary()])
              if (this.drawerPromptPickerShown) {
                Text(this.cardName(this.sessionCardId(this.currentId)))
                  .id('drawerPromptButtonLabel')
                  .fontSize(14)
                  .fontColor(Colors.textPrimary())
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
              }
            }
            .id('drawerPresetPrompt')
            .width('100%')
            .height(this.drawerPromptPickerShown ? 44 : 40)
            .padding({ left: this.drawerPromptPickerShown ? 14 : 0, right: this.drawerPromptPickerShown ? 14 : 0 })
            .justifyContent(this.drawerPromptPickerShown ? FlexAlign.Start : FlexAlign.Center)
            .borderRadius(this.drawerPromptPickerShown ? 0 : 20)
            .backgroundColor(Color.Transparent)
            .clickEffect({ level: ClickEffectLevel.LIGHT })
            .onClick(() => {
              this.toggleDrawerPromptPicker();
            })
          }
          .id(this.drawerPromptPickerShown ? 'drawerPromptPickerPanel' : 'drawerPromptControl')
          .width(this.drawerPromptAssemblyWidth())
          .height(this.drawerPromptPickerShown ? (this.landscape() ? 254 : 354) : 40)
          .justifyContent(FlexAlign.End)
          .borderRadius(this.drawerPromptPickerShown ? 18 : 20)
          .clip(true)
          .standardControl()
          .animation({ duration: 220, curve: Curve.EaseOut })
        }
        .id('drawerBottomOverlay')
        .visibility(this.selecting ? Visibility.None : Visibility.Visible)
        .alignItems(VerticalAlign.Bottom)
        .width('100%')
        // 仅控件自身填色，间隙保留列表内容。
        .backgroundColor(Color.Transparent)
        .padding({ left: 16, right: 16, top: 12, bottom: 14 + this.navBarH })
        .zIndex(2)
      }
      .width('100%')
      .layoutWeight(1)

      // 阴影随侧栏平移，局限在右缘，收起时不会投到聊天区。
      Row()
        .width(28)
        .height('100%')
        .position({ top: 0, right: 0 })
        .linearGradient(Colors.drawerShade())
        .hitTestBehavior(HitTestMode.None)
        .accessibilityLevel('no')
    }
    .id('drawerPanel')
    .width(this.drawerWidth())
    .height('100%')
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(Colors.drawerCanvas())
    .translate({ x: this.drawerOffset() - this.drawerWidth() })
    .onAreaChange((_: Area, area: Area) => {
      this.drawerW = Number(area.width);
    })
    .parallelGesture(
      PanGesture({ direction: PanDirection.Horizontal, distance: 5 })
        .onActionStart(() => this.startDrawerDrag(false))
        .onActionUpdate((e: GestureEvent) => this.updateDrawerDrag(e.offsetX))
        .onActionEnd((e: GestureEvent) => this.endDrawerDrag(e))
        .onActionCancel(() => this.endDrawerDrag())
    )
  }

  // ---------- 分区 10：附件（拍照 / 相册 / 文件） ----------
  // ---------- 附件 ----------

  private static errText(e: Object): string {
    const be = e as BusinessError;
    if (be !== null && be !== undefined && typeof be.code === 'number') {
      return `错误码 ${be.code}${be.message ? '，' + be.message : ''}`;
    }
    return `${e}`;
  }

  private pickFromGallery(waitMs: number = LEGACY_PICKER_WAIT_MS): void {
    if (!this.requireApiKey()) {
      return;
    }
    this.showAttach = false;
    // 现代加号菜单收起动画 160ms；等动画结束再拉 UIExtension。老版底部附件面板仍走默认 300ms。
    setTimeout(() => {
      this.doPickFromGallery();
    }, waitMs);
  }

  private recentUserText(): string {
    for (let i = this.messages.length - 1; i >= 0; i--) {
      const m = this.messages[i];
      if (m.role === 'user' && m.content.trim().length > 0) {
        const t = m.content.trim();
        return t.length > 200 ? t.substring(0, 200) : t;
      }
    }
    return '';
  }

  private async analyzeAttachedImages(): Promise<void> {
    if (!this.imagePrompt) {
      console.info('知星轨 图片提示词已关闭，跳过识别');
      return;
    }
    const imgs = this.pendingAttachments.filter((a: Attachment) =>
      a.kind === 'image' && a.text.length === 0);
    if (imgs.length === 0) {
      return;
    }
    this.analyzingImage = true;
    this.suggestions = [];
    const seq = this.imageAnalyzeSeq + 1;
    this.imageAnalyzeSeq = seq;
    try {
      const urls: string[] = [];
      for (const a of imgs) {
        const u = await AttachmentService.readImageAsDataUrl(a.uri);
        if (u !== null) {
          urls.push(u);
        }
      }
      if (urls.length === 0) {
        return;
      }
      if (seq !== this.imageAnalyzeSeq) {
        return;
      }
      const recent = this.recentUserText();
      const raw = await Promise.race([
        DeepSeekService.describeImages(urls, recent),
        new Promise<string>((resolve) => {
          setTimeout(() => {
            console.warn('知星轨 看图超时（12s），改用本地兜底推荐');
            resolve('');
          }, 12000);
        })
      ]);
      if (seq !== this.imageAnalyzeSeq) {
        return;
      }
      if (raw.length === 0) {
        console.info('知星轨 看图失败，使用本地兜底推荐');
        this.suggestions = ['这是什么', '解释一下', '分析一下', '有什么问题'];
        return;
      }
      const cut = raw.indexOf('SUGGEST:');
      const desc = cut >= 0 ? raw.substring(0, cut).trim() : raw.trim();
      imgs.forEach((a: Attachment) => {
        a.text = desc;
      });
      let list: string[] = [];
      if (cut >= 0) {
        list = raw.substring(cut + 8).trim().split('|')
          .map((x: string) => x.trim())
          .filter((x: string) => x.length > 0 && x.length <= 14);
      }
      if (list.length === 0) {
        console.info('知星轨 视觉模型没给 SUGGEST，改用文本模型补推荐');
        list = await DeepSeekService.suggestTopics(desc);
      }
      console.info(`知星轨 推荐问题 ${list.length} 条`);
      if (seq !== this.imageAnalyzeSeq) {
        return;
      }
      if (list.length > 0) {
        this.suggestions = list.slice(0, 5);
      }
    } catch (e) {
      console.warn(`知星轨 图片预识别失败: ${JSON.stringify(e)}`);
    } finally {
      if (seq === this.imageAnalyzeSeq) {
        this.analyzingImage = false;
      }
    }
  }

  private watchDocUploads(list: Attachment[]): void {
    for (const a of list) {
      if (a.kind === 'file' && a.text.length === 0) {
        AttachmentService.ensureUploaded(a).then((ok: boolean) => {
          if (!ok && this.pendingAttachments.some((x: Attachment) => x.id === a.id)) {
            promptAction.showToast({ message: `文档上传失败，模型可能无法读取：${a.name}` });
          }
        });
      }
    }
  }

  private async doPickFromGallery(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const list = await AttachmentService.pickImages(context);
      if (list.length > 0) {
        this.pendingAttachments = [...this.pendingAttachments, ...list];
        this.watchDocUploads(list);
        this.analyzeAttachedImages();
      }
    } catch (e) {
      const msg = ChatPage.errText(e);
      console.error(`知星轨 相册选择失败: ${msg}`);
      if (msg.indexOf('cancel') < 0) {
        promptAction.showToast({ message: `打开相册失败：${msg}` });
      }
    }
  }

  private pickFromCamera(): void {
    if (!this.requireApiKey()) {
      return;
    }
    this.showAttach = false;
    setTimeout(() => {
      this.doPickFromCamera();
    }, 300);
  }

  private async doPickFromCamera(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const uri = await AttachmentService.pickFromCameraRaw(context);
      if (uri.length > 0) {
        this.editorUri = uri;
        this.finishingEdit = false;
        AppStorage.setOrCreate('editorOpen', true);
      }
    } catch (e) {
      const msg = ChatPage.errText(e);
      console.error(`知星轨 拍照失败: ${msg}`);
      if (msg.toLowerCase().indexOf('cancel') >= 0) {
        return;
      }
      promptAction.showToast({ message: '拍照不可用，改为从相册选择' });
      setTimeout(() => {
        this.doPickFromGallery();
      }, 320);
      return;
    }
  }

  private async finishEditImage(path: string): Promise<void> {
    if (this.finishingEdit) {
      console.info('知星轨 编辑图导入已在进行，忽略重复点击');
      return;
    }
    if (path === this.lastEditedPath && Date.now() - this.lastEditedAt < 3000) {
      console.info('知星轨 同一张编辑图 3 秒内重复导入，已忽略');
      return;
    }
    this.finishingEdit = true;
    this.lastEditedPath = path;
    this.lastEditedAt = Date.now();
    const context = getContext(this) as common.UIAbilityContext;
    this.editorUri = '';
    AppStorage.setOrCreate('editorOpen', false);
    try {
      const r = await AttachmentService.importLocalFile(context, path);
      if (r.item !== null) {
        this.pendingAttachments = [...this.pendingAttachments, r.item];
        this.watchDocUploads([r.item]);
        this.analyzeAttachedImages();
      } else {
        promptAction.showToast({ message: `导入编辑图失败：${r.error || '未知原因'}` });
      }
    } catch (e) {
      console.warn(`知星轨 编辑图导入失败: ${JSON.stringify(e)}`);
      promptAction.showToast({ message: '编辑图导入失败' });
    } finally {
      this.finishingEdit = false;
    }
  }

  private pickFromFiles(waitMs: number = LEGACY_PICKER_WAIT_MS): void {
    if (!this.requireApiKey()) {
      return;
    }
    this.showAttach = false;
    // 现代加号菜单收起动画 160ms；等动画结束再拉 UIExtension。老版底部附件面板仍走默认 300ms。
    setTimeout(() => {
      this.doPickFromFiles();
    }, waitMs);
  }

  private async doPickFromFiles(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const list = await AttachmentService.pickDocuments(context);
      if (list.length > 0) {
        this.pendingAttachments = [...this.pendingAttachments, ...list];
        this.watchDocUploads(list);
        this.analyzeAttachedImages();
      }
    } catch (e) {
      const msg = ChatPage.errText(e);
      console.error(`知星轨 文件选择失败: ${msg}`);
      if (msg.indexOf('cancel') < 0) {
        promptAction.showToast({ message: `打开文件失败：${msg}` });
      }
    }
  }

  private closeComposerTools(): void {
    this.showAttach = false;
    AppStorage.setOrCreate('canConsumeBack', this.hasCloseableLayer());
  }

  private cameraVisibilityChanged(): void {
    this.cameraOptions = false;
    AppStorage.setOrCreate('canConsumeBack', this.hasCloseableLayer());
  }

  private attachModernPhoto(path: string, replaceId: string = ''): void {
    if (!this.requireApiKey()) {
      return;
    }
    const item = Attachment.create('image', path.substring(path.lastIndexOf('/') + 1), path);
    if (replaceId.length === 0) {
      this.pendingAttachments = [...this.pendingAttachments, item];
    } else {
      const previous = this.pendingAttachments.find((a: Attachment) => a.id === replaceId);
      if (!previous) {
        return;
      }
      this.pendingAttachments = this.pendingAttachments.map((a: Attachment) => a.id === replaceId ? item : a);
      AttachmentService.discardUpload(previous);
    }
    this.imageAnalyzeSeq++;
    this.analyzingImage = false;
    this.suggestions = [];
    this.pickedSuggestion = '';
    this.analyzeAttachedImages();
  }

  private applyModernPhotoEdit(): void {
    const id = AppStorage.get<string>('modernEditId') ?? '';
    const path = AppStorage.get<string>('modernEditPath') ?? '';
    if (!id || !path) {
      return;
    }
    AppStorage.delete('modernEditId');
    AppStorage.delete('modernEditPath');
    if (!this.pendingAttachments.some((a: Attachment) => a.id === id)) {
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const dir = ctx.filesDir + '/attachments';
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir, true);
      }
      const dest = dir + '/edited_' + Date.now() + '.jpg';
      fs.copyFileSync(path, dest);
      this.attachModernPhoto(dest, id);
      try { fs.unlinkSync(path); } catch (_) {}
    } catch (_) {
      promptAction.showToast({ message: '编辑图导入失败' });
    }
  }

  private cameraFrameWidth(): number {
    const freeHeight = this.viewportHeight - this.statusBarH - this.navBarH - 16;
    return Math.max(1, Math.min(this.viewportWidth - 24, freeHeight * (this.landscape() ? 4 / 3 : 3 / 4)));
  }

  private pluginBarWidth(): number {
    return 44;
  }

  private pluginPanelWidth(): number {
    return Math.max(160, this.chatAreaWidth() - 24);
  }

  private pluginBarHeight(): number {
    return this.inputBoxH > 0 ? this.inputBoxH : Math.max(44, this.inputBarH > 0 ? this.inputBarH - this.inputBottomGap() : 52);
  }

  private pluginPanelHeight(): number {
    return Math.min(this.viewportHeight * 0.6, this.viewportHeight - this.statusBarH - this.navBarH - 24);
  }

  private pluginPanelBottom(): number {
    if (this.inputBoxBottom > 0) {
      return Math.max(0, this.viewportHeight - this.inputBoxBottom);
    }
    return this.inputBottomGap();
  }

  private openPluginFromComposer(): void {
    this.pluginFromComposer = true;
    this.pluginWide = false;
    this.pluginTall = false;
    this.pluginContent = false;
    this.pluginClosing = false;
    this.showPlugins = true;
    AppStorage.setOrCreate('canConsumeBack', true);
  }

  private unfoldPluginPanel(): void {
    if (!this.showPlugins || this.pluginClosing || this.pluginWide) {
      return;
    }
    const ui = this.getUIContext();
    ui.animateTo({ duration: 155, curve: Curve.EaseOut }, () => {
      this.pluginWide = true;
    });
    ui.animateTo({ delay: 155, duration: 245, curve: Curve.EaseOut }, () => {
      this.pluginTall = true;
    });
    // 面板升到位前不要先露出文字，只留输入框形状的轮廓
    ui.animateTo({ delay: 250, duration: 140, curve: Curve.EaseOut }, () => {
      this.pluginContent = true;
    });
  }

  private closePluginFromComposer(): void {
    if (!this.showPlugins) {
      return;
    }
    if (!this.pluginFromComposer) {
      this.showPlugins = false;
      return;
    }
    if (this.pluginClosing) {
      return;
    }
    this.pluginClosing = true;
    // 收回时先把文字从布局里撤掉；否则高度/宽度回落期间文字会被挤成竖排。
    this.pluginContent = false;
    const ui = this.getUIContext();
    ui.animateTo({ duration: 245, curve: Curve.EaseIn }, () => {
      this.pluginTall = false;
    });
    ui.animateTo({
      delay: 245, duration: 155, curve: Curve.EaseIn,
      onFinish: () => {
        this.showPlugins = false;
        this.pluginWide = false;
        this.pluginClosing = false;
        this.pluginFromComposer = false;
        AppStorage.setOrCreate('canConsumeBack', this.hasCloseableLayer());
      }
    }, () => {
      this.pluginWide = false;
    });
  }

  @Builder
  pluginPopupLayer() {
    Stack({ alignContent: Alignment.BottomStart }) {
      Row()
        .width('100%')
        .height('100%')
        .backgroundColor(Color.Transparent)
        .hitTestBehavior(HitTestMode.Block)
        .onClick(() => this.closePluginFromComposer())
      Column() {
        Column() {
          if (this.pluginContent) {
            this.pluginSheet()
          }
        }
        .width('100%')
        .height('100%')
      }
      .id('pluginPopup')
      .width(this.pluginWide ? this.pluginPanelWidth() : this.pluginBarWidth())
      .height(this.pluginTall ? this.pluginPanelHeight() : this.pluginBarHeight())
      .margin({ left: this.chatAreaOffset() + 12, bottom: this.pluginPanelBottom() })
      .backgroundColor(Colors.standardFill())
      .border(Colors.standardEdge())
      .borderRadius(28)
      .clip(true)
      .shadow(Colors.standardShadow())
      .onClick(() => {
      })
      .onAreaChange(() => {
        this.unfoldPluginPanel();
      })
    }
    .width('100%')
    .height('100%')
    .zIndex(30)
  }

  @Builder
  cameraLayer() {
    Stack({ alignContent: Alignment.Bottom }) {
      Row().width('100%').height('100%').backgroundColor(Color.Transparent)
        .hitTestBehavior(HitTestMode.Block)
      InlineCamera({
        frameWidth: this.cameraFrameWidth(),
        frameHeight: this.cameraFrameWidth() * (this.landscape() ? 3 / 4 : 4 / 3),
        options: $cameraOptions,
        closeTick: this.cameraCloseTick,
        onExit: () => { this.modernCameraVisible = false; },
        onPhoto: (path: string) => {
          this.modernCameraVisible = false;
          this.attachModernPhoto(path);
        }
      })
      .margin({ bottom: this.navBarH + 10 })
    }
    .width('100%').height('100%').zIndex(65)
  }

  private pickComposerTool(action: ComposerAction): void {
    this.closeComposerTools();
    switch (action) {
      case ComposerAction.Camera:
        if (!this.requireApiKey()) {
          return;
        }
        HapticService.tap();
        this.modernCameraVisible = true;
        break;
      case ComposerAction.Photos:
        HapticService.tap();
        this.pickFromGallery(MODERN_PICKER_WAIT_MS);
        break;
      case ComposerAction.Files:
        HapticService.tap();
        this.pickFromFiles(MODERN_PICKER_WAIT_MS);
        break;
      case ComposerAction.Plugins:
        HapticService.tap();
        this.openPluginFromComposer();
        break;
      case ComposerAction.Thinking:
        this.setDeepThink(!this.thinking);
        HapticService.selection();
        break;
      case ComposerAction.Search:
        this.toggleWebSearch(!this.webSearchOn);
        HapticService.selection();
        break;
    }
  }

  @Builder
  composerToolsLayer() {
    Stack({ alignContent: Alignment.BottomStart }) {
      Row()
        .width('100%').height('100%').hitTestBehavior(HitTestMode.Block)
        .onClick(() => this.closeComposerTools())
      ComposerTools({
        thinking: this.thinking,
        webSearch: this.webSearchOn,
        menuWidth: Math.min(218, this.chatAreaWidth() - 24),
        maxHeight: Math.max(54, this.viewportHeight - this.statusBarH - this.inputBottomGap() - 38),
        onPick: (action: ComposerAction) => this.pickComposerTool(action)
      })
        .margin({ left: this.chatAreaOffset() + 12, bottom: this.inputBottomGap() + (this.inputFocused ? 0 : 22) })
    }
    .width('100%').height('100%')
  }

  @Builder
  attachSheet() {
    Stack() {
      Row() {
        this.attachButton($r('sys.symbol.picture'), '相册', 'gallery', 0, () => this.pickFromGallery())
        this.attachButton($r('sys.symbol.camera'), '拍照', 'camera', 1, () => this.pickFromCamera())
        this.attachButton($r('sys.symbol.folder'), '文件', 'files', 2, () => this.pickFromFiles())
      }
      .width('100%').justifyContent(FlexAlign.SpaceAround)
    }
    .id(this.showAttach ? 'attachSheet' : 'attachSheetHidden')
    .width('100%').height(ToolWave.lift)
    .borderRadius(28)
    .backgroundEffect(ModernGlass.frost(true))
    .border(ModernGlass.rim())
    .shadow(ModernGlass.shadow(true))
    .clip(true)
    .translate({ y: this.showAttach ? 0 : ToolWave.lift + this.navBarH + 40 })
    .animation(ToolWave.panel(this.showAttach))
    .hitTestBehavior(this.showAttach ? HitTestMode.Default : HitTestMode.None)
    .accessibilityLevel(this.showAttach ? 'auto' : 'no-hide-descendants')
  }

  @Builder
  attachButton(icon: Resource, label: string, testId: string, order: number, action: () => void) {
    Stack() {
      lensCore(20)
      Column({ space: 5 }) {
        SymbolGlyph(icon).fontSize(20).fontColor([Colors.textPrimary()])
        Text(this.tt(label)).fontSize(12).fontColor(Colors.textPrimary())
      }
    }
    .id(`attachButton_${testId}`)
    .width(64).height(68).borderRadius(20)
    .backgroundEffect(ModernGlass.lensEdge(AdaptiveColor.DEFAULT))
    .border(ModernGlass.rim())
    .shadow(ModernGlass.shadow())
    .translate({ y: this.showAttach ? 0 : 64 })
    .animation(ToolWave.item(this.showAttach, order, 3))
    .accessibilityText(this.tt(label))
    .enabled(this.showAttach)
    .clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick(() => {
      this.closeComposerTools();
      HapticService.tap();
      action();
    })
  }

  // ---------- 分区 11：数据管理（导出 / 导入 / 清空） ----------
  // ---------- 数据管理 ----------

  private async doExport(list: ChatSession[] = this.sessions): Promise<void> {
    if (this.exportBusy) {
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    const startedAt = Date.now();
    let targetUri: string | null = null;
    try {
      // 方案1：先弹系统保存框，让用户选位置；此时数据管理页保持原样。
      targetUri = await DeepSeekZipExport.pickExportTarget(context);
    } catch (e) {
      HapticService.failure();
      promptAction.showToast({ message: `导出失败：${JSON.stringify(e)}` });
      return;
    }
    if (targetUri === null) {
      return;
    }
    let targetPath = '';
    try {
      targetPath = new fileUri.FileUri(targetUri).path;
    } catch (e) {
      console.warn(`知星轨 导出目标路径转换失败: ${JSON.stringify(e)}`);
    }
    this.exportBusy = true;
    this.exportCanceling = false;
    this.exportTask = null;
    let work = '';
    let canceled = false;
    let ok = false;
    try {
      // 先让进度层画出来，再做 80ms 级的临时目录准备。
      await new Promise<void>((resolve) => {
        setTimeout(() => resolve(), 16);
      });
      if (this.exportCanceling) {
        canceled = true;
        return;
      }
      work = DeepSeekZipExport.prepareZipWork(context, list);
      if (this.exportCanceling) {
        canceled = true;
        return;
      }
      // 方案1：ZIP/CRC/直写目标全部在 TaskPool；主线程只等结果。
      const task = new taskpool.Task(zipExportToUri, work, targetUri);
      this.exportTask = task;
      await taskpool.execute(task);
      if (this.exportCanceling) {
        canceled = true;
        return;
      }
      ok = true;
      console.info(`知星轨 导出完成 总耗时=${Date.now() - startedAt}ms 选择器后已转入后台`);
    } catch (e) {
      if (this.exportCanceling) {
        canceled = true;
      } else {
        HapticService.failure();
        promptAction.showToast({ message: `导出失败：${JSON.stringify(e)}` });
        console.error(`知星轨 导出失败 ${JSON.stringify(e)}`);
      }
    } finally {
      this.exportTask = null;
      DeepSeekZipExport.cleanupZipWork(context);
      if (!ok) {
        await this.cleanupFailedExport(targetUri, targetPath, canceled);
      }
      this.exportBusy = false;
      this.exportCanceling = false;
      if (canceled) {
        promptAction.showToast({ message: this.tt('已取消导出') });
      } else if (ok) {
        HapticService.success();
        promptAction.showToast({ message: '会话已导出' });
      }
    }
  }

  // 取消/失败时尽量删掉半成品：优先真实路径，其次 URI；都不行就截断成 0 字节，避免留下损坏 ZIP。
  private async cleanupFailedExport(uri: string, path: string, canceled: boolean): Promise<void> {
    let removed = false;
    if (path.length > 0) {
      try {
        fs.unlinkSync(path);
        removed = true;
      } catch (e) {
        console.warn(`知星轨 导出半成品按路径删除失败: ${JSON.stringify(e)}`);
      }
    }
    if (!removed) {
      try {
        fs.unlinkSync(uri);
        removed = true;
      } catch (e) {
        console.warn(`知星轨 导出半成品按URI删除失败: ${JSON.stringify(e)}`);
      }
    }
    if (!removed) {
      try {
        await fileManagerService.deleteToTrash(uri);
        removed = true;
      } catch (e) {
        console.warn(`知星轨 导出半成品移入回收站失败: ${JSON.stringify(e)}`);
      }
    }
    if (!removed) {
      try {
        const f = fs.openSync(uri, fs.OpenMode.READ_WRITE);
        fs.truncateSync(f.fd, 0);
        fs.closeSync(f);
        removed = true;
      } catch (e) {
        console.warn(`知星轨 导出半成品截断失败: ${JSON.stringify(e)}`);
      }
    }
    if (!removed) {
      console.warn(`知星轨 导出半成品清理失败 canceled=${canceled}`);
    }
  }

  private cancelExport(): void {
    if (!this.exportBusy || this.exportCanceling) {
      return;
    }
    this.exportCanceling = true;
    if (this.exportTask !== null) {
      try {
        taskpool.cancel(this.exportTask);
      } catch (e) {
        console.warn(`知星轨 导出取消失败 ${JSON.stringify(e)}`);
      }
    }
  }

  private async doImport(mode: string = 'merge'): Promise<void> {

    const context = getContext(this) as common.UIAbilityContext;
    let imported: ChatSession[] | null = null;
    try {
      const uri = await HistoryService.pickArchiveFile(context);
      if (uri === null) {
        return;
      }
      this.importName = uri.substring(uri.lastIndexOf('/') + 1);
      try {
        const stat = fs.statSync(uri);
        this.importBytes = stat.size;
      } catch (e) {
        this.importBytes = 0;
      }
      const isZip = uri.toLowerCase().endsWith('.zip');
      console.info(`知星轨 导入 文件=${isZip ? 'zip' : 'json'}`);
      if (isZip) {
        imported = await DeepSeekZipImport.importZip(context, uri);
      } else {
        imported = await HistoryService.parseArchive(context, uri);
      }
    } catch (e) {
      const err = e as Error;
      HapticService.failure();
      promptAction.showToast({ message: `导入失败：${err.message}` });
      return;
    }
    if (imported === null) {
      return;
    }
    const list = imported;
    if (list.length === 0) {
      promptAction.showToast({ message: this.tt('归档里没有会话') });
      return;
    }
    HapticService.warning();
    const ctx = getContext(this) as common.UIAbilityContext;
    const path = `${ctx.cacheDir}/pending_import.json`;
    const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    const buf = util.TextEncoder.create().encodeInto(JSON.stringify(list));
    fs.writeSync(f.fd, buf.buffer as ArrayBuffer);
    fs.closeSync(f);
    let q = 0;
    let a = 0;
    let att = 0;
    for (const ss of list) {
      for (const mm of ss.messages) {
        if (mm.role === 'user') {
          q++;
        } else if (mm.role === 'assistant') {
          a++;
        }
        att += mm.attachments.length;
      }
    }
    const stats = JSON.stringify({
      'sessions': list.length,
      'questions': q,
      'answers': a,
      'attachments': att,
      'bytes': this.importBytes,
      'name': this.importName
    });
    Store.putString(Constants.KEY_IMPORT_STATS, stats);
    Store.putString('import_name', this.importName);
    Store.putString(Constants.KEY_IMPORT_MODE, '');
    console.info(`知星轨 待确认归档 会话=${list.length} 提问=${q} 回答=${a} 附件=${att}`);
    router.pushUrl({ url: 'pages/ImportConfirmPage' })
      .catch((e: Error) => {
        console.error(`知星轨 打开确认页失败 ${JSON.stringify(e)}`);
      });
  }

  private mergeImported(list: ChatSession[]): void {
    const used = new Set<string>();
    for (const s of this.sessions) {
      used.add(s.id);
    }
    let added = 0;
    let renamed = 0;
    const merged: ChatSession[] = this.sessions.slice();
    for (const s of list) {
      if (used.has(s.id)) {
        s.id = `${Date.now()}_${Math.floor(Math.random() * 100000)}_${added}`;
        renamed++;
      }
      used.add(s.id);
      merged.push(s);
      added++;
    }
    this.sessions = merged;
    try {
      Store.saveSessions(this.sessions);
    } catch (e) {
      console.error(`知星轨 合并导入 落盘失败 ${JSON.stringify(e)}`);
      promptAction.showToast({ message: this.tt('会话已导入，但保存到本机失败（空间不足？）') });
    }
    HapticService.success();
    console.info(`知星轨 合并导入 新增=${added} 改号=${renamed} 现有=${this.sessions.length}`);
    promptAction.showToast({
      message: `${this.tt('已合并')} ${added} ${this.tt('个会话')}`
    });
  }

  private replaceWithImported(list: ChatSession[]): void {
    this.sessions = list;
    this.currentId = '';
    this.messages = [];
    Store.saveSessions(this.sessions);
    Store.currentSessionId = '';
    HapticService.success();
    promptAction.showToast({ message: this.tt('导入完成') });
  }

  private doClearAll(): void {
    this.showData = false;
    this.showSettings = false;
    HapticService.warning();
    promptAction.showDialog({
      title: '清空全部会话',
      message: '将把本机全部会话移入归档，30 天内可复原；API Key 与设置保留。',
      buttons: [
        { text: '取消', color: '#8A8F99' },
        { text: '移入归档', color: '#E5484D' }
      ]
    }).then((res) => {
      if (res.index === 1) {
        this.stopAllJobs(false);
        const all = this.sessions.slice(0);
        this.moveSessionsToArchive(all);
        this.sessions = [];
        this.currentId = '';
        this.messages = [];
        this.sendQueue = [];
        this.selecting = false;
        this.selectedIds = [];
        this.streamQueues.clear();
        Store.saveSessions([]);
        Store.currentSessionId = '';
        HapticService.success();
        promptAction.showToast({ message: '已移入归档' });
      }
    });
  }

  private exportSizeKey(s: ChatSession): string {
    return `${s.id}_${s.updatedAt}_${s.messages.length}_${s.title.length}`;
  }

  // 快速字节数（TextEncoder 内编码）且按版本缓存；不在页面渲染里做。
  private sessionBytes(s: ChatSession): number {
    const key = this.exportSizeKey(s);
    const cached = this.exportSizeCache.get(key);
    if (cached !== undefined) {
      return cached;
    }
    try {
      const text = JSON.stringify(s);
      const bytes = util.TextEncoder.create().encodeInto(text).byteLength;
      this.exportSizeCache.set(key, bytes);
      return bytes;
    } catch (e) {
      return 0;
    }
  }

  private exportSizeLabel(index: number): string {
    if (index >= 0 && index < this.exportSizeLabels.length) {
      return this.exportSizeLabels[index];
    }
    return this.tt('计算中…');
  }

  private prepareExportSizes(): void {
    const seq = ++this.exportSizeSeq;
    const list = this.sessions.slice();
    const labels: string[] = [];
    for (const s of list) {
      const cached = this.exportSizeCache.get(this.exportSizeKey(s));
      labels.push(cached !== undefined ? this.sizeLabel(cached) : this.tt('计算中…'));
    }
    this.exportSizeLabels = labels;
    let index = 0;
    const step = (): void => {
      if (seq !== this.exportSizeSeq || index >= list.length) {
        return;
      }
      const at = index;
      index++;
      const bytes = this.sessionBytes(list[at]);
      const next = this.exportSizeLabels.slice();
      if (at < next.length) {
        next[at] = this.sizeLabel(bytes);
        this.exportSizeLabels = next;
      }
      setTimeout(step, 0);
    };
    setTimeout(step, 0);
  }

  private sizeLabel(bytes: number): string {
    if (bytes < 1024) {
      return `${bytes} B`;
    }
    if (bytes < 1024 * 1024) {
      return `${(bytes / 1024).toFixed(1)} KB`;
    }
    return `${(bytes / 1024 / 1024).toFixed(2)} MB`;
  }

  private toggleExportPick(id: string): void {
    const idx = this.exportPicked.indexOf(id);
    if (idx >= 0) {
      this.exportPicked = this.exportPicked.filter((x: string) => x !== id);
    } else {
      this.exportPicked = this.exportPicked.concat([id]);
    }
  }

  private pickedSessions(): ChatSession[] {
    return this.sessions.filter((s: ChatSession) => this.exportPicked.indexOf(s.id) >= 0);
  }

  @Builder
  dataSheet() {
    Column() {
      Text(this.tt('导出全部会话'))
        .fontSize(16)
        .fontColor(Colors.textPrimary())
        .width('100%')
        .padding({ top: 16, bottom: 16 })
        .textAlign(TextAlign.Center)
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.doExport();
        })
      Divider().color(Colors.divider())
      Text(this.tt('导入会话（替换现有）'))
        .fontSize(16)
        .fontColor(Colors.textPrimary())
        .width('100%')
        .padding({ top: 16, bottom: 16 })
        .textAlign(TextAlign.Center)
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.doImport();
        })
      Divider().color(Colors.divider())
      Text(this.tt('清空全部会话'))
        .fontSize(16)
        .fontColor('#E5484D')
        .width('100%')
        .padding({ top: 16, bottom: 16 })
        .textAlign(TextAlign.Center)
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.doClearAll();
        })
      Blank().height(24)
    }
    .width('100%')
    .backgroundColor(Color.Transparent)
  }

  // ---------- 分区 12：各弹层的内容（@Builder） ----------
  // ---------- 动手之前：改文案 / 改颜色的对照表 ----------
  // ---------- 弹层 ----------

  @Builder
  pluginSheet() {
    Column({ space: 4 }) {
      Text(this.tt('插件'))
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(Colors.textPrimary())
        .margin({ top: 16, bottom: 4 })
      Text(this.tt('插件功能还没设计好，这里暂时是空的'))
        .fontSize(12)
        .fontColor(Colors.textSecondary())
        .margin({ bottom: 12 })

      if (this.plugins.length === 0) {
        Column({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.square_grid_2x2'))
            .fontSize(28)
            .fontColor([Colors.placeholder()])
          Text(this.tt('还没有插件'))
            .fontSize(15)
            .fontColor(Colors.textPrimary())
          Text(this.tt('插件功能还在设计中，之后会在这里出现'))
            .fontSize(12)
            .fontColor(Colors.textSecondary())
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding({ top: 40, bottom: 20 })
        .alignItems(HorizontalAlign.Center)
      }

      ForEach(this.plugins, (item: PluginItem) => {
        Row() {
          Column({ space: 2 }) {
            Text(item.name)
              .fontSize(16)
              .fontColor(Colors.textPrimary())
            Text(item.desc)
              .fontSize(12)
              .fontColor(Colors.textSecondary())
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Toggle({ type: ToggleType.Switch, isOn: item.enabled })
            .selectedColor(Colors.brand())
            .onChange((on: boolean) => {
              item.enabled = on;
              Store.savePlugins(this.plugins);
              this.plugins = [...this.plugins];
            })
        }
        .width('100%')
        .padding({ top: 10, bottom: 10 })
      }, (item: PluginItem) => `${this.isDark ? 'd' : 'l'}_${item.id}_${item.enabled}`)

      Blank().height(24)
    }
    .width('100%')
    .padding({ left: 20, right: 20 })
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(Color.Transparent)
  }

  private openVoiceSheet(): void {
    this.showVoice = true;
    if (this.voiceList.length > 0 || this.voiceLoading) {
      return;
    }
    this.voiceLoading = true;
    SpeechService.listVoices()
      .then((list: textToSpeech.VoiceInfo[]) => {
        this.voiceList = list;
        this.voiceLoading = false;
      })
      .catch((e: Error) => {
        this.voiceLoading = false;
        promptAction.showToast({ message: '音色列表加载失败' });
        console.error(`知星轨 listVoices failed: ${e.message}`);
      });
  }

  private voiceName(v: textToSpeech.VoiceInfo): string {
    if (v.description.length > 0) {
      return v.description;
    }
    const gender = v.gender.length > 0 ? v.gender : '';
    return `音色 ${v.person}${gender.length > 0 ? `（${gender}）` : ''}`;
  }

  @Builder
  voiceSheet() {
    Column({ space: 4 }) {
      Text(this.tt('朗读音色'))
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(Colors.textPrimary())
        .margin({ top: 16, bottom: 12 })
      ForEach([0, 1], (idx: number) => {
        Row() {
          Text(idx === 1 ? this.tt('暗潮（男声）') : this.tt('海星（女声）'))
            .fontSize(16)
            .fontColor(Colors.textPrimary())
          Blank()
          if (idx === this.ttsPerson) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(18)
              .fontColor([Colors.brand()])
          }
        }
        .width('100%')
        .padding({ top: 13, bottom: 13 })
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.ttsPerson = idx;
          Store.ttsPerson = idx;
          promptAction.showToast({ message: `已切换：${DeepSeekTts.voiceLabel(idx)}` });
        })
      }, (idx: number) => `${this.isDark ? 'd' : 'l'}_${idx}_${idx === this.ttsPerson}`)
      Blank().height(24)
    }
    .width('100%')
    .padding({ left: 20, right: 20 })
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(Color.Transparent)
  }

  @Builder
  apiSheet() {
    Column({ space: 12 }) {
      Text(this.tt('接口配置'))
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(Colors.textPrimary())
        .margin({ top: 16 })
      TextInput({ placeholder: this.tt('API Key（必填）'), text: this.apiKeyDraft })
        .type(InputType.Password)
        .height(44)
        .fontColor(Colors.textPrimary())
        .placeholderColor(Colors.placeholder())
        .onChange((v: string) => {
          this.apiKeyDraft = v;
        })
      TextInput({ placeholder: '接口地址（默认 https://api.deepseek.com）', text: this.apiBaseDraft })
        .height(44)
        .fontColor(Colors.textPrimary())
        .placeholderColor(Colors.placeholder())
        .onChange((v: string) => {
          this.apiBaseDraft = v;
        })
      Button('保存')
        .width('100%')
        .backgroundColor(Colors.brand())
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          Store.apiKey = this.apiKeyDraft.trim();
          Store.apiBase = this.apiBaseDraft.trim();
          this.showApi = false;
          HapticService.success();
          promptAction.showToast({ message: '已保存' });
        })
      Blank().height(24)
    }
    .width('100%')
    .padding({ left: 20, right: 20 })
    .backgroundColor(Color.Transparent)
  }

  private themeModeLabel(): string {
    if (this.themeMode === 'light') {
      return this.tt('浅色');
    }
    if (this.themeMode === 'dark') {
      return this.tt('深色');
    }
    return this.tt('系统');
  }

  private fontScaleLabel(): string {
    if (this.fontFollowSystem) {
      return this.tt('系统');
    }
    const pct = Math.round(this.fontScale * 100);
    if (pct === 100) {
      return this.tt('标准');
    }
    return pct > 100
      ? `${this.tt('大')} ${pct - 100}%`
      : `${this.tt('小')} ${100 - pct}%`;
  }

  private sheetAnimDuration(): number {
    return this.themeSwitching ? 0 : 250;
  }

  private beginThemeSwitch(): void {
    this.themeSwitching = true;
    setTimeout(() => {
      this.themeSwitching = false;
    }, 350);
  }

  private latestReminderText(): string {
    const d = new Date();
    const zhWeek = ['星期日', '星期一', '星期二', '星期三', '星期四', '星期五', '星期六'];
    const enWeek = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
    const en = this.appLanguage === 'en';
    const week = en ? enWeek : zhWeek;
    const month = d.getMonth() + 1;
    const mm = month < 10 ? `0${month}` : `${month}`;
    const dd = d.getDate() < 10 ? `0${d.getDate()}` : `${d.getDate()}`;
    const lang = en ? 'English' : '中文';
    const region = en ? 'Global' : '中国';
    return `${d.getFullYear()}-${mm}-${dd},${week[d.getDay()]},${region},Web,${lang}`;
  }

  @Builder
  settingsSheet() {
    Column() {
      Row() {
        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(18)
            .fontColor([Colors.textPrimary()])
        }
        .id('settingsBackButton')
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor(Colors.glassChip())
        .border({ width: 0.6, color: Colors.floatEdge() })
        .shadow({ radius: 8, color: Colors.glassShadow(), offsetY: 2 })
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.showSettings = false;
        })
        Text(this.tt('设置'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(Colors.textPrimary())
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Text('')
          .width(40)
      }
      .width('100%')
      .padding({ left: 14, right: 14 })
      .margin({ top: 6 + this.statusBarH, bottom: 10 })

      Scroll() {
        Column({ space: 14 }) {
          Text(this.tt('账户'))
            .fontSize(11)
            .fontColor(Colors.textSecondary())
            .width('100%')
          Column() {
            Row() {
              SymbolGlyph($r('sys.symbol.link'))
                .fontSize(16)
                .fontColor([Colors.textSecondary()])
                .margin({ right: 12 })
              Text(this.tt('接口配置'))
                .fontSize(16)
                .fontColor(Colors.textPrimary())
              Blank()
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(18)
                .fontColor([Colors.placeholder()])
            }
            .width('100%')
            .padding({ top: 12, bottom: 12 })
            .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
              this.showApi = true;
            })
            Divider().color(Colors.divider())
            Row() {
              SymbolGlyph($r('sys.symbol.doc_text'))
                .fontSize(16)
                .fontColor([Colors.textSecondary()])
                .margin({ right: 12 })
              Text(this.tt('预填提示词'))
                .fontSize(16)
                .fontColor(Colors.textPrimary())
              Blank()
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(18)
                .fontColor([Colors.placeholder()])
            }
            .width('100%')
            .padding({ top: 12, bottom: 12 })
            .clickEffect({ level: ClickEffectLevel.LIGHT })
            .onClick(() => {
              this.getUIContext().getRouter().pushUrl({ url: 'pages/PresetPromptPage' })
                .catch((e: Error) => {
                  console.warn(`知星轨 打开预填提示词页失败: ${e.message}`);
                });
            })
            Divider().color(Colors.divider())
            Row() {
              SymbolGlyph($r('sys.symbol.folder'))
                .fontSize(16)
                .fontColor([Colors.textSecondary()])
                .margin({ right: 12 })
              Text(this.tt('数据管理'))
                .fontSize(16)
                .fontColor(Colors.textPrimary())
              Blank()
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(18)
                .fontColor([Colors.placeholder()])
            }
            .width('100%')
            .padding({ top: 12, bottom: 12 })
            .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
              this.showDataPage = true;
            })
          }
          .width('100%')
          .padding({ left: 14, right: 14 })
          .borderRadius(14)
          .backgroundColor(Colors.cardBg())
          .shadow({ radius: 12, color: Colors.cardShadow(), offsetY: 2 })

          Text(this.tt('应用'))
            .fontSize(11)
            .fontColor(Colors.textSecondary())
            .width('100%')
          Column() {
            Row() {
              SymbolGlyph($r('sys.symbol.translate'))
                .fontSize(16)
                .fontColor([Colors.textSecondary()])
                .margin({ right: 12 })
              Text(this.tt('语言'))
                .fontSize(16)
                .fontColor(Colors.textPrimary())
              Blank()
              Text(this.appLanguage === 'en' ? 'English' : '中文（简体）')
                .id('settingsLanguageValue')
                .fontSize(14)
                .fontColor(Colors.placeholder())
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(18)
                .fontColor([Colors.placeholder()])
            }
            .id('settingsLanguageRow')
            .width('100%')
            .padding({ top: 12, bottom: 12 })
            .clickEffect({ level: ClickEffectLevel.LIGHT })
            .onClick(() => {
              TextPickerDialog.show({
                range: [this.tt('中文（简体）'), 'English'],
                selected: this.appLanguage === 'en' ? 1 : 0,
                canLoop: false,
                onAccept: (result: TextPickerResult) => {
                  const next = (result.index as number) === 1 ? 'en' : 'zh';
                  Store.appLanguage = next;
                  this.appLanguage = next;
                  HapticService.tap();
                }
              });
            })
            Divider().color(Colors.divider())

            Row() {
              SymbolGlyph($r('sys.symbol.sun_max'))
                .fontSize(16)
                .fontColor([Colors.textSecondary()])
                .margin({ right: 12 })
              Text(this.tt('外观'))
                .fontSize(16)
                .fontColor(Colors.textPrimary())
              Blank()
              Text(this.themeModeLabel())
                .id('settingsThemeModeValue')
                .fontSize(14)
                .fontColor(Colors.placeholder())
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(18)
                .fontColor([Colors.placeholder()])
            }
            .id('settingsThemeModeRow')
            .width('100%')
            .padding({ top: 12, bottom: 12 })
            .clickEffect({ level: ClickEffectLevel.LIGHT })
            .onClick(() => {
              TextPickerDialog.show({
                range: [this.tt('系统'), this.tt('浅色'), this.tt('深色')],
                selected: this.themeMode === 'light' ? 1 : (this.themeMode === 'dark' ? 2 : 0),
                canLoop: false,
                onAccept: (result: TextPickerResult) => {
                  const idx = result.index as number;
                  const mode = idx === 1 ? 'light' : (idx === 2 ? 'dark' : 'system');
                  Store.themeMode = mode;
                  this.themeMode = mode;
                  this.beginThemeSwitch();
                  applyStoredTheme();
                  this.isDark = AppStorage.get<boolean>('isDark') === true;
                  this.themeVersion = this.themeVersion + 1;
                  HapticService.tap();
                }
              });
            })
            Divider().color(Colors.divider())

            Row() {
              Row({ space: 0 }) {
                Text('A').fontSize(10).fontColor(Colors.textSecondary())
                Text('A').fontSize(15).fontColor(Colors.textSecondary())
              }
              .width(18)
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Bottom)
              .margin({ right: 12 })
              Text(this.tt('字体大小'))
                .fontSize(16)
                .fontColor(Colors.textPrimary())
              Blank()
              Text(this.fontScaleLabel())
                .id('settingsFontScaleValue')
                .fontSize(14)
                .fontColor(Colors.placeholder())
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(18)
                .fontColor([Colors.placeholder()])
            }
            .id('settingsFontScaleRow')
            .width('100%')
            .padding({ top: 12, bottom: 12 })
            .clickEffect({ level: ClickEffectLevel.LIGHT })
            .onClick(() => {
              this.showFontSize = true;
            })
            Divider().color(Colors.divider())

            Row() {
              SymbolGlyph($r('sys.symbol.wand_and_stars'))
                .fontSize(16)
                .fontColor([Colors.textSecondary()])
                .margin({ right: 12 })
              Text(this.tt('个性化'))
                .fontSize(16)
                .fontColor(Colors.textPrimary())
              Blank()
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(18)
                .fontColor([Colors.placeholder()])
            }
            .id('settingsPersonalizeRow')
            .width('100%')
            .padding({ top: 12, bottom: 12 })
            .clickEffect({ level: ClickEffectLevel.LIGHT })
            .onClick(() => {
              this.showPersonalize = true;
            })
          }
          .width('100%')
          .padding({ left: 14, right: 14 })
          .borderRadius(14)
          .backgroundColor(Colors.cardBg())
          .shadow({ radius: 12, color: Colors.cardShadow(), offsetY: 2 })

          Text(this.tt('语音'))
            .fontSize(11)
            .fontColor(Colors.textSecondary())
            .width('100%')
          Column() {
            Row() {
              SymbolGlyph($r('sys.symbol.speaker_wave_2'))
                .fontSize(16)
                .fontColor([Colors.textSecondary()])
                .margin({ right: 12 })
              Text(this.tt('朗读音色'))
                .fontSize(16)
                .fontColor(Colors.textPrimary())
              Blank()
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(18)
                .fontColor([Colors.placeholder()])
            }
            .width('100%')
            .padding({ top: 12, bottom: 12 })
            .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
              this.showVoice = true;
            })
          }
          .width('100%')
          .padding({ left: 14, right: 14 })
          .borderRadius(14)
          .backgroundColor(Colors.cardBg())
          .shadow({ radius: 12, color: Colors.cardShadow(), offsetY: 2 })

          Text(this.tt('关于'))
            .fontSize(11)
            .fontColor(Colors.textSecondary())
            .width('100%')
          Column() {
            Row() {
              SymbolGlyph($r('sys.symbol.arrow_down_circle'))
                .fontSize(16)
                .fontColor([Colors.textSecondary()])
                .margin({ right: 12 })
              Text(this.tt('检查更新'))
                .fontSize(16)
                .fontColor(Colors.textPrimary())
              Blank()
              Row({ space: 2 }) {
                Text('1.0.0')
                  .fontSize(11)
                  .fontColor(Colors.textSecondary())
                SymbolGlyph($r('sys.symbol.chevron_right'))
                  .fontSize(18)
                  .fontColor([Colors.placeholder()])
              }
            }
            .width('100%')
            .padding({ top: 12, bottom: 12 })
            .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
              promptAction.showToast({ message: '已是最新版本' });
            })
            Divider().color(Colors.divider())
            Row() {
              SymbolGlyph($r('sys.symbol.doc_text'))
                .fontSize(16)
                .fontColor([Colors.textSecondary()])
                .margin({ right: 12 })
              Text(this.tt('驱动模型'))
                .fontSize(16)
                .fontColor(Colors.textPrimary())
              Blank()
              Text('deepseek-flash')
                .fontSize(11)
                .fontColor(Colors.textSecondary())
            }
            .width('100%')
            .padding({ top: 12, bottom: 12 })
          }
          .width('100%')
          .padding({ left: 14, right: 14 })
          .borderRadius(14)
          .backgroundColor(Colors.cardBg())
          .shadow({ radius: 12, color: Colors.cardShadow(), offsetY: 2 })

          Column({ space: 2 }) {
            Text(this.tt('内容由 AI 生成，请仔细甄别'))
              .fontSize(11)
              .fontColor(Colors.placeholder())
            Text(this.tt('DSeasy · 由 DeepSeek 驱动'))
              .fontSize(11)
              .fontColor(Colors.placeholder())
          }
          .width('100%')
          .margin({ top: 4 })

          Blank().height(24)
        }
        .width('100%')
        .padding({ left: 20, right: 20 })
        .alignItems(HorizontalAlign.Start)
      }
      .scrollBar(BarState.Off)
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding({ bottom: this.navBarH })
    .backgroundColor(Colors.sheetBg())
  }

  @Builder
  renameSheet() {
    Column({ space: 12 }) {
      Text(this.tt('重命名会话'))
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(Colors.textPrimary())
        .margin({ top: 16 })
      TextInput({ placeholder: '会话名称', text: this.renameDraft })
        .id('renameInput')
        .height(44)
        .fontColor(Colors.textPrimary())
        .placeholderColor(Colors.placeholder())
        .onChange((v: string) => {
          this.renameDraft = v;
        })
      Button('保存')
        .width('100%')
        .backgroundColor(Colors.brand())
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          const s = this.findSession(this.renamingId);
          if (s !== null && this.renameDraft.trim().length > 0) {
            s.title = this.renameDraft.trim();
            s.titleLocked = true;
            Store.saveSessions(this.sessions);
            this.sessions = [...this.sessions];
            // 坑：侧栏 ForEach 的键含 sidebarRev；只改对象 title+复制数组不会重建列表项，
            // 要像 applyServerTitle 一样递增它，保存后标题才会立即刷新，否则要点置顶才动。
            this.sidebarRev++;
            console.info(`知星轨 重命名 会话=${s.id} 标题长度=${s.title.length}`);
          }
          this.showRename = false;
        })
      Blank().height(24)
    }
    .width('100%')
    .padding({ left: 20, right: 20 })
    .backgroundColor(Color.Transparent)
  }

  @Builder
  editSheet() {
    Column({ space: 12 }) {
      Text(this.tt('编辑提问'))
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(Colors.textPrimary())
        .margin({ top: 16 })
      TextArea({ placeholder: '修改你的提问…', text: this.editDraft })
        .height(120)
        .fontSize(15)
        .fontColor(Colors.textPrimary())
        .placeholderColor(Colors.placeholder())
        .onChange((v: string) => {
          this.editDraft = v;
        })
      Button('保存并重新生成')
        .width('100%')
        .backgroundColor(Colors.brand())
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.confirmEdit();
        })
      Blank().height(24)
    }
    .width('100%')
    .padding({ left: 20, right: 20 })
    .backgroundColor(Color.Transparent)
  }

  // ---------- 分区 12.5：用量面板（点回答下方「一摞圆饼」弹出） ----------
  private priceHit(): number {
    return Constants.isPeakNow() ? Constants.PRICE_HIT_PEAK : Constants.PRICE_HIT_OFF;
  }

  private priceMiss(): number {
    return Constants.isPeakNow() ? Constants.PRICE_MISS_PEAK : Constants.PRICE_MISS_OFF;
  }

  private priceOut(): number {
    return Constants.isPeakNow() ? Constants.PRICE_OUT_PEAK : Constants.PRICE_OUT_OFF;
  }

  private usageCostHit(m: ChatMessage): number {
    return m.usageHit * this.priceHit() / 1000000;
  }

  private usageCostMiss(m: ChatMessage): number {
    return m.usageMiss * this.priceMiss() / 1000000;
  }

  private usageCostOut(m: ChatMessage): number {
    return m.usageOut * this.priceOut() / 1000000;
  }

  private usageCostTotal(m: ChatMessage): number {
    return this.usageCostHit(m) + this.usageCostMiss(m) + this.usageCostOut(m);
  }

  private money(v: number): string {
    let t = v.toFixed(8);
    while (t.indexOf('.') >= 0 && t.endsWith('0')) {
      t = t.substring(0, t.length - 1);
    }
    if (t.endsWith('.')) {
      t = t.substring(0, t.length - 1);
    }
    return t;
  }

  private thousands(v: number): string {
    const raw = Math.round(v).toString();
    let out = '';
    for (let i = 0; i < raw.length; i++) {
      if (i > 0 && (raw.length - i) % 3 === 0) {
        out += ',';
      }
      out += raw.charAt(i);
    }
    return out;
  }

  @Builder
  usageLine(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(13)
        .fontColor(Colors.textSecondary())
        .width(44)
      Text(value)
        .fontSize(13)
        .fontColor(Colors.textPrimary())
        .layoutWeight(1)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .height(24)
  }

  @Builder
  usageBlock(title: string, sub: string, price: string, tokens: number, cost: number) {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(Colors.textPrimary())
        Text(sub)
          .fontSize(12)
          .fontColor(Colors.textSecondary())
      }
      .alignItems(HorizontalAlign.Start)
      .width(92)

      Column() {
        this.usageLine('单价', price)
        this.usageLine('用量', `${this.thousands(tokens)} tokens`)
        this.usageLine('金额', `${this.money(cost)} 元`)
      }
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ top: 12, bottom: 12 })
  }

  @Builder
  usageSheet() {
    Column() {
      Row() {
        Row({ space: 6 }) {
          Stack() {
            Ellipse().width(12).height(5).fill(Colors.textPrimary()).opacity(0.4).translate({ y: 4 })
            Ellipse().width(12).height(5).fill(Colors.textPrimary()).opacity(0.7).translate({ y: 1 })
            Ellipse().width(12).height(5).fill(Colors.textPrimary())
          }
          .width(18)
          .height(18)

          Text(this.tt('本轮消耗额度'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(Colors.textPrimary())
        }
        .alignItems(VerticalAlign.Center)

        Blank()

        Text(this.usageMsg !== null ? `${this.money(this.usageCostTotal(this.usageMsg))} 元` : '--')
          .fontSize(22)
          .fontWeight(FontWeight.Medium)
          .fontColor(Colors.textPrimary())
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(Constants.isPeakNow()
        ? this.tt('按「高峰时段」价格估算，仅供参考')
        : this.tt('按「空闲时段」价格估算（高峰期的一半），仅供参考'))
        .fontSize(12)
        .fontColor(Colors.textSecondary())
        .width('100%')
        .padding({ top: 4, bottom: 12 })

      Column() {
        if (this.usageMsg !== null && (this.usageMsg.usageHit + this.usageMsg.usageMiss + this.usageMsg.usageOut) > 0) {
          this.usageBlock('输入', '缓存命中', `${this.priceHit()} 元 / 百万 tokens`,
            this.usageMsg.usageHit, this.usageCostHit(this.usageMsg))
          Divider().color(Colors.divider())
          this.usageBlock('输入', '缓存未命中', `${this.priceMiss()} 元 / 百万 tokens`,
            this.usageMsg.usageMiss, this.usageCostMiss(this.usageMsg))
          Divider().color(Colors.divider())
          this.usageBlock('输出', '', `${this.priceOut()} 元 / 百万 tokens`,
            this.usageMsg.usageOut, this.usageCostOut(this.usageMsg))
        } else {
          Text(this.tt('这条回答没有记录到用量（可能是老数据，或当时没走 Messages 链路）'))
            .fontSize(13)
            .fontColor(Colors.textSecondary())
            .width('100%')
            .padding({ top: 18, bottom: 18 })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: 4 })
      .borderRadius(16)
      .backgroundColor(Colors.cardBg())

      Row({ space: 8 }) {
        Progress({
          value: this.usageMsg !== null
            ? Math.min(100, Math.round((this.usageMsg.usageHit + this.usageMsg.usageMiss)
              / Constants.CONTEXT_WINDOW * 100))
            : 0,
          total: 100,
          type: ProgressType.Ring
        })
          .width(20)
          .height(20)
          .color(Colors.brand())
          .backgroundColor(Colors.divider())
          .style({ strokeWidth: 2 })
        Text(this.usageMsg !== null
          ? `截止到本轮，上下文已占用 ${Math.min(100, Math.round((this.usageMsg.usageHit + this.usageMsg.usageMiss) / Constants.CONTEXT_WINDOW * 100))}%`
          : '截止到本轮，上下文占用未知')
          .fontSize(12)
          .fontColor(Colors.textSecondary())
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: 14, bottom: 6 })

      Button('知道了')
        .id('usageSheetClose')
        .type(ButtonType.Normal)
        .width('100%')
        .height(44)
        .borderRadius(22)
        .backgroundColor(Colors.glassChipActive())
        .fontColor(Colors.brand())
        .fontSize(15)
        .margin({ top: 8 })
        .onClick(() => {
          this.showUsage = false;
        })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 12 })
  }

  // ---------- 分区 12.6：字体大小页 ----------
  private previewSize(): number {
    // 字号由应用级字号统一驱动；这里只留预览基准字号。
    return 17;
  }

  @Builder
  fontSizePage() {
    Column() {
      Row() {
        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(18)
            .fontColor([Colors.textPrimary()])
        }
        .id('fontPageBackButton')
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor(Colors.glassChip())
        .border({ width: 0.6, color: Colors.floatEdge() })
        .shadow({ radius: 8, color: Colors.glassShadow(), offsetY: 2 })
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.showFontSize = false;
        })
        Text(this.tt('字体大小'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(Colors.textPrimary())
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Text('').width(40)
      }
      .width('100%')
      .padding({ left: 14, right: 14 })
      .margin({ top: 6 + this.statusBarH, bottom: 10 })

      Column({ space: 16 }) {
        Row() {
          Blank()
          Text(this.tt('预览文字大小'))
            .fontSize(this.previewSize())
            .fontColor(Colors.textPrimary())
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .borderRadius(18)
            .backgroundColor(Colors.userBubble())
        }
        .width('100%')

        Text(this.tt('你可以拖动滑块来调整字体大小。'))
          .fontSize(this.previewSize())
          .fontColor(Colors.textPrimary())
          .width('100%')

        Text(this.tt('如果在使用过程中存在问题或建议，可反馈给 DeepSeek 团队。'))
          .fontSize(this.previewSize())
          .fontColor(Colors.textPrimary())
          .width('100%')
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 12 })
      .layoutWeight(1)

      Column({ space: 6 }) {
        Row() {
          Text(this.tt('跟随系统'))
            .fontSize(16)
            .fontColor(Colors.textPrimary())
          Blank()
          Toggle({ type: ToggleType.Switch, isOn: this.fontFollowSystem })
            .id('fontFollowSwitch')
            .selectedColor(Colors.brand())
            .onChange((on: boolean) => {
              Store.fontFollowSystem = on;
              this.fontFollowSystem = on;
              HapticService.tap();
            })
        }
        .width('100%')
        .height(44)

        Row() {
          Text('A').fontSize(14).fontColor(Colors.textPrimary()).width(24)
          Blank()
          Text(this.fontScaleLabel())
            .fontSize(11)
            .fontColor(Colors.textSecondary())
          Blank()
          Text('A').fontSize(21).fontColor(Colors.textPrimary()).width(24)
        }
        .width('100%')
        .padding({ top: 4 })

        Stack() {
          Slider({
            value: this.fontFollowSystem ? 100 : Math.round(this.fontScale * 100),
            min: 85,
            max: 130,
            step: 5,
            style: SliderStyle.OutSet
          })
            .id('fontScaleSlider')
            .width('100%')
            .blockColor(Color.White)
            .trackColor(Colors.divider())
            .selectedColor(Colors.brand())
            .trackThickness(12)
            .blockSize({ width: 28, height: 28 })
            .height(48)
            .enabled(!this.fontFollowSystem)
            .showSteps(true)
            .onChange((v: number) => {
              const k = Math.round(v) / 100;
              this.fontScale = k;
              Store.fontScale = k;
            })
          if (this.fontFollowSystem) {
            Row()
              .width('100%')
              .height(48)
              .backgroundColor(Colors.cardBg())
              .opacity(0.4)
              .onClick(() => {
                HapticService.tap();
                promptAction.showToast({
                  message: this.tt('当前跟随系统，关闭「跟随系统」后可调整字体大小。')
                });
              })
          }
        }
        .width('100%')
        .height(48)
        .alignContent(Alignment.Center)
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 14, bottom: 10 + this.navBarH })
      .borderRadius({ topLeft: 20, topRight: 20 })
      .backgroundColor(Colors.cardBg())
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Colors.pageBg())
    .parallelGesture(
      PanGesture({ direction: PanDirection.Right, distance: 20 })
        .onActionEnd((event: GestureEvent) => {
          if (event.offsetX > 80) {
            this.showFontSize = false;
          }
        })
    )
  }

  private importMessageCountOf(list: ChatSession[]): number {
    let n = 0;
    for (const s of list) {
      n += s.messages.length;
    }
    return n;
  }

  private importMessageCount(): number {
    return ImportPending.messages;
  }

  private importImageCount(): number {
    return ImportPending.images;
  }

  private bytesLabel(bytes: number): string {
    if (bytes < 1024) {
      return `${bytes} B`;
    }
    if (bytes < 1024 * 1024) {
      return `${(bytes / 1024).toFixed(1)} KB`;
    }
    return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
  }

  @Builder
  importConfirmPage() {
    Column() {
      Row() {
        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(18)
            .fontColor([Colors.textPrimary()])
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor(Colors.glassChip())
        .border({ width: 0.6, color: Colors.floatEdge() })
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.cancelImport();
        })
        Text(this.tt('导入会话'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(Colors.textPrimary())
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Text('').width(40)
      }
      .width('100%')
      .padding({ left: 14, right: 14 })
      .margin({ top: 6 + this.statusBarH, bottom: 10 })

      Column({ space: 10 }) {
        Text(this.tt('归档内容'))
          .fontSize(13)
          .fontColor(Colors.textSecondary())
          .width('100%')
        Row() {
          Column({ space: 4 }) {
            Text(`${this.importPendingCount}`).fontSize(22).fontColor(Colors.textPrimary())
            Text(this.tt('个会话')).fontSize(11).fontColor(Colors.textSecondary())
          }
          .layoutWeight(1).alignItems(HorizontalAlign.Center)
          Column({ space: 4 }) {
            Text(`${this.importMessageCount()}`).fontSize(22).fontColor(Colors.textPrimary())
            Text(this.tt('条消息')).fontSize(11).fontColor(Colors.textSecondary())
          }
          .layoutWeight(1).alignItems(HorizontalAlign.Center)
          Column({ space: 4 }) {
            Text(`${this.importImageCount()}`).fontSize(22).fontColor(Colors.textPrimary())
            Text(this.tt('张图片')).fontSize(11).fontColor(Colors.textSecondary())
          }
          .layoutWeight(1).alignItems(HorizontalAlign.Center)
        }
        .width('100%')

        Divider().color(Colors.divider())
        Row() {
          Text(this.tt('文件')).fontSize(13).fontColor(Colors.textSecondary())
            .constraintSize({ maxWidth: 150 })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Blank()
          Text(this.bytesLabel(ImportPending.bytes)).fontSize(13).fontColor(Colors.textPrimary())
        }
        .width('100%')
      }
      .width('100%')
      .padding(16)
      .borderRadius(14)
      .backgroundColor(Colors.cardBg())
      .shadow({ radius: 12, color: Colors.cardShadow(), offsetY: 2 })

      Text(this.tt('合并会保留现有对话并追加；替换会清空现有全部对话。'))
        .fontSize(13)
        .fontColor(Colors.textSecondary())
        .lineHeight(20)
        .width('100%')
        .margin({ top: 14 })

      Blank()

      Column({ space: 10 }) {
        Text(this.tt('合并导入'))
          .fontSize(16)
          .fontColor('#FFFFFF')
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding({ top: 12, bottom: 12 })
          .borderRadius(14)
          .backgroundColor(Colors.brand())
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            const list = this.importList;
            this.importList = [];
            this.showImportConfirm = false;
            this.showDataPage = false;
            this.mergeImported(list);
          })
        Text(this.tt('替换全部'))
          .fontSize(16)
          .fontColor('#E5484D')
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding({ top: 12, bottom: 12 })
          .borderRadius(14)
          .backgroundColor(Colors.cardBg())
          .border({ width: 1, color: '#E5484D' })
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            const list = this.takePendingImport();
            this.showImportConfirm = false;
            this.showDataPage = false;
            this.replaceWithImported(list);
          })
        Text(this.tt('取消'))
          .fontSize(16)
          .fontColor(Colors.textSecondary())
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding({ top: 13, bottom: 13 })
          .borderRadius(14)
          .backgroundColor(Colors.cardBg())
          .border({ width: 1, color: Colors.divider() })
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            this.cancelImport();
          })
      }
      .width('100%')
      .padding({ bottom: 10 + this.navBarH })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 14, right: 14 })
    .backgroundColor(Colors.pageBg())
  }

  private restorePendingImport(): void {
    if (this.importList.length > 0) {
      return;
    }
    const ctx = getContext(this) as common.UIAbilityContext;
    const path = `${ctx.cacheDir}/${ImportPending.FILE}`;
    if (!fs.accessSync(path)) {
      return;
    }
    try {
      const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
      const size = fs.statSync(f.fd).size;
      const buf = new ArrayBuffer(size);
      fs.readSync(f.fd, buf);
      fs.closeSync(f);
      const text = util.TextDecoder.create('utf-8', { ignoreBOM: true })
        .decodeToString(new Uint8Array(buf));
      const arr = JSON.parse(text) as object[];
      const list = arr.map((o: object): ChatSession => ChatSession.fromPlain(o));
      this.importList = list;
      ImportPending.messages = 0;
      ImportPending.images = 0;
      for (const ss of list) {
        ImportPending.messages += ss.messages.length;
        for (const mm of ss.messages) {
          for (const aa of mm.attachments) {
            if (aa.kind === 'image') {
              ImportPending.images++;
            }
          }
        }
      }
      ImportPending.openedAt = Date.now();
      this.importPendingCount = list.length;
      console.info(`知星轨 恢复待确认归档 会话=${list.length}`);
    } catch (e) {
      console.error(`知星轨 恢复待确认归档失败 ${JSON.stringify(e)}`);
    }
  }

  private takePendingImport(): ChatSession[] {
    const ctx = getContext(this) as common.UIAbilityContext;
    const path = `${ctx.cacheDir}/${ImportPending.FILE}`;
    let list: ChatSession[] = [];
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
        list = arr.map((o: object): ChatSession => ChatSession.fromPlain(o));
      }
    } catch (e) {
      console.error(`知星轨 读取待确认归档失败 ${JSON.stringify(e)}`);
    }
    this.clearPendingImport();
    return list;
  }

  private clearPendingImport(): void {
    const ctx = getContext(this) as common.UIAbilityContext;
    const path = `${ctx.cacheDir}/${ImportPending.FILE}`;
    try {
      if (fs.accessSync(path)) {
        fs.unlinkSync(path);
      }
    } catch (e) {
      console.warn('知星轨 待确认归档删除失败');
    }
    ImportPending.count = 0;
    ImportPending.messages = 0;
    ImportPending.images = 0;
    this.importPendingCount = 0;
    AppStorage.setOrCreate('importPendingCount', 0);
  }

  private cancelImport(): void {
    if (Date.now() - ImportPending.openedAt < 600) {
      return;
    }
    this.clearPendingImport();
    this.showImportConfirm = false;
    this.showDataPage = false;
  }

  // ---------- 分区 11.5：数据管理整页 ----------
  @Builder
  dataActionRow(title: string, desc: string, danger: boolean, action: () => void) {
    Row() {
      Column({ space: 3 }) {
        Text(title)
          .fontSize(16)
          .fontColor(danger ? '#E5484D' : Colors.textPrimary())
        Text(desc)
          .fontSize(12)
          .fontColor(Colors.textSecondary())
          .maxLines(2)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(18)
        .fontColor([Colors.placeholder()])
    }
    .width('100%')
    .padding({ top: 12, bottom: 12 })
    .clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick(() => {
      action();
    })
  }

  // ---------- 分区 12.4：个性化整页 ----------
  @Builder
  personalizeToggle(icon: Resource, title: string, desc: string, on: boolean, changed: (v: boolean) => void) {
    Row() {
      SymbolGlyph(icon)
        .fontSize(17)
        .fontColor([Colors.textSecondary()])
        .margin({ right: 12 })
      Column({ space: 2 }) {
        Text(title).fontSize(16).fontColor(Colors.textPrimary())
        if (desc.length > 0) {
          Text(desc).fontSize(11).fontColor(Colors.textSecondary())
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: on })
        .selectedColor(Colors.brand())
        .width(44)
        .height(26)
        .onChange((v: boolean) => {
          changed(v);
        })
    }
    .width('100%')
    .padding({ top: 12, bottom: 12 })
  }

  @Builder
  personalizeNav(icon: Resource, title: string, value: () => string, tap: () => void) {
    Row() {
      SymbolGlyph(icon)
        .fontSize(17)
        .fontColor([Colors.textSecondary()])
        .margin({ right: 12 })
      Text(title).fontSize(16).fontColor(Colors.textPrimary())
      Blank()
      Text(value()).fontSize(14).fontColor(Colors.placeholder())
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(18)
        .fontColor([Colors.placeholder()])
    }
    .width('100%')
    .padding({ top: 12, bottom: 12 })
    .clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick(() => {
      tap();
    })
  }

  @Builder
  personalizePage() {
    Column() {
      Row() {
        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(18)
            .fontColor([Colors.textPrimary()])
        }
        .width(40).height(40).borderRadius(20)
        .backgroundColor(Colors.glassChip())
        .border({ width: 0.6, color: Colors.floatEdge() })
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.showPersonalize = false;
        })
        Text(this.tt('个性化'))
          .fontSize(18).fontWeight(FontWeight.Medium).fontColor(Colors.textPrimary())
          .layoutWeight(1).textAlign(TextAlign.Center)
        Text('').width(40)
      }
      .width('100%')
      .padding({ left: 14, right: 14 })
      .margin({ top: 6 + this.statusBarH, bottom: 10 })

      Scroll() {
        Column({ space: 14 }) {
          SystemLayoutPicker({
            modern: this.modernLayout,
            onSelect: (modern: boolean) => {
              this.closeComposerTools();
              this.modernLayout = modern;
              Store.putString(Constants.KEY_SYSTEM_LAYOUT, modern ? 'modern' : 'legacy');
              HapticService.selection();
            }
          })

          Column() {
            Text(this.tt('启动')).fontSize(13).fontColor(Colors.textSecondary())
              .width('100%').margin({ bottom: 6 })
            Column() {
              this.personalizeNav($r('sys.symbol.clock'), this.tt('重开应用后'),
                () => this.tt(this.startupMode === 'last' ? '上次对话' : '新对话'), () => {
                  TextPickerDialog.show({
                    range: [this.tt('新对话'), this.tt('上次对话')],
                    selected: this.startupMode === 'last' ? 1 : 0,
                    canLoop: false,
                    onAccept: (result: TextPickerResult) => {
                      const mode: string = (result.index as number) === 1 ? 'last' : 'new';
                      this.startupMode = mode;
                      Store.startupMode = mode;
                      HapticService.selection();
                    }
                  });
                })
            }
            .width('100%').padding({ left: 14, right: 14 })
            .borderRadius(14).backgroundColor(Colors.cardBg())
            .shadow({ radius: 12, color: Colors.cardShadow(), offsetY: 2 })
          }

          Column() {
            Text(this.tt('图片与提问')).fontSize(13).fontColor(Colors.textSecondary())
              .width('100%').margin({ bottom: 6 })
            Column() {
              this.personalizeToggle($r('sys.symbol.picture'), this.tt('图片提示词'),
                this.tt('上传图片后自动给出推荐提问'), this.imagePrompt, (v: boolean) => {
                  Store.imagePrompt = v;
                  this.imagePrompt = v;
                  HapticService.tap();
                })
            }
            .width('100%').padding({ left: 14, right: 14 })
            .borderRadius(14).backgroundColor(Colors.cardBg())
            .shadow({ radius: 12, color: Colors.cardShadow(), offsetY: 2 })
          }

          Column() {
            Text(this.tt('生成与交互')).fontSize(13).fontColor(Colors.textSecondary())
              .width('100%').margin({ bottom: 6 })
            Column() {
              this.personalizeNav($r('sys.symbol.arrow_clockwise'), this.tt('生成中又发消息'),
                () => this.tt(this.sendBusyMode === 'cut' ? '截断' : '排队'), () => {
                  TextPickerDialog.show({
                    range: [this.tt('排队'), this.tt('截断')],
                    selected: this.sendBusyMode === 'cut' ? 1 : 0,
                    canLoop: false,
                    onAccept: (result: TextPickerResult) => {
                      const mode = (result.index as number) === 1 ? 'cut' : 'queue';
                      this.sendBusyMode = mode;
                      Store.sendBusyMode = mode;
                    }
                  });
                })
              Divider().color(Colors.divider())
              this.personalizeNav($r('sys.symbol.textformat'), this.tt('思维链显示'),
                () => this.tt(this.cotMode === 'minimal' ? '极简' : (this.cotMode === 'normal' ? '正常' : '简')), () => {
                  TextPickerDialog.show({
                    range: [this.tt('极简'), this.tt('简'), this.tt('正常')],
                    selected: this.cotMode === 'minimal' ? 0 : (this.cotMode === 'normal' ? 2 : 1),
                    canLoop: false,
                    onAccept: (result: TextPickerResult) => {
                      const index = result.index as number;
                      this.cotMode = index === 0 ? 'minimal' : (index === 2 ? 'normal' : 'brief');
                      Store.cotDisplayMode = this.cotMode;
                    }
                  });
                })
              Divider().color(Colors.divider())
              this.personalizeToggle($r('sys.symbol.hand_point_up_tap_fill_1'), this.tt('触感反馈'), '',
                Store.hapticEnabled, (v: boolean) => {
                  Store.hapticEnabled = v;
                  AppStorage.setOrCreate('hapticEnabled', v);
                })
            }
            .width('100%').padding({ left: 14, right: 14 })
            .borderRadius(14).backgroundColor(Colors.cardBg())
            .shadow({ radius: 12, color: Colors.cardShadow(), offsetY: 2 })
          }

          Column() {
            Text(this.tt('外观与功能')).fontSize(13).fontColor(Colors.textSecondary())
              .width('100%').margin({ bottom: 6 })
            Column() {
              this.personalizeNav($r('sys.symbol.square_grid_2x2'), this.tt('插件管理'),
                () => '', () => {
                this.pluginFromComposer = false;
                this.pluginWide = false;
                this.pluginTall = false;
                this.pluginContent = false;
                this.pluginClosing = false;
                this.showPlugins = true;
              })
            }
            .width('100%').padding({ left: 14, right: 14 })
            .borderRadius(14).backgroundColor(Colors.cardBg())
            .shadow({ radius: 12, color: Colors.cardShadow(), offsetY: 2 })
          }
        }
        .width('100%')
        .padding({ left: 14, right: 14, bottom: 24 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Colors.pageBg())
    .parallelGesture(
      PanGesture({ direction: PanDirection.Right, distance: 20 })
        .onActionEnd((event: GestureEvent) => {
          if (event.offsetX > 80) {
            this.showPersonalize = false;
          }
        })
    )
  }

  @Builder
  archiveRow(s: ChatSession) {
    Row({ space: 12 }) {
      Stack() {
        if (this.archiveSelectedIds.indexOf(s.id) >= 0) {
          SymbolGlyph($r('sys.symbol.checkmark'))
            .fontSize(13)
            .fontColor([Color.White])
        }
      }
      .id(`archiveCheck_${s.id}`)
      .width(22)
      .height(22)
      .borderRadius(11)
      .backgroundColor(this.archiveSelectedIds.indexOf(s.id) >= 0 ? Colors.brand() : Color.Transparent)
      .border({
        width: this.archiveSelectedIds.indexOf(s.id) >= 0 ? 0 : 1.5,
        color: Colors.border()
      })
      Column({ space: 3 }) {
        Text(s.title.length > 0 ? s.title : this.tt('新对话'))
          .fontSize(15)
          .fontColor(Colors.textPrimary())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.archiveMetaText(s))
          .fontSize(12)
          .fontColor(Colors.textSecondary())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .id(`archiveRow_${s.id}`)
    .width('100%')
    .padding({ left: 12, right: 12, top: 11, bottom: 11 })
    .borderRadius(14)
    .backgroundColor(this.archiveSelectedIds.indexOf(s.id) >= 0 ? Colors.sessionActive() : Colors.cardBg())
    .border({
      width: 1,
      color: this.archiveSelectedIds.indexOf(s.id) >= 0 ? Colors.brand() : Colors.border()
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick(() => {
      this.toggleArchiveSelect(s.id);
    })
  }

  @Builder
  archivePage() {
    Column() {
      Row() {
        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(18)
            .fontColor([Colors.textPrimary()])
        }
        .id('archiveBack')
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor(Colors.glassChip())
        .border({ width: 0.6, color: Colors.floatEdge() })
        .shadow({ radius: 8, color: Colors.glassShadow(), offsetY: 2 })
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.closeArchivePage();
        })
        Text(this.tt('归档'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(Colors.textPrimary())
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        if (this.archiveSessions.length > 0) {
          Text(this.allArchiveSelected() ? this.tt('取消全选') : this.tt('全选'))
            .id('archiveSelectAll')
            .fontSize(14)
            .fontColor(Colors.brand())
            .padding({ left: 8, right: 8, top: 8, bottom: 8 })
            .clickEffect({ level: ClickEffectLevel.LIGHT })
            .onClick(() => {
              this.toggleArchiveSelectAll();
            })
        } else {
          Text('').width(40)
        }
      }
      .width('100%')
      .padding({ left: 14, right: 14 })
      .margin({ top: 6 + this.statusBarH, bottom: 8 })

      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.clock'))
          .fontSize(15)
          .fontColor([Colors.textSecondary()])
        Text(this.tt('删除的对话会保留 30 天，过期后自动删除。'))
          .fontSize(12)
          .fontColor(Colors.textSecondary())
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 18, right: 18, bottom: 10 })
      .alignItems(VerticalAlign.Center)

      if (this.archiveSessions.length === 0) {
        Column({ space: 10 }) {
          SymbolGlyph($r('sys.symbol.archivebox'))
            .fontSize(40)
            .fontColor([Colors.placeholder()])
          Text(this.tt('没有可复原的对话'))
            .fontSize(16)
            .fontColor(Colors.textPrimary())
          Text(this.tt('删除后会进入归档，30 天内可以复原。'))
            .fontSize(12)
            .fontColor(Colors.textSecondary())
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding({ left: 28, right: 28, bottom: 60 })
      } else {
        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.archiveSessions, (s: ChatSession) => {
              this.archiveRow(s)
            }, (s: ChatSession) => `${s.id}_${s.deletedAt}`)
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 2, bottom: 12 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)

        Row() {
          Button(`${this.tt('复原选中')} (${this.archiveSelectedIds.length})`)
            .id('archiveRestore')
            .width('100%')
            .height(46)
            .borderRadius(23)
            .fontSize(16)
            .fontColor(this.archiveSelectedIds.length > 0 ? Color.White : Colors.placeholder())
            .backgroundColor(this.archiveSelectedIds.length > 0 ? Colors.brand() : Colors.chipBg())
            .enabled(this.archiveSelectedIds.length > 0)
            .clickEffect({ level: ClickEffectLevel.LIGHT })
            .onClick(() => {
              this.restoreSelectedArchive();
            })
        }
        .width('100%')
        .padding({ left: 14, right: 14, bottom: 14 + this.navBarH })
      }
    }
    .id('archivePage')
    .width('100%')
    .height('100%')
    .backgroundColor(Colors.bg())
    .parallelGesture(
      PanGesture({ direction: PanDirection.Right, distance: 20 })
        .onActionEnd((event: GestureEvent) => {
          if (event.offsetX > 80) {
            this.closeArchivePage();
          }
        })
    )
  }

  @Builder
  dataPage() {
    if (this.exportPicking) {
      this.exportPickPage()
    } else {
      this.dataPageMain()
    }
  }

  // ---------- 排队消息面板（生成中又发消息 · 排队模式） ----------
  @Builder
  queuedRow(item: PendingSend, index: number) {
    Row({ space: 8 }) {
      SymbolGlyph($r('sys.symbol.ellipsis_bubble'))
        .fontSize(16)
        .fontColor([Colors.textSecondary()])
      Text(item.text.length === 0 && item.attachments?.length ? this.tt('照片') : item.text)
        .fontSize(14)
        .fontColor(Colors.textPrimary())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.square_and_pencil'))
        .fontSize(17)
        .fontColor([Colors.textSecondary()])
        .padding(6)
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          if (item.attachments && item.attachments.length > 0) {
            this.pendingAttachments = [...item.attachments, ...this.pendingAttachments];
          }
          this.pickedSuggestion = item.text;
          this.removeQueued(index);
        })
      SymbolGlyph($r('sys.symbol.trash'))
        .fontSize(17)
        .fontColor([Colors.textSecondary()])
        .padding(6)
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.removeQueued(index);
        })
      SymbolGlyph($r('sys.symbol.arrow_up'))
        .fontSize(17)
        .fontColor([Colors.brand()])
        .padding(6)
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.sendQueuedNow(index);
        })
    }
    .width('100%')
    .padding({ left: 14, right: 8, top: 6, bottom: 6 })
    .borderRadius(16)
    .backgroundColor(Colors.glassChip())
  }

  @Builder
  queuedPanel() {
    Column({ space: 6 }) {
      ForEach(this.sendQueue, (item: PendingSend, i: number) => {
        this.queuedRow(item, i)
      }, (item: PendingSend, i: number) => `${i}_${item.text}`)
      Text(this.tt('排队中，当前回答结束后自动发送'))
        .fontSize(11)
        .fontColor(Colors.textSecondary())
        .width('100%')
        .padding({ left: 6 })
    }
    .width('100%')
    .padding({ left: 12, right: 12, bottom: 6 })
  }

  private removeQueued(index: number): void {
    const sid = this.currentId;
    const cur = this.queueForSession(sid);
    if (index < 0 || index >= cur.length) {
      return;
    }
    const next: PendingSend[] = [];
    for (let i = 0; i < cur.length; i++) {
      if (i !== index) {
        next.push(cur[i]);
      }
    }
    this.setSessionQueue(sid, next);
  }

  private sendQueuedNow(index: number): void {
    const sid = this.currentId;
    const cur = this.queueForSession(sid);
    if (index < 0 || index >= cur.length) {
      return;
    }
    const item = cur[index];
    const next: PendingSend[] = [];
    for (let i = 0; i < cur.length; i++) {
      if (i !== index) {
        next.push(cur[i]);
      }
    }
    this.setSessionQueue(sid, next);
    const job = this.streamJobs.get(sid);
    if (job !== undefined) {
      this.stopJob(job, true);
      setTimeout(() => {
        if (!this.streamJobs.has(sid)) {
          this.beginSendInSession(sid, item.text, item.quotes, item.attachments);
        }
      }, 40);
    } else {
      this.beginSendInSession(sid, item.text, item.quotes, item.attachments);
    }
  }

  @Builder
  exportPickPage() {
    Column() {
      Row() {
        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(18)
            .fontColor([Colors.textPrimary()])
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor(Colors.glassChip())
        .border({ width: 0.6, color: Colors.floatEdge() })
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.exportPicking = false;
        })
        Text(this.tt('选择要导出的会话'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(Colors.textPrimary())
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Text(this.exportPicked.length === this.sessions.length ? this.tt('全不选') : this.tt('全选'))
          .fontSize(14)
          .fontColor(Colors.brand())
          .padding({ left: 8, right: 14 })
          .onClick(() => {
            this.exportPicked = this.exportPicked.length === this.sessions.length
              ? []
              : this.sessions.map((s: ChatSession) => s.id);
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14 })
      .margin({ top: 6 + this.statusBarH, bottom: 8 })

      List({ space: 0 }) {
        ForEach(this.sessions, (s: ChatSession, index: number) => {
          ListItem() {
            Row({ space: 10 }) {
              Checkbox({ name: s.id })
                .select(this.exportPicked.indexOf(s.id) >= 0)
                .selectedColor(Colors.brand())
                .width(20)
                .height(20)
                .hitTestBehavior(HitTestMode.None)
              Column({ space: 2 }) {
                Text(s.title.length > 0 ? s.title : this.tt('新对话'))
                  .fontSize(14)
                  .fontColor(Colors.textPrimary())
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(this.exportSizeLabel(index))
                  .fontSize(11)
                  .fontColor(Colors.textSecondary())
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 12, bottom: 12 })
            .onClick(() => {
              this.toggleExportPick(s.id);
            })
          }
        }, (s: ChatSession) => s.id)
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)

      Row() {
        Text(`${this.tt('已选择')} ${this.exportPicked.length} / ${this.sessions.length}`)
          .fontSize(11)
          .fontColor(Colors.textSecondary())
          .layoutWeight(1)
        Text(this.tt('导出选中'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.exportPicked.length > 0 ? '#FFFFFF' : Colors.placeholder())
          .padding({ left: 20, right: 20, top: 10, bottom: 10 })
          .borderRadius(20)
          .backgroundColor(this.exportPicked.length > 0 ? Colors.brand() : Colors.glassChip())
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            if (this.exportPicked.length === 0) {
              promptAction.showToast({ message: this.tt('请先勾选对话') });
              return;
            }
            this.doExport(this.pickedSessions());
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: 10 + this.navBarH })
      .borderRadius({ topLeft: 16, topRight: 16 })
      .backgroundColor(Colors.cardBg())
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Colors.pageBg())
    .parallelGesture(
      PanGesture({ direction: PanDirection.Right, distance: 20 })
        .onActionEnd((event: GestureEvent) => {
          if (event.offsetX > 80) {
            this.exportPicking = false;
          }
        })
    )
  }

  @Builder
  dataPageMain() {
    Column() {
      Row() {
        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(18)
            .fontColor([Colors.textPrimary()])
        }
        .id('dataPageBack')
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor(Colors.glassChip())
        .border({ width: 0.6, color: Colors.floatEdge() })
        .shadow({ radius: 8, color: Colors.glassShadow(), offsetY: 2 })
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.showDataPage = false;
        })
        Text(this.tt('数据管理'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(Colors.textPrimary())
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Text('').width(40)
      }
      .width('100%')
      .padding({ left: 14, right: 14 })
      .margin({ top: 6 + this.statusBarH, bottom: 10 })

      Scroll() {
        Column({ space: 14 }) {
          Column() {
            Text(this.tt('导出'))
              .fontSize(11)
              .fontColor(Colors.textSecondary())
              .width('100%')
              .margin({ bottom: 6 })
            Column() {
              this.dataActionRow(this.tt('导出全部会话'),
                this.tt('生成 v3 ZIP 备份（与 DeepSeek 官方导出同格式），含所有对话与图片；不含 API Key'), false, () => {
                  this.doExport();
                })
              Divider().color(Colors.divider())
              this.dataActionRow(this.tt('选择会话导出'),
                this.tt('勾选要备份的对话，每行会显示它大概占多大'), false, () => {
                  this.prepareExportSizes();
                  this.exportPicked = [];
                  this.exportPicking = true;
                })
            }
            .width('100%')
            .padding({ left: 14, right: 14 })
            .borderRadius(14)
            .backgroundColor(Colors.cardBg())
            .shadow({ radius: 12, color: Colors.cardShadow(), offsetY: 2 })
          }

          Column() {
            Text(this.tt('导入'))
              .fontSize(11)
              .fontColor(Colors.textSecondary())
              .width('100%')
              .margin({ bottom: 6 })
            Column() {
              this.dataActionRow(this.tt('从归档文件导入'),
                this.tt('支持本应用备份（JSON）和 DeepSeek 导出（ZIP）；导入前会先显示归档信息'), false, () => {
                  this.doImport();
                })
            }
            .width('100%')
            .padding({ left: 14, right: 14 })
            .borderRadius(14)
            .backgroundColor(Colors.cardBg())
            .shadow({ radius: 12, color: Colors.cardShadow(), offsetY: 2 })
          }

          Column() {
            Text(this.tt('恢复'))
              .fontSize(11)
              .fontColor(Colors.textSecondary())
              .width('100%')
              .margin({ bottom: 6 })
            Column() {
              this.dataActionRow(this.tt('归档'),
                this.tt('查看 30 天内删除的对话，可批量复原'), false, () => {
                  this.openArchivePage();
                })
            }
            .width('100%')
            .padding({ left: 14, right: 14 })
            .borderRadius(14)
            .backgroundColor(Colors.cardBg())
            .shadow({ radius: 12, color: Colors.cardShadow(), offsetY: 2 })
          }

          Column() {
            Text(this.tt('危险操作'))
              .fontSize(11)
              .fontColor(Colors.textSecondary())
              .width('100%')
              .margin({ bottom: 6 })
            Column() {
              this.dataActionRow(this.tt('清空全部会话'),
                this.tt('全部移入归档，30 天内可复原；API Key 与设置会保留'), true, () => {
                  this.doClearAll();
                })
            }
            .width('100%')
            .padding({ left: 14, right: 14 })
            .borderRadius(14)
            .backgroundColor(Colors.cardBg())
            .shadow({ radius: 12, color: Colors.cardShadow(), offsetY: 2 })
          }

          Text(this.tt('提示：导出文件请自己保存好，导入时合并不会覆盖现有对话。'))
            .fontSize(11)
            .fontColor(Colors.textSecondary())
            .width('100%')
            .padding({ left: 4, top: 4 })
        }
        .width('100%')
        .padding({ left: 14, right: 14, bottom: 24 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Colors.pageBg())
    .parallelGesture(
      PanGesture({ direction: PanDirection.Right, distance: 20 })
        .onActionEnd((event: GestureEvent) => {
          if (event.offsetX > 80) {
            this.showDataPage = false;
          }
        })
    )
  }

  @Builder
  sourcesSheet() {
    Column() {
      Stack() {
        Text(this.sourcesFocused
          ? `来源 ${this.sourcesNums.length > 0 ? this.sourcesNums[0] : ''}`
          : '搜索结果')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor(Colors.textPrimary())
        Row({ space: 12 }) {
          if (this.sourcesFocused) {
            Text(`全部 ${this.sourcesView.length} 个`)
              .fontSize(13)
              .fontColor(Colors.brand())
              .clickEffect({ level: ClickEffectLevel.LIGHT })
              .onClick(() => {
                this.sourcesShown = this.sourcesView;
                this.sourcesNums = [];
                this.sourcesFocused = false;
              })
          }
          Blank()
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([Colors.textSecondary()])
            .padding(8)
            .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
              this.showSourcesList = false;
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 12, bottom: 8 })

      List({ space: 2 }) {
        ForEach(this.sourcesShown, (s: SearchSource, idx: number) => {
          ListItem() {
            Row({ space: 10 }) {
              Stack({ alignContent: Alignment.Center }) {
                Text(SearchSource.letter(s.url))
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#FFFFFF')
                  .textAlign(TextAlign.Center)
                  .width(30)
                  .height(30)
                  .borderRadius(15)
                  .backgroundColor(SearchSource.dotColor(s.url))

                if (SearchSource.faviconUrl(s.url, s.siteIcon).length > 0
                  && this.iconFailed.indexOf(s.url) < 0) {
                  Stack() {
                    Image(SearchSource.faviconUrl(s.url, s.siteIcon))
                      .width('100%')
                      .height('100%')
                      .objectFit(ImageFit.Cover)
                      .onError(() => {
                        this.iconFailed = this.iconFailed.concat(s.url);
                      })
                  }
                  .width(30)
                  .height(30)
                  .borderRadius(15)
                  .backgroundColor(Color.White)
                  .clip(true)
                }
              }
              .width(30)
              .height(30)
              .borderRadius(15)
              .clip(true)
              Column({ space: 4 }) {
                Text(SearchSource.host(s.url))
                  .fontSize(12)
                  .fontColor(Colors.textSecondary())
                Text(s.title)
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Colors.textPrimary())
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (s.snippet.length > 0) {
                  Text(s.snippet)
                    .fontSize(13)
                    .fontColor(Colors.textSecondary())
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Text(`${this.sourcesNums.length > idx ? this.sourcesNums[idx] : idx + 1}`)
                .fontSize(11)
                .fontColor(Colors.textSecondary())
                .textAlign(TextAlign.Center)
                .width(20)
                .height(20)
                .borderRadius(10)
                .backgroundColor(Colors.glassChip())
            }
            .alignItems(VerticalAlign.Top)
            .width('100%')
            .padding({ top: 12, bottom: 12 })
            .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
              const context = getContext(this) as common.UIAbilityContext;
              context.openLink(s.url).catch(() => {
                promptAction.showToast({ message: '无法打开链接' });
              });
            })
          }
        }, (s: SearchSource, idx: number) => `${idx}_${s.url}`)
      }
      .layoutWeight(1)
      .width('100%')
      .padding({ left: 20, right: 20 })
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
  }

  // ---------- 分区 13：主界面布局 ----------
  // 坑：本 SDK 的 linearGradient 不渲染（改用 blur 圆），blur 圆要外扩留余量，否则模糊被裁出硬边。
  @Builder
  liquidBackdrop() {
    Stack() {
      Stack() {
        Circle().width(400).height(400).fill(Colors.auroraBlue())
      }
      .width(720)
      .height(720)
      .blur(100)
      .position({ x: -240, y: -220 })

      Stack() {
        Circle().width(380).height(380).fill(Colors.auroraViolet())
      }
      .width(680)
      .height(680)
      .blur(90)
      .position({ x: this.viewportWidth - 400, y: 160 })

      Stack() {
        Circle().width(360).height(360).fill(Colors.auroraTeal())
      }
      .width(660)
      .height(660)
      .blur(90)
      .position({ x: -220, y: this.viewportHeight - 460 })
    }
    .width('100%')
    .height('100%')
    .clip(true)
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  mainContent() {
    Stack() {
      Stack({ alignContent: Alignment.TopStart }) {
        List({ scroller: this.scroller }) {
          ListItem() {
            Column().height(64 + this.statusBarH)
          }
          if (this.messages.length === 0) {
            ListItem() {
              Column({ space: 16 }) {
                Text('EASYTOME')
                  .id('emptyBrandWordmark')
                  .fontSize(30)
                  .fontWeight(FontWeight.Bold)
                  .letterSpacing(2)
                  .fontColor(Colors.brand())
                Text(this.tt('你好，让我们开始聊天吧'))
                  .fontSize(20)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Colors.textPrimary())
              }
              .margin({ top: 140 })
              .opacity(this.modernLayout && this.modernCameraVisible ? 0 : 1)
              .width('100%')
              .alignItems(HorizontalAlign.Center)
            }
          }
          ForEach(this.messages, (m: ChatMessage) => {
            ListItem() {
              MessageItem({
                modern: this.modernLayout,
                msg: m,
                onToggleBars: () => {
                  if (!this.inputFocused && !this.streaming) {
                    this.setBarsHidden(this.barsVisible, true);
                  }
                },
                onRegenerate: (target: ChatMessage) => {
                  this.regenerate(target);
                },
                onEdit: (target: ChatMessage) => {
                  this.editMessage(target);
                },
                onSwitchBranch: (target: ChatMessage, branch: number) => {
                  this.switchBranch(target, branch);
                },
                onWithdraw: (target: ChatMessage) => {
                  this.withdrawMessage(target);
                },
                onQuote: (target: ChatMessage, t: string, blockText: string, branch: number, blockIndex: number) => {
                  // 引用菜单点完系统不会回调空的选区变化，必须手动释放选区锁；
                  // 否则蓝框消失后 textSelecting 仍为 true，右滑永远被 startDrawerDrag 拦下。
                  AppStorage.setOrCreate('textSelecting', false);
                  this.selectingUntil = 0;
                  const q = QuoteContextService.capture(this.messages, target, t, blockText, branch, blockIndex);
                  if (q !== null) {
                    AppStorage.setOrCreate('quoteContext', q);
                    this.quoteTick = this.quoteTick + 1;
                    console.info(`知星轨 引用快照 来源=${q.sourceRole} 轮次=${q.turn} 语境=${q.context.length}条 选文=${q.text.length}字`);
                    setTimeout(() => {
                      this.getUIContext().getFocusController().clearFocus();
                      const reset = AppStorage.get<number>('selectionReset');
                      AppStorage.setOrCreate('selectionReset', (reset !== undefined ? reset : 0) + 1);
                      // 引用后把输入框带到眼前并聚焦，直接接着输入问题。
                      this.jumpToBottom();
                      setTimeout(() => {
                        try {
                          this.getUIContext().getFocusController().requestFocus('chatInputId');
                        } catch (e) {
                          // 输入条可能被布局/语音态暂时替换；聚焦失败只记录，不能再让定时器异常结束进程。
                          console.warn(`知星轨 引用后聚焦输入框失败: ${e}`);
                        }
                      }, 120);
                    }, 80);
                  }
                },
                onShowUsage: (target: ChatMessage) => {
                  this.usageMsg = target;
                  this.showUsage = true;
                  AppStorage.setOrCreate('canConsumeBack', true);
                },
                onFeedback: (target: ChatMessage) => {
                  this.openFeedback(target);
                },
                onShowSources: (target: ChatMessage) => {
                  this.sourcesView = target.sources;
                  this.sourcesShown = target.sources;
                  this.sourcesNums = [];
                  this.sourcesFocused = false;
                  this.showSourcesList = true;
                  AppStorage.setOrCreate('canConsumeBack', true);
                },
                onCiteSource: (target: ChatMessage, n: number) => {
                  this.sourcesView = target.sources;
                  if (n >= 1 && n <= target.sources.length) {
                    this.sourcesShown = [target.sources[n - 1]];
                    this.sourcesNums = [n];
                    this.sourcesFocused = true;
                  } else {
                    this.sourcesShown = target.sources;
                    this.sourcesNums = [];
                    this.sourcesFocused = false;
                  }
                  this.showSourcesList = true;
                  AppStorage.setOrCreate('canConsumeBack', true);
                }
              })
            }
          }, (m: ChatMessage) => m.id)
          ListItem() {
            Column().height(this.bottomSpacer())
          }
        }
        .onTouch((e: TouchEvent) => {
          if (e.type === TouchType.Down) {
            this.listTouching = true;
            this.listDownAt = Date.now();
            this.holdLong = false;
            this.listDownX = e.touches[0].screenX;
            this.listDownY = e.touches[0].screenY;
            this.movedEarly = false;
          } else if (e.type === TouchType.Move) {
            if (!this.movedEarly && (Math.abs(e.touches[0].screenX - this.listDownX) > 8 ||
              (this.modernLayout && Math.abs(e.touches[0].screenY - this.listDownY) > 8))) {
              this.movedEarly = true;
            }
            if (!this.holdLong && !this.movedEarly && Date.now() - this.listDownAt > 400) {
              this.holdLong = true;
              console.info('知星轨 长按超过 400ms，本次手势按选字处理');
            }
          } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
            this.listTouching = false;
            // 坑：长按靠按住时长判断，加 LongPressGesture 会抢掉左缘右滑，抽屉拉不出。
            if (this.holdLong || (!this.movedEarly && Date.now() - this.listDownAt > 400)) {
              this.selectingUntil = Date.now() + 10000;
              console.info('知星轨 长按结束：10 秒内不响应侧栏拖动');
            }
            this.holdLong = false;
          }
        })
        .onDidScroll((scrollOffset: number) => {
          if (this.downAccum !== 0) {
            this.downAccum = 0;
          }

          if (!this.suppressBarToggle) {
            this.jumpAccum += scrollOffset;
            if (this.jumpAccum > 6 && !this.showJumpBtn) {
              this.showJumpBtn = true;
              this.jumpAccum = 0;
            } else if (this.jumpAccum < -6) {
              this.jumpAccum = 0;
            }
          }

          if (this.streaming) {
            if (this.listTouching && scrollOffset > 4) {
              this.userReadAway = true;
              console.info('知星轨 生成中用户上翻，暂停跟随');
            }
          }

          if (this.inputFocused || this.streaming) {
            return;
          }
          if (this.suppressBarToggle) {
            return;
          }
          if (this.scroller.isAtEnd()) {
            this.scrollAccum = 0;
            return;
          }
          const nextRatio = this.barsHideRatio + scrollOffset / ChatPage.BARS_HIDE_DISTANCE;
          const clamped = nextRatio < 0 ? 0 : (nextRatio > 1 ? 1 : nextRatio);
          if (clamped !== this.barsHideRatio) {
            this.barsHideRatio = clamped;
          }

        })
        .onScrollStop(() => {
          if (this.barsHideRatio > 0 && this.barsHideRatio < 1) {
            this.setBarsHidden(this.barsHideRatio > (this.modernLayout ? 0.5 : 0.35), true);
          } else {
            this.barsVisible = this.barsHideRatio === 0;
          }
          const atEnd = this.scroller.isAtEnd();
          if (atEnd && this.showJumpBtn) {
            this.showJumpBtn = false;
          } else if (!atEnd && !this.showJumpBtn && this.scrollAccum > 0) {
            this.showJumpBtn = true;
          }
        })
        .onClick(() => {
          if (this.showAttach) {
            this.closeComposerTools();
          }
          const now = Date.now();
          const isDouble = now - this.lastTapAt < 300;
          this.lastTapAt = now;
          if (isDouble) {
            if (!this.inputFocused && !this.streaming) {
              this.setBarsHidden(this.barsVisible, true);
            }
            return;
          }
          this.selectingUntil = 0;
          AppStorage.setOrCreate('textSelecting', false);
          this.getUIContext().getFocusController().clearFocus();
          const cur = AppStorage.get<number>('selectionReset');
          AppStorage.setOrCreate('selectionReset', (cur !== undefined ? cur : 0) + 1);
        })
        // ---------- 双击：顶栏/输入条的显隐快捷开关 ----------
        .gesture(
          TapGesture({ count: 2 })
            .onAction(() => {
              if (this.inputFocused || this.streaming) {
                return;
              }
              this.setBarsHidden(this.barsVisible, true);
            })
        )
        .parallelGesture(
          PanGesture({ direction: PanDirection.Horizontal, distance: 5 })
            .onActionStart(() => this.startDrawerDrag(true))
            .onActionUpdate((e: GestureEvent) => this.updateDrawerDrag(e.offsetX))
            .onActionEnd((e: GestureEvent) => this.endDrawerDrag(e))
            .onActionCancel(() => this.endDrawerDrag())
        )
        .width('100%')
        .height('100%')
        .backgroundColor(this.chatCanvas())

        if (this.showChatMist()) {
          EdgeMist({ top: true, canvasColor: this.chatCanvas() })
            .width('100%').height(this.topMistHeight())
            .scale({ x: 1, y: 1 - Math.min(0.5, 54 / this.topMistHeight()) * this.barsHideRatio,
              centerY: 0 })
            .hitTestBehavior(HitTestMode.None)
          EdgeMist({ canvasColor: this.chatCanvas() })
            .width('100%').height(this.bottomMistHeight())
            .position({ x: 0, y: '100%' }).markAnchor({ y: '100%' })
            .translate({ y: this.bottomMistHeight() * this.barsHideRatio })
            .hitTestBehavior(HitTestMode.None)
        }

        if (this.titleExpanded) {
          Column()
            .id('topBarTitleBackdrop')
            .width('100%')
            .height('100%')
            .backgroundColor(Color.Transparent)
            .onClick(() => {
              this.titleExpanded = false;
            })
        }

        ChatTopBar({
          title: this.currentTitle(),
          sessions: this.sessions,
          currentId: this.currentId,
          hideRatio: this.barsHideRatio,
          autoRead: $autoRead,
          titleExpanded: $titleExpanded,
          onMenu: () => {
            this.snapDrawerTo(!this.drawerShown);
          },
          onNew: () => {
            HapticService.tap();
            this.newChat();
          },
          onOpenSession: (id: string) => this.openSession(id),
          onRename: () => this.renameCurrentSession(),
          onSpeech: () => this.toggleAutoRead()
        })

        if (!this.modernLayout && !this.editorOpen) {
          Row() {
            this.attachSheet()
          }
          .width('100%').height(ToolWave.lift)
          .padding({ left: 12, right: 12 })
          .position({ left: 0, bottom: this.navBarH + 4 })
          .hitTestBehavior(HitTestMode.Transparent)
        }

        Column() {
          // ---------- 排队消息（生成中又发消息 · 排队模式） ----------
          if (this.sendQueue.length > 0) {
            this.queuedPanel()
          }

          // ---------- 推荐追问（识别完图片后出现在输入栏**上方**） ----------
          Column() {
            Column() {
              // ---------- 推荐药丸（胶囊内部第一层，位于文字框上方） ----------
              if (this.suggestions.length > 0) {
                List({ space: 8 }) {
                  ForEach(this.suggestions, (q: string, i: number) => {
                    ListItem() {
                      Row({ space: 4 }) {
                        lensCore(16)
                        SymbolGlyph($r('sys.symbol.wand_and_stars'))
                          .fontSize(12)
                          .fontColor([Colors.brand()])
                        Text(q)
                          .fontSize(13)
                          .fontColor(Colors.textPrimary())
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .constraintSize({ maxWidth: 150 })
                        SymbolGlyph($r('sys.symbol.arrow_right'))
                          .fontSize(11)
                          .fontColor([Colors.placeholder()])
                      }
                      .padding({ left: 11, right: 11, top: 7, bottom: 7 })
                      .borderRadius(16)
                      .backgroundColor(ModernGlass.disc())
                      .backgroundEffect(ModernGlass.lensEdge(this.modernLayout ? AdaptiveColor.AVERAGE : AdaptiveColor.DEFAULT))
                      .border(ModernGlass.rim())
                      .clickEffect({ level: ClickEffectLevel.LIGHT })
                      .onClick(() => {
                        console.info(`知星轨 药丸被点击: ${q}`);
                        this.suggestions = [];
                        this.send(q);
                      })
                    }
                  }, (q: string, i: number) => `${i}_${q}`)
                }
                .listDirection(Axis.Horizontal)
                .scrollBar(BarState.Off)
                .height(36)
                .width('100%')
                .padding({ left: 12, right: 12, top: 4 })
              }

              ChatInputBar({
                toolsOpen: this.showAttach,
                sessionId: this.currentId,
                modern: this.modernLayout,
                quoteTick: this.quoteTick,
                closeKbTick: this.closeKbTick,
                presetText: this.pickedSuggestion,
                analyzingImage: this.analyzingImage,
                suggestions: this.suggestions,
                onPickSuggestion: (q: string) => {
                  this.pickedSuggestion = q;
                },
                thinking: this.thinking,
                webSearch: this.isWebSearchOn(),
                streaming: this.streaming,
                pendingAttachments: this.pendingAttachments,
                onThinkingChange: (v: boolean) => this.setDeepThink(v),
                onWebSearchChange: (v: boolean) => this.toggleWebSearch(v),
                onSend: (text: string, quotes: QuoteContext[]) => {
                  this.send(text, quotes);
                },
                onRequestApiKey: () => {
                  this.showAttach = false;
                  this.showApi = true;
                },
                onStop: () => {
                  this.stopStreaming();
                },
                onAddAttach: () => {
                  if (this.showAttach) {
                    this.closeComposerTools();
                    return;
                  }
                  this.closeKbTick = this.closeKbTick + 1;
                  this.showAttach = true;
                  AppStorage.setOrCreate('canConsumeBack', true);
                },
                onRemoveAttach: (id: string) => {
                  const gone = this.pendingAttachments.filter((a: Attachment) => a.id === id);
                  this.pendingAttachments = this.pendingAttachments.filter((a: Attachment) => a.id !== id);
                  const imagesLeft = this.pendingAttachments.filter((a: Attachment): boolean => a.kind === 'image');
                  if (imagesLeft.length === 0) {
                    this.imageAnalyzeSeq++;
                    this.analyzingImage = false;
                    this.suggestions = [];
                    this.pickedSuggestion = '';
                    console.info('知星轨 图片已删光，图片提示词一并清除');
                  }
                  for (const a of gone) {
                    AttachmentService.discardUpload(a);
                  }
                },
                onInputFocus: (f: boolean) => {
                  this.inputFocused = f;
                  if (f && this.showAttach) {
                    this.closeComposerTools();
                  }
                }
              })
            }
            .width('100%')
            .translate({ y: -this.legacyLift() })
            .animation(ToolWave.panel(this.showAttach))
            .borderRadius(28)
            // 坑：胶囊 clip(true) 圆角会咬掉左边第一个字，保留 clip(false)。
            .clip(false)
            .backgroundColor(Color.Transparent)
            .backgroundEffect(ModernGlass.frost())
            .border(ModernGlass.rim())
            .shadow(ModernGlass.shadow())
            .onAreaChange((_: Area, area: Area) => {
              const h = Number(area.height);
              const bottom = Number(area.globalPosition.y) + h;
              if (h > 0) {
                this.inputBoxH = h;
                this.inputBoxBottom = bottom;
              }
            })

            if (!this.inputFocused) {
              Text(this.tt('回答由 AI 生成，仅供参考'))
                .opacity(this.legacyLift() > 0 ? 0 : 1)
                .animation(this.modernLayout ? undefined : {
                  duration: this.showAttach ? 60 : 110, delay: this.showAttach ? 0 : ToolWave.panelMs, curve: Curve.EaseOut
                })
                .fontSize(11)
                .fontColor(Colors.placeholder())
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ top: 6, bottom: 2 })
            }
          }
          .width('100%')


          .padding({ left: 12, right: 12, bottom: this.inputBottomGap() })
          .translate({ y: this.inputBarH * this.barsHideRatio })
          .visibility(this.modernLayout && this.modernCameraVisible ? Visibility.Hidden : Visibility.Visible)
          .hitTestBehavior(this.barsHideRatio > 0.5 ? HitTestMode.None : HitTestMode.Default)
          .onAreaChange((_: Area, area: Area) => {
            const h = area.height as number;
            if (h > (this.modernLayout ? 44 : 60) && h !== this.inputBarH) {
              this.inputBarH = h;
            }
          })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.End)
        .hitTestBehavior(HitTestMode.Transparent)
        .visibility(this.editorOpen ? Visibility.None : Visibility.Visible)
      }

      .id('chatPushSurface')
      .borderRadius(!this.landscape() && this.drawerRatio > 0 ? 22 : 0)
      .clip(!this.landscape() && this.drawerRatio > 0)
      .width(this.chatAreaWidth())
      .height('100%')
      .backgroundColor(this.chatCanvas())
      .translate({ x: this.chatAreaOffset() })

      // ---------- 快速到底：悬浮圆键（对齐 DS 移动端） ----------
      Row() {
        lensCore(23)
        // 坑：必须直接读 @State streaming。currentStreaming() 只读非响应式 streamJobs /
        // aiMsg.done；任务收尾时该 if 分支收不到刷新，快速到底悬浮键会一直转圈，切会话才恢复。
        if (this.streaming && this.currentStreaming()) {
          LoadingProgress()
            .width(22)
            .height(22)
            .color(Colors.textSecondary())
        } else {
          SymbolGlyph($r('sys.symbol.chevron_down'))
            .fontSize(22)
            .fontColor([Colors.textPrimary()])
        }
      }
        .width(46)
        .height(46)
        .borderRadius(23)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor(Color.Transparent)
        .backgroundEffect(ModernGlass.lensEdge(AdaptiveColor.DEFAULT))
        .shadow(ModernGlass.shadow())
        .border(ModernGlass.rim())
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .opacity(this.showJumpBtn ? 1 : 0)
        .enabled(this.showJumpBtn)
        .hitTestBehavior(HitTestMode.Block)
        .animation({ duration: 140, curve: Curve.EaseOut })
        .onClick(() => {
          if (this.jumpDragged) {
            this.jumpDragged = false;
            return;
          }
          if (this.showJumpBtn) {
            this.jumpToBottom();
          }
        })
        .translate({ x: this.jumpDx, y: this.jumpDy })
        .onTouch((e: TouchEvent) => {
          if (e.touches.length === 0) {
            return;
          }
          const t = e.touches[0];
          if (e.type === TouchType.Down) {
            this.jumpBaseX = this.jumpDx;
            this.jumpBaseY = this.jumpDy;
            this.jumpDownX = t.screenX;
            this.jumpDownY = t.screenY;
            this.jumpDragged = false;
          } else if (e.type === TouchType.Move) {
            const dx = t.screenX - this.jumpDownX;
            const dy = t.screenY - this.jumpDownY;
            if (!this.jumpDragged && Math.abs(dx) + Math.abs(dy) > 6) {
              this.jumpDragged = true;
            }
            if (this.jumpDragged) {
              const minX = -(this.viewportWidth - 72);
              const minY = -(this.viewportHeight - 200);
              const nx = this.jumpBaseX + dx;
              const ny = this.jumpBaseY + dy;
              this.jumpDx = nx > 0 ? 0 : (nx < minX ? minX : nx);
              this.jumpDy = ny > 0 ? 0 : (ny < minY ? minY : ny);
            }
          }
        })
      .position({
        x: this.viewportWidth - 62 + this.jumpDx,
        y: this.viewportHeight - this.jumpBtnBottom() - 54 + this.jumpDy
      })
      .visibility(this.showJumpBtn ? Visibility.Visible : Visibility.None)
      .hitTestBehavior(this.showJumpBtn ? HitTestMode.Block : HitTestMode.None)
      .translate({ x: this.chatAreaOffset(),
        y: (this.inputBarH - this.navBarH) * this.barsHideRatio - this.legacyLift() })

      Row()
        .id('drawerCloseArea')
        .width(this.drawerCloseWidth())
        .height('100%')
        .position({ x: this.modernLayout ? this.drawerWidth() : this.drawerW, y: 0 })
        .backgroundColor(Color.Transparent)
        .hitTestBehavior(!this.landscape() && this.drawerShown ? HitTestMode.Block : HitTestMode.None)
        .parallelGesture(
          PanGesture({ direction: PanDirection.Horizontal, distance: 5 })
            .onActionStart(() => this.startDrawerDrag(false))
            .onActionUpdate((e: GestureEvent) => this.updateDrawerDrag(e.offsetX))
            .onActionEnd((e: GestureEvent) => this.endDrawerDrag(e))
            .onActionCancel(() => this.endDrawerDrag())
        )
        .onClick(() => {
          if (this.landscape()) {
            return;
          }
          this.closeDrawer();
        })

      this.drawerPanel()

      if (this.composerVoice === 'hold' || this.composerVoice === 'holdWait') {
        HoldVoiceOverlay({ cancel: this.voiceOverlayCancel, waiting: this.composerVoice === 'holdWait',
          navBar: this.navBarH })
          .position({ bottom: 0, left: 0 }).zIndex(61)
      }

      if (this.modernLayout && this.showAttach && !this.editorOpen) {
        this.composerToolsLayer()
      }

      // ============================================================
      // 分区 14：十个自绘弹层外壳（整段是本文件最重复的代码）
      // ============================================================
      this.overlays()
      if (this.modernLayout && this.modernCameraVisible) {
        this.cameraLayer()
      }
      if (this.exportBusy) {
        this.exportProgressLayer()
      }
    }
    .alignContent(Alignment.TopStart)
    .width('100%')
    .height('100%')
    .backgroundColor(Colors.bg())
    .onAreaChange((_: Area, area: Area) => {
      const w = Number(area.width);
      const h = Number(area.height);
      if (w > 0 && h > 0 && (Math.abs(w - this.viewportWidth) > 0.5 ||
        Math.abs(h - this.viewportHeight) > 0.5)) {
        this.viewportWidth = w;
        this.viewportHeight = h;
        if (!this.startupLayoutDone) {
          this.startupLayoutDone = true;
          this.drawerShown = false;
          this.drawerRatio = 0;
          console.info(`知星轨 首屏布局 ${w}x${h} 侧栏收起 横屏=${this.landscape()}`);
        }
      }
    })
  }

  @Builder
  exportProgressLayer() {
    Stack({ alignContent: Alignment.Center }) {
      Row()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000')
        .opacity(0.35)
      Column({ space: 14 }) {
        LoadingProgress()
          .width(32)
          .height(32)
          .color(Colors.brand())
        Text(this.tt(this.exportCanceling ? '正在取消导出…' : '正在生成导出文件…'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(Colors.textPrimary())
          .textAlign(TextAlign.Center)
        Text(this.tt('请保持应用在前台，完成后会提示'))
          .fontSize(12)
          .fontColor(Colors.textSecondary())
          .textAlign(TextAlign.Center)
        if (!this.exportCanceling) {
          Text(this.tt('取消'))
            .id('exportCancel')
            .fontSize(14)
            .fontColor(Colors.textSecondary())
            .padding({ left: 22, right: 22, top: 8, bottom: 8 })
            .borderRadius(18)
            .backgroundColor(Colors.chipBg())
            .border({ width: 1, color: Colors.divider() })
            .clickEffect({ level: ClickEffectLevel.LIGHT })
            .onClick(() => {
              this.cancelExport();
            })
        }
      }
      .width(264)
      .padding({ left: 20, right: 20, top: 22, bottom: 18 })
      .borderRadius(22)
      .backgroundColor(Colors.cardBg())
      .shadow({ radius: 24, color: Colors.panelShadow(), offsetY: 6 })
    }
    .id('exportProgress')
    .width('100%')
    .height('100%')
    .zIndex(80)
    .hitTestBehavior(HitTestMode.Default)
    .onClick(() => {
    })
  }

  // ============================================================
  // 分区 14.5：弹层组 —— 放在「主题重建」之外
  // ============================================================
  @Builder
  overlays() {
    Stack() {
        if (this.showSettings) {
          Stack() {
            Row()
              .width('100%')
              .height('100%')
              .backgroundColor('#000000')
              .opacity(0.4)
              .transition(TransitionEffect.OPACITY.animation({ duration: this.sheetAnimDuration() }))
              .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
                this.showSettings = false;
              })
            Column() {
              this.settingsSheet()
            }
            .width('100%')
            .height('100%')
            // 设置是整页导航，不是底部弹层：从右侧推入，返回时向右推走，和右滑返回同方向。
            .transition(TransitionEffect.move(TransitionEdge.END).animation({ duration: this.sheetAnimDuration(), curve: Curve.EaseOut }))
          }
          .width('100%')
          .height('100%')
          .onTouch((event: TouchEvent) => {
            this.detectSwipeBack(event, () => {
              this.showSettings = false;
            });
          })
        }

        if (this.showPlugins) {
          if (this.pluginFromComposer) {
            this.pluginPopupLayer()
          } else {
            Stack({ alignContent: Alignment.Bottom }) {
              Row()
                .width('100%')
                .height('100%')
                .backgroundColor('#000000')
                .opacity(0.4)
                .transition(TransitionEffect.OPACITY.animation({ duration: this.sheetAnimDuration() }))
                .clickEffect({ level: ClickEffectLevel.LIGHT })
                .onClick(() => {
                  this.showPlugins = false;
                  AppStorage.setOrCreate('canConsumeBack', this.hasCloseableLayer());
                })
              Column() {
                this.pluginSheet()
              }
              .width('100%')
              .height('60%')
              .borderRadius({ topLeft: 24, topRight: 24 })
              .clip(true)
              .backgroundColor(Colors.pageBg())
              .parallelGesture(
                PanGesture({ direction: PanDirection.Right, distance: 20 })
                  .onActionEnd((event: GestureEvent) => {
                    if (event.offsetX > 80) {
                      this.showSettings = false;
                    }
                  })
              )
              .shadow({ radius: 24, color: Colors.panelShadow(), offsetY: -4 })
              .padding({ bottom: this.navBarH })
              .transition(TransitionEffect.move(TransitionEdge.BOTTOM).animation({ duration: this.sheetAnimDuration(), curve: Curve.EaseOut }))
            }
            .width('100%')
            .height('100%')
            .zIndex(30)
          }
        }

        if (this.showApi) {
          Stack({ alignContent: Alignment.Bottom }) {
            Row()
              .width('100%')
              .height('100%')
              .backgroundColor('#000000')
              .opacity(0.4)
              .transition(TransitionEffect.OPACITY.animation({ duration: this.sheetAnimDuration() }))
              .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
                this.showApi = false;
              })
            Column() {
              this.apiSheet()
            }
            .width('100%')
            .height('55%')
            .borderRadius({ topLeft: 24, topRight: 24 })
            .clip(true)
            .backgroundColor(Colors.panelBg())
            .shadow({ radius: 24, color: Colors.panelShadow(), offsetY: -4 })
            .padding({ bottom: this.navBarH })
            .transition(TransitionEffect.move(TransitionEdge.BOTTOM).animation({ duration: this.sheetAnimDuration(), curve: Curve.EaseOut }))
          }
          .width('100%')
          .height('100%')
        }

        if (this.showVoice) {
          Stack({ alignContent: Alignment.Bottom }) {
            Row()
              .width('100%')
              .height('100%')
              .backgroundColor('#000000')
              .opacity(0.4)
              .transition(TransitionEffect.OPACITY.animation({ duration: this.sheetAnimDuration() }))
              .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
                this.showVoice = false;
              })
            Column() {
              this.voiceSheet()
            }
            .width('100%')
            .height('60%')
            .borderRadius({ topLeft: 24, topRight: 24 })
            .clip(true)
            .backgroundColor(Colors.panelBg())
            .shadow({ radius: 24, color: Colors.panelShadow(), offsetY: -4 })
            .padding({ bottom: this.navBarH })
            .transition(TransitionEffect.move(TransitionEdge.BOTTOM).animation({ duration: this.sheetAnimDuration(), curve: Curve.EaseOut }))
          }
          .width('100%')
          .height('100%')
        }

        if (this.showData) {
          Stack({ alignContent: Alignment.Bottom }) {
            Row()
              .width('100%')
              .height('100%')
              .backgroundColor('#000000')
              .opacity(0.4)
              .transition(TransitionEffect.OPACITY.animation({ duration: this.sheetAnimDuration() }))
              .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
                this.showData = false;
              })
            Column() {
              this.dataSheet()
            }
            .width('100%')
            .borderRadius({ topLeft: 24, topRight: 24 })
            .clip(true)
            .backgroundColor(Colors.panelBg())
            .shadow({ radius: 24, color: Colors.panelShadow(), offsetY: -4 })
            .padding({ bottom: this.navBarH })
            .transition(TransitionEffect.move(TransitionEdge.BOTTOM).animation({ duration: this.sheetAnimDuration(), curve: Curve.EaseOut }))
          }
          .width('100%')
          .height('100%')
        }

        if (this.cardPickerVisible) {
          Stack({ alignContent: Alignment.Bottom }) {
            Row()
              .width('100%')
              .height('100%')
              .backgroundColor('#000000')
              .opacity(0.4)
              .transition(TransitionEffect.OPACITY.animation({ duration: this.sheetAnimDuration() }))
              .onClick(() => {
                this.cardPickerVisible = false;
              })
            Column() {
              this.cardPickerSheet()
            }
            .width('100%')
            .borderRadius({ topLeft: 24, topRight: 24 })
            .clip(true)
            .backgroundColor(Colors.panelBg())
            .shadow({ radius: 24, color: Colors.panelShadow(), offsetY: -4 })
            .padding({ bottom: this.navBarH })
            .transition(TransitionEffect.move(TransitionEdge.BOTTOM).animation({ duration: this.sheetAnimDuration(), curve: Curve.EaseOut }))
          }
          .width('100%')
          .height('100%')
        }

        if (this.showRename) {
          Stack({ alignContent: Alignment.Bottom }) {
            Row()
              .width('100%')
              .height('100%')
              .backgroundColor('#000000')
              .opacity(0.4)
              .transition(TransitionEffect.OPACITY.animation({ duration: this.sheetAnimDuration() }))
              .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
                this.showRename = false;
              })
            Column() {
              this.renameSheet()
            }
            .width('100%')
            .borderRadius({ topLeft: 24, topRight: 24 })
            .clip(true)
            .backgroundColor(Colors.panelBg())
            .shadow({ radius: 24, color: Colors.panelShadow(), offsetY: -4 })
            .padding({ bottom: this.navBarH })
            .transition(TransitionEffect.move(TransitionEdge.BOTTOM).animation({ duration: this.sheetAnimDuration(), curve: Curve.EaseOut }))
          }
          .width('100%')
          .height('100%')
        }

        if (this.showEdit) {
          Stack({ alignContent: Alignment.Bottom }) {
            Row()
              .width('100%')
              .height('100%')
              .backgroundColor('#000000')
              .opacity(0.4)
              .transition(TransitionEffect.OPACITY.animation({ duration: this.sheetAnimDuration() }))
              .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
                this.showEdit = false;
              })
            Column() {
              this.editSheet()
            }
            .width('100%')
            .height('55%')
            .borderRadius({ topLeft: 24, topRight: 24 })
            .clip(true)
            .backgroundColor(Colors.panelBg())
            .shadow({ radius: 24, color: Colors.panelShadow(), offsetY: -4 })
            .padding({ bottom: this.navBarH })
            .transition(TransitionEffect.move(TransitionEdge.BOTTOM).animation({ duration: this.sheetAnimDuration(), curve: Curve.EaseOut }))
          }
          .width('100%')
          .height('100%')
        }

        if (this.editorUri.length > 0) {
          Column() {
            ImageEditor({
              uri: this.editorUri,
              onCancel: () => {
                this.editorUri = '';
                AppStorage.setOrCreate('editorOpen', false);
              },
              onDone: (path: string) => {
                this.finishEditImage(path);
              }
            })
          }
          .width('100%')
          .height('100%')
          .zIndex(60)
          .backgroundColor(Colors.bg())
          .onClick(() => {
          })
        }

        if (this.showArchivePage) {
          Column() {
            this.archivePage()
          }
          .width('100%')
          .height('100%')
          .backgroundColor(Colors.bg())
          .onTouch((event: TouchEvent) => {
            this.detectSwipeBack(event, () => {
              this.closeArchivePage();
            });
          })
          .transition(TransitionEffect.OPACITY.animation({ duration: 180 }))
          .zIndex(26)
        }

        if (this.showDataPage) {
          Column() {
            this.dataPage()
          }
          .width('100%')
          .height('100%')
          .backgroundColor(Colors.bg())
          .onTouch((event: TouchEvent) => {
            this.detectSwipeBack(event, () => {
              this.showDataPage = false;
            });
          })
          .transition(TransitionEffect.OPACITY.animation({ duration: 180 }))
          .zIndex(25)
        }

        if (this.showPersonalize) {
          Column() {
            this.personalizePage()
          }
          .width('100%')
          .height('100%')
          .backgroundColor(Colors.bg())
          .onTouch((event: TouchEvent) => {
            this.detectSwipeBack(event, () => {
              this.showPersonalize = false;
            });
          })
          .transition(TransitionEffect.OPACITY.animation({ duration: 180 }))
          .zIndex(22)
        }

        if (this.showFontSize) {
          Column() {
            this.fontSizePage()
          }
          .width('100%')
          .height('100%')
          .backgroundColor(Colors.bg())
          .onTouch((event: TouchEvent) => {
            this.detectSwipeBack(event, () => {
              this.showFontSize = false;
            });
          })
          .transition(TransitionEffect.OPACITY.animation({ duration: 180 }))
          .zIndex(20)
        }

        if (this.showUsage) {
          Stack({ alignContent: Alignment.Bottom }) {
            Row()
              .width('100%')
              .height('100%')
              .backgroundColor('#000000')
              .opacity(0.4)
              .transition(TransitionEffect.OPACITY.animation({ duration: this.sheetAnimDuration() }))
              .clickEffect({ level: ClickEffectLevel.LIGHT })
              .onClick(() => {
                this.showUsage = false;
              })
            Column() {
              this.usageSheet()
            }
            .width('100%')
            .borderRadius({ topLeft: 24, topRight: 24 })
            .clip(true)
            .backgroundColor(Colors.panelBg())
            .shadow({ radius: 24, color: Colors.panelShadow(), offsetY: -4 })
            .padding({ bottom: this.navBarH + 8 })
            .transition(TransitionEffect.move(TransitionEdge.BOTTOM)
              .animation({ duration: this.sheetAnimDuration(), curve: Curve.EaseOut }))
          }
          .width('100%')
          .height('100%')
        }

        if (this.showSourcesList) {
          Stack({ alignContent: Alignment.Bottom }) {
            Row()
              .width('100%')
              .height('100%')
              .backgroundColor('#000000')
              .opacity(0.4)
              .transition(TransitionEffect.OPACITY.animation({ duration: this.sheetAnimDuration() }))
              .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
                this.showSourcesList = false;
              })
            Column() {
              this.sourcesSheet()
            }
            .width('100%')
            .height('65%')
            .borderRadius({ topLeft: 24, topRight: 24 })
            .clip(true)
            .backgroundColor(Colors.panelBg())
            .shadow({ radius: 24, color: Colors.panelShadow(), offsetY: -4 })
            .padding({ bottom: this.navBarH })
            .transition(TransitionEffect.move(TransitionEdge.BOTTOM).animation({ duration: this.sheetAnimDuration(), curve: Curve.EaseOut }))
          }
          .width('100%')
          .height('100%')
        }

        if (this.showFeedback) {
          Stack({ alignContent: Alignment.Center }) {
            Row()
              .width('100%')
              .height('100%')
              .backgroundColor('#000000')
              .opacity(0.4)
              .transition(TransitionEffect.OPACITY.animation({ duration: 160 }))
              .onClick(() => {
                this.closeFeedback();
              })
            this.feedbackDialog()
          }
          .width('100%')
          .height('100%')
          .zIndex(40)
        }


    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }

  private openFeedback(msg: ChatMessage): void {
    this.feedbackMsgId = msg.id;
    this.feedbackDraft = '';
    this.feedbackTags = [];
    this.showFeedback = true;
    this.closeKbTick = this.closeKbTick + 1;
    AppStorage.setOrCreate('canConsumeBack', true);
  }

  private toggleFeedbackTag(tag: string): void {
    if (this.feedbackTags.indexOf(tag) >= 0) {
      this.feedbackTags = this.feedbackTags.filter((x: string) => x !== tag);
    } else {
      this.feedbackTags = [...this.feedbackTags, tag];
    }
    HapticService.selection();
  }

  private closeFeedback(): void {
    this.showFeedback = false;
    this.feedbackMsgId = '';
    this.feedbackDraft = '';
    this.feedbackTags = [];
    AppStorage.setOrCreate('canConsumeBack', this.hasCloseableLayer());
  }

  private submitFeedback(): void {
    if (this.feedbackDraft.trim().length === 0 && this.feedbackTags.length === 0) {
      promptAction.showToast({ message: this.tt('请先填写反馈内容') });
      return;
    }
    // 传输方案未定：先把内容和标签留在本次页面状态里，不上传、不写日志。
    // 后续确定传输方式后，在 closeFeedback 前把 feedbackMsgId / feedbackTags / feedbackDraft 交给上传层。
    HapticService.success();
    this.closeFeedback();
    promptAction.showToast({ message: this.tt('谢谢你的评价') });
  }

  @Builder
  feedbackDialog() {
    Column() {
      Row() {
        Text('').width(30)
        Text(this.tt('反馈'))
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(Colors.textPrimary())
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(17)
            .fontColor([Colors.textPrimary()])
        }
        .id('feedbackClose')
        .width(32)
        .height(32)
        .borderRadius(16)
        .backgroundColor(Colors.chipBg())
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.closeFeedback();
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.feedbackChoices, (tag: string) => {
          Text(this.tt(tag))
            .fontSize(13)
            .fontColor(this.feedbackTags.indexOf(tag) >= 0 ? Colors.brand() : Colors.textPrimary())
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .borderRadius(18)
            .backgroundColor(this.feedbackTags.indexOf(tag) >= 0 ? Colors.brandSoft() : Colors.chipBg())
            .border({
              width: 1,
              color: this.feedbackTags.indexOf(tag) >= 0 ? Colors.brand() : Colors.border()
            })
            .margin({ right: 8, bottom: 8 })
            .clickEffect({ level: ClickEffectLevel.LIGHT })
            .onClick(() => {
              this.toggleFeedbackTag(tag);
            })
        }, (tag: string) => tag)
      }
      .width('100%')
      .margin({ top: 12 })

      TextArea({
        placeholder: this.tt('我们想知道你对此回答不满意的原因，你认为更好的回答是什么？'),
        text: this.feedbackDraft
      })
        .id('feedbackInput')
        .width('100%')
        .height(136)
        .fontSize(14)
        .fontColor(Colors.textPrimary())
        .placeholderColor(Colors.placeholder())
        .backgroundColor(Colors.chipBg())
        .borderRadius(16)
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })
        .onChange((v: string) => {
          this.feedbackDraft = v;
        })

      Button(this.tt('提交'))
        .id('feedbackSubmit')
        .width('100%')
        .height(46)
        .fontSize(16)
        .fontColor(Color.White)
        .backgroundColor(Colors.brand())
        .borderRadius(23)
        .margin({ top: 14 })
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.submitFeedback();
        })
    }
    .width('88%')
    .constraintSize({ maxWidth: 420 })
    .padding({ left: 18, right: 18, top: 16, bottom: 18 })
    .backgroundColor(Colors.cardBg())
    .borderRadius(24)
    .shadow({ radius: 24, color: Colors.panelShadow(), offsetY: 6 })
  }

  private closeTopLayer(): boolean {
    if (this.exportBusy) {
      this.cancelExport();
      return true;
    }
    if (this.showFeedback) {
      this.closeFeedback();
      return true;
    }
    if (this.composerVoice.length > 0) {
      this.composerVoice = '';
      return true;
    }
    if (this.modernLayout && this.modernCameraVisible) {
      if (this.cameraOptions) {
        this.cameraOptions = false;
      } else {
        this.cameraCloseTick++;
      }
      return true;
    }
    if (this.editorUri.length > 0) {
      // 图片编辑框是全屏层，返回先退出编辑，不连带关掉其他页面。
      this.editorUri = '';
      AppStorage.setOrCreate('editorOpen', false);
      return true;
    }
    if (this.showAttach) {
      this.showAttach = false;
      return true;
    }
    if (this.cardPickerVisible) {
      this.cardPickerVisible = false;
      return true;
    }
    if (this.showSourcesList) {
      this.showSourcesList = false;
      return true;
    }
    if (this.showUsage) {
      this.showUsage = false;
      return true;
    }
    if (this.showPlugins) {
      if (this.pluginFromComposer) {
        this.closePluginFromComposer();
      } else {
        this.showPlugins = false;
      }
      return true;
    }
    if (this.exportPicking) {
      this.exportPicking = false;
      return true;
    }
    if (this.showArchivePage) {
      this.closeArchivePage();
      return true;
    }
    if (this.showDataPage) {
      this.showDataPage = false;
      return true;
    }
    if (this.showPersonalize) {
      this.showPersonalize = false;
      return true;
    }
    if (this.showFontSize) {
      this.showFontSize = false;
      return true;
    }
    if (this.showApi) {
      this.showApi = false;
      return true;
    }
    if (this.showVoice) {
      this.showVoice = false;
      return true;
    }
    if (this.showData) {
      this.showData = false;
      return true;
    }
    if (this.showRename) {
      this.showRename = false;
      return true;
    }
    if (this.showEdit) {
      this.showEdit = false;
      return true;
    }
    // 设置页里的个性化/数据/字体等页面必须逐级关闭，最后才关设置本身；
    // 不能再像以前那样一次把整组设置状态清掉（用户会感觉“返回没反应，再按一次直接回聊天”）。
    if (this.showSettings) {
      this.showSettings = false;
      return true;
    }
    if (this.titleExpanded) {
      this.titleExpanded = false;
      return true;
    }
    if (this.drawerPromptPickerShown) {
      this.closeDrawerPromptPicker();
      return true;
    }
    if (this.selecting) {
      this.exitSelectMode();
      return true;
    }
    if (this.drawerShown) {
      this.closeDrawer();
      return true;
    }
    return false;
  }

  // ============================================================
  // 分区 15：build 入口 —— 换肤的关键就在这 10 行
  // ============================================================
  build() {
    // 坑：mainContent 里新增的定时器/监听必须在 aboutToDisappear 清理，否则每次换肤泄漏一份。
    Stack() {
      ForEach([this.isDark ? 'dark' : 'light'], (themeKey: string) => {
        this.mainContent()
      }, (themeKey: string) => themeKey)


    }
    .width('100%')
    .height('100%')
  }
}
