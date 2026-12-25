import { window } from '@kit.ArkUI';
import { webview } from '@kit.ArkWeb';

// SplashView：开屏页（本地 Three.js 字母翻转动画 + 原生加载握手）。
// 动画页面与 JS/CSS/字体均打进 rawfile、不访问网络；应用未就绪续播，已就绪由原生层淡出。
@Component
export struct SplashView {
  @Prop @Watch('onAppReadyChange') appReady: boolean = false;
  onFinish: () => void = () => {};

  @State private splashOpacity: number = 1;
  @State private webOpacity: number = 0;
  private controller: webview.WebviewController = new webview.WebviewController();
  private webReady: boolean = false;
  private appReadySent: boolean = false;
  private finishing: boolean = false;
  private timers: number[] = [];

  aboutToAppear(): void {
    this.setSystemBar('#FFFFFF');
  }

  aboutToDisappear(): void {
    this.timers.forEach((timer: number) => clearTimeout(timer));
    this.timers = [];
    this.restoreSystemBar();
  }

  onAppReadyChange(): void {
    this.syncAppReady();
  }

  private syncAppReady(): void {
    if (!this.appReady || !this.webReady || this.appReadySent) {
      return;
    }
    try {
      this.controller.runJavaScript('window.dseasySetAppReady(true);');
      this.appReadySent = true;
      console.info('知星轨 开屏 应用已就绪，等待本轮动画结束');
    } catch (e) {
      console.warn(`知星轨 开屏加载状态同步失败: ${JSON.stringify(e)}`);
    }
  }

  private finishSplash(): void {
    if (this.finishing || !this.appReady) {
      return;
    }
    this.finishing = true;
    this.splashOpacity = 0;
    this.timers.push(setTimeout(() => {
      this.restoreSystemBar();
      this.onFinish();
    }, 320));
  }

  private restoreSystemBar(): void {
    this.setSystemBar(AppStorage.get<boolean>('isDark') === true ? '#FFFFFF' : '#000000');
  }

  private setSystemBar(color: string): void {
    try {
      window.getLastWindow(getContext(this)).then((win: window.Window) => {
        win.setWindowSystemBarProperties({
          statusBarContentColor: color,
          navigationBarContentColor: color
        });
      }).catch((e: Error) => {
        console.warn(`知星轨 开屏系统栏颜色同步失败: ${e.message}`);
      });
    } catch (e) {
      console.warn(`知星轨 开屏系统栏颜色设置失败: ${JSON.stringify(e)}`);
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Image($r('app.media.startIcon'))
        .width('75%')
        .aspectRatio(1)
        .objectFit(ImageFit.Contain)
        .offset({ y: 6 })
        .opacity(1 - this.webOpacity)

      Web({ src: $rawfile('splash/index.html'), controller: this.controller })
        .id('splashWeb')
        .javaScriptAccess(true)
        .fileAccess(true)
        .domStorageAccess(false)
        .backgroundColor('#3155CF')
        .opacity(this.webOpacity)
        .onTitleReceive((event: OnTitleReceiveEvent) => {
          const title = event.title;
          if (title === 'DSEASY_READY') {
            this.webReady = true;
            // 坑：利用动画原有的 350ms 首帧停留延迟 160ms 再合成 Web，避免系统启动图标与 WebGL 字标叠印
            this.timers.push(setTimeout(() => {
              this.webOpacity = 1;
            }, 160));
            console.info('知星轨 开屏 动画资源就绪');
            this.syncAppReady();
          } else if (title.startsWith('DSEASY_CYCLE_')) {
            console.info(`知星轨 开屏 应用未就绪，续播 ${title.substring(13)}`);
          } else if (title === 'DSEASY_FINISH') {
            console.info('知星轨 开屏 本轮结束，退出开屏');
            this.finishSplash();
          }
        })
        .width('100%')
        .height('100%')
    }
    .id('splashRoot')
    .width('100%')
    .height('100%')
    .backgroundColor('#3155CF')
    .opacity(this.splashOpacity)
    .animation({ duration: 300, curve: Curve.EaseOut })
  }
}
