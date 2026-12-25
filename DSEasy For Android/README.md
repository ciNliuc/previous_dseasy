# DSEasy Android 0.1.0

在 Android Studio 打开本目录。工程以鸿蒙 0.1.56 为参照，独立构建和安装，使用 Android SDK 35、Java 17 语言级别、Gradle 9.6 和 Android Gradle Plugin 9.5。最低 Android 10。相邻的鸿蒙工程只提供离线公式、图表与品牌资源，构建时要保留相对位置。

后续对话页和插件开发参见 [Android 对话页规范](ANDROID_UI.md)，其中包含标准材质、动效、流式渲染及 `SmoothCheck` 回归方法。

## 试用

调试应用包名为 `com.dseasy.app.debug`。安装后从侧栏进入「设置 → 接口配置」，填写 HTTPS 服务地址与自己的 API Key。默认地址为 `https://api.deepseek.com`，模型为 `deepseek-flash`。密钥经 Android Keystore 的 AES-GCM 加密。切换地址需重新填写密钥。

- 「个性化」下选择外观、正文大小和系统布局。默认远古布局，使用不透明白色控件、浅灰侧栏、白边及投影。沉浸光感默认关闭，在 Android 12 以上可从「个性化 → 实验性设置」开启。实验版在硬件加速窗口用 Android 原生渲染节点处理顶栏、输入区和回底键背后的对话内容。
  当前实验玻璃还在顶栏左侧菜单圆键上使用独立的消息局部采样（窄环与中心分开，复用 `GlassChatList` 节点）；其余顶栏键、输入栏和回底键不变，标准模式仍只用 `ListView`。测试包：`dist/DSEasy-Android-0.1.0-debug-20261219-glassmenu.apk`（P3 本地采样；P4 的 AGSL 折射因无可验证收益已撤回）。
- 远古加号、相机选项按开发规范 §4.13 正序升起、逆序收回。按钮移动 300 ms、相隔 48 ms，面板 340 ms。崭新布局提供 CameraX 内嵌相机和点按录音；崭新布局输入框长按交系统选字/粘贴，不再启动按住说话，远古布局保留按住说话。
- 侧栏底部选择会话提示词。预填提示词页支持编辑和导入角色卡。学生辅助功能保留为未开放插件。
- 思维链按鸿蒙 2026-12-19 真机样本与源码对齐：三档开合、头部用时、有序 think/search/browse、圆点+竖线、quiet Markdown、手动开合落盘和旧会话回退。三档真机复拍待鸿蒙真机重连，详见协作根 `verify/dsh/android-cot/README.md`。
- 输入栏思考/联网工具图标已同步鸿蒙最新动画升级：两套布局统一原子/地球绘制，简档 480/520ms 轨道/经线入场并支持反向；崭新布局同尺寸平行错位，后开启者居前，先开启者右移、径向羽化遮罩，`tool_front` 决定重启后的前后顺序。该轮调试包 `dist/DSEasy-Android-0.1.0-debug-20261219-2006-toolanim-b6.apk`；证据 `verify/dsh/android-toolanim/`。
- 对话手势已对齐鸿蒙：双击对话内容收起/展开顶栏和输入栏（系统状态栏保留，输入聚焦/生成中/浮层时不切换），第二下不会触发可选中文字的双击选词。长按 AI 正文、AI 代码、用户气泡均可进入系统选区并引用；用户气泡选区菜单保留「编辑后重新发送」并新增「撤回」，选区时右滑不会误开侧栏。撤回会删除该提问和紧随的全部 AI 回答，并从当前对话行重存，后续请求不再带这一轮；生成中不可撤回。`GestureCheck` 覆盖远古/崭新两套布局；证据 `verify/dsh/android-gesture/`。
- 正文引用角标：联网回答按 citations_delta 在文本块末尾显示标准圆形/胶囊数字徽标（主题柔蓝底、品牌数字）；点角标打开对应来源卡片，点卡片才打开浏览器，表格单元格里的角标同样可点，相邻角标不会粘连。复制、朗读、分享和续聊上下文不带 `[citation:N]`。参考 DS-Chat 的引用交互，`GestureCheck` 已补角标 tag / span / movement method / strip 断言。
- 开启联网搜索使用 Messages 接口。图片和文档可上传至 Files 接口，图片上传失败可退回内联。首轮标题没有随流返回时，应用会额外请求生成标题。选图推荐默认关闭，打开后会在发送前提交图片。以上服务可能产生费用。
- 「数据管理」支持导出所选或全部会话的 v3 ZIP、导出文字 JSON、合并导入、归档与恢复。导出包不加密。JSON 只保留主要文字、推理与来源，ZIP 主要保存当前会话路径和附件。导出不含接口密钥。

## 构建与核验

使用 Android Studio 自带 JDK，配置 ANDROID_HOME 后，在本目录运行以下命令。

```sh
./gradlew assembleDebug assembleDebugAndroidTest lintDebug assembleRelease
```

调试 APK 在 `app/build/outputs/apk/debug/`。Release 默认未签名，不复用鸿蒙签名。安装调试 APK 及测试 APK 后，在空白测试模拟器授权相机并运行 `adb shell am instrument -w com.dseasy.app.debug.test/com.dseasy.app.ParityCheck`；手势回归运行 `.../com.dseasy.app.GestureCheck`。仅在测试设备运行，过程中会临时切换外观与布局、生成测试会话、使用虚拟相机并保存截图。

## 验收范围

首轮环境是 HONOR_Magic9_Pro_Max AVD，Android 15，1256 × 2808，449 dpi，60 Hz，软件图形渲染。结果见协作根 `verify/agent-c/android-01/`。接口格式、异常流、并发和排队使用测试传输层验证。真实麦克风、真实取景与旋转、前后台切换、长网络请求和 MagicOS 高刷新率仍需真机验证。

1,812 条合成消息在内存加载，三轮侧栏开合使用 Window.FrameMetrics 采样。基线 P95 为 133.6 ms。强制硬件层版本为 172.4 ms，已撤回。最终版本仅保留侧栏窄阴影，P95 为 108.0 ms，动画、测量及绘制合计 P95 为 3.0 ms。这些数据包含模拟器开销，不能外推真机流畅度，也不代表 1,812 个真实长回复的磁盘加载表现。

尚未完全对齐的部分包括逐项英文翻译、全套分级触感、离线计价、开屏、复杂分支与归档还原、导入替换模式、进程被终止后的任务恢复。归档到期清理在启动时运行。流式请求由前台服务辅助保活，系统强制结束进程仍会中断。完整核验清单见 [PARITY.md](PARITY.md)。
