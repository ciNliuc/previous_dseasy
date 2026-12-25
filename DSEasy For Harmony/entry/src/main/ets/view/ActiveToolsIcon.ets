import { AnimatorResult } from '@kit.ArkUI';
import { Colors } from '../common/Theme';
import { Store } from '../service/Store';
import { Constants } from '../common/Constants';

// 双开时主体与后置图标的水平间距（可按版本调整）。
const ACTIVE_FRONT_SHIFT: number = 0;
const ACTIVE_BACK_DX: number = 6;

// ActiveToolsIcon：崭新布局输入栏里的深度思考/智能搜索激活标记。
// 单开时居中显示；双开时两枚图标同尺寸、同一高度，后开启的一枚为主体完整显示，
// 先开启的一枚沿水平方向错开并退到后面，被主体周围的羽化遮罩遮住大部分。
@Component
export struct ActiveToolsIcon {
  @Prop @Watch('onThinking') thinking: boolean = false;
  @Prop @Watch('onSearch') webSearch: boolean = false;
  animateOnMount: boolean = false;
  @StorageProp('isDark') @Watch('paint') dark: boolean = false;
  @StorageProp('uiScale') @Watch('paint') uiScale: number = 1;

  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private ready: boolean = false;
  private atomPhase: number = 0;
  private globePhase: number = 0;
  private atomMotion: AnimatorResult | undefined = undefined;
  private globeMotion: AnimatorResult | undefined = undefined;
  private backMotion: AnimatorResult | undefined = undefined;
  // 双开时：true 表示深度思考在前（主体）；false 表示智能搜索在前。
  // 按“后开启的那枚在前面”更新。
  private frontAtom: boolean = true;
  // 1 表示后面的图标已被遮罩遮住大部分；0 表示刚出现、尚未后退。
  private backStep: number = 1;
  private prevThinking: boolean = false;
  private prevSearch: boolean = false;

  aboutToDisappear(): void {
    this.ready = false;
    this.stopAtom();
    this.stopGlobe();
    this.stopBack();
  }

  private stopAtom(): void {
    const previous = this.atomMotion;
    this.atomMotion = undefined;
    previous?.cancel();
  }

  private stopGlobe(): void {
    const previous = this.globeMotion;
    this.globeMotion = undefined;
    previous?.cancel();
  }

  private stopBack(): void {
    const previous = this.backMotion;
    this.backMotion = undefined;
    previous?.cancel();
  }

  private animateAtom(delay: number, restart: boolean): void {
    if (!this.ready || !this.thinking) {
      return;
    }
    this.stopAtom();
    if (restart) {
      this.atomPhase = 0;
    }
    if (this.atomPhase === 1) {
      this.paint();
      return;
    }
    const start = this.atomPhase;
    const motion = this.getUIContext().createAnimator({
      duration: Math.max(1, Math.round(480 * (1 - start))),
      easing: 'linear', delay: delay, fill: 'forwards', direction: 'normal',
      iterations: 1, begin: start, end: 1
    });
    this.atomMotion = motion;
    motion.onFrame = (phase: number) => {
      if (this.atomMotion === motion) {
        this.atomPhase = phase;
        this.paint();
      }
    };
    motion.onFinish = () => {
      if (this.atomMotion !== motion) {
        return;
      }
      this.atomMotion = undefined;
      this.atomPhase = 1;
      this.paint();
    };
    this.paint();
    motion.play();
  }

