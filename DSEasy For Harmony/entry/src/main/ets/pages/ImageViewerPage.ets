import { picker } from '@kit.CoreFileKit';
import { fileIo } from '@kit.CoreFileKit';
import { promptAction } from '@kit.ArkUI';
import { Context } from '@kit.AbilityKit';
import { L } from '../common/Localize';
import { ImageEditor } from '../view/ImageEditor';
import { Colors } from '../common/Theme';

// 全屏图片查看器：由根页面 Index 挂载、靠 AppStorage 的 imageViewerUrl 显隐；只认一个图片地址（不认识消息/附件），支持双指缩放、双击放大、拖动与系统选择器下载。
@Entry
@Component
export struct ImageViewerPage {
  /** 从路由参数拿图片地址（router.getParams()），空串表示没传 */
  @State url: string = '';
  @State private draftId: string = '';
  @State private editing: boolean = false;
  @State private zoom: number = 1;
  @State private tx: number = 0;
  @State private ty: number = 0;
  private baseZoom: number = 1;
  private baseX: number = 0;
  private baseY: number = 0;
  @State private saving: boolean = false;
  /** 控制栏显隐：单击延迟 260ms 切换（与双击互斥），双击缩放 */
  @State private chromeVisible: boolean = true;
  private tapTimer: number = -1;

  private pathOnly(): string {
    return this.url.startsWith('file://') ? this.url.substring(7) : this.url;
  }

  private toggleZoom(): void {
    console.info(`知星轨 看图 切换缩放 当前=${this.zoom}`);
    if (this.zoom > 1) {
      this.zoom = 1;
      this.tx = 0;
      this.ty = 0;
    } else {
      this.zoom = 2.5;
    }
  }

  private tapOnce(): void {
    if (this.tapTimer !== -1) {
      clearTimeout(this.tapTimer);
    }
    this.tapTimer = setTimeout(() => {
      this.tapTimer = -1;
      this.chromeVisible = !this.chromeVisible;
    }, 260);
  }

  private tapTwice(): void {
    if (this.tapTimer !== -1) {
      clearTimeout(this.tapTimer);
      this.tapTimer = -1;
    }
    this.toggleZoom();
  }

  private close(): void {
    this.zoom = 1;
    this.tx = 0;
    this.ty = 0;
    this.getUIContext().getRouter().back();
  }

  /** 下载走系统选择器：直接写相册要权限、用户还不知道文件存哪 */
  private async download(): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    try {
      const ctx = getContext(this) as Context;
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = [`dseasy_${Date.now()}.jpg`];
      const viewPicker = new picker.DocumentViewPicker(ctx);
      const uris = await viewPicker.save(opts);
      if (uris.length === 0) {
        this.saving = false;
        return;
      }
      const dst = fileIo.openSync(uris[0],
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      const src = fileIo.openSync(this.pathOnly(), fileIo.OpenMode.READ_ONLY);
      const buf = new ArrayBuffer(64 * 1024);
      while (true) {
        const n = fileIo.readSync(src.fd, buf);
        if (n <= 0) {
          break;
        }
        fileIo.writeSync(dst.fd, buf, { length: n });
      }
      fileIo.closeSync(src);
      fileIo.closeSync(dst);
      promptAction.showToast({ message: '已保存' });
    } catch (e) {
      promptAction.showToast({ message: `保存失败：${e}` });
    } finally {
      this.saving = false;
    }
  }

  aboutToAppear(): void {
    const p = this.getUIContext().getRouter().getParams() as Record<string, string>;
    if (p !== undefined && p !== null) {
      const u = p['url'];
      this.url = u !== undefined ? u : '';
      this.draftId = p['draftId'] ?? '';
    }
    console.info(`知星轨 看图 打开 ${this.url.length}字`);
  }

  onBackPress(): boolean {
    if (this.editing) {
      this.editing = false;
      return true;
    }
    return false;
  }

