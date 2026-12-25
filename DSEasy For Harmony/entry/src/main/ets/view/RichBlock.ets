import { webview } from '@kit.ArkWeb';
import { Colors } from '../common/Theme';

// RichBlock：块级公式（KaTeX）/ 流程图（Mermaid）的 Web 渲染容器，按网页回传高度自适应嵌回聊天记录。
// 库已本地化（rawfile/vendor，规范 §0.3）；Web 只接收待渲染字符串、只回传高度。
// 坑：通信只有两条（runJavaScript 下发 render / document.title 回传高度），别加第三条。
@Component
export struct RichBlock {
  // ---------- 对外参数：由 MarkdownView 传进来 ----------

  @StorageLink('isDark') @Watch('onThemeChange') isDark: boolean = false;
  @Prop type: string = 'math';
  @Prop @Watch('onCodeChange') code: string = '';

  // ---------- 内部状态 ----------

  @State private webHeight: number = 120;
  // 坑：网页没加载完不能调 render，否则丢第一次渲染
  private ready: boolean = false;
  private controller: webview.WebviewController = new webview.WebviewController();

  // ---------- 渲染控制：ArkTS 主动推给网页 ----------

  private doRender(): void {
    // 坑：code 必须 JSON.stringify 包成 JS 字面量，否则公式里的引号/反斜杠会拼坏待执行的 JS
    this.controller.runJavaScript(
      `render(${JSON.stringify(this.type)},${JSON.stringify(this.code)},${this.isDark})`
    );
  }

  // ---------- 监听：内容或主题一变就重绘 ----------

  onCodeChange(): void {
    if (this.ready) {
      this.doRender();
    }
  }

  onThemeChange(): void {
    if (this.ready) {
      this.doRender();
    }
  }

  // ---------- 界面：一个 Web 容器 + 自适应高度 ----------

  build() {
    Web({ src: $rawfile('render.html'), controller: this.controller })
      .javaScriptAccess(true)
      .domStorageAccess(true)
      .backgroundColor(Color.Transparent)
      .onPageEnd(() => {
        this.ready = true;
        this.doRender();
      })
      .onTitleReceive((e: OnTitleReceiveEvent) => {
        const h = Number(e.title);
        if (h > 20 && h < 2000) {
          this.webHeight = h + 16;
        }
      })
      .width('100%')
      .height(this.webHeight)
      .borderRadius(10)
  }
}
