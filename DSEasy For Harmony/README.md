# DSEasy for HarmonyOS

[项目首页](../README.md) · [0.1.57 发布包](https://github.com/ciNliuc/previous_dseasy/releases/tag/harmony-v0.1.57) · [近期目标](../README.md#近期目标)

鸿蒙客户端使用 ArkTS 和 ArkUI。可以在「设置 → 个性化」切换双行或单行输入栏，调整应用字号、选择跟随系统，或指定冷启动时打开新对话还是恢复上次会话。默认打开新对话。

## 运行与签名

1. 在 DevEco Studio 中打开本目录，按工程配置安装 HarmonyOS SDK，同步 Hvigor。默认产品为 `default`，入口模块为 `entry`。
2. 在工程的 Signing Configs 中配置与应用包名和目标设备匹配的调试签名。公开仓库未附带证书、Profile 或口令。
3. 选择设备后运行 EntryAbility。在「设置 → 接口配置」填写自己的 Key，先验证普通对话，再测试联网搜索。自定义服务需要支持对应的 Messages 搜索事件。

已配置命令行环境时，在本目录运行：

```sh
./hvigorw --mode module -p module=entry@default -p product=default assembleHap --no-daemon
hdc list targets
```

生成签名包后，将下方的 `DEVICE_ID` 替换为设备列表中的目标。商店发布签名在零售设备上可能无法直接安装。

```sh
hdc -t DEVICE_ID install -r entry/build/default/outputs/default/entry-default-signed.hap
hdc -t DEVICE_ID shell "hilog -x | grep 知星轨"
```

## 一条消息经过哪些模块

| 环节 | 实现 | 修改时要保留的行为 |
| --- | --- | --- |
| 输入与附件 | [ChatInputBar](entry/src/main/ets/view/ChatInputBar.ets) · [AttachmentService](entry/src/main/ets/service/AttachmentService.ets) | 只选附件也能发送。远古布局按住说话，崭新布局保留系统选字与粘贴。 |
| 会话调度 | [ChatPage](entry/src/main/ets/pages/ChatPage.ets) · [Store](entry/src/main/ets/service/Store.ets) | 提示词、生成任务和队列按会话隔离。改名保存后同步刷新侧栏和当前标题。 |
| 请求与搜索 | [DeepSeekService](entry/src/main/ets/service/DeepSeekService.ets) · [Constants](entry/src/main/ets/common/Constants.ets) | 统一使用 `deepseek-flash`。深度思考启用高推理强度，联网搜索由服务端执行，客户端按流式事件展示进度与引用。 |
| 阅读与溯源 | [MessageItem](entry/src/main/ets/view/MessageItem.ets) · [MarkdownView](entry/src/main/ets/view/MarkdownView.ets) | 点数字先看来源，再点网页跳转。复制、朗读、分享和续聊时去除内部引用标记。 |
| 视觉与动效 | [Theme](entry/src/main/ets/common/Theme.ets) · [ToolWave](entry/src/main/ets/view/ToolWave.ets) | 颜色和材质取自主题，附件工具按顺序升起、逆序收回。 |

## 开发与回归

系统能力使用鸿蒙原生 API，不引入第三方 npm 依赖。正文优先使用原生组件，公式与图表使用随包的[离线渲染资源](entry/src/main/resources/rawfile/)，Android 工程也引用此目录。

- **布局**　在浅色、深色和大字号下切换两套输入栏，检查工具按钮、键盘避让、附件预览和回底键。真机验证相机快门与回图。
- **会话**　在生成期间切换会话，确认回复回到正确位置。结束后撤回一轮，重启检查保存结果。整段会话移入归档后可在 30 天内恢复。
- **引用**　分别测试有来源和无来源的回答。检查相邻角标、两位数编号、长按选区及来源卡片跳转。
- **数据**　用测试会话验证导入与导出。备份可能包含对话和图片，请妥善保管，分享日志前移除个人内容。
