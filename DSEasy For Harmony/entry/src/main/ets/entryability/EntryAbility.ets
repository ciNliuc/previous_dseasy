import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { Configuration } from '@ohos.app.ability.Configuration';
import { window, KeyboardAvoidMode } from '@kit.ArkUI';
import { Store } from '../service/Store';
import { applyStoredTheme } from '../common/Theme';

// 应用主入口：冷启动只做轻量初始化（恢复本地存储与主题、加载 Index、键盘避让与沉浸式全屏，同步系统栏高度到 AppStorage），别在这里做重活。
export default class EntryAbility extends UIAbility {
  onBackground(): void {
    if (AppStorage.get<string>('composerVoice')) {
      AppStorage.set('composerVoice', '');
    }
    if (AppStorage.get<boolean>('modernCameraVisible') === true) {
      AppStorage.set('modernCameraVisible', false);
    }
  }

  // ---------- 生命周期①：进程创建，界面还没画 ----------

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    Store.init(this.context);
    AppStorage.setOrCreate('systemDark',
      this.context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    applyStoredTheme();
    AppStorage.setOrCreate('hapticEnabled', Store.hapticEnabled);
  }

  onConfigurationUpdate(config: Configuration): void {
    AppStorage.setOrCreate('systemDark',
      config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    applyStoredTheme();
    Store.onAbilityConfigurationUpdate(config.fontSizeScale);
  }

  // ---------- 生命周期②：窗口就绪，界面要画了 ----------

  onWindowStageCreate(windowStage: window.WindowStage): void {
    Store.initFontScale();
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        console.error(`知星轨 loadContent failed: ${JSON.stringify(err)}`);
      }
    });
    windowStage.getMainWindow().then((win: window.Window) => {
      // ---------- 窗口行为：键盘避让（先设，弹键盘时才生效） ----------
      // 坑：键盘避让用 RESIZE 让窗口整体收缩、输入区停在键盘上方；OFFSET 会把整页上顶、悬浮顶栏被推出屏幕
      win.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
      win.setWindowLayoutFullScreen(true);

      // ---------- 窗口行为：系统栏高度（沉浸式全屏后必须自己留白） ----------
      const updateInsets = (): void => {
        const ctx = win.getUIContext();
        const top = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM).topRect;
        const bottom = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR).bottomRect;
        AppStorage.setOrCreate('statusBarH', ctx.px2vp(top.height));
        AppStorage.setOrCreate('navBarH', ctx.px2vp(bottom.height));
      };
      updateInsets();
      win.on('avoidAreaChange', () => {
        updateInsets();
      });

      // ---------- 窗口行为：键盘高度（只用来判断「键盘在不在」） ----------
      // 坑：keyboardH 只当「键盘在不在」的开关——RESIZE 已让窗口让位，再按键盘高度留边距会双重让位、缝更大
      win.on('keyboardHeightChange', (height: number) => {
        const ctx = win.getUIContext();
        AppStorage.setOrCreate('keyboardH', ctx.px2vp(height));
      });
    }).catch((e: Error) => {
      console.error(`知星轨 setKeyboardAvoidMode failed: ${e.message}`);
    });
  }
}