  private animateGlobe(delay: number, restart: boolean): void {
    if (!this.ready || !this.webSearch) {
      return;
    }
    this.stopGlobe();
    if (restart) {
      this.globePhase = 0;
    }
    if (this.globePhase === 1) {
      this.paint();
      return;
    }
    const start = this.globePhase;
    const motion = this.getUIContext().createAnimator({
      duration: Math.max(1, Math.round(520 * (1 - start))),
      easing: 'linear', delay: delay, fill: 'forwards', direction: 'normal',
      iterations: 1, begin: start, end: 1
    });
    this.globeMotion = motion;
    motion.onFrame = (phase: number) => {
      if (this.globeMotion === motion) {
        this.globePhase = phase;
        this.paint();
      }
    };
    motion.onFinish = () => {
      if (this.globeMotion !== motion) {
        return;
      }
      this.globeMotion = undefined;
      this.globePhase = 1;
      this.paint();
    };
    this.paint();
    motion.play();
  }

  private startBackStep(): void {
    this.stopBack();
    this.backStep = 0;
    this.paint();
    const motion = this.getUIContext().createAnimator({
      duration: 260, easing: 'ease-out', delay: 0, fill: 'forwards', direction: 'normal',
      iterations: 1, begin: 0, end: 1
    });
    this.backMotion = motion;
    motion.onFrame = (step: number) => {
      if (this.backMotion === motion) {
        this.backStep = step;
        this.paint();
      }
    };
    motion.onFinish = () => {
      if (this.backMotion !== motion) {
        return;
      }
      this.backMotion = undefined;
      this.backStep = 1;
      this.paint();
    };
    motion.play();
  }

  private onThinking(): void {
    const was = this.prevThinking;
    this.prevThinking = this.thinking;
    if (!this.ready) {
      return;
    }
    if (this.thinking && !was) {
      if (this.webSearch) {
        // 智能搜索原来就在，新开的深度思考成为前面的主体；智能搜索先退到后面。
        this.frontAtom = true;
        this.stopGlobe();
        this.globePhase = 1;
        this.startBackStep();
        this.animateAtom(240, true);
      } else {
        this.frontAtom = true;
        this.animateAtom(0, false);
      }
      return;
    }
    if (!this.thinking && was) {
      this.stopAtom();
      this.atomPhase = 0;
      if (this.webSearch) {
        this.frontAtom = false;
      }
      this.stopBack();
      this.backStep = 1;
      this.paint();
    }
  }

  private onSearch(): void {
    const was = this.prevSearch;
    this.prevSearch = this.webSearch;
    if (!this.ready) {
      return;
    }
    if (this.webSearch && !was) {
      if (this.thinking) {
        // 深度思考原来就在，新开的智能搜索成为前面的主体；深度思考先退到后面。
        this.frontAtom = false;
        this.stopAtom();
        this.atomPhase = 1;
        this.startBackStep();
        this.animateGlobe(240, true);
      } else {
        this.frontAtom = false;
        this.animateGlobe(0, false);
      }
      return;
    }
    if (!this.webSearch && was) {
      this.stopGlobe();
      this.globePhase = 0;
      if (this.thinking) {
        this.frontAtom = true;
      }
      this.stopBack();
      this.backStep = 1;
      this.paint();
    }
  }

  private orbit(angle: number): void {
    const pulse = Math.sin(Math.PI * Math.min(1, Math.max(0, this.atomPhase / 0.72)));
    this.ctx.beginPath();
    this.ctx.ellipse(0, 0, 11.2, 5.25 - 2.6 * pulse * pulse, angle, 0, Math.PI * 2);
    this.ctx.stroke();
  }

  private atom(): void {
    this.orbit(Math.PI / 4);
    this.orbit(-Math.PI / 4);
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
    const t = this.globePhase;
    const p = t < 0.5 ? 4 * t * t * t : 1 - 4 * (1 - t) * (1 - t) * (1 - t);
    this.meridian(8 * p - 4);
    this.meridian(4 + 5.5 * p);
    this.meridian(-9.5 + 5.5 * p);
  }

  private drawAtom(cx: number, cy: number, size: number): void {
    const c = this.ctx;
    c.save();
    c.translate(cx, cy);
    c.scale(size / 24, size / 24);
    c.lineCap = 'round';
    c.lineWidth = 2;
    c.strokeStyle = Colors.brand();
    c.fillStyle = Colors.brand();
    this.atom();
    c.restore();
  }

