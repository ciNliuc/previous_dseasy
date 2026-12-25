import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { Colors } from '../common/Theme';
import { HapticService } from '../service/HapticService';

// ImageEditor：图片编辑全屏组件（画笔、裁切、旋转、撤销；导出时在离屏画布把裁剪与笔迹一起烘进 JPEG）。
@Component
export struct ImageEditor {
  uri: string = '';
  onCancel: () => void = () => {};
  onDone: (path: string) => void = () => {};

  @State tool: string = 'pen';
  @State ready: boolean = false;
  @State private rotation: number = 0;
  @State rev: number = 0;
  @State saving: boolean = false;

  @State cropL: number = 0;
  @State cropT: number = 0;
  @State cropR: number = 1;
  @State cropB: number = 1;

  @StorageProp('statusBarH') statusBarH: number = 0;

  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private pix: image.PixelMap | null = null;
  private imgW: number = 0;
  private imgH: number = 0;
  private canW: number = 0;
  private canH: number = 0;
  private drawX: number = 0;
  private drawY: number = 0;
  private drawW: number = 0;
  private drawH: number = 0;
  private strokes: number[][] = [];
  @State undoCount: number = 0;
  private undoStack: string[] = [];
  private cropUndo: number[][] = [];
  private rotationUndo: number[] = [];
  private current: number[] = [];
  private dragHandle: string = '';
  private drawing: boolean = false;
  private cropTouched: boolean = false;
  private lastGx: number = 0;
  private lastGy: number = 0;

  aboutToAppear(): void {
    this.loadImage();
  }

  private async loadImage(): Promise<void> {
    try {
      // 坑：相册媒体 uri 必须先 fileIo 打开拿 fd 再建 ImageSource，直接 createImageSource(uri) 会解码失败
      let src: image.ImageSource | null = null;
      try {
        const f = fs.openSync(this.uri, fs.OpenMode.READ_ONLY);
        src = image.createImageSource(f.fd);
      } catch (e0) {
        src = image.createImageSource(this.uri);
      }
      const info = await src.getImageInfo();
      this.imgW = info.size.width;
      this.imgH = info.size.height;
      this.pix = await src.createPixelMap();
      this.ready = true;
      console.info(`知星轨 编辑器就绪 ${this.imgW}x${this.imgH} 画布=${this.canW}x${this.canH}`);
      // 坑：解码可能晚于 Canvas.onReady，就绪后补一次 relayout+重绘，否则画面一直黑
      this.relayout();
      this.rev++;
    } catch (e) {
      console.error(`知星轨 编辑器解码失败: ${JSON.stringify(e)}`);
    }
  }

  private rotW(): number {
    return this.rotation % 180 === 0 ? this.imgW : this.imgH;
  }

  private rotH(): number {
    return this.rotation % 180 === 0 ? this.imgH : this.imgW;
  }

  private relayout(): void {
    if (this.imgW <= 0 || this.imgH <= 0 || this.canW <= 0 || this.canH <= 0) {
      return;
    }
    const k = Math.min(this.canW / this.rotW(), this.canH / this.rotH());
    this.drawW = this.rotW() * k;
    this.drawH = this.rotH() * k;
    this.drawX = (this.canW - this.drawW) / 2;
    this.drawY = (this.canH - this.drawH) / 2;
    if (!this.cropTouched) {
      this.cropL = this.drawX / this.canW;
      this.cropT = this.drawY / this.canH;
      this.cropR = (this.drawX + this.drawW) / this.canW;
      this.cropB = (this.drawY + this.drawH) / this.canH;
    }
    this.redraw();
  }

  private redraw(): void {
    if (this.pix === null || this.canW <= 0 || this.drawW <= 0) {
      return;
    }
    this.ctx.clearRect(0, 0, this.canW, this.canH);
    this.ctx.save();
    this.ctx.translate(this.drawX + this.drawW / 2, this.drawY + this.drawH / 2);
    this.ctx.rotate(this.rotation * Math.PI / 180);
    this.ctx.drawImage(this.pix, -this.drawW / 2, -this.drawH / 2, this.drawW, this.drawH);
    this.ctx.restore();
    this.ctx.lineCap = 'round';
    this.ctx.lineJoin = 'round';
    this.ctx.lineWidth = 4;
    this.ctx.strokeStyle = '#FF3B30';
    for (const s of this.strokes) {
      this.strokePath(s);
    }
    this.strokePath(this.current);
    if (this.tool === 'crop') {
      this.drawCropOverlay();
    }
  }

