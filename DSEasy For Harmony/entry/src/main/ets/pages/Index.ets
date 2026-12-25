import { Colors } from '../common/Theme';
import { SplashView } from '../view/SplashView';
import { ChatPage } from './ChatPage';

// 应用根页面：ChatPage 始终先创建不被开屏阻塞，开屏动画初始化未完成时逐轮续播、完成后等当前轮结束再淡出。
@Entry
@Component
struct Index {

  /** 订阅全局深色开关（EntryAbility 启动时从本地存储恢复进 AppStorage） */
  @StorageLink('isDark') isDark: boolean = false;
  @State private showSplash: boolean = true;
  @State private appReady: boolean = false;

  /**
   * 页面重新可见（例如从「导入确认页」返回）时递增一个计数。
   * ChatPage 是子组件，收不到 onPageShow（那是 @Entry 的生命周期），
   * 所以由这里转发：它订阅 pageShowTick，一变就去执行待办的导入。
   */
  onPageShow(): void {
    const t = AppStorage.get<number>('pageShowTick');
    AppStorage.setOrCreate('pageShowTick', (t !== undefined ? t : 0) + 1);
  }

  /** 有上层弹层时先关闭弹层，否则交回系统正常退出。 */
  onBackPress(): boolean {
    const canClose = AppStorage.get<boolean>('canConsumeBack');
    if (canClose === true) {
      const t = AppStorage.get<number>('backTick');
      AppStorage.setOrCreate('backTick', (t !== undefined ? t : 0) + 1);
      return true;
    }
    return false;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      ChatPage({
        onReady: (): void => {
          this.appReady = true;
        }
      })
      if (this.showSplash) {
        SplashView({
          appReady: this.appReady,
          onFinish: (): void => {
            this.showSplash = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Colors.bg())
  }
}
