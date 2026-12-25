// ChatTopBar：聊天页顶栏——侧栏 / 会话标题（可展开最近三条）/ 自动播报 / 新会话四个独立玻璃区域，动画与定时器只活在本组件内。
import { ModernGlass, lensCore } from './ModernGlass';
import { ChatSession } from '../model/Models';
import { Colors } from '../common/Theme';
import { L } from '../common/Localize';
import { HapticService } from '../service/HapticService';

@Component
export struct ChatTopBar {
  @StorageLink('appLanguage') appLanguage: string = 'zh';

  @Prop title: string = '';
  @Prop sessions: ChatSession[] = [];
  @Prop currentId: string = '';
  // 跟手比例：0 = 展开，1 = 收起。
  @Prop hideRatio: number = 0;
  @Link @Watch('syncWaveTimer') autoRead: boolean;
  @Link titleExpanded: boolean;
  @StorageProp('statusBarH') statusBarH: number = 0;
  @StorageProp('ttsSpeaking') @Watch('syncWaveTimer') ttsSpeaking: boolean = false;
  @StorageProp('uiScale') uiScale: number = 1;

  onMenu: () => void = () => {};
  onNew: () => void = () => {};
  onOpenSession: (id: string) => void = () => {};
  onRename: () => void = () => {};
  onSpeech: () => void = () => {};

  @State wavePhase: number = 0;
  @State barWidth: number = 0;
  private waveTimer: number = -1;

  aboutToAppear(): void {
    this.syncWaveTimer();
  }

  aboutToDisappear(): void {
    this.stopWaveTimer();
  }

  private stopWaveTimer(): void {
    if (this.waveTimer >= 0) {
      clearInterval(this.waveTimer);
      this.waveTimer = -1;
    }
  }

  private syncWaveTimer(): void {
    this.stopWaveTimer();
    if (!this.autoRead && !this.ttsSpeaking) {
      this.wavePhase = 0;
      return;
    }
    this.waveTimer = setInterval(() => {
      this.wavePhase = (this.wavePhase + 1) % 4;
    }, this.ttsSpeaking ? 300 : 520);
  }

  // 坑：会话最后对话时间取消息 id 里的毫秒时间戳，不用 updatedAt——切走/点开会把它刷成当前时间，排序跟着点击走。
  private lastTalkAt(s: ChatSession): number {
    let latest = 0;
    for (const m of s.messages) {
      const cut = m.id.indexOf('_');
      if (cut > 0) {
        const n = Number(m.id.substring(0, cut));
        if (!isNaN(n) && n > latest) {
          latest = n;
        }
      }
    }
    return latest > 0 ? latest : s.createdAt;
  }

  private recentSessions(): ChatSession[] {
    return this.sessions
      .filter((s: ChatSession): boolean => s.id !== this.currentId)
      .slice()
      .sort((a: ChatSession, b: ChatSession): number => this.lastTalkAt(b) - this.lastTalkAt(a))
      .slice(0, 3);
  }

  private expandedHeight(): number {
    const count = Math.max(1, this.recentSessions().length);
    return this.titleExpanded ? 52 + count * 44 : 40;
  }

  private titleWidth(): number {
    // 侧键区固定 176vp + 左右留白 24vp，字号放大后标题可占更多空间；至少给两侧各留 4vp。
    const availableMax = this.barWidth > 0 ? Math.max(96, this.barWidth - 208) : 160;
    if (this.titleExpanded) {
      return availableMax;
    }
    const measuredPx: number = this.getUIContext().getMeasureUtils().measureText({
      textContent: this.title.length > 0 ? this.title : this.tt('新对话'),
      // 应用级字号改了实际文字大小，measureText('16fp') 仍按基准测宽；用 vp 显式测当前有效字号。
      fontSize: `${16 * this.iconScale()}vp`,
      fontWeight: FontWeight.Medium
    });
    const measuredVp = Math.ceil(this.getUIContext().px2vp(measuredPx));
    // 中英混排时测宽与 Text 实际排版有约几个 vp 的偏差，补 6% 余量。
    const slack = measuredVp * 0.06;
    const preferred = measuredVp + 28 + Math.ceil(slack);
    return Math.min(availableMax, Math.max(96, preferred));
  }

  private iconScale(): number {
    return this.uiScale > 0 ? this.uiScale : 1;
  }

  private waveHeight(index: number): number {
    const base = (!this.autoRead && !this.ttsSpeaking) ? [7, 11, 7][index] :
      [7, 14, 20, 11][(this.wavePhase + index * 2) % 4];
    return base * this.iconScale();
  }

  // 坑：用同一图标的模糊轮廓做投影，避免 SymbolGlyph 直接 shadow 产生矩形底。
  @Builder
  shadowedIcon(symbol: Resource, size: number, color: string) {
    Stack() {
      SymbolGlyph(symbol)
        .fontSize(size)
        .fontColor([Colors.isDark() ? '#66000000' : '#26000000'])
        .translate({ y: 1 })
        .blur(1.2)
      SymbolGlyph(symbol)
        .fontSize(size)
        .fontColor([color])
    }
  }

