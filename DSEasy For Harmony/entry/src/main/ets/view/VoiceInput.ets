// 语音入口、录音条和长按遮罩共用一份麦克风采样。波形只刷新自己的 Canvas。
import { Colors } from '../common/Theme';
import { SpeechService } from '../service/SpeechService';
import { L } from '../common/Localize';

@Component
export struct AudioGlyph {
  @Prop modern: boolean = false;
  @Prop diameter: number = 24;
  @Prop maxSize: number = 0;
  @StorageProp('uiScale') uiScale: number = 1;

  private glyphSize(): number {
    const scaled = this.diameter * (this.uiScale > 0 ? this.uiScale : 1);
    return this.maxSize > 0 ? Math.min(scaled, this.maxSize) : scaled;
  }

  build() {
    Row({ space: this.glyphSize() * 0.065 }) {
      ForEach([0.16, 0.43, 0.61, 0.34, 0.16], (h: number) => {
        Row().width(this.glyphSize() * 0.065).height(this.glyphSize() * h).borderRadius(2)
          .backgroundColor(this.modern ? Color.White : Colors.textPrimary())
      }, (h: number, i: number) => i.toString())
    }
    .width(this.glyphSize()).height(this.glyphSize()).borderRadius(this.glyphSize() / 2)
    .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
    .backgroundColor(this.modern ? Colors.brand() : Color.Transparent)
    .border({ width: this.modern ? 0 : 1.5 * (this.uiScale > 0 ? this.uiScale : 1), color: Colors.textPrimary() })
    .hitTestBehavior(HitTestMode.None)
  }
}

@Component
export struct VoiceWave {
  @Prop hold: boolean = false;
  @Prop @Watch('sync') waiting: boolean = false;
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private samples: number[] = [];
  private timer: number = -1;
  private lastAt: number = 0;
  private peak: number = 0;
  private ready: boolean = false;

  private sync(): void {
    if (!this.ready) {
      return;
    }
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    this.paint();
    if (!this.waiting) {
      this.timer = setInterval(() => this.paint(), 32);
    }
  }

  aboutToDisappear(): void {
    this.ready = false;
    clearInterval(this.timer);
    this.timer = -1;
  }

  private paint(): void {
    const c = this.ctx;
    const width = c.width;
    const mid = c.height / 2;
    const gap = this.hold ? 4.6 : 4.4;
    const n = Math.floor(width / gap);
    const now = Date.now();
    this.peak = Math.max(this.peak, SpeechService.inputLevel);
    if (!this.waiting && SpeechService.isListening && now - this.lastAt >= 76) {
      this.samples.push(this.peak);
      if (this.samples.length > n + 2) {
        this.samples.shift();
      }
      this.lastAt = now;
      this.peak = 0;
    }
    const shift = Math.min(1, (now - this.lastAt) / 76);
    c.clearRect(0, 0, width, c.height);
    c.lineCap = 'round';
    c.lineWidth = this.hold ? 1.55 : 2;
    c.strokeStyle = this.hold ? '#FFFFFF' : (Colors.isDark() ? '#E0E2E6' : '#696D73');
    for (let i = 0; i < n; i++) {
      const offset = this.hold ? i - Math.floor(n / 2) : n - i - 1;
      const index = this.samples.length - 1 - Math.abs(offset);
      const level = index < 0 ? 0 : this.samples[index];
      const amp = (this.hold ? 1.2 : 0.04) + level * (this.hold ? 12 : 10);
      const x = this.hold ? (i + 0.5) * gap : width - (offset + 0.5 + shift) * gap;
      c.globalAlpha = this.hold ? Math.min(1, (i + 1) / 9, (n - i) / 9) : (index < 0 ? 0.32 : 0.88);
      c.beginPath();
      c.moveTo(x, mid - amp);
      c.lineTo(x, mid + amp);
      c.stroke();
    }
  }

  build() {
    Canvas(this.ctx)
      .id(this.hold ? 'voiceHoldWave' : 'voiceInlineWave')
      .width('100%').height(34)
      .onReady(() => {
        this.ready = true;
        this.sync();
      })
      .hitTestBehavior(HitTestMode.None)
  }
}

@Component
export struct HoldVoiceOverlay {
  @Prop @Watch('paint') cancel: boolean = false;
  @Prop waiting: boolean = false;
  @Prop navBar: number = 0;
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private paint(): void {
    const c = this.ctx;
    const w = c.width;
    const h = c.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    c.clearRect(0, 0, w, h);
    const base = c.createLinearGradient(0, 0, 0, h);
    base.addColorStop(0, Colors.bgAlpha(0));
    base.addColorStop(0.38, Colors.bg());
    base.addColorStop(1, Colors.bg());
    c.fillStyle = base;
    c.fillRect(0, 0, w, h);
    c.save();
    c.scale(w, h);
    const blue = c.createRadialGradient(0.5, 1.05, 0.12, 0.5, 1.05, 0.96);
    blue.addColorStop(0, this.cancel ? '#EC5660' : '#609EFC');
    blue.addColorStop(0.46, this.cancel ? '#F37780' : '#76AEFF');
    blue.addColorStop(0.75, this.cancel ? '#85F58086' : '#8589B9FF');
    blue.addColorStop(1, this.cancel ? '#00F58086' : '#0089B9FF');
    c.fillStyle = blue;
    c.fillRect(0, 0, 1, 1);
    c.restore();
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Canvas(this.ctx).width('100%').height('100%').onReady(() => this.paint())
      Column({ space: 28 }) {
        Text(L(this.waiting ? '识别中…' : (this.cancel ? '松开取消' : '松手发送，上滑取消')))
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor(Color.White)
          .textShadow({ radius: 5, color: '#401B4F93', offsetY: 1 })
        VoiceWave({ hold: true, waiting: this.waiting })
      }
      .width('58%').margin({ bottom: 48 + this.navBar })
    }
    .id('holdVoiceOverlay').width('100%').height(224 + this.navBar)
    .hitTestBehavior(HitTestMode.None)
    .transition(TransitionEffect.opacity(0).combine(TransitionEffect.translate({ y: 32 }))
      .animation({ duration: 190, curve: Curve.EaseOut }))
  }
}