  private drawCropOverlay(): void {
    const x0 = this.cropL * this.canW;
    const y0 = this.cropT * this.canH;
    const x1 = this.cropR * this.canW;
    const y1 = this.cropB * this.canH;
    this.ctx.lineWidth = 1.5;
    this.ctx.strokeStyle = '#4D6BFE';
    this.ctx.strokeRect(x0, y0, x1 - x0, y1 - y0);
    this.ctx.fillStyle = '#4D6BFE';
    const r = 3;
    this.ctx.fillRect(x0 - r, y0 - r, r * 2, r * 2);
    this.ctx.fillRect(x1 - r, y0 - r, r * 2, r * 2);
    this.ctx.fillRect(x0 - r, y1 - r, r * 2, r * 2);
    this.ctx.fillRect(x1 - r, y1 - r, r * 2, r * 2);
  }

  private strokePath(pts: number[]): void {
    if (pts.length < 4) {
      return;
    }
    this.ctx.beginPath();
    this.ctx.moveTo(pts[0], pts[1]);
    for (let i = 2; i + 1 < pts.length; i += 2) {
      this.ctx.lineTo(pts[i], pts[i + 1]);
    }
    this.ctx.stroke();
  }

  private cropStartX: number = 0;
  private cropStartY: number = 0;
  private cropDragging: boolean = false;

  private onCanvasTouch(e: TouchEvent): void {
    if (this.ready !== true) {
      return;
    }
    if (this.tool === 'crop') {
      this.onCropTouch(e);
      return;
    }
    const p = e.touches.length > 0 ? e.touches[0] : e.changedTouches[0];
    const x = p.x;
    const y = p.y;
    if (e.type === TouchType.Down) {
      this.current = [x, y];
      this.drawing = true;
    } else if (e.type === TouchType.Move && this.drawing) {
      this.current.push(x, y);
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      if (this.current.length >= 4) {
        this.strokes.push(this.current);
        this.undoStack.push('stroke');
        this.undoCount = this.undoStack.length;
      }
      this.current = [];
      this.drawing = false;
    }
    this.redraw();
  }

  private cropMode: string = '';

  // 坑：裁切命中全在 onTouch 里算，叠在 Canvas 上的手势会被外层抢走（实测拖不动）
  private onCropTouch(e: TouchEvent): void {
    const p = e.touches.length > 0 ? e.touches[0] : e.changedTouches[0];
    if (this.canW <= 0 || this.canH <= 0) {
      return;
    }
    const px = p.x;
    const py = p.y;
    const x0 = this.cropL * this.canW;
    const x1 = this.cropR * this.canW;
    const y0 = this.cropT * this.canH;
    const y1 = this.cropB * this.canH;
    const T = 30;
    if (e.type === TouchType.Down) {
      if (Math.abs(px - x0) < T && Math.abs(py - y0) < T) {
        this.cropMode = 'lt';
      } else if (Math.abs(px - x1) < T && Math.abs(py - y0) < T) {
        this.cropMode = 'rt';
      } else if (Math.abs(px - x0) < T && Math.abs(py - y1) < T) {
        this.cropMode = 'lb';
      } else if (Math.abs(px - x1) < T && Math.abs(py - y1) < T) {
        this.cropMode = 'rb';
      } else if (Math.abs(px - x0) < T) {
        this.cropMode = 'l';
      } else if (Math.abs(px - x1) < T) {
        this.cropMode = 'r';
      } else if (Math.abs(py - y0) < T) {
        this.cropMode = 't';
      } else if (Math.abs(py - y1) < T) {
        this.cropMode = 'b';
      } else if (px > x0 && px < x1 && py > y0 && py < y1) {
        this.cropMode = 'move';
      } else {
        this.cropMode = '';
      }
      this.lastGx = px;
      this.lastGy = py;
      if (this.cropMode.length > 0) {
        this.undoStack.push('crop');
        this.cropUndo.push([this.cropL, this.cropT, this.cropR, this.cropB]);
        this.undoCount = this.undoStack.length;
      }
    } else if (e.type === TouchType.Move && this.cropMode.length > 0) {
      const dx = (px - this.lastGx) / this.canW;
      const dy = (py - this.lastGy) / this.canH;
      this.lastGx = px;
      this.lastGy = py;
      this.applyCropDelta(dx, dy);
      this.cropTouched = true;
      this.redraw();
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      this.cropMode = '';
      HapticService.tap();
    }
  }

  private applyCropDelta(dx: number, dy: number): void {
    const min = 0.08;
    const mode = this.cropMode;
    if (mode === 'move') {
      const w = this.cropR - this.cropL;
      const h = this.cropB - this.cropT;
      const nl = Math.min(1 - w, Math.max(0, this.cropL + dx));
      const nt = Math.min(1 - h, Math.max(0, this.cropT + dy));
      this.cropL = nl;
      this.cropT = nt;
      this.cropR = nl + w;
      this.cropB = nt + h;
      return;
    }
    if (mode.indexOf('l') >= 0) {
      this.cropL = Math.max(0, Math.min(this.cropR - min, this.cropL + dx));
    }
    if (mode.indexOf('r') >= 0) {
      this.cropR = Math.min(1, Math.max(this.cropL + min, this.cropR + dx));
    }
    if (mode.indexOf('t') >= 0) {
      this.cropT = Math.max(0, Math.min(this.cropB - min, this.cropT + dy));
    }
    if (mode.indexOf('b') >= 0) {
      this.cropB = Math.min(1, Math.max(this.cropT + min, this.cropB + dy));
    }
  }