  @Builder
  speechIcon() {
    Row({ space: 3 * this.iconScale() }) {
      this.shadowedIcon(this.ttsSpeaking ? $r('sys.symbol.pause_fill') : $r('sys.symbol.speaker'),
        15, (this.autoRead || this.ttsSpeaking) ? Colors.brand() : Colors.textPrimary())
      Row({ space: 2 * this.iconScale() }) {
        ForEach([0, 1, 2], (index: number) => {
          Row()
            .id(`speechWave_${index}`)
            .width(2 * this.iconScale())
            .height(this.waveHeight(index))
            .borderRadius(2)
            .backgroundColor((this.autoRead || this.ttsSpeaking) ? Colors.brand() : Colors.placeholder())
            .shadow({ radius: 2, color: Colors.isDark() ? '#66000000' : '#26000000', offsetY: 1 })
            .animation({ duration: this.ttsSpeaking ? 260 : 480, curve: Curve.EaseInOut })
        }, (index: number) => `${index}`)
      }
      .alignItems(VerticalAlign.Center)
      .height(22 * this.iconScale())
    }
    .alignItems(VerticalAlign.Center)
  }

  private tt(zh: string): string {
    return this.appLanguage === 'en' ? L(zh) : zh;
  }

  build() {
    Row() {
      Row() {
        Row() {
          lensCore(20)
          this.shadowedIcon($r('sys.symbol.line_3_horizontal'), 19, Colors.textPrimary())
        }
        .id('topBarMenu')
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor(Color.Transparent)
        .backgroundEffect(ModernGlass.lensEdge(AdaptiveColor.DEFAULT))
        .border(ModernGlass.rim())
        .shadow(ModernGlass.shadow())
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.titleExpanded = false;
          this.onMenu();
        })
      }
      .width(88)
      .justifyContent(FlexAlign.Start)

      Column() {
        Row() {
          Text(this.title)
            .id('topBarTitleText')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(Colors.textPrimary())
            .width('100%')
            .textAlign(TextAlign.Center)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .height(40)
        .padding({ left: 14, right: 14 })

        if (this.titleExpanded) {
          Column({ space: 2 }) {
            if (this.recentSessions().length === 0) {
              Text(this.tt('暂无历史对话'))
                .fontSize(13)
                .fontColor(Colors.textSecondary())
                .width('100%')
                .textAlign(TextAlign.Center)
                .height(40)
            } else {
              ForEach(this.recentSessions(), (session: ChatSession) => {
                Row({ space: 8 }) {
                  Text(session.title.length > 0 ? session.title : this.tt('新对话'))
                    .fontSize(14)
                    .fontColor(Colors.textPrimary())
                    .layoutWeight(1)
                    .textAlign(TextAlign.Center)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (session.id === this.currentId) {
                    this.shadowedIcon($r('sys.symbol.checkmark'), 13, Colors.brand())
                  }
                }
                .id(`recentSession_${session.id}`)
                .width('100%')
                .height(42)
                .padding({ left: 12, right: 12 })
                .borderRadius(14)
                .backgroundColor(session.id === this.currentId ? Colors.glassChipActive() : Color.Transparent)
                .clickEffect({ level: ClickEffectLevel.LIGHT })
                .onClick(() => {
                  this.titleExpanded = false;
                  this.onOpenSession(session.id);
                })
              }, (session: ChatSession) => session.id)
            }
          }
          .width('100%')
          .padding({ left: 6, right: 6, bottom: 6 })
        }
      }
      .id('topBarTitle')
      .width(this.titleWidth())
      .height(this.expandedHeight())
      .borderRadius(this.titleExpanded ? 22 : 20)
      .clip(true)
      .backgroundColor(Color.Transparent)
      .backgroundEffect(ModernGlass.frost(this.titleExpanded))
      .border(ModernGlass.rim())
      .shadow(ModernGlass.shadow())
      .animation({ duration: 280, curve: Curve.EaseOut })
      .clickEffect({ level: ClickEffectLevel.LIGHT })
      .onClick(() => {
        this.titleExpanded = !this.titleExpanded;
      })
      .gesture(LongPressGesture().onAction(() => {
        if (this.currentId.length > 0) {
          HapticService.selection();
          this.titleExpanded = false;
          this.onRename();
        }
      }))

      Row({ space: 8 }) {
        Row() {
          lensCore(20, this.autoRead || this.ttsSpeaking)
          this.speechIcon()
        }
        .id('topBarSpeech')
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor(Color.Transparent)
        .backgroundEffect(ModernGlass.lensEdge(AdaptiveColor.DEFAULT))
        .border(ModernGlass.rim())
        .shadow(ModernGlass.shadow())
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          HapticService.tap();
          this.titleExpanded = false;
          this.onSpeech();
        })

        Row() {
          lensCore(20)
          this.shadowedIcon($r('sys.symbol.plus'), 18, Colors.textPrimary())
        }
        .id('topBarNew')
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor(Color.Transparent)
        .backgroundEffect(ModernGlass.lensEdge(AdaptiveColor.DEFAULT))
        .border(ModernGlass.rim())
        .shadow(ModernGlass.shadow())
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.titleExpanded = false;
          this.onNew();
        })
      }
      .width(88)
      .justifyContent(FlexAlign.End)
    }
    .width('100%')
    .height(64 + this.statusBarH)
    .alignItems(VerticalAlign.Top)
    .justifyContent(FlexAlign.SpaceBetween)
    .padding({ left: 12, right: 12, top: this.statusBarH + 6 })
    .clip(false)
    .translate({ y: -(64 + this.statusBarH) * this.hideRatio })
    // 坑：收起超过一半要 hitTestBehavior(None)，否则点聊天区会误点到看不见的按钮。
    .hitTestBehavior(this.hideRatio > 0.5 ? HitTestMode.None : HitTestMode.Default)
    .onAreaChange((_: Area, area: Area) => {
      const width = area.width as number;
      if (width > 0 && width !== this.barWidth) {
        this.barWidth = width;
      }
    })
  }
}
