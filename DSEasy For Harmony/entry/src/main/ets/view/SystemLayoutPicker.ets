import { ToolGlyph, ToolIcon } from './ToolIcon';
import { AudioGlyph } from './VoiceInput';
import { ModernGlass } from './ModernGlass';
import { Colors } from '../common/Theme';
import { L } from '../common/Localize';

// SystemLayoutPicker：系统布局选择器（远古 / 崭新 二选一，附各布局输入区样例预览）。
// 样例只绘制外观，不持有真实输入、语音和搜索状态。
@Component
export struct SystemLayoutPicker {
  @Prop modern: boolean = false;
  onSelect: (modern: boolean) => void = () => {};
  @StorageLink('appLanguage') appLanguage: string = 'zh';
  @StorageLink('isDark') isDark: boolean = false;

  private tt(text: string): string {
    return this.appLanguage === 'en' ? L(text) : text;
  }

  @Builder
  option(title: string, modernOption: boolean) {
    Row({ space: 5 }) {
      if (this.modern === modernOption) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(14).fontColor([Colors.brand()])
      }
      Text(this.tt(title))
        .fontSize(15).fontWeight(FontWeight.Medium).maxLines(1)
        .minFontSize(12).maxFontSize(15)
        .fontColor(this.modern === modernOption ? Colors.brand() : Colors.textSecondary())
    }
    .id(modernOption ? 'systemLayoutModern' : 'systemLayoutLegacy')
    .layoutWeight(1).constraintSize({ minHeight: 44 })
    .justifyContent(FlexAlign.Center)
    .borderRadius(12)
    .backgroundColor(this.modern === modernOption ? Colors.brandSoft() : Color.Transparent)
    .accessibilityGroup(true)
    .accessibilityText(this.tt(title) + (this.modern === modernOption ? ' ' + this.tt('已选择') : ''))
    .clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick(() => {
      if (this.modern !== modernOption) {
        this.onSelect(modernOption);
      }
    })
  }

  @Builder
  feature(icon: ToolGlyph, title: string) {
    Row({ space: 3 }) {
      ToolIcon({ glyph: icon, active: true, iconSize: 13 })
      Text(this.tt(title))
        .fontSize(12).minFontSize(8).maxFontSize(12)
        .maxLines(1).fontColor(Colors.brand())
    }
    .constraintSize({ maxWidth: 100 }).height(27)
    .padding({ left: 5, right: 5 }).justifyContent(FlexAlign.Center)
    .borderRadius(14).backgroundColor(Colors.brandSoft())
    .border({ width: 0.8, color: Colors.toolEdge() })
  }

  @Builder
  legacyPreview() {
    Column() {
      Column() {
        Text(this.tt('发消息或按住说话'))
          .width('100%').padding({ left: 4 })
          .fontSize(14).fontColor(Colors.placeholder()).maxLines(1)
        Row({ space: 6 }) {
          this.feature(ToolGlyph.Atom, '深度思考')
          this.feature(ToolGlyph.Globe, '智能搜索')
          Blank()
          Stack() {
            SymbolGlyph($r('sys.symbol.plus')).fontSize(13).fontColor([Colors.textPrimary()])
          }.width(21).height(21).borderRadius(11).border({ width: 1.5, color: Colors.textPrimary() })
          AudioGlyph({ diameter: 21 })
        }
        .width('100%').margin({ top: 22 })
      }
      .width('100%').padding(10).borderRadius(24)
      .backgroundEffect(ModernGlass.frost())
      .border(ModernGlass.rim()).shadow(ModernGlass.shadow())
      Text(this.tt('回答由 AI 生成，仅供参考'))
        .fontSize(10).fontColor(Colors.placeholder()).margin({ top: 6 })
    }
    .width('100%').id('systemLayoutLegacyPreview')
    .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
  }

  @Builder
  modernPreview() {
    Column() {
      Row({ space: 9 }) {
        SymbolGlyph($r('sys.symbol.plus')).fontSize(18).fontColor([Colors.textPrimary()])
        Text(this.tt('询问 DSEasy')).layoutWeight(1).maxLines(1)
          .fontSize(14).fontColor(Colors.placeholder())
        AudioGlyph({ modern: true, diameter: 29 })
      }
      .width('100%').height(44).padding({ left: 14, right: 14 })
      .borderRadius(22).backgroundEffect(ModernGlass.frost())
      .border(ModernGlass.rim()).shadow(ModernGlass.shadow())
      Text(this.tt('回答由 AI 生成，仅供参考'))
        .fontSize(10).fontColor(Colors.placeholder()).margin({ top: 6 })
    }
    .width('100%').id('systemLayoutModernPreview')
    .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
  }

  build() {
    Column() {
      Text(this.tt('系统布局')).fontSize(13).fontColor(Colors.textSecondary())
        .width('100%').margin({ bottom: 6 })
      Column({ space: 6 }) {
        Row({ space: 4 }) {
          this.option('远古布局', false)
          this.option('崭新布局', true)
        }
        .width('100%')
        Stack({ alignContent: Alignment.Bottom }) {
          if (this.modern) {
            this.modernPreview()
          } else {
            this.legacyPreview()
          }
        }
        .width('100%').constraintSize({ minHeight: 138 })
        .padding({ left: 10, right: 10, top: 16, bottom: 8 })
        .borderRadius(11).backgroundColor(this.modern ? ModernGlass.canvas() : Colors.chatCanvas())
      }
      .width('100%').padding(6)
      .borderRadius(14).backgroundColor(Colors.cardBg())
      .shadow({ radius: 12, color: Colors.cardShadow(), offsetY: 2 })
    }
    .width('100%').id('systemLayoutPicker')
  }
}
