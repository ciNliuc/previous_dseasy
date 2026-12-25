import { ToolWave } from './ToolWave';
import { AudioGlyph, VoiceWave } from './VoiceInput';
// ---------- 依赖导入（只依赖系统能力、主题、模型、语音服务，不依赖任何页面） ----------
import { LengthMetrics, promptAction } from '@kit.ArkUI';
import { HapticService } from '../service/HapticService';
import { common } from '@kit.AbilityKit';
import { ToolGlyph, ToolIcon } from './ToolIcon';
import { ActiveToolsIcon } from './ActiveToolsIcon';
import { Colors } from '../common/Theme';
import { L } from '../common/Localize';
import { Attachment, QuoteContext } from '../model/Models';
import { SpeechService } from '../service/SpeechService';
import { AttachmentService } from '../service/AttachmentService';
import { Store } from '../service/Store';

// ChatInputBar：底部输入区组件（附件预览、多行输入框、深度思考/智能搜索 chips、四态发送键、语音输入）。
// 只收集用户输入与开关状态，请求与业务全部抛回 ChatPage。
// 坑：发送键判定顺序 = if/else if 书写顺序（streaming → 有内容发送 → 兜底麦克风），把「有字」挪到 streaming 前会点不到「停止」。

// ---------- 组件声明与对外接口 ----------
@Component
export struct ChatInputBar {
  @StorageLink('appLanguage') appLanguage: string = 'zh';
  @StorageLink('editorOpen') @Watch('onEditorOpen') editorOpen: boolean = false;
  @StorageProp('uiScale') uiScale: number = 1;


  // ---------- 一、订阅全局状态（AppStorage：一处修改，全 App 同步） ----------
  @StorageLink('isDark') isDark: boolean = false;

  // ---------- 二、父组件单向传入的状态（@Prop：只读，改它不会改到源头） ----------
  @Prop thinking: boolean = false;
  @Prop @Watch('cancelVoice') modern: boolean = false;
  @Prop webSearch: boolean = false;
  @Prop streaming: boolean = false;
  @Prop @Watch('onPreset') presetText: string = '';
  @Prop @Watch('onQuoteTick') quoteTick: number = 0;
  @Prop @Watch('onCloseKb') closeKbTick: number = 0;
  @Prop @Watch('onAttachmentsChanged') pendingAttachments: Attachment[] = [];
  @Prop suggestions: string[] = [];
  @Prop analyzingImage: boolean = false;
  onPickSuggestion: (q: string) => void = () => {};

  // ---------- 回调（事件都抛给父组件 ChatPage 处理） ----------
  onThinkingChange: (v: boolean) => void = () => {};
  onWebSearchChange: (v: boolean) => void = () => {};
  onSend: (text: string, quotes: QuoteContext[]) => void = () => {};
  onRequestApiKey: () => void = () => {};
  onStop: () => void = () => {};
  onAddAttach: () => void = () => {};
  onRemoveAttach: (id: string) => void = () => {};
  onInputFocus: (f: boolean) => void = () => {};

  // ---------- 三、本组件自己的临时状态（@State：一改就重画） ----------
  @State private draft: string = '';
  @State private quotes: QuoteContext[] = [];
  @Prop toolsOpen: boolean = false;
  @Prop @Watch('cancelVoice') sessionId: string = '';
  @State private voiceMode: boolean = false;
  @StorageLink('composerVoice') @Watch('voiceChanged') voice: string = '';
  @StorageLink('voiceOverlayCancel') voiceCancel: boolean = false;
  private voiceDownY: number = 0;
  private holdTimer: number = -1;
  private voiceGen: number = 0;
  private sendRecording: boolean = false;
  private taCtl: TextAreaController = new TextAreaController();

  private iconScale(): number {
    return this.uiScale > 0 ? this.uiScale : 1;
  }

  private primaryBox(): number {
    return Math.min(44, Math.round(34 * this.iconScale()));
  }