  private moveHandle(handle: string, dx: number, dy: number): void {
    if (this.canW <= 0 || this.canH <= 0) {
      return;
    }
    const kx = dx / this.canW;
    const ky = dy / this.canH;
    const min = 0.12;
    if (handle === 'move') {
      const w = this.cropR - this.cropL;
      const h = this.cropB - this.cropT;
      const nl = Math.min(1 - w, Math.max(0, this.cropL + kx));
      const nt = Math.min(1 - h, Math.max(0, this.cropT + ky));
      this.cropL = nl;
      this.cropT = nt;
      this.cropR = nl + w;
      this.cropB = nt + h;
      return;
    }
    if (handle.indexOf('l') >= 0) {
      this.cropL = Math.max(0, Math.min(this.cropR - min, this.cropL + kx));
    }
    if (handle.indexOf('r') >= 0) {
      this.cropR = Math.min(1, Math.max(this.cropL + min, this.cropR + kx));
    }
    if (handle.indexOf('t') >= 0) {
      this.cropT = Math.max(0, Math.min(this.cropB - min, this.cropT + ky));
    }
    if (handle.indexOf('b') >= 0) {
      this.cropB = Math.min(1, Math.max(this.cropT + min, this.cropB + ky));
    }
  }

  private undo(): void {
    const last = this.undoStack.pop();
    if (last === undefined) {
      return;
    }
    if (last === 'rotate') {
      const prev = this.rotationUndo.pop();
      if (prev !== undefined) {
        this.rotation = prev;
        this.cropTouched = false;
        this.relayout();
      }
    } else if (last === 'crop') {
      const snap = this.cropUndo.pop();
      if (snap !== undefined) {
        this.cropL = snap[0];
        this.cropT = snap[1];
        this.cropR = snap[2];
        this.cropB = snap[3];
      }
    } else {
      this.strokes.pop();
    }
    this.undoCount = this.undoStack.length;
    this.current = [];
    this.redraw();
    HapticService.tap();
  }

  private async save(): Promise<void> {
    if (this.pix === null || this.saving) {
      return;
    }
    this.saving = true;
    try {
      const cx0 = this.cropL * this.canW;
      const cy0 = this.cropT * this.canH;
      const cw = (this.cropR - this.cropL) * this.canW;
      const ch = (this.cropB - this.cropT) * this.canH;
      const rw = this.rotW();
      const rh = this.rotH();
      const scale = this.drawW > 0 ? rw / this.drawW : 1;
      const sx = (cx0 - this.drawX) * scale;
      const sy = (cy0 - this.drawY) * scale;
      const sw = cw * scale;
      const sh = ch * scale;
      const maxEdge = Math.max(sw, sh);
      const outK = maxEdge > 1600 ? 1600 / maxEdge : 1;
      const outW = Math.max(1, Math.round(sw * outK));
      const outH = Math.max(1, Math.round(sh * outK));
      const off = new OffscreenCanvas(outW, outH);
      const octx = off.getContext('2d');
      octx.save();
      octx.scale(outW / Math.max(1, sw), outH / Math.max(1, sh));
      octx.translate(-Math.max(0, sx), -Math.max(0, sy));
      octx.translate(rw / 2, rh / 2);
      octx.rotate(this.rotation * Math.PI / 180);
      const baseW = this.rotation % 180 === 0 ? rw : rh;
      const baseH = this.rotation % 180 === 0 ? rh : rw;
      octx.drawImage(this.pix, -baseW / 2, -baseH / 2, baseW, baseH);
      octx.restore();
      const sxK = outW / cw;
      const syK = outH / ch;
      octx.lineCap = 'round';
      octx.lineJoin = 'round';
      octx.strokeStyle = '#FF3B30';
      octx.lineWidth = Math.max(2, 4 * sxK);
      const replay = (pts: number[]): void => {
        if (pts.length < 4) {
          return;
        }
        octx.beginPath();
        octx.moveTo((pts[0] - cx0) * sxK, (pts[1] - cy0) * syK);
        for (let i = 2; i + 1 < pts.length; i += 2) {
          octx.lineTo((pts[i] - cx0) * sxK, (pts[i + 1] - cy0) * syK);
        }
        octx.stroke();
      };
      for (const s of this.strokes) {
        replay(s);
      }
      const dataUrl = octx.toDataURL('image/jpeg', 0.92);
      const comma = dataUrl.indexOf(',');
      const b64 = comma >= 0 ? dataUrl.substring(comma + 1) : dataUrl;
      const helper = new util.Base64Helper();
      const bytes = helper.decodeSync(b64);
      const context = getContext(this) as common.UIAbilityContext;
      const path = `${context.cacheDir}/edited_${Date.now()}.jpg`;
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
      fs.writeSync(file.fd, bytes.buffer as ArrayBuffer);
      fs.closeSync(file);
      console.info(`知星轨 图片编辑完成 尺寸=${outW}x${outH} 路径=${path}`);
      HapticService.tap();
      // 坑：保存成功不复位 saving（编辑页即将被卸载），复位会让用户再点一次导入两张一样的图
      this.onDone(path);
    } catch (e) {
      console.error(`知星轨 图片编辑导出失败: ${JSON.stringify(e)}`);
      this.saving = false;
    }
  }