  private drawGlobe(cx: number, cy: number, size: number): void {
    const c = this.ctx;
    c.save();
    c.translate(cx, cy);
    c.scale(size / 24, size / 24);
    c.lineCap = 'round';
    c.lineWidth = 2;
    c.strokeStyle = Colors.brand();
    c.fillStyle = Colors.brand();
    this.globe();
    c.restore();
  }

  private glyphScale(): number {
    return this.uiScale > 0 ? this.uiScale : 1;
  }

  // 只遮后面那枚：以主体中心为圆心，从内向外羽化擦除；主体最后完整绘制。
  // 后开主体时 backStep 从 0 拉到 1，先开的图标向右退开并逐步被遮住大部分。
  private clearBackHalo(): void {
    if (this.backStep <= 0.001) {
      return;
    }
    const c = this.ctx;
    const s = this.glyphScale();
    const inner = 9.5 * s * this.backStep;
    const outer = 12.5 * s * this.backStep;
    const frontX = 22 - ACTIVE_FRONT_SHIFT;
    const grad = c.createRadialGradient(frontX, 22, inner, frontX, 22, outer);
    grad.addColorStop(0, 'rgba(0,0,0,1)');
    grad.addColorStop(0.25, 'rgba(0,0,0,0.84)');
    grad.addColorStop(0.5, 'rgba(0,0,0,0.5)');
    grad.addColorStop(0.75, 'rgba(0,0,0,0.16)');
    grad.addColorStop(1, 'rgba(0,0,0,0)');
    c.save();
    c.globalCompositeOperation = 'destination-out';
    c.fillStyle = grad;
    c.fillRect(0, 0, 44, 44);
    c.restore();
  }

  private paint(): void {
    if (!this.ready) {
      return;
    }
    const c = this.ctx;
    c.clearRect(0, 0, 44, 44);
    if (!this.thinking && !this.webSearch) {
      return;
    }
    if (this.thinking && this.webSearch) {
      // 两枚同尺寸、同一高度。先开的图标在右后方错位，主体在正中前层。
      const glyph = 24 * this.glyphScale();
      const frontX = 22 - ACTIVE_FRONT_SHIFT;
      const backX = 22 + ACTIVE_BACK_DX * this.backStep;
      if (this.frontAtom) {
        this.drawGlobe(backX, 22, glyph);
        this.clearBackHalo();
        this.drawAtom(frontX, 22, glyph);
      } else {
        this.drawAtom(backX, 22, glyph);
        this.clearBackHalo();
        this.drawGlobe(frontX, 22, glyph);
      }
      return;
    }
    if (this.thinking) {
      this.drawAtom(22, 22, 24 * this.glyphScale());
    } else {
      this.drawGlobe(22, 22, 24 * this.glyphScale());
    }
  }

  build() {
    Canvas(this.ctx)
      .width(44).height(44)
      .onReady(() => {
        this.ready = true;
        this.prevThinking = this.thinking;
        this.prevSearch = this.webSearch;
        this.backStep = 1;
        if (this.thinking && this.webSearch) {
          this.frontAtom = Store.getString(Constants.KEY_TOOL_FRONT) !== 'globe';
          this.atomPhase = 1;
          this.globePhase = 1;
        } else if (this.thinking) {
          this.frontAtom = true;
          this.atomPhase = this.animateOnMount ? 0 : 1;
          this.globePhase = 0;
          if (this.animateOnMount) {
            this.animateAtom(0, false);
            return;
          }
        } else if (this.webSearch) {
          this.frontAtom = false;
          this.atomPhase = 0;
          this.globePhase = this.animateOnMount ? 0 : 1;
          if (this.animateOnMount) {
            this.animateGlobe(0, false);
            return;
          }
        }
        this.paint();
      })
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no')
  }
}
