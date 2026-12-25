# DSEasy for Android

[项目首页](../README.md) · [0.1.0 发布包](https://github.com/ciNliuc/previous_dseasy/releases/tag/android-v0.1.0) · [近期目标](../README.md#近期目标)

Android 客户端使用 Java 17，最低支持 Android 10。请完整克隆仓库，再用 Android Studio 打开本目录。安装 Android SDK 35，使用随工程提供的 Gradle Wrapper。构建时通过 [app/build.gradle](app/build.gradle) 引用相邻鸿蒙工程的离线公式和图表资源。

## 首次使用

调试应用包名为 `com.dseasy.app.debug`。安装后从侧栏进入「设置 → 接口配置」，填写 HTTPS 服务地址与自己的 API Key。默认地址为 `https://api.deepseek.com`，模型为 `deepseek-flash`。密钥经 Android Keystore 的 AES-GCM 加密。切换地址需重新填写密钥。

- 在「个性化」中切换远古双行和崭新单行布局。前者支持按住说话，后者支持内嵌相机和点按录音。冷启动默认恢复上次对话，也可以改为新对话。
- 从侧栏底部为当前会话选择提示词。双击正文可以收起或展开顶栏与输入栏。长按自己的文字可以引用、编辑重发或撤回这一轮，生成期间不能撤回。
- 需要核对答案时，点正文或表格里的引用编号，查看来源卡片后再打开网页。
- 开启联网搜索使用 Messages 接口。图片和文档可上传至 Files 接口，图片上传失败可退回内联。首轮标题没有随流返回时，应用会额外请求生成标题。选图推荐默认关闭，打开后会在发送前提交图片。以上服务可能产生费用。
- 「数据管理」支持导出所选或全部会话的 v3 ZIP、导出文字 JSON、合并导入、归档与恢复。导出包不加密。JSON 只保留主要文字、推理与来源，ZIP 主要保存当前会话路径和附件。导出不含接口密钥。

## 阅读源码

以下文件位于 [com.dseasy.app](app/src/main/java/com/dseasy/app/)。

| 模块 | 实现与回归重点 |
| --- | --- |
| `MainActivity` · `Store` | 会话切换、请求状态与本地持久化。系统结束进程仍可能中断生成。 |
| `DeepSeek` · `StreamingAnswer` | 解析流式事件，按 120 ms 合并正文刷新并在后台预测量文本。 |
| `Conversation` · `Citations` · `Latex` | 中断时保留已生成正文的 Markdown 和公式排版，错误单独显示。复制、朗读和续聊不应带入引用标记。 |
| `Composer` · `Voice` | 处理输入、录音和朗读。切换朗读消息或停止播放后，检查顶栏与消息按钮是否同步。 |
| `GlassChatList` | 默认使用标准列表。Android 12 及以上可在「个性化 → 实验性设置」启用沉浸光感，复用硬件绘制节点。 |

## 构建与核验

使用 Android Studio 自带 JDK 并配置 `ANDROID_HOME`，在本目录运行：

```sh
./gradlew assembleDebug assembleDebugAndroidTest lintDebug assembleRelease
```

调试 APK 位于 `app/build/outputs/apk/debug/`，发布构建默认未签名。以下[仪器测试](app/src/androidTest/java/com/dseasy/app/)会切换外观、生成测试会话并保存截图。请使用空白测试模拟器，先安装调试和测试 APK，再授权相机。

```sh
adb shell am instrument -w com.dseasy.app.debug.test/com.dseasy.app.ParityCheck
adb shell am instrument -w com.dseasy.app.debug.test/com.dseasy.app.GestureCheck
```

手势测试覆盖两套布局、长按菜单及引用角标。另有 `CotCheck`、`ToolMotionCheck` 和 `SmoothCheck` 可检查思考过程、工具动效和滚动表现。模拟器结果仅用于回归比较，高刷新率、真实录音与取景、前后台长请求仍需真机复测。