  private addOuterBox(): number {
    return Math.min(44, Math.round((this.modern ? 44 : 34) * this.iconScale()));
  }

  private discSize(): number {
    return Math.min(this.addOuterBox(), Math.round(24 * this.iconScale()));
  }

  private innerKeyboard(): number {
    return Math.min(this.primaryBox(), Math.round(24 * this.iconScale()));
  }

  private chipPaddingH(): number {
    const s = this.iconScale();
    // 字号越大 chip 自然越宽；最多收窄到每侧 5vp，先让中文两枚 chip 保持一行，非中文再走 Flex 换行。
    return s > 1 ? Math.max(5, 11 - (s - 1) * 20) : 11;
  }

  private voiceChanged(): void {
    if (!this.voice) {
      this.voiceGen++;
      this.voiceCancel = false;
      SpeechService.cancelListening();
    }
  }

  private cancelVoice(): void {
    clearTimeout(this.holdTimer);
    this.holdTimer = -1;
    this.voice = '';
  }

  private onEditorOpen(): void {
    if (this.editorOpen) {
      this.cancelVoice();
    }
  }

  private beginVoice(hold: boolean): void {
    if (this.voice || this.editorOpen || this.streaming || this.hasSendContent()) {
      return;
    }
    if (!this.requireApiKey()) {
      return;
    }
    this.onCloseKb();
    const gen = ++this.voiceGen;
    this.sendRecording = false;
    this.voiceCancel = false;
    this.voice = hold ? 'hold' : 'inline';
    HapticService.tap();
    const fail = (msg: string): void => {
      if (gen === this.voiceGen) {
        this.cancelVoice();
        HapticService.failure();
        promptAction.showToast({ message: msg.indexOf('太短') >= 0 ? this.tt('没有录到任何消息') : msg });
      }
    };
    SpeechService.startListening(this.getUIContext().getHostContext() as common.UIAbilityContext,
      (result: string) => {
        if (gen !== this.voiceGen) {
          return;
        }
        const text = result.trim();
        if (!text) {
          fail(this.tt('没有录到任何消息'));
          return;
        }
        const sendNow = this.sendRecording && !this.draft.trim();
        this.cancelVoice();
        if (sendNow) {
          const quotes = this.quotes.map((q: QuoteContext): QuoteContext => q.copy());
          this.quotes = [];
          HapticService.confirm();
          this.onSend(text, quotes);
        } else {
          this.voiceMode = false;
          this.draft += text;
        }
      },
      fail,
      () => {
        if (gen === this.voiceGen) {
          this.voice = hold ? 'holdWait' : 'inlineWait';
        }
      }).catch(() => fail(this.tt('录音中断，请重试')));
  }

  private finishVoice(send: boolean): void {
    if (this.voice !== 'hold' && this.voice !== 'inline') {
      return;
    }
    if (!SpeechService.isListening) {
      if (this.voice === 'hold') {
        this.cancelVoice();
        promptAction.showToast({ message: this.tt('没有录到任何消息') });
      } else {
        promptAction.showToast({ message: this.tt('正在启动麦克风…') });
      }
      return;
    }
    this.sendRecording = send;
    HapticService.tap();
    SpeechService.finishListening();
  }

