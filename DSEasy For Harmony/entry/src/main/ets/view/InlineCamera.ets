import { ToolWave } from './ToolWave';
import { camera } from '@kit.CameraKit';
import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { ComposerCamera } from '../service/ComposerCamera';
import { Colors } from '../common/Theme';
import { L } from '../common/Localize';
import { HapticService } from '../service/HapticService';
import { display, window } from '@kit.ArkUI';
import { sensor } from '@kit.SensorServiceKit';
// InlineCamera：崭新布局的内嵌相机取景卡（先右后上展开，快门回图直接加入草稿）。
// 预览与拍照走 ComposerCamera；只在用时申请 CAMERA，切后台/退出释放。

@Component
export struct InlineCamera {
  @Prop frameWidth: number = 320;
  @Prop frameHeight: number = 426;
  @Link options: boolean;
  @Prop @Watch('closeRequested') closeTick: number = 0;
  @State private closing: boolean = false;
  private readonly acrossMs: number = 155;
  private readonly riseMs: number = 245;
  onExit: () => void = () => {};
  onPhoto: (path: string) => void = () => {};
  @State private wide: boolean = false;
  @State private tall: boolean = false;
  @State private showControls: boolean = false;
  @State private ready: boolean = false;
  @State private busy: boolean = false;
  @State private canFlash: boolean = false;
  @State private canFlip: boolean = false;
  @State private flashOn: boolean = false;
  @State private problem: string = '';
  /** 双指缩放时短暂显示的倍率提示（如 2.0x） */
  @State private zoomLabel: string = '';
  /** 相机按钮相对屏幕的旋转角：屏幕锁定/不跟手时用重力方向补上，按钮位置不动。 */
  @State private controlAngle: number = 0;
  private deviceDegree: number = -1;
  private gravityCallback: ((data: sensor.GravityResponse) => void) | null = null;
  private displayCallback: ((rotation: number) => void) | null = null;
  private gravityListening: boolean = false;
  private displayListening: boolean = false;
  private controlTimer: number = -1;
  private pendingControlAngle: number = 0;
  private cameraWindow: window.Window | null = null;
  private savedOrientation: window.Orientation = window.Orientation.UNSPECIFIED;
  private pinchStartZoom: number = 1;
  private zoomLabelTimer: number = -1;
  private controller: XComponentController = new XComponentController();
  private lens: ComposerCamera | null = null;
  private disposed: boolean = false;
  private sequence: Promise<void> = Promise.resolve();
  private timeout: number = -1;

  private stop(): void {
    if (this.disposed) {
      return;
    }
    this.disposed = true;
    this.restoreWindowOrientation();
    this.stopOrientation();
    clearTimeout(this.timeout);
    clearTimeout(this.zoomLabelTimer);
    this.zoomLabelTimer = -1;
    this.lens?.cancel();
    this.sequence = this.sequence.then(() => this.release());
  }

  aboutToAppear(): void {
    this.startOrientation();
    this.holdWindowOrientation();
  }

  aboutToDisappear(): void {
    this.restoreWindowOrientation();
    this.stopOrientation();
    this.stop();
  }

  // 页面和取景面锁在当前方向；仅拍照方向与相机图标跟随设备，退出恢复页面方向。
  private async holdWindowOrientation(): Promise<void> {
    if (this.cameraWindow !== null) {
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const win = await window.getLastWindow(ctx);
      if (this.disposed) {
        return;
      }
      this.cameraWindow = win;
      this.savedOrientation = win.getPreferredOrientation();
      await win.setPreferredOrientation(window.Orientation.LOCKED);
      console.info(`知星轨 内嵌相机 锁定页面方向 原=${this.savedOrientation}`);
    } catch (error) {
      console.warn(`知星轨 内嵌相机 锁定页面方向失败: ${(error as Error).message}`);
    }
  }

  private restoreWindowOrientation(): void {
    const win = this.cameraWindow;
    this.cameraWindow = null;
    if (!win) {
      return;
    }
    const saved = this.savedOrientation;
    win.setPreferredOrientation(saved).then(() => {
      console.info(`知星轨 内嵌相机 恢复页面方向 ${saved}`);
    }).catch((error: Error) => {
      console.warn(`知星轨 内嵌相机 恢复方向失败: ${error.message}`);
    });
  }

