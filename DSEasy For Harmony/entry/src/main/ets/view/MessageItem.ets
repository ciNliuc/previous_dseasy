// ---------- 依赖导入（本文件要用到的外部能力，一行一个来源） ----------
import { pasteboard } from '@kit.BasicServicesKit';
import { promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { ChatMessage, CotStep, QuoteContext, SearchSource } from '../model/Models';
import { Attachment } from '../model/Models';
import { Colors } from '../common/Theme';
import { L } from '../common/Localize';
import { Store } from '../service/Store';
import { SpeechService } from '../service/SpeechService';
import { HapticService } from '../service/HapticService';
import { MarkdownView } from './MarkdownView';
import { AttachmentService } from '../service/AttachmentService';

// MessageItem：聊天气泡组件（用户右对齐气泡 / AI 通栏：思维链、Markdown 正文、来源胶囊、操作行、分支分页器）。
// 只读消息数据、不直接改数据，动作全通过回调交回 ChatPage。

// ---------- 组件声明与对外接口 ----------
// 坑：ForEach 套 ForEach 在流式刷新时不可靠（实测消息停在初始占位不更新），先把思考步骤压平成一维数组再单个 ForEach
class CotRow {
  kind: string = 'para';
  text: string = '';
  count: number = 0;
  seq: number = 0;
}

@Component
export struct MessageItem {
  @Prop modern: boolean = false;
  @StorageLink('appLanguage') appLanguage: string = 'zh';

  private quoteMenuId: TextMenuItemId = TextMenuItemId.of('dseasy_quote');
  private withdrawMenuId: TextMenuItemId = TextMenuItemId.of('dseasy_withdraw');


  // ---------- 一、从外部收进来的数据（父组件给，本组件只读或只影响显示） ----------
  @StorageLink('isDark') isDark: boolean = false;
  @ObjectLink msg: ChatMessage;

  // ---------- 二、往上抛的回调（本组件不做业务，只喊一声「用户点了这个」） ----------
  onRegenerate: (msg: ChatMessage) => void = () => {};
  onShowUsage: (msg: ChatMessage) => void = () => {};
  onToggleBars: () => void = () => {};
  onEdit: (msg: ChatMessage) => void = () => {};
  onSwitchBranch: (msg: ChatMessage, idx: number) => void = () => {};
  onShowSources: (msg: ChatMessage) => void = () => {};
  onQuote: (msg: ChatMessage, t: string, blockText: string, branch: number, blockIndex: number) => void = () => {};
  onWithdraw: (msg: ChatMessage) => void = () => {};
  onCiteSource: (msg: ChatMessage, n: number) => void = () => {};
  onFeedback: (msg: ChatMessage) => void = () => {};
  onPersist: () => void = () => {};

  @State private iconFailed: string[] = [];
  @State private copied: boolean = false;
  @State private cotLineH: number[] = [];
  private static readonly BRIEF_COT_HEIGHT: number = 216;
  private cotScroller: Scroller = new Scroller();

  // ---------- 三、本组件自己的临时状态（@State：一改就重画，关掉页面就丢） ----------
  @State private speaking: boolean = false;
  @State private liked: boolean = false;
  @State private disliked: boolean = false;

  // ---------- 分支读取层：所有「该显示哪一版」的问题都在这里解决 ----------
  private activeIdx(): number {
    const i = this.msg.branchIdx;
    return i >= 0 && i <= this.msg.branches.length ? i : this.msg.branches.length;
  }

  private dispContent(): string {
    const i = this.activeIdx();
    return i < this.msg.branches.length ? this.msg.branches[i].content : this.msg.content;
  }

  private dispQuotes(): QuoteContext[] {
    const i = this.activeIdx();
    return i < this.msg.branches.length ? this.msg.branches[i].quotes : this.msg.quotes;
  }

  private dispReasoning(): string {
    const i = this.activeIdx();
    return i < this.msg.branches.length ? this.msg.branches[i].reasoning : this.msg.reasoning;
  }

  private thinkingNow(): boolean {
    return !this.msg.done && this.dispContent().length === 0 && this.dispReasoning().length > 0;
  }

  private cotExpanded(): boolean {
    const mode = Store.cotDisplayMode;
    if (!this.msg.done) {
      if (this.msg.cotManual) {
        return this.msg.cotOpen;
      }
      if (mode === 'normal') {
        return true;
      }
      return mode === 'brief' && this.thinkingNow();
    }
    return this.msg.cotOpen;
  }

  private briefLiveScroll(): boolean {
    return !this.msg.done && Store.cotDisplayMode === 'brief' && this.thinkingNow();
  }

  // ---------- 单条消息上的动作（朗读 / 复制 / 分享） ----------
  private toggleSpeak(): void {
    if (this.speaking) {
      SpeechService.stopSpeaking();
      this.speaking = false;
      HapticService.tap();
      return;
    }
    this.speaking = true;
    HapticService.tap();
    SpeechService.speak(this.plainContent(),
      () => {
        this.speaking = false;
      },
      (msg: string) => {
        this.speaking = false;
        HapticService.failure();
        promptAction.showToast({ message: msg });
      });
  }

  private plainContent(): string {
    return ChatMessage.stripCitationMarks(this.dispContent(), this.msg.sources.length);
  }

  private copyContent(): void {
    try {
      const board = pasteboard.getSystemPasteboard();
      board.setDataSync(pasteboard.createPlainTextData(this.plainContent()));
      HapticService.success();
      promptAction.showToast({ message: this.tt('已复制') });
    } catch (e) {
      HapticService.failure();
      promptAction.showToast({ message: this.tt('复制失败，请稍后重试') });
      console.warn(`知星轨 复制失败: ${JSON.stringify(e)}`);
    }
  }

  private shareContent(): void {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const data = new systemShare.SharedData({
        utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT,
        content: this.plainContent()
      });
      new systemShare.ShareController(data).show(context, {
        previewMode: systemShare.SharePreviewMode.DEFAULT,
        selectionMode: systemShare.SelectionMode.SINGLE
      }).catch((e: Error) => {
        console.error(`知星轨 分享失败: ${e.message}`);
      });
    } catch (e) {
      promptAction.showToast({ message: this.tt('当前设备不支持系统分享') });
    }
  }




  // 一段连续思考只放一个圆点，多段文字/代码在同一个 Markdown 块里；竖线按整块高度撑开。
  @Builder
  cotThinkRow(text: string, idx: number) {
    Row() {
      Column()
        .width(6)
        .height(6)
        .borderRadius(3)
        .backgroundColor(Colors.placeholder())
        .margin({ left: 5, top: 8 })

      Stack({ alignContent: Alignment.TopStart }) {
        Column()
          .width(1)
          .height(Math.max(0, (this.cotLineH[idx] !== undefined ? this.cotLineH[idx] : 22) - 22))
          .backgroundColor(Colors.divider())
          .margin({ left: -3, top: 22 })

        MarkdownView({
          text: text,
          citeCount: 0,
          quiet: true,
          allowQuote: false
        })
          .width('100%')
          .padding({ left: 13 })
          .onAreaChange((oldArea: Area, newArea: Area) => {
            const h = Number(newArea.height);
            if (h > 0 && this.cotLineH[idx] !== h) {
              this.cotLineH[idx] = h;
            }
          })
      }
      .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  cotLink(h: number) {
    Column()
      .width(1)
      .height(h)
      .backgroundColor(Colors.divider())
      .margin({ left: 8 })
  }

  // 搜索/浏览是时间线事件：上下各留一个空白行，竖线继续穿过留白。
  @Builder
  cotEventBlock(kind: string, label: string) {
    Column() {
      this.cotLink(20)
      this.cotRow(kind, label, true)
      this.cotLink(20)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  cotRow(kind: string, label: string, showDots: boolean) {
    Row({ space: 6 }) {
      Column() {
        if (kind === 'search') {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(13)
            .fontColor([Colors.textSecondary()])
        } else if (kind === 'browse') {
          SymbolGlyph($r('sys.symbol.doc_plaintext'))
            .fontSize(13)
            .fontColor([Colors.textSecondary()])
        } else {
          Column()
            .width(6)
            .height(6)
            .borderRadius(3)
            .backgroundColor(Colors.placeholder())
        }
      }
      .width(18)
      .height(kind === 'para' ? 16 : 18)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(Colors.bg())
      .alignItems(HorizontalAlign.Center)
      .alignItems(HorizontalAlign.Center)

      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
        Text(label)
          .fontSize(kind === 'para' ? 14 : 13)
          .fontColor(Colors.textSecondary())
          .lineHeight(kind === 'para' ? 22 : 19)
        if (showDots && this.msg.sources.length > 0) {
          Row() {
            this.siteDots()
          }
          .margin({ left: 6 })
        }
      }
      .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  actionMenu() {
    Menu() {
      MenuItem({ content: this.tt('复制') })
        .onChange((selected: boolean) => {
          if (selected) {
            this.copyContent();
          }
        })
      if (this.msg.role === 'user') {
        MenuItem({ content: this.tt('引用') })
          .onChange((selected: boolean) => {
            if (selected) {
              this.quoteWhole();
            }
          })
        MenuItem({ content: this.tt('编辑') })
          .onChange((selected: boolean) => {
            if (selected) {
              this.onEdit(this.msg);
            }
          })
      } else {
        MenuItem({ content: this.tt('引用') })
          .onChange((selected: boolean) => {
            if (selected) {
              this.quoteWhole();
            }
          })
        MenuItem({ content: this.tt('重新生成') })
          .onChange((selected: boolean) => {
            if (selected) {
              HapticService.confirm();
              this.onRegenerate(this.msg);
            }
          })
      }
    }
  }

  private userSelectionMenu(full: string): EditMenuOptions {
    return {
      onCreateMenu: (menuItems: Array<TextMenuItem>): Array<TextMenuItem> => {
        // 坑：自定义项排在系统项之后；130% 字号下选单会放不下而把最后一项收进「更多」。
        // 把「问问小艺」这类系统扩展项放到最后，保证引用和撤回直接可点（仍在「更多」里保留）。
        const out: Array<TextMenuItem> = [];
        const extra: Array<TextMenuItem> = [];
        for (const item of menuItems) {
          const label = `${item.content}`;
          if (label.indexOf('小艺') >= 0 || label.toLowerCase().indexOf('xiaoyi') >= 0) {
            extra.push(item);
          } else {
            out.push(item);
          }
        }
        out.push({ content: this.tt('引用'), id: this.quoteMenuId });
        out.push({ content: this.tt('撤回'), id: this.withdrawMenuId });
        for (const item of extra) {
          out.push(item);
        }
        return out;
      },
      onMenuItemClick: (menuItem: TextMenuItem, range: TextRange): boolean => {
        // 坑：菜单项按文字判断而不是 id（TextMenuItemId 每次都是新对象，比不中）
        const label = `${menuItem.content}`;
        if (label === this.tt('撤回') || label === '撤回') {
          HapticService.selection();
          this.onWithdraw(this.msg);
          return true;
        }
        if (label !== this.tt('引用') && label !== '引用') {
          return false;
        }
        const s0 = range.start !== undefined ? range.start : 0;
        const e0 = range.end !== undefined ? range.end : full.length;
        let picked = full.slice(s0, e0).trim();
        if (picked.length === 0) {
          picked = full.trim();
        }
        if (picked.length > 0) {
          HapticService.confirm();
          this.onQuote(this.msg, picked, full, this.activeIdx(), -1);
        }
        return true;
      }
    };
  }

  private quoteWhole(): void {
    const body = this.msg.role === 'user' ? this.msg.content : this.plainContent();
    const text = body.trim();
    if (text.length === 0) {
      promptAction.showToast({ message: this.tt('这条消息没有文字，无法引用') });
      return;
    }
    HapticService.confirm();
    this.onQuote(this.msg, text, '', this.activeIdx(), -1);
  }

  @Builder
  branchPager() {
    if (this.msg.branches.length > 0) {
      Row({ space: 4 }) {
        SymbolGlyph($r('sys.symbol.chevron_left'))
          .fontSize(18)
          .fontColor([this.activeIdx() > 0 ? Colors.brand() : Colors.placeholder()])
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
            if (this.activeIdx() > 0) {
              this.onSwitchBranch(this.msg, this.activeIdx() - 1);
            }
          })
        Text(`${this.activeIdx() + 1}/${this.msg.branches.length + 1}`)
          .fontSize(12)
          .fontColor(Colors.textSecondary())
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(18)
          .fontColor([this.activeIdx() < this.msg.branches.length ? Colors.brand() : Colors.placeholder()])
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
            if (this.activeIdx() < this.msg.branches.length) {
              this.onSwitchBranch(this.msg, this.activeIdx() + 1);
            }
          })
      }
      .alignItems(VerticalAlign.Center)
      .margin({ top: 2 })
    }
  }

  @Builder
  siteDots() {
    Row() {
      ForEach(this.msg.sources.slice(0, 3), (s: SearchSource, idx: number) => {
        Stack({ alignContent: Alignment.Center }) {
          Text(SearchSource.letter(s.url))
            .fontSize(9)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .textAlign(TextAlign.Center)
            .width(18)
            .height(18)
            .borderRadius(9)
            .backgroundColor(SearchSource.dotColor(s.url))

          if (SearchSource.faviconUrl(s.url, s.siteIcon).length > 0 && this.iconFailed.indexOf(s.url) < 0) {
            Stack() {
              Image(SearchSource.faviconUrl(s.url, s.siteIcon))
                .width('100%')
                .height('100%')
                .objectFit(ImageFit.Cover)
                .onError(() => {
                  this.iconFailed = this.iconFailed.concat(s.url);
                })
            }
            .width(18)
            .height(18)
            .borderRadius(9)
            .backgroundColor(Color.White)
            .clip(true)
          }
        }
        .width(18)
        .height(18)
        .borderRadius(9)
        .clip(true)
        .border({ width: 1.5, color: Colors.bg() })
        .margin({ left: idx === 0 ? 0 : -7 })
      }, (s: SearchSource, idx: number) => `${idx}_${s.url}`)
    }
    .alignItems(VerticalAlign.Center)
  }

  private hasCotSteps(): boolean {
    return this.msg.cotSteps.length > 0;
  }

  private cotRows(): CotRow[] {
    const rows: CotRow[] = [];
    if (this.msg.cotSteps === undefined) {
      return rows;
    }
    let seq = 0;
    for (const step of this.msg.cotSteps) {
      if (step.kind === 'think') {
        const text = step.text.trim();
        if (text.length > 0) {
          const row = new CotRow();
          row.kind = 'para';
          row.text = text;
          row.seq = seq;
          seq++;
          rows.push(row);
        }
      } else {
        const row = new CotRow();
        row.kind = step.kind;
        row.count = step.count;
        row.seq = seq;
        seq++;
        rows.push(row);
      }
    }
    return rows;
  }

  @Builder
  cotStepsTimeline() {
    ForEach(this.cotRows(), (row: CotRow) => {
      Column() {
        if (row.kind === 'para') {
          this.cotThinkRow(row.text, row.seq)
        } else if (row.kind === 'search') {
          this.cotEventBlock('search', `搜索到 ${row.count} 个网页`)
        } else if (row.kind === 'browse') {
          this.cotEventBlock('browse',
            row.count > 0 ? `已浏览 ${row.count} 个页面` : '网页正文未能读取，仅用搜索摘要')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
    }, (row: CotRow) => `${row.seq}_${row.kind}_${row.text.length}_${row.count}`)
  }

  @Builder
  cotLegacyTimeline() {
    Column() {
      if (this.msg.sources.length > 0) {
        this.cotEventBlock('search', `搜索到 ${this.msg.sources.length} 个网页`)
      }
      if (this.msg.browseTried) {
        this.cotEventBlock('browse',
          this.msg.browsedPages > 0
            ? `已浏览 ${this.msg.browsedPages} 个页面`
            : '网页正文未能读取，仅用搜索摘要')
      }
      if (this.dispReasoning().trim().length > 0) {
        this.cotThinkRow(this.dispReasoning().trim(), 0)
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  @Builder
  cotTimeline() {
    Column() {
      if (this.hasCotSteps()) {
        this.cotStepsTimeline()
      } else {
        this.cotLegacyTimeline()
      }
    }
    .id('cotTimeline')
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ left: 0, top: 2 })
    .onAreaChange((oldArea: Area, newArea: Area) => {
      if (this.briefLiveScroll()) {
        this.cotScroller.scrollEdge(Edge.Bottom);
      }
    })
  }

  private cotHeaderLabel(): string {
    const sec = this.msg.thinkSeconds;
    if (this.thinkingNow()) {
      return this.appLanguage === 'en' ? `Thinking… (${sec}s)` : `深度思考中（${sec} 秒）`;
    }
    if (sec > 0) {
      return this.appLanguage === 'en' ? `Thought for ${sec}s` : `已思考（用时 ${sec} 秒）`;
    }
    return this.appLanguage === 'en' ? 'Deep thinking' : '已深度思考';
  }

  @Builder
  cotHeader() {
    Row({ space: 4 }) {
      Text(this.cotHeaderLabel())
        .id('cotHeaderText')
        .fontSize(13)
        .fontColor(this.thinkingNow() ? Colors.brand() : Colors.textSecondary())
      if (this.msg.done || this.dispReasoning().length > 0) {
        SymbolGlyph(this.cotExpanded() ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
          .fontSize(20)
          .width(20)
          .height(20)
          .translate({ x: this.cotExpanded() ? 0 : 5 })
          .fontColor([Colors.placeholder()])
          .animation({ duration: 160, curve: Curve.EaseOut })
      }
    }
    .id('cotHeaderRow')
    .alignItems(VerticalAlign.Center)
    .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
      this.msg.cotOpen = !this.cotExpanded();
      this.msg.cotManual = true;
      this.onPersist();
    })
  }

  // ---------- 绘制入口 ----------
  private tt(zh: string): string {
    return this.appLanguage === 'en' ? L(zh) : zh;
  }

  private openAttachment(a: Attachment): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    HapticService.tap();
    AttachmentService.previewFile(ctx, a).catch((e: Error) => {
      console.warn(`知星轨 打开文件失败: ${e.message}`);
      promptAction.showToast({ message: `无法预览：${e.message}` });
    });
  }

  build() {
    if (this.msg.role === 'user') {

      // ---------- 分区 A：用户消息（右对齐气泡） ----------
      Column({ space: 2 }) {
        Row() {
          Blank()
          Column({ space: 6 }) {
            ForEach(this.msg.attachments, (a: Attachment) => {
              if (a.kind === 'image') {
                Image(`file://${a.uri}`)
                  .width(140)
                  .borderRadius(10)
                  .objectFit(ImageFit.Cover)
                  .onClick(() => {
                    this.getUIContext().getRouter()
                      .pushUrl({ url: 'pages/ImageViewerPage', params: { url: `file://${a.uri}` } })
                      .catch((e: Error) => {
                        console.warn(`知星轨 打开看图失败: ${e.message}`);
                      });
                  })
              } else {
                Row({ space: 4 }) {
                  SymbolGlyph($r('sys.symbol.doc_text'))
                    .fontSize(13)
                    .fontColor([Colors.textPrimary()])
                  Text(a.name)
                    .fontSize(12)
                    .fontColor(Colors.textPrimary())
                    // 坑：maxLines 必须与 textOverflow 成对出现，只设 maxLines 会硬截断而没有省略号
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .constraintSize({ maxWidth: 140 })
                }
                .alignItems(VerticalAlign.Center)
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .borderRadius(10)
                .backgroundColor(this.isDark ? '#3A4666' : '#DEE6FA')
                .clickEffect({ level: ClickEffectLevel.LIGHT })
                .onClick(() => {
                  this.openAttachment(a);
                })
              }
            }, (a: Attachment) => `${this.isDark ? 'd' : 'l'}_${a.id}`)
            if (this.dispQuotes().length > 0) {
              Column({ space: 4 }) {
                ForEach(this.dispQuotes(), (q: QuoteContext) => {
                  Row({ space: 5 }) {
                    SymbolGlyph($r('sys.symbol.doc_text'))
                      .fontSize(12)
                      .fontColor([Colors.textSecondary()])
                    Text(`第 ${q.turn} 轮 · ${q.preview()}`)
                      .id(`sentQuotePreview_${q.id}`)
                      .fontSize(12)
                      .fontColor(Colors.textSecondary())
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .constraintSize({ maxWidth: 170 })
                  }
                  .constraintSize({ maxWidth: 220 })
                  .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                  .borderRadius(8)
                  .backgroundColor(this.isDark ? '#3A4666' : '#DEE6FA')
                }, (q: QuoteContext) => q.id)
              }
              .constraintSize({ maxWidth: 220 })
            }
            if (this.dispContent().length > 0) {
              Text(this.dispContent())
                .fontSize(16)
                .fontColor(Colors.textPrimary())
                .lineHeight(24)
                .textSelectable(TextSelectableMode.SELECTABLE_UNFOCUSABLE)
                .copyOption(CopyOptions.LocalDevice)
                .editMenuOptions(this.userSelectionMenu(this.dispContent()))
                .onTextSelectionChange((start: number, end: number) => {
                  AppStorage.setOrCreate('textSelecting', end > start);
                })
            }
          }
          .alignItems(HorizontalAlign.End)
          .padding({ left: 14, right: 14, top: 10, bottom: 10 })
          .constraintSize({ maxWidth: '80%' })
          .borderRadius(18)
          .backgroundColor(Colors.userBubble())
        }
        .width('100%')

        Row() {
          Blank()
          this.branchPager()
        }
        .width('100%')
        .padding({ right: 2 })
      }
      .alignItems(HorizontalAlign.End)
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 8 })
      .priorityGesture(TapGesture({ count: 2 }).onAction(() => {
        this.onToggleBars();
      }))

      .opacity(this.isDark ? 1 : 1)
    } else {

      // ---------- 分区 B：AI 消息（通栏 Markdown，无气泡） ----------
      Column({ space: 8 }) {
        if (this.dispReasoning().length > 0
          || (this.msg.browseTried && this.dispContent().length === 0)) {
          Column({ space: 8 }) {
            this.cotHeader()

            if (this.cotExpanded()) {
              if (this.briefLiveScroll()) {
                Scroll(this.cotScroller) {
                  this.cotTimeline()
                }
                .id('cotBriefScroll')
                .width('100%')
                .constraintSize({ maxHeight: MessageItem.BRIEF_COT_HEIGHT })
                .scrollBar(BarState.Off)
                .enableScrollInteraction(false)
                .clip(true)
              } else {
                this.cotTimeline()
              }
            }
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
        }

        // ---------- 等待态：品牌蓝的旋转圈 ----------
        if (!this.msg.done && this.dispContent().length === 0 && this.dispReasoning().length === 0) {
          LoadingProgress()
            .width(20)
            .height(20)
            .color(Colors.brand())
            .margin({ top: 2, bottom: 2 })
        }

        if (this.dispContent().length > 0) {
          MarkdownView({
            text: this.dispContent(),
            onQuote: (t: string, blockText: string, blockIndex: number) => {
              this.onQuote(this.msg, t, blockText, this.activeIdx(), blockIndex);
            },
            citeCount: this.msg.sources.length,
            onCite: (n: number) => {
              this.onCiteSource(this.msg, n);
            }
          })
            .gesture(TapGesture({ count: 2 }).onAction(() => {
              this.onToggleBars();
            }))

          if (this.msg.sources.length > 0 && this.msg.done) {
            Row({ space: 8 }) {
              this.siteDots()
              Text(`${this.msg.sources.length} 个网页`)
                .fontSize(13)
                .fontColor(Colors.textSecondary())
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(18)
                .fontColor([Colors.placeholder()])
            }
            .alignItems(VerticalAlign.Center)
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(16)
            .backgroundColor(Colors.chipBg())
            .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
              this.onShowSources(this.msg);
            })
          }

          // ---------- 操作行（常驻显示、不折叠）：每个图标最后调谁 ----------
          Row({ space: 14 }) {
            SymbolGlyph(this.copied
              ? $r('sys.symbol.checkmark')
              : $r('sys.symbol.rectangle_on_rectangle'))
              .fontSize(16)
              .fontColor([this.copied ? Colors.brand() : Colors.textSecondary()])
              .padding(4)
              .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
                this.copyContent();
                this.copied = true;
                setTimeout(() => {
                  this.copied = false;
                }, 1600);
              })
            SymbolGlyph($r('sys.symbol.quote'))
              .fontSize(16)
              .fontColor([Colors.textSecondary()])
              .padding(4)
              .clickEffect({ level: ClickEffectLevel.LIGHT })
              .onClick(() => {
                this.quoteWhole();
              })
            SymbolGlyph($r(this.liked ? 'sys.symbol.hand_thumbsup_fill' : 'sys.symbol.hand_thumbsup'))
              .fontSize(16)
              .fontColor([this.liked ? Colors.brand() : Colors.textSecondary()])
              .padding(4)
              .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
                HapticService.tap();
                const next = !this.liked;
                this.liked = next;
                if (next) {
                  this.disliked = false;
                  HapticService.success();
                  promptAction.showToast({ message: this.tt('反馈成功') });
                }
              })
            SymbolGlyph($r(this.disliked ? 'sys.symbol.hand_thumbsdown_fill' : 'sys.symbol.hand_thumbsdown'))
              .fontSize(16)
              .fontColor([this.disliked ? Colors.brand() : Colors.textSecondary()])
              .padding(4)
              .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
                HapticService.tap();
                this.disliked = true;
                this.liked = false;
                this.onFeedback(this.msg);
              })
            SymbolGlyph($r(this.speaking ? 'sys.symbol.pause_fill' : 'sys.symbol.speaker_wave_2'))
              .fontSize(16)
              .fontColor([Colors.textSecondary()])
              .padding(4)
              // 喇叭图形天然比点赞/刷新小一截；视觉放大到与其它功能图标同高，布局高度不变。
              .scale({ x: 1.35, y: 1.35 })
              .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
                this.toggleSpeak();
              })
            SymbolGlyph($r('sys.symbol.share'))
              .fontSize(16)
              .fontColor([Colors.textSecondary()])
              .padding(4)
              .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
                this.shareContent();
              })
            Stack() {
              Ellipse()
                .width(11)
                .height(5)
                .fill(Colors.textSecondary())
                .opacity(0.45)
                .translate({ y: 4 })
              Ellipse()
                .width(11)
                .height(5)
                .fill(Colors.textSecondary())
                .opacity(0.7)
                .translate({ y: 1 })
              Ellipse()
                .width(11)
                .height(5)
                .fill(Colors.textSecondary())
            }
            .id('msgUsageButton')
            .width(17)
            .height(17)
            .padding(2)
            .borderRadius(14)
              .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
                HapticService.tap();
                this.onShowUsage(this.msg);
              })
            Blank()
            this.branchPager()
            SymbolGlyph($r('sys.symbol.arrow_clockwise'))
              .fontSize(16)
              .fontColor([Colors.textSecondary()])
              .padding(4)
              .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
                HapticService.confirm();
                this.onRegenerate(this.msg);
              })
          }
          .alignItems(VerticalAlign.Center)
          .width('100%')
          // 坑：生成中操作行用 Visibility.Hidden 占位（而非 None）——节点留在树上不反复重建 8 个图标；None 会在完成瞬间撑出高度，操作行被输入胶囊挡住（实测）
          .visibility(this.msg.done ? Visibility.Visible : Visibility.Hidden)
        } else if (this.dispReasoning().length === 0) {
          Text(this.tt('思考中…'))
            .fontSize(16)
            .fontColor(Colors.textSecondary())
            .width('100%')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 8 })

      .opacity(this.isDark ? 1 : 1)
    }
  }
}