  private onHoldTalkTouch(e: TouchEvent, immediate: boolean): void {
    // 崭新布局已经有独立语音键，长按输入框用于系统选字/粘贴，不再抢去按住说话。
    if (this.modern) {
      return;
    }
    if (e.type === TouchType.Down && !this.voice && !this.hasSendContent() && !this.streaming) {
      this.voiceDownY = e.touches[0].windowY;
      if (immediate) {
        this.beginVoice(true);
      } else {
        clearTimeout(this.holdTimer);
        this.holdTimer = setTimeout(() => {
          this.holdTimer = -1;
          this.beginVoice(true);
        }, 320);
      }
    } else if (e.type === TouchType.Move && e.touches.length > 0) {
      const dy = e.touches[0].windowY - this.voiceDownY;
      if (Math.abs(dy) > 10) {
        clearTimeout(this.holdTimer);
        this.holdTimer = -1;
      }
      if (this.voice === 'hold' && this.voiceCancel !== (dy < -66)) {
        this.voiceCancel = dy < -66;
        HapticService.tap();
      }
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      clearTimeout(this.holdTimer);
      this.holdTimer = -1;
      if (this.voice === 'hold') {
        this.onCloseKb();
        if (this.voiceCancel || e.type === TouchType.Cancel) {
          this.cancelVoice();
          HapticService.tap();
        } else {
          this.finishVoice(true);
        }
      }
    }
  }

  aboutToDisappear(): void {
    this.cancelVoice();
  }

  private tick(): void {
    HapticService.tap();
  }

  onCloseKb(): void {
    try {
      this.taCtl.stopEditing();
    } catch (e) {
      console.warn(`知星轨 收键盘失败: ${JSON.stringify(e)}`);
    }
  }

  onQuoteTick(): void {
    // 引用会强制聚焦输入框；远古语音模式不渲染 chatInputId 的 TextArea，
    // 不退出 voiceMode 会让 ChatPage 的延迟 requestFocus 抛 150003 并结束进程。
    this.voiceMode = false;
    const incoming = AppStorage.get<QuoteContext>('quoteContext');
    if (incoming !== undefined && incoming.text.trim().length > 0) {
      const q = incoming.copy();
      const duplicate = this.quotes.some((old: QuoteContext) => old.sameSelection(q));
      if (!duplicate) {
        this.quotes = [...this.quotes, q];
        HapticService.selection();
      }
    }
  }

  private outgoingText(): string {
    const question = this.draft.trim();
    if (question.length === 0 && this.quotes.length > 0) {
      return this.quotes.length === 1 ? '请解释这段引用内容。' : '请解释这些引用内容。';
    }
    return question;
  }

  onPreset(): void {
    // 坑：presetText 只在非空时回填，空串通常是「清空输入框」的副作用，也抄会把正在打的字抹掉
    if (this.presetText.length > 0) {
      this.draft = this.presetText;
    }
  }

  // ---------- 绘制入口（从上到下三层） ----------
  private tt(zh: string): string {
    return this.appLanguage === 'en' ? L(zh) : zh;
  }

  private requireApiKey(): boolean {
    if (Store.apiKey.length > 0) {
      return true;
    }
    HapticService.warning();
    promptAction.showToast({ message: this.tt('请先在接口设置中填入 DeepSeek API Key') });
    this.onRequestApiKey();
    return false;
  }

  onAttachmentsChanged(): void {
    // 坑：输入框只要有任何附件（不只是图片），就不该再显示录音键/停在按住说话态。
    if (!this.voice && this.pendingAttachments.length > 0) {
      this.voiceMode = false;
    }
  }

  private hasModernPhoto(): boolean {
    return this.modern && this.pendingAttachments.some((a: Attachment) => a.kind === 'image');
  }

  private hasSendContent(): boolean {
    // 坑：只要草稿、引用或任意附件存在（包括只传文件、不写字），右上角就必须是发送键。
    return this.draft.trim().length > 0 || this.quotes.length > 0 || this.pendingAttachments.length > 0;
  }