  // 系统旋转锁定时 display.rotation 不变，但相机仍要识别设备的真实持握方向。
  // 用重力方向算设备角度，拍照方向提交给 CameraKit，按钮则按“相对屏幕”的角度原地旋转。
  private startOrientation(): void {
    if (this.gravityListening || this.displayListening) {
      return;
    }
    try {
      this.gravityCallback = (data: sensor.GravityResponse) => {
        this.onGravity(data);
      };
      sensor.on(sensor.SensorId.GRAVITY, this.gravityCallback, { interval: 100000000 });
      this.gravityListening = true;
      console.info('知星轨 内嵌相机 重力方向监听已启动');
    } catch (error) {
      console.warn(`知星轨 内嵌相机 重力传感器不可用: ${(error as Error).message}`);
    }
    try {
      this.displayCallback = (rotation: number) => {
        this.onDisplayChange(rotation);
      };
      display.on('change', this.displayCallback);
      this.displayListening = true;
    } catch (error) {
      console.warn(`知星轨 内嵌相机 显示旋转监听失败: ${(error as Error).message}`);
    }
  }

  private stopOrientation(): void {
    if (this.controlTimer >= 0) {
      clearTimeout(this.controlTimer);
      this.controlTimer = -1;
    }
    const gravity = this.gravityCallback;
    if (this.gravityListening && gravity !== null) {
      try {
        sensor.off(sensor.SensorId.GRAVITY, gravity);
      } catch (_) {
      }
    }
    this.gravityListening = false;
    const shown = this.displayCallback;
    if (this.displayListening && shown !== null) {
      try {
        display.off('change', shown);
      } catch (_) {
      }
    }
    this.displayListening = false;
  }

  private onGravity(data: sensor.GravityResponse): void {
    if (this.disposed) {
      return;
    }
    const x = data.x;
    const y = data.y;
    const z = data.z;
    // 接近平放时重力主要在 Z 轴，不用它改方向，避免桌面场景误转。
    if ((x * x + y * y) * 3 < z * z) {
      return;
    }
    const sc = Math.round(Math.atan2(y, -x) * 180 / Math.PI);
    let degree = 90 - sc;
    degree = degree >= 0 ? degree % 360 : degree % 360 + 360;
    const first = this.deviceDegree < 0;
    this.deviceDegree = degree;
    if (first) {
      try {
        const screen = display.getDefaultDisplaySync().rotation * 90;
        console.info(`知星轨 内嵌相机 初始方向 设备=${Math.round(degree)} 屏幕=${screen}`);
      } catch (_) {
      }
    }
    this.refreshControlTarget();
  }

  private targetControlAngle(): number {
    let screen = 0;
    try {
      screen = display.getDefaultDisplaySync().rotation * 90;
    } catch (_) {
    }
    let relative = (screen - this.deviceDegree) % 360;
    if (relative < 0) {
      relative += 360;
    }
    return (Math.round(relative / 90) % 4) * 90;
  }

  // 稍等两个方向事件都到齐再转按钮，避免窗口旋转与传感器读数异步造成 90° 闪动。
  private refreshControlTarget(): void {
    if (this.deviceDegree < 0) {
      return;
    }
    const target = this.targetControlAngle();
    if (target === this.controlAngle) {
      if (this.controlTimer >= 0) {
        clearTimeout(this.controlTimer);
        this.controlTimer = -1;
      }
      return;
    }
    this.pendingControlAngle = target;
    if (this.controlTimer >= 0) {
      return;
    }
    this.controlTimer = setTimeout(() => {
      this.controlTimer = -1;
      if (this.disposed || this.pendingControlAngle === this.controlAngle) {
        return;
      }
      const screen = display.getDefaultDisplaySync().rotation * 90;
      this.controlAngle = this.pendingControlAngle;
      this.lens?.refreshPreviewRotation();
      console.info(`知星轨 内嵌相机 方向 设备=${Math.round(this.deviceDegree)} 屏幕=${screen} 按钮=${this.controlAngle}`);
    }, 350);
  }

