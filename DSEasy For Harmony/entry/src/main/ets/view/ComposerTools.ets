import { ToolGlyph, ToolIcon } from './ToolIcon';
import { Colors } from '../common/Theme';
import { L } from '../common/Localize';

export enum ComposerAction {
  Camera, Photos, Files, Plugins, Thinking, Search
}

// ComposerTools：输入栏左下角工具浮层（拍照/照片/文件/插件/深度思考/智能搜索）。
// 工具开关与主页面共用状态，菜单本身不保存副本。
@Component
export struct ComposerTools {
  @Prop thinking: boolean = false;
  @Prop webSearch: boolean = false;
  @Prop maxHeight: number = 356;
  @Prop menuWidth: number = 212;
  onPick: (action: ComposerAction) => void = () => {};


  private selected(action: ComposerAction): boolean {
    return action === ComposerAction.Thinking ? this.thinking :
      action === ComposerAction.Search && this.webSearch;
  }

  @Builder
  item(action: ComposerAction, id: string, icon: Resource | null, title: string) {
    Row({ space: 12 }) {
      Stack() {
        if (icon !== null) {
          SymbolGlyph(icon).fontSize(20).fontColor([Colors.textPrimary()])
        } else {
          ToolIcon({
            glyph: action === ComposerAction.Thinking ? ToolGlyph.Atom : ToolGlyph.Globe,
            iconSize: 23, active: this.selected(action)
          })
        }
      }
      .width(38).height(38).borderRadius(19)
      Text(L(title)).fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor(this.selected(action) ? Colors.brand() : Colors.textPrimary())
        .layoutWeight(1).maxLines(2)
      if (this.selected(action)) {
        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(16).fontColor([Colors.brand()])
      }
    }
    .id(id).width('100%').constraintSize({ minHeight: 54 })
    .padding({ left: 6, right: 10, top: 5, bottom: 5 })
    .borderRadius(18).accessibilityGroup(true)
    .accessibilityText(L(title) + (this.selected(action) ? ' ' + L('已选择') : ''))
    .clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick(() => {
      this.onPick(action);
    })
  }

  build() {
    Scroll() {
      Column() {
        this.item(ComposerAction.Camera, 'attachButton_camera', $r('sys.symbol.camera'), '拍照')
        this.item(ComposerAction.Photos, 'attachButton_gallery', $r('sys.symbol.picture'), '照片')
        this.item(ComposerAction.Files, 'attachButton_files', $r('sys.symbol.paperclip'), '文件')
        this.item(ComposerAction.Plugins, 'composerPlugins', $r('sys.symbol.square_grid_2x2'), '插件')
        this.item(ComposerAction.Thinking, 'composerThinking',
          null, '深度思考')
        this.item(ComposerAction.Search, 'composerSearch', null, '智能搜索')
      }
      .width('100%').padding(8)
    }
    .id('composerTools').width(this.menuWidth).constraintSize({ maxHeight: this.maxHeight })
    .scrollBar(BarState.Auto).borderRadius(28).clip(true)
    .backgroundColor(Colors.standardFill())
    .border(Colors.standardEdge()).shadow(Colors.standardShadow())
    .transition(TransitionEffect.scale({ x: 0.9, y: 0.9, centerX: '10%', centerY: '94%' })
      .combine(TransitionEffect.OPACITY).animation({ duration: 160, curve: Curve.EaseOut }))
  }
}
