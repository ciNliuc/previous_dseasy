import { AnimatorResult } from '@kit.ArkUI';
import { Colors } from '../common/Theme';

// ToolIcon：输入栏、加号菜单与布局预览共用的原子和地球图标。动画只重绘局部画布。
export enum ToolGlyph {
  Atom, Globe
}

@Component
export struct ToolIcon {
  @Prop glyph: ToolGlyph = ToolGlyph.Atom;
  @Prop @Watch('play') active: boolean = false;
  @Prop @Watch('paint') iconSize: number = 16;
  @StorageProp('isDark') @Watch('paint') dark: boolean = false;
  @StorageProp('uiScale') @Watch('paint') uiScale: number = 1;
  animateOnMount: boolean = false;
  onSettled: () => void = () => {};
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private motion: AnimatorResult | undefined = undefined;
  private ready: boolean = false;
  private phase: number = 0;

  aboutToDisappear(): void {
    this.ready = false;
    this.stop();
  }

  private stop(): void {
    const previous = this.motion;
    this.motion = undefined;
    previous?.cancel();
  }

  private play(): void {
    if (!this.ready) {
      return;
    }
    this.stop();
    // 中途反向从当前帧往回走。两个端点的轮廓完全相同，静止时可直接切到另一端。
    if (this.phase === 0 || this.phase === 1) {
      this.phase = this.active ? 0 : 1;
    }
    const end = this.active ? 1 : 0;
    const duration = this.glyph === ToolGlyph.Atom ? 480 : 520;
    const motion = this.getUIContext().createAnimator({
      duration: Math.max(1, Math.round(duration * Math.abs(end - this.phase))),
      easing: 'linear', delay: 0, fill: 'forwards', direction: 'normal',
      iterations: 1, begin: this.phase, end: end
    });
    this.motion = motion;
    motion.onFrame = (phase: number) => {
      if (this.motion === motion) {
        this.phase = phase;
        this.paint();
      }
    };
    motion.onFinish = () => {
      if (this.motion !== motion) {
        return;
      }
      this.motion = undefined;
      this.phase = end;
      this.paint();
      this.onSettled();
    };
    this.paint();
    motion.play();
  }

  private orbit(angle: number, t: number): void {
    const pulse = Math.sin(Math.PI * Math.min(1, Math.max(0, t)));
    this.ctx.beginPath();
    this.ctx.ellipse(0, 0, 11.2, 5.25 - 2.6 * pulse * pulse, angle, 0, Math.PI * 2);
    this.ctx.stroke();
  }

  private atom(): void {
    this.orbit(Math.PI / 4, this.phase / 0.72);
    this.orbit(-Math.PI / 4, (this.phase - 0.28) / 0.72);
    this.ctx.beginPath();
    this.ctx.arc(0, 0, 1.65, 0, Math.PI * 2);
    this.ctx.fill();
  }

  private meridian(x: number): void {
    const c = this.ctx;
    c.beginPath();
    c.moveTo(0, -9.5);
    c.bezierCurveTo(0.5523 * x, -9.5, x, -5.25, x, 0);
    c.bezierCurveTo(x, 5.25, 0.5523 * x, 9.5, 0, 9.5);
    c.stroke();
  }

  private globe(): void {
    const c = this.ctx;
    c.beginPath();
    c.arc(0, 0, 9.5, 0, Math.PI * 2);
    c.moveTo(-9.5, 0);
    c.lineTo(9.5, 0);
    c.stroke();
    // 两侧经线在球缘交接，赤道和外圈始终固定。
    const t = this.phase;
    const p = t < 0.5 ? 4 * t * t * t : 1 - 4 * (1 - t) * (1 - t) * (1 - t);
    this.meridian(8 * p - 4);
    this.meridian(4 + 5.5 * p);
    this.meridian(-9.5 + 5.5 * p);
  }

  private visualSize(): number {
    return this.iconSize * (this.uiScale > 0 ? this.uiScale : 1);
  }

  private paint(): void {
    if (!this.ready) {
      return;
    }
    const c = this.ctx;
    const size = this.visualSize();
    c.clearRect(0, 0, size, size);
    c.save();
    c.translate(size / 2, size / 2);
    c.scale(size / 24, size / 24);
    c.lineWidth = 2;
    c.strokeStyle = this.active ? Colors.brand() : Colors.textPrimary();
    c.fillStyle = c.strokeStyle;
    if (this.glyph === ToolGlyph.Atom) {
      this.atom();
    } else {
      this.globe();
    }
    c.restore();
  }

  build() {
    Canvas(this.ctx)
      .width(this.visualSize()).height(this.visualSize())
      .onReady(() => {
        const start = !this.ready && this.animateOnMount;
        this.ready = true;
        if (start) {
          this.play();
        } else {
          this.paint();
        }
      })
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no')
  }
}