  private onDisplayChange(rotation: number): void {
    if (this.disposed) {
      return;
    }
    this.lens?.refreshPreviewRotation();
    this.refreshControlTarget();
    console.info(`知星轨 内嵌相机 显示旋转变化 ${rotation}`);
  }

  private async release(): Promise<void> {
    const old = this.lens;
    this.lens = null;
    if (old) {
      await old.release();
    }
  }

  private start(front: boolean): void {
    this.ready = false;
    this.zoomLabel = '';
    this.pinchStartZoom = 1;
    this.problem = '';
    this.flashOn = false;
    this.canFlash = false;
    this.canFlip = false;
    this.sequence = this.sequence.then(() => this.connect(front));
  }

  private async connect(front: boolean): Promise<void> {
    await this.release();
    if (this.disposed) {
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const grant = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(ctx, ['ohos.permission.CAMERA']);
      if (this.disposed) {
        return;
      }
      if (grant.authResults[0] !== 0) {
        this.problem = '请在系统设置中允许相机访问';
        return;
      }
      const lens = new ComposerCamera();
      this.lens = lens;
      lens.onPhoto = (path: string) => {
        if (!this.disposed && !this.closing && lens === this.lens) {
          this.fold(path);
        }
      };
      lens.onFailure = () => {
        if (lens === this.lens) {
          this.failedCapture(this.busy ? '拍摄失败' : '暂时无法使用相机');
        }
      };
      await lens.open(camera.getCameraManager(ctx), this.controller.getXComponentSurfaceId(),
        front, ctx.filesDir + '/attachments');
      if (!this.disposed && !this.problem) {
        this.canFlip = lens.canFlip;
        this.canFlash = lens.canFlash;
        this.ready = true;
      }
    } catch (error) {
      console.warn('知星轨 内嵌相机启动失败 ' + (error as Error).message + ' ' + JSON.stringify(error));
      await this.release();
      if (!this.disposed) {
        this.problem = '暂时无法使用相机';
      }
    }
  }

  private failedCapture(message: string): void {
    clearTimeout(this.timeout);
    if (this.disposed) {
      return;
    }
    this.lens?.cancel();
    this.busy = false;
    this.ready = false;
    this.problem = message;
    this.sequence = this.sequence.then(() => this.release());
  }

  private onPinchStart(): void {
    this.pinchStartZoom = this.lens?.currentZoom() ?? 1;
    console.info(`知星轨 内嵌相机 捏合开始 ${this.pinchStartZoom}`);
  }

  private onPinchUpdate(e: GestureEvent): void {
    if (!this.ready || this.busy || !this.lens || e.scale <= 0) {
      return;
    }
    const actual = this.lens.setZoom(this.pinchStartZoom * e.scale);
    console.info(`知星轨 内嵌相机 捏合 scale=${e.scale.toFixed(2)} zoom=${actual.toFixed(2)}`);
    this.zoomLabel = `${actual.toFixed(1)}x`;
    if (this.zoomLabelTimer >= 0) {
      clearTimeout(this.zoomLabelTimer);
    }
    this.zoomLabelTimer = setTimeout(() => {
      this.zoomLabel = '';
      this.zoomLabelTimer = -1;
    }, 900);
  }

  private shoot(): void {
    if (!this.ready || this.busy || !this.lens) {
      return;
    }
    this.options = false;
    this.busy = true;
    this.timeout = setTimeout(() => this.failedCapture('相机未返回照片，请重试'), 10000);
    this.lens.capture(this.deviceDegree);
  }

  @Builder
  sideButton(icon: Resource, id: string, label: string, enabled: boolean, action: () => void) {
    Stack() {
      SymbolGlyph(icon).fontSize(21).fontColor([Color.White])
    }
    .id(id).width(44).height(44).borderRadius(22)
    .backgroundColor(Colors.cameraControl()).enabled(enabled).opacity(enabled ? 1 : 0.45)
    .rotate({ angle: this.controlAngle })
    .accessibilityText(L(label)).clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick(() => {
      // 触感：相机内圆形按钮统一轻触反馈
      HapticService.tap();
      action();
    })
  }