  @Builder
  editor() {
    // ---------- 第 2 层：多行输入框（本组件唯一能打字的地方） ----------
    if (this.voiceMode && !this.modern) {
      Column() {
        Text(this.tt('按住说话'))
          .id('composerHold').fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor(Colors.textPrimary()).textAlign(TextAlign.Center)
          .width('100%').height(34)
          .onTouch((e: TouchEvent) => this.onHoldTalkTouch(e, true))
        Divider().color(Colors.border()).strokeWidth(1)
          .margin({ left: 2, right: 2, bottom: 6 })
      }
      .width('100%')
      .justifyContent(FlexAlign.Start)
    } else {
      TextArea({ placeholder: this.tt(this.modern ? '询问 DSEasy' : '发消息或按住说话'), text: $$this.draft, controller: this.taCtl })
        .id('chatInputId')
        .onTouch((e: TouchEvent) => this.onHoldTalkTouch(e, false))
        .onFocus(() => {
          if (this.voice.length > 0) {
            this.onCloseKb();
            return;
          }
          this.onInputFocus(true);
        })
        .onBlur(() => {
          this.onInputFocus(false);
        })
        .width('100%')
        .constraintSize({ minHeight: 44, maxHeight: 120 })
        .fontSize(16)
        .fontColor(Colors.textPrimary())
        .placeholderColor(Colors.placeholder())
        .backgroundColor(Color.Transparent)
        .padding({ left: 4, right: 4, top: this.modern ? 11 : 2, bottom: this.modern ? 11 : 2 })

    }
  }

  private actionRegion(): Rectangle {
    return { x: -5, y: -5, width: 44, height: 44 };
  }

