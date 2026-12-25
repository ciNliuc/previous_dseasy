import { router } from '@kit.ArkUI';
import { Colors } from '../common/Theme';
import { Constants } from '../common/Constants';
import { Store } from '../service/Store';

// 导入确认页：选完归档先看清统计，再决定合并 / 替换 / 取消，真正搬数据由聊天页执行。
// 坑：确认页必须用独立路由页（不是聊天页内状态）——页内状态方案出过「双弹窗」和「卡在弹窗里」两个 bug。
@Entry
@Component
struct ImportConfirmPage {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageProp('statusBarH') statusBarH: number = 0;
  @StorageProp('navBarH') navBarH: number = 0;
  @State questions: number = 0;
  @State answers: number = 0;
  @State attachments: number = 0;
  @State sessions: number = 0;
  @State sizeText: string = '';
  @State fileName: string = '';
  @State swipeStartX: number = 0;
  @State ready: boolean = false;

  aboutToAppear(): void {
    try {
      const raw = Store.getString(Constants.KEY_IMPORT_STATS);
      if (raw.length > 0) {
        const o = JSON.parse(raw) as Record<string, number>;
        this.sessions = o['sessions'];
        this.questions = o['questions'];
        this.answers = o['answers'];
        this.attachments = o['attachments'];
        const bytes = o['bytes'];
        this.sizeText = bytes < 1024 * 1024
          ? `${(bytes / 1024).toFixed(1)} KB`
          : `${(bytes / 1024 / 1024).toFixed(1)} MB`;
      }
      this.fileName = Store.getString('import_name');
    } catch (e) {
      console.error(`知星轨 读取归档统计失败 ${JSON.stringify(e)}`);
    }
    // 坑：文件选择器「完成」的抬手约 1.1s 后才补发到新页面，ready 要 2 秒窗口才挡得住
    setTimeout(() => {
      this.ready = true;
    }, 2000);
  }

  private choose(mode: string): void {
    if (!this.ready) {
      return;
    }
    Store.putString(Constants.KEY_IMPORT_MODE, mode);
    router.back();
  }

  @Builder
  infoRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(14)
        .fontColor(Colors.textSecondary())
      Blank()
      Text(value)
        .fontSize(14)
        .fontColor(Colors.textPrimary())
    }
    .width('100%')
    .padding({ top: 12, bottom: 12 })
  }

  build() {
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
          this.choose('cancel');
        })
        Text('导入会话')
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(Colors.textPrimary())
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Text('').width(40)
      }
      .width('100%')
      .padding({ left: 14, right: 14 })
      .margin({ top: 6 + this.statusBarH, bottom: 18 })

      Stack() {
        SymbolGlyph($r('sys.symbol.doc_zipper_fill'))
          .fontSize(54)
          .fontColor([Colors.brand()])
      }
      .width(96)
      .height(96)
      .borderRadius(48)
      .backgroundColor(Colors.brandSoft())
      .margin({ bottom: 14 })

      Text(this.fileName.length > 0 ? this.fileName : '归档包')
        .fontSize(14)
        .fontColor(Colors.textSecondary())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ left: 24, right: 24 })
        .margin({ bottom: 18 })

      Column() {
        this.infoRow('会话', `${this.sessions} 个`)
        Divider().color(Colors.divider())
        this.infoRow('提问', `${this.questions} 条`)
        Divider().color(Colors.divider())
        this.infoRow('回答', `${this.answers} 条`)
        Divider().color(Colors.divider())
        this.infoRow('附件', `${this.attachments} 个`)
        Divider().color(Colors.divider())
        this.infoRow('大小', this.sizeText)
        Divider().color(Colors.divider())
        Row() {
          SymbolGlyph($r('sys.symbol.checkmark_shield_fill'))
            .fontSize(16)
            .fontColor([Colors.brand()])
            .margin({ right: 8 })
          Text('格式与图片校验通过')
            .fontSize(14)
            .fontColor(Colors.brand())
          Blank()
          Text('本地导入')
            .fontSize(13)
            .fontColor(Colors.textSecondary())
        }
        .width('100%')
        .padding({ top: 12, bottom: 12 })
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
      .borderRadius(14)
      .backgroundColor(Colors.glassTintThick())
      .backgroundBlurStyle(Colors.glassBlurThick(), {
        colorMode: Colors.glassColorMode(),
        adaptiveColor: AdaptiveColor.DEFAULT
      })
      .backgroundEffect({
        radius: Colors.glassRadiusThick(),
        saturation: Colors.glassSaturation(),
        brightness: Colors.glassBrightness()
      })
      .border({ width: Colors.glassEdgeWidth(), color: Colors.glassEdge() })
      .shadow({ radius: 16, color: Colors.glassShadow(), offsetY: 4 })
      .margin({ left: 14, right: 14 })

      Text('合并会保留现有对话并追加；替换会清空现有全部对话。')
        .fontSize(12)
        .fontColor(Colors.textSecondary())
        .lineHeight(18)
        .width('100%')
        .padding({ left: 18, right: 18 })
        .margin({ top: 12 })

      Blank()

      Column({ space: 8 }) {
        Text('合并导入')
          .fontSize(16)
          .fontColor('#FFFFFF')
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding({ top: 15, bottom: 15 })
          .borderRadius(14)
          .backgroundColor(Colors.brand())
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            this.choose('merge');
          })
        Text('替换全部')
          .fontSize(16)
          .fontColor('#E5484D')
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding({ top: 14, bottom: 14 })
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            this.choose('replace');
          })
        Text('取消')
          .fontSize(16)
          .fontColor(Colors.textSecondary())
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding({ top: 12, bottom: 12 })
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            this.choose('cancel');
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, bottom: 8 + this.navBarH })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Colors.pageBg())
  }
}
