// ModernGlass：两套布局共用的玻璃材质库——实时背景采样（lensEdge/lensCenter/frost）、描边阴影、GlassFinish 高光与 EdgeMist 雾层参数。
import { Colors } from '../common/Theme';

export class ModernGlass {
  static readonly edgeWidth: number = 0.8;

  static canvas(): string {
    return Colors.isDark() ? '#15171B' : Colors.chatCanvas();
  }

  // 白边内的窄带直接采样下层。尽量保留局部明暗，平坦背景上不额外画暗线。
  static lensEdge(adaptiveColor: AdaptiveColor = AdaptiveColor.AVERAGE): BackgroundEffectOptions {
    return {
      radius: 6.4, saturation: 1.18, brightness: 1,
      color: Colors.isDark() ? '#162A2E38' : '#0DF5F7FB', adaptiveColor: adaptiveColor
    };
  }

  // 中心二次扩散，降低图标下方的文字对比度。在均匀底色上与外圈颜色接近。
  static lensCenter(active: boolean = false): BackgroundEffectOptions {
    const dark = Colors.isDark();
    return {
      radius: 9, saturation: 1.1, brightness: 1,
      color: active ? (dark ? '#64304998' : '#293F70F8') : (dark ? '#8F24272E' : '#69F1F3F6'),
      adaptiveColor: AdaptiveColor.DEFAULT
    };
  }

  static frost(panel: boolean = false): BackgroundEffectOptions {
    const dark = Colors.isDark();
    return {
      radius: panel ? 23 : 17, saturation: dark ? 1.12 : 1.24, brightness: 1,
      color: panel ? (dark ? '#93252932' : '#85F6F7FA') : (dark ? '#8B21242C' : '#79F3F5F8'),
      adaptiveColor: AdaptiveColor.DEFAULT
    };
  }

  static rim(): BorderOptions {
    return { width: ModernGlass.edgeWidth, color: Colors.isDark() ? '#76FFFFFF' : '#FCFFFFFF' };
  }

  static shadow(panel: boolean = false): ShadowOptions {
    return {
      radius: panel ? 32 : 21, offsetY: panel ? 8 : 5,
      color: Colors.isDark() ? '#52000000' : (panel ? '#23202B3D' : '#12232D40')
    };
  }

  static disc(): string {
    return Colors.isDark() ? '#10FFFFFF' : '#0641516A';
  }

}

// 坑：必须是真实子节点（background(builder) 会栅格化内容，滚动时不能透出采样）；绝对定位，不影响图标居中/文字尺寸/点击区域。
@Builder
export function lensCore(radius: number, active: boolean = false) {
  Stack() {
    Row()
      .width('100%').height('100%').borderRadius(radius - 2.1 - ModernGlass.edgeWidth)
      .backgroundEffect(ModernGlass.lensCenter(active))
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
  }
  .position({ x: ModernGlass.edgeWidth, y: ModernGlass.edgeWidth })
  .width('100%').height('100%').padding(2.1)
  .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
}

/** 用于实色发送键、相机、看图控件的轻高光。聊天界面的透光由实时背景采样完成。 */
@Component
export struct GlassFinish {
  @Prop radius: number = 20;
  @StorageProp('isDark') @Watch('paint') dark: boolean = false;
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private lensPath(w: number, h: number, inset: number): void {
    const c = this.ctx;
    const r = Math.max(0, Math.min(w / 2, h / 2, this.radius) - inset);
    const right = w - inset;
    const bottom = h - inset;
    c.beginPath();
    c.moveTo(inset + r, inset);
    c.arcTo(right, inset, right, bottom, r);
    c.arcTo(right, bottom, inset, bottom, r);
    c.arcTo(inset, bottom, inset, inset, r);
    c.arcTo(inset, inset, right, inset, r);
    c.closePath();
  }

  private paint(): void {
    const c = this.ctx;
    const w = c.width;
    const h = c.height;
    if (w < 6 || h < 6) {
      return;
    }
    c.clearRect(0, 0, w, h);
    const light = c.createLinearGradient(0, 0, 0, h);
    light.addColorStop(0, this.dark ? '#23FFFFFF' : '#7AFFFFFF');
    light.addColorStop(0.34, this.dark ? '#08FFFFFF' : '#16FFFFFF');
    light.addColorStop(0.74, '#00FFFFFF');
    light.addColorStop(1, this.dark ? '#11FFFFFF' : '#3DFFFFFF');
    this.lensPath(w, h, 0);
    c.fillStyle = light;
    c.fill();
    const bevel = c.createLinearGradient(0, 0, Math.min(w, h) * 0.32, h);
    bevel.addColorStop(0, this.dark ? '#55FFFFFF' : '#E6FFFFFF');
    bevel.addColorStop(0.46, this.dark ? '#15FFFFFF' : '#44FFFFFF');
    bevel.addColorStop(0.82, this.dark ? '#4D000000' : '#23263246');
    bevel.addColorStop(1, this.dark ? '#27FFFFFF' : '#ACFFFFFF');
    c.strokeStyle = bevel;
    this.lensPath(w, h, 0.55);
    c.lineWidth = 1.1;
    c.stroke();
  }

  build() {
    Canvas(this.ctx).width('100%').height('100%')
      .onReady(() => this.paint())
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no')
  }
}

@Builder
export function glassFinish(enabled: boolean, radius: number) {
  if (enabled) {
    GlassFinish({ radius: radius })
  }
}

@Component
export struct EdgeMist {
  @Prop top: boolean = false;
  @Prop @Watch('paint') canvasColor: string = ModernGlass.canvas();
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private maskCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private paintMask(): void {
    const c = this.maskCtx;
    const fade = c.createLinearGradient(0, this.top ? 0 : c.height, 0, this.top ? c.height : 0);
    fade.addColorStop(0, '#FFFFFFFF');
    fade.addColorStop(0.54, '#FFFFFFFF');
    fade.addColorStop(0.78, '#ACFFFFFF');
    fade.addColorStop(1, '#00FFFFFF');
    c.fillStyle = fade;
    c.fillRect(0, 0, c.width, c.height);
  }

  private paint(): void {
    const c = this.ctx;
    if (c.width <= 0 || c.height <= 0) {
      return;
    }
    c.clearRect(0, 0, c.width, c.height);
    const color = this.canvasColor.slice(1);
    const fill = c.createLinearGradient(0, this.top ? 0 : c.height, 0, this.top ? c.height : 0);
    fill.addColorStop(0, '#DA' + color);
    fill.addColorStop(0.34, this.top ? '#84' + color : '#A0' + color);
    fill.addColorStop(0.68, this.top ? '#32' + color : '#48' + color);
    fill.addColorStop(1, '#00' + color);
    c.fillStyle = fill;
    c.fillRect(0, 0, c.width, c.height);
  }

  build() {
    // 限定背景采样和透明度蒙版的范围，正文不再参加整屏渐变滤镜。
    Stack() {
      Row().width('100%').height('100%').backdropBlur(18)
      Canvas(this.maskCtx).width('100%').height('100%').onReady(() => this.paintMask())
        .blendMode(BlendMode.DST_IN)
      Canvas(this.ctx).width('100%').height('100%').onReady(() => this.paint())
    }
    .width('100%').height('100%')
    .blendMode(BlendMode.SRC_OVER, BlendApplyType.OFFSCREEN)
    .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
  }
}