  @Builder
  controls() {
    Stack({ alignContent: Alignment.Bottom }) {
      Row() {
        this.sideButton($r('sys.symbol.chevron_left'), 'inlineCameraExit', '关闭相机', true, () => {
          this.fold();
        })
        Blank()
        Column({ space: 6 }) {
          // 外层只做位移和淡入淡出，内层的设备方向与可用状态独立更新。
          Stack() {
            Stack() {
              SymbolGlyph($r('sys.symbol.bolt_fill')).fontSize(20).fontColor([Color.White])
              if (!this.flashOn) {
                Row().width(23).height(2).backgroundColor(Color.White).rotate({ angle: 45 })
              }
            }
            .id('inlineFlash').width(44).height(44).borderRadius(22)
            .backgroundColor(this.flashOn ? Colors.brand() : Colors.cameraControl())
            .rotate({ angle: this.controlAngle })
            .enabled(this.options && this.canFlash && this.ready && !this.busy)
            .opacity(this.canFlash && this.ready ? 1 : 0.45)
            .accessibilityText(L(this.flashOn ? '关闭闪光灯' : '开启闪光灯'))
            .onClick(() => {
              HapticService.tap();
              try {
                this.lens?.flash(!this.flashOn);
                this.flashOn = !this.flashOn;
              } catch (_) {
                this.canFlash = false;
              }
            })
          }
          .width(44).height(44)
          .translate({ y: this.options ? 0 : 100 })
          .opacity(this.options ? 1 : 0)
          .animation(ToolWave.item(this.options, 0, 2))
          .hitTestBehavior(this.options ? HitTestMode.Default : HitTestMode.None)
          .accessibilityLevel(this.options ? 'auto' : 'no-hide-descendants')
          Stack() {
            this.sideButton($r('sys.symbol.arrow_2_circlepath'), 'inlineFlip', '切换摄像头',
              this.options && this.canFlip && this.ready && !this.busy, () => {
                this.start(!this.lens?.front);
              })
          }
          .width(44).height(44)
          .translate({ y: this.options ? 0 : 50 })
          .opacity(this.options ? 1 : 0)
          .animation(ToolWave.item(this.options, 1, 2))
          .hitTestBehavior(this.options ? HitTestMode.Default : HitTestMode.None)
          .accessibilityLevel(this.options ? 'auto' : 'no-hide-descendants')
          Stack() {
            SymbolGlyph($r('sys.symbol.xmark')).fontSize(20).fontColor([Color.White])
              .rotate({ angle: this.options ? 0 : -45 })
              .opacity(this.options ? 1 : 0)
              .animation(ToolWave.trigger())
            Column({ space: 4 }) {
              ForEach([0, 1, 2], (i: number) => {
                Circle().width(4).height(4).fill(Color.White)
              })
            }
            .opacity(this.options ? 0 : 1)
            .animation(ToolWave.trigger())
          }
          .id('inlineOptions').width(44).height(44).borderRadius(22)
          .backgroundColor(Colors.cameraControl())
          .rotate({ angle: this.controlAngle })
          .accessibilityText(L(this.options ? '收起相机选项' : '相机选项'))
          .onClick(() => {
            HapticService.tap();
            this.options = !this.options;
          })
        }
      }
      .alignItems(VerticalAlign.Bottom).width('100%').padding({ left: 20, right: 20, bottom: 12 })
      Stack() {
        if (this.busy) {
          LoadingProgress().width(36).height(36).color(Color.White)
        } else {
          Circle().width(56).height(56).fill(Color.White)
        }
      }
      .id('inlineShutter').width(68).height(68).borderRadius(34)
      .backgroundColor(Colors.cameraControl()).opacity(this.ready ? 1 : 0.4)
      .rotate({ angle: this.controlAngle })
      .enabled(this.ready && !this.busy).accessibilityText(L('拍照'))
      .clickEffect({ level: ClickEffectLevel.LIGHT }).onClick(() => {
        // 触感：快门用确认级，模拟真实快门段落感
        HapticService.confirm();
        this.shoot();
      })
    }
    .width('100%').padding({ bottom: 14 }).opacity(this.showControls ? 1 : 0)
  }

  private closeRequested(): void {
    this.fold();
  }