  build() {
    Column() {
      Row() {
        Text('取消')
          .fontSize(15)
          .fontColor(Colors.textPrimary())
          .padding({ left: 18, right: 12, top: 10, bottom: 10 })
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            // 坑：取消始终可用，否则保存后 saving 不复位会把用户锁死在编辑页
            this.onCancel();
          })
        Text('编辑图片')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor(Colors.textPrimary())
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Text(this.saving ? '保存中…' : '完成')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(Colors.brand())
          .padding({ left: 12, right: 18, top: 10, bottom: 10 })
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            this.save();
          })
      }
      .width('100%')
      .padding({ top: this.statusBarH + 6 })

      Stack({ alignContent: Alignment.BottomEnd }) {
        Canvas(this.ctx)
          .id('imageEditorCanvas')
          .width('100%')
          .height('100%')
          .onReady(() => {
            this.canW = this.ctx.width;
            this.canH = this.ctx.height;
            console.info(`知星轨 编辑器画布就绪 ${this.canW}x${this.canH}`);
            this.relayout();
            this.rev++;
          })
          .onTouch((e: TouchEvent) => {
            this.onCanvasTouch(e);
          })
        Stack() {
          SymbolGlyph($r('sys.symbol.rotate_left'))
            .fontSize(20)
            .fontColor([Colors.textPrimary()])
        }
        .id('editorRotate')
        .width(44)
        .height(44)
        .borderRadius(22)
        .backgroundColor(Colors.glassChip())
        .backgroundBlurStyle(Colors.glassBlurThin(), {
          colorMode: Colors.glassColorMode(),
          adaptiveColor: AdaptiveColor.DEFAULT
        })
        .border({ width: 0.6, color: Colors.floatEdge() })
        .shadow({ radius: 12, color: Colors.glassShadow(), offsetY: 2 })
        .margin({ right: 16, bottom: 16 })
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.undoStack.push('rotate');
          this.rotationUndo.push(this.rotation);
          this.undoCount = this.undoStack.length;
          this.rotation = (this.rotation + 90) % 360;
          this.cropTouched = false;
          this.relayout();
          HapticService.tap();
        })
      }
      .width('100%')
      .layoutWeight(1)
      .backgroundColor('#000000')

      Row({ space: 28 }) {
        Column({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.square_and_pencil'))
            .fontSize(21)
            .fontColor([this.tool === 'pen' ? Colors.brand() : Colors.textSecondary()])
          Text('笔')
            .fontSize(11)
            .fontColor(this.tool === 'pen' ? Colors.brand() : Colors.textSecondary())
        }
        .id('editorToolPen')
        .onClick(() => {
          this.tool = 'pen';
          this.redraw();
          HapticService.tap();
        })

        Column({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.crop'))
            .fontSize(21)
            .fontColor([this.tool === 'crop' ? Colors.brand() : Colors.textSecondary()])
          Text('裁切')
            .fontSize(11)
            .fontColor(this.tool === 'crop' ? Colors.brand() : Colors.textSecondary())
        }
        .id('editorToolCrop')
        .onClick(() => {
          this.tool = 'crop';
          this.redraw();
          HapticService.tap();
        })

        Column({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.undo'))
            .fontSize(21)
            .fontColor([this.undoCount > 0 ? Colors.textPrimary() : Colors.placeholder()])
          Text('撤销')
            .fontSize(11)
            .fontColor(this.undoCount > 0 ? Colors.textPrimary() : Colors.placeholder())
        }
        .id('editorToolUndo')
        .opacity(this.undoCount > 0 ? 1 : 0.5)
        .onClick(() => {
          this.undo();
        })
      }
      .width('100%')
      .height(64)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(Colors.cardBg())
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Colors.bg())
  }
}