  private openAttachment(a: Attachment): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    HapticService.tap();
    AttachmentService.previewFile(ctx, a).catch((e: Error) => {
      console.warn(`知星轨 打开文件失败: ${e.message}`);
      promptAction.showToast({ message: `无法预览：${e.message}` });
    });
  }

  @Builder
  primaryAction() {
    if (this.analyzingImage && !this.hasModernPhoto()) {
      Row() {
        LoadingProgress()
          .width(20)
          .height(20)
          .color(Colors.brand())
      }
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .width(this.primaryBox())
      .height(this.primaryBox())
    } else if (this.streaming && !this.hasSendContent()) {
      Row() {
        Text('■')
          .fontSize(13)
          .fontColor(this.modern ? Colors.bg() : '#FFFFFF')
      }
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .id('composerStop')
      .accessibilityText(this.tt('停止生成'))
      .width(this.primaryBox())
      .height(this.primaryBox())
      .responseRegion(this.actionRegion())
      .borderRadius(this.primaryBox() / 2)
      .backgroundColor(Colors.textPrimary())
      .clickEffect({ level: ClickEffectLevel.LIGHT })
      .onClick(() => {
        HapticService.confirm();
        this.onStop();
      })
    } else if (this.hasSendContent()) {
      Row() {
        SymbolGlyph($r('sys.symbol.arrow_up'))
          .fontSize(17)
          .fontColor(['#FFFFFF'])
      }
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .id('composerSend')
      .accessibilityText(this.tt('发送'))
      .width(this.primaryBox())
      .height(this.primaryBox())
      .responseRegion(this.actionRegion())
      .borderRadius(this.primaryBox() / 2)
      .backgroundColor(Colors.brand())
      .clickEffect({ level: ClickEffectLevel.LIGHT })
      .onClick(() => {
        if (!this.requireApiKey()) {
          return;
        }
        const text = this.outgoingText();
        const outgoingQuotes = this.quotes.map((q: QuoteContext): QuoteContext => q.copy());
        this.draft = '';
        this.quotes = [];
        HapticService.confirm();
        this.onSend(text, outgoingQuotes);
        this.onCloseKb();
      })
    } else if (this.voiceMode && !this.modern) {
      Stack() {
        Column({ space: 2 * this.iconScale() }) {
          ForEach([0, 1], (line: number) => {
            Row({ space: 2.5 * this.iconScale() }) {
              ForEach([0, 1, 2], (key: number) => {
                Circle().width(2 * this.iconScale()).height(2 * this.iconScale()).fill(Colors.textPrimary())
              }, (key: number) => key.toString())
            }
          }, (line: number) => line.toString())
          Row().width(11 * this.iconScale()).height(1.6 * this.iconScale())
            .borderRadius(1 * this.iconScale()).backgroundColor(Colors.textPrimary())
        }
        .width(this.innerKeyboard()).height(this.innerKeyboard()).justifyContent(FlexAlign.Center)
        .borderRadius(this.innerKeyboard() / 2)
        .border({ width: 1.5 * this.iconScale(), color: Colors.textPrimary() })
      }
      .id('composerKeyboard').width(this.primaryBox()).height(this.primaryBox()).responseRegion(this.actionRegion())
      .accessibilityText(this.tt('切换键盘'))
      .onClick(() => {
        this.voiceMode = false;
        HapticService.tap();
      })
    } else {
      Stack() {
        AudioGlyph({ modern: this.modern, diameter: this.modern ? 34 : 24, maxSize: this.primaryBox() })
      }
      .id('composerMic').width(this.primaryBox()).height(this.primaryBox()).responseRegion(this.actionRegion())
      .accessibilityText(this.tt('语音输入'))
      .clickEffect({ level: ClickEffectLevel.LIGHT })
      .onClick(() => {
        if (this.modern) {
          this.beginVoice(false);
        } else {
          this.onCloseKb();
          this.voiceMode = true;
          HapticService.tap();
        }
      })
    }
  }

  @Builder
  inlineRecorder() {
    Row({ space: 10 }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.xmark')).fontSize(15).fontColor([Colors.textPrimary()])
      }
      .id('voiceDiscard').width(34).height(34).borderRadius(17).backgroundColor(Colors.chipBg())
      .responseRegion(this.actionRegion()).accessibilityText(this.tt('取消录音'))
      .onClick(() => {
        HapticService.tap();
        this.cancelVoice();
      })
      Stack() {
        VoiceWave({ waiting: this.voice === 'inlineWait' })
      }.layoutWeight(1)
      Stack() {
        if (this.voice === 'inlineWait') {
          LoadingProgress().width(18).height(18).color(Colors.textSecondary())
        } else {
          Row().width(12).height(12).borderRadius(2).backgroundColor(Colors.textPrimary())
        }
      }
      .id('voiceToDraft').width(34).height(34).borderRadius(17)
      .backgroundColor(this.voice === 'inlineWait' ? Color.Transparent : Colors.chipBg())
      .responseRegion(this.actionRegion()).enabled(this.voice === 'inline')
      .accessibilityText(this.tt(this.voice === 'inlineWait' ? '识别中…' : '停止录音并转为文字'))
      .onClick(() => this.finishVoice(false))
      Stack() {
        SymbolGlyph($r('sys.symbol.arrow_up')).fontSize(17).fontColor([Color.White])
      }
      .id('voiceSend').width(34).height(34).borderRadius(17).backgroundColor(Colors.brand())
      .responseRegion(this.actionRegion()).enabled(this.voice === 'inline')
      .opacity(this.voice === 'inlineWait' ? 0.38 : 1)
      .accessibilityText(this.tt('转写并发送'))
      .onClick(() => this.finishVoice(true))
    }
    .id('inlineRecorder').width('100%').height(44).padding({ left: 5, right: 5 })
    .transition(TransitionEffect.opacity(0).animation({ duration: 150, curve: Curve.EaseOut }))
  }

  private toolActive(glyph: ToolGlyph): boolean {
    return glyph === ToolGlyph.Atom ? this.thinking : this.webSearch;
  }

  @Builder
  toolChip(glyph: ToolGlyph, title: string) {
    Row({ space: 4 }) {
      ToolIcon({ glyph: glyph, iconSize: 16, active: this.toolActive(glyph) })
      Text(this.tt(title))
        .fontSize(13).fontWeight(FontWeight.Medium)
        .fontColor(this.toolActive(glyph) ? Colors.brand() : Colors.textPrimary())
    }
    .alignItems(VerticalAlign.Center)
    .padding({ left: this.chipPaddingH(), right: this.chipPaddingH(), top: 6, bottom: 6 })
    .borderRadius(16)
    .backgroundColor(this.toolActive(glyph) ? Colors.brandSoft() : Colors.glassChip())
    .border({ width: 1, color: this.toolActive(glyph) ? Colors.toolEdge() : Colors.border() })
    .responseRegion({ x: 0, y: -7, width: '100%', height: 44 })
    .accessibilityGroup(true)
    .accessibilityText(this.tt(title) + (this.toolActive(glyph) ? ' ' + this.tt('已选择') : ''))
    .onClick(() => {
      this.tick();
      if (glyph === ToolGlyph.Atom) {
        this.onThinkingChange(!this.thinking);
      } else {
        this.onWebSearchChange(!this.webSearch);
      }
    })
  }

  @Builder
  legacyControls() {
    Row({ space: 8 }) {
      // 字号放大后两个工具 chip 会和加号/主操作键挤出胶囊右边界；chip 区独立换行，按钮区始终留在框内。
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center,
        space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
        this.toolChip(ToolGlyph.Atom, '深度思考')
        this.toolChip(ToolGlyph.Globe, '智能搜索')
      }
      .layoutWeight(1)
      this.addButton()
      this.primaryAction()
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  addButton() {
    Stack() {
      Stack() {
        SymbolGlyph($r('sys.symbol.plus')).fontSize(this.modern ? 21 : 15)
          .fontColor([Colors.textPrimary()])
          .rotate({ angle: !this.modern && this.toolsOpen ? 45 : 0 })
          .animation(ToolWave.trigger())
      }
      .width(this.discSize()).height(this.discSize()).borderRadius(this.discSize() / 2)
      .border({ width: this.modern ? 0 : 1.5 * this.iconScale(), color: Colors.textPrimary() })
    }
    .id('chatAddAttach')
    .width(this.addOuterBox()).height(this.addOuterBox())
    .responseRegion(this.modern ? { x: 0, y: 0, width: 44, height: 44 } : this.actionRegion())
    .accessibilityText(this.tt('添加与工具'))
    .clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick(() => {
      if (this.modern) {
        HapticService.tap();
      }
      this.onAddAttach();
    })
  }

  @Builder
  activeTools() {
    Stack() {
      Stack() {
        ActiveToolsIcon({ thinking: this.thinking, webSearch: this.webSearch, animateOnMount: true })
      }
      .id(this.thinking && this.webSearch ? 'composerCombined' : (this.thinking ? 'composerGauge' : 'composerWifi'))
    }
    .id('composerActiveTools').width(44).height(44)
    .accessibilityGroup(true)
    .accessibilityText((this.thinking ? this.tt('深度思考') : '') +
      (this.webSearch ? ' ' + this.tt('智能搜索') : ''))
    .clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick(() => {
      HapticService.tap();
      this.onAddAttach();
    })
  }

  @Builder
  modernControls() {
    Row() {
      this.addButton()
      Column() {
        this.editor()
      }
      .layoutWeight(1)
      if (this.thinking || this.webSearch) {
        this.activeTools()
      }
      Stack() {
        this.primaryAction()
      }
      .width(44).height(44)
    }
    .width('100%').alignItems(VerticalAlign.Bottom)
  }

  build() {
    Column({ space: 4 }) {

      // ---------- 第 1 层：待发送附件预览 ----------
      if (this.pendingAttachments.length > 0) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.pendingAttachments, (a: Attachment) => {
            Stack({ alignContent: Alignment.TopEnd }) {
              if (a.kind === 'image') {
                Image(`file://${a.uri}`)
                  .id(`pendingImage_${a.id}`)
                  .width(64)
                  .height(64)
                  .borderRadius(12)
                  .objectFit(ImageFit.Cover)
                  .onClick(() => {
                    this.getUIContext().getRouter()
                      .pushUrl({ url: 'pages/ImageViewerPage', params: { url: `file://${a.uri}`, draftId: this.modern ? a.id : '' } })
                      .catch((e: Error) => {
                        console.warn(`知星轨 打开看图失败: ${e.message}`);
                      });
                  })
                  .margin({ top: 8, right: 8 })
              } else {
                Row({ space: 6 }) {
                  SymbolGlyph($r('sys.symbol.doc_text'))
                    .fontSize(18)
                    .fontColor([Colors.textSecondary()])
                  Text(a.name)
                    .fontSize(12)
                    .fontColor(Colors.textPrimary())
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .constraintSize({ maxWidth: 110 })
                }
                .alignItems(VerticalAlign.Center)
                .height(48)
                .padding({ left: 12, right: 33 })
                .borderRadius(12)
                .backgroundColor(Colors.standardFill())
                .border(Colors.standardEdge())
                .shadow(Colors.standardShadow())
                .margin({ top: 8, right: 8 })
                .clickEffect({ level: ClickEffectLevel.LIGHT })
                .onClick(() => {
                  this.openAttachment(a);
                })
              }
              if (!this.modern && a.kind === 'image' && this.analyzingImage) {
                Column() {
                  LoadingProgress()
                    .width(22)
                    .height(22)
                    .color(Color.White)
                }
                .justifyContent(FlexAlign.Center)
                .alignItems(HorizontalAlign.Center)
                .width(64)
                .height(64)
                .borderRadius(12)
                .backgroundColor('#66000000')
                .margin({ top: 8, right: 8 })
              }

              Row() {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(10)
                  .fontColor(['#FFFFFF'])
              }
              .id(`pendingAttachmentRemove_${a.id}`)
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .width(20)
              .height(20)
              .borderRadius(10)
              .backgroundColor('#CC000000')
              .clickEffect({ level: ClickEffectLevel.LIGHT })
              .onClick(() => {
                this.onRemoveAttach(a.id);
              })
            }
            .margin({ right: 4 })
          }, (a: Attachment) => `${this.isDark ? 'd' : 'l'}_${a.id}`)
        }
        .width('100%')
        .padding(this.modern ? { left: 8, right: 8, top: 6, bottom: 4 } : { bottom: 4 })
      }

      if (this.quotes.length > 0) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.quotes, (q: QuoteContext) => {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.doc_text'))
                  .fontSize(14)
                  .fontColor([Colors.brand()])
                Text(q.preview())
                  .id(`quotePreview_${q.id}`)
                  .fontSize(12)
                  .fontColor(Colors.textPrimary())
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 150 })
                Row() {
                  SymbolGlyph($r('sys.symbol.xmark'))
                    .fontSize(12)
                    .fontColor([Colors.textSecondary()])
                }
                .id(`quoteRemove_${q.id}`)
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .width(28)
                .height(28)
                .borderRadius(14)
                .clickEffect({ level: ClickEffectLevel.LIGHT })
                .onClick(() => {
                  this.quotes = this.quotes.filter((old: QuoteContext) => old.id !== q.id);
                })
              }
              .alignItems(VerticalAlign.Center)
              .constraintSize({ maxWidth: 220 })
              .padding({ left: 10, right: 4, top: 3, bottom: 3 })
              .borderRadius(18)
              .backgroundColor(Colors.glassChipActive())
              .border({ width: 1, color: Colors.glassEdge() })
            }, (q: QuoteContext) => q.id)
          }
          .padding({ top: 4, bottom: 2 })
        }
        .width('100%')
        .height(40)
        .align(Alignment.Start)
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }

      if (this.voice === 'inline' || this.voice === 'inlineWait') {
        this.inlineRecorder()
      } else if (this.modern) {
        this.modernControls()
      } else {
        this.editor()
        this.legacyControls()
      }
    }
    .width('100%')
    .hitTestBehavior(this.editorOpen ? HitTestMode.None : HitTestMode.Default)
    .padding(this.modern ? { left: 4, right: 4, top: 3, bottom: 3 } :
      { left: 14, right: 14, top: 10, bottom: 10 })
  }
}