  // 保持取景面到收起结束，避免预览先销毁并闪成黑框。
  private fold(photo: string = ''): void {
    if (this.disposed || this.closing) {
      return;
    }
    this.closing = true;
    this.options = false;
    clearTimeout(this.timeout);
    const ui = this.getUIContext();
    ui.animateTo({ duration: 110, curve: Curve.EaseIn }, () => {
      this.showControls = false;
    });
    ui.animateTo({ duration: this.riseMs, curve: Curve.EaseIn }, () => {
      this.tall = false;
    });
    ui.animateTo({ delay: this.riseMs, duration: this.acrossMs, curve: Curve.EaseIn,
      onFinish: () => {
        if (this.disposed) {
          return;
        }
        this.stop();
        if (photo.length > 0) {
          this.onPhoto(photo);
        } else {
          this.onExit();
        }
      }
    }, () => {
      this.wide = false;
    });
  }

  // 取景面按最终比例初始化，只展开外层裁剪框，避免变形或重新配置相机
  private unfold(): void {
    if (this.wide || this.disposed || this.closing) {
      return;
    }
    const ui = this.getUIContext();
    const across = this.acrossMs;
    ui.animateTo({ duration: across, curve: Curve.EaseOut }, () => {
      this.wide = true;
    });
    ui.animateTo({ delay: across, duration: this.riseMs, curve: Curve.EaseOut }, () => {
      this.tall = true;
    });
    ui.animateTo({ delay: across + 95, duration: 140, curve: Curve.EaseOut }, () => {
      this.showControls = true;
    });
  }

  @Builder
  viewfinder() {
    Stack({ alignContent: Alignment.Bottom }) {
      XComponent({ id: 'modernCameraSurface', type: XComponentType.SURFACE, controller: this.controller })
        .width('100%').height('100%')
        .onLoad(() => this.start(false))
        .onDestroy(() => this.stop())
      if (this.zoomLabel.length > 0) {
        Column() {
          Text(this.zoomLabel)
            .fontSize(13)
            .fontColor(Color.White)
            .padding({ left: 12, right: 12, top: 5, bottom: 5 })
            .borderRadius(14)
            .backgroundColor('#66000000')
            .margin({ top: 14 })
        }
        .width('100%').height('100%')
        .justifyContent(FlexAlign.Start)
        .alignItems(HorizontalAlign.Center)
        .hitTestBehavior(HitTestMode.None)
      }
      if (!this.ready) {
        Column({ space: 12 }) {
          if (this.problem.length > 0) {
            SymbolGlyph($r('sys.symbol.camera')).fontSize(33).fontColor([Color.White])
            Text(L(this.problem)).fontSize(15).fontColor(Color.White).textAlign(TextAlign.Center)
            Button(L('重试')).id('cameraRetry').height(44).backgroundColor(Colors.brand())
              .onClick(() => {
                HapticService.tap();
                this.start(false);
              })
          } else {
            LoadingProgress().width(36).height(36).color(Color.White)
          }
        }
        .width('100%').height('100%').justifyContent(FlexAlign.Center).padding({ bottom: 64 })
      }
      this.controls()
    }
    .width(this.frameWidth).height(this.frameHeight)
  }

  build() {
    Stack({ alignContent: Alignment.BottomStart }) {
      Stack({ alignContent: Alignment.BottomStart }) {
        this.viewfinder()
      }
      .id('modernCameraPanel')
      .width(this.wide ? this.frameWidth : Math.min(48, this.frameWidth))
      .height(this.tall ? this.frameHeight : Math.min(50, this.frameHeight))
      .backgroundColor(Color.Black).borderRadius(this.tall ? 28 : 24).clip(true)
    }
    .width(this.frameWidth).height(this.frameHeight)
    .enabled(!this.closing)
    .onAreaChange(() => this.unfold())
    // 双指捏合缩放：以按下瞬间的倍率为基准，松手后保留当前倍率
    .gesture(
      PinchGesture({ fingers: 2, distance: 5 })
        .onActionStart(() => this.onPinchStart())
        .onActionUpdate((e: GestureEvent) => this.onPinchUpdate(e))
    )
  }
}