  build() {
    if (this.editing) {
      ImageEditor({
        uri: this.pathOnly(),
        onCancel: () => { this.editing = false; },
        onDone: (path: string) => {
          AppStorage.setOrCreate('modernEditId', this.draftId);
          AppStorage.setOrCreate('modernEditPath', path);
          this.close();
        }
      })
    } else {
      this.viewer()
    }
  }

  @Builder
  viewer() {
    // 坑：Stack 里挂 .position 的整宽 Row 会吞掉上层触摸，这里改用「上中下」三段流式 Column
    Column() {
      // ---------- 上：留白（按钮已移到底部，这里只让图片不被状态栏压住） ----------
      Row()
        .width('100%')
        .height(8)

      // ---------- 中：图片（手势层） ----------
      Column() {
        Image(this.url)
          .width('100%')
          .objectFit(ImageFit.Contain)
          .scale({ x: this.zoom, y: this.zoom })
          .translate({ x: this.tx, y: this.ty })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .gesture(
        GestureGroup(GestureMode.Parallel,
          TapGesture({ count: 1 })
            .onAction(() => {
              this.tapOnce();
            }),
          TapGesture({ count: 2 })
            .onAction(() => {
              this.tapTwice();
            }),
          PinchGesture()
            .onActionStart(() => {
              this.baseZoom = this.zoom;
            })
            .onActionUpdate((e: GestureEvent) => {
              this.zoom = Math.min(4, Math.max(1, this.baseZoom * e.scale));
              if (this.zoom === 1) {
                this.tx = 0;
                this.ty = 0;
              }
            }),
          // 坑：distance 20 防止放大态下 PanGesture 抢走单击、控制栏点不出来
          PanGesture({ fingers: 1, distance: 20 })
            .onActionStart(() => {
              this.baseX = this.tx;
              this.baseY = this.ty;
            })
            .onActionUpdate((e: GestureEvent) => {
              if (this.zoom > 1) {
                this.tx = this.baseX + e.offsetX;
                this.ty = this.baseY + e.offsetY;
              }
            })
        )
      )

      // ---------- 下：关闭 + 下载（拇指可及） ----------
      Row() {
        Row() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(20)
            .fontColor(['#FFFFFF'])
        }
        .width(52)
        .height(52)
        .borderRadius(26)
        .backgroundColor('#59FFFFFF')
        .border({ width: 0.5, color: '#33FFFFFF' })
        .shadow({ radius: 12, color: '#40000000', offsetY: 3 })
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          console.info('知星轨 看图 关闭');
          this.close();
        })

        Blank()

        if (this.draftId.length > 0) {
          Stack() {
            SymbolGlyph($r('sys.symbol.pencil_line')).fontSize(21).fontColor([Color.White])
          }
          .id('modernPhotoEdit').width(52).height(52).borderRadius(26)
          .backgroundColor('#59FFFFFF').margin({ right: 12 })
          .accessibilityText(L('编辑图片')).enabled(!this.saving)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            clearTimeout(this.tapTimer);
            this.editing = true;
          })
        }
        Row() {
          if (this.saving) {
            LoadingProgress().width(22).height(22).color('#FFFFFF')
          } else {
            SymbolGlyph($r('sys.symbol.arrow_down_circle'))
              .fontSize(20)
              .fontColor(['#FFFFFF'])
          }
        }
        .width(52)
        .height(52)
        .borderRadius(26)
        .backgroundColor('#59FFFFFF')
        .border({ width: 0.5, color: '#33FFFFFF' })
        .shadow({ radius: 12, color: '#40000000', offsetY: 3 })
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          console.info('知星轨 看图 点击下载');
          this.download();
        })
      }
      .width('100%')
      .padding({ left: 24, right: 24, bottom: 28, top: 12 })
      .opacity(this.chromeVisible ? 1 : 0)
      .visibility(this.chromeVisible ? Visibility.Visible : Visibility.Hidden)
      .animation({ duration: 160, curve: Curve.EaseOut })

    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
  }
}
