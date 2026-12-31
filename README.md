![DSEasy · 让深度思考，更简单](docs/images/cover.svg)

<p align="center">
  <strong>知星轨 · 面向 HarmonyOS 和 Android 的原生 DeepSeek 助理</strong>
</p>
<p align="center">
  <a href="https://github.com/ciNliuc/previous_dseasy/releases/tag/harmony-v0.1.57">鸿蒙 0.1.57</a>　·　
  <a href="https://github.com/ciNliuc/previous_dseasy/releases/tag/android-v0.1.0">Android 0.1.0</a>　·　
  <a href="#快速上手">快速上手</a>　·　
  <a href="#近期目标">近期目标</a>　·　
  <a href="#参与开发">参与开发</a>
</p>

用 DSEasy 读一份讲义、核对几家网站的说法，或把一段代码拆开来学。你可以给每个会话指定不同的提示词，在同一页查看思考过程、阅读回答、追溯出处。

<p align="center">
  <img src="docs/images/02-thinking.jpg" width="32%" alt="鸿蒙端展开思考过程，查看推理用时和步骤">
  <img src="docs/images/03-search.jpg" width="32%" alt="鸿蒙端联网搜索后列出参考网页">
  <img src="docs/images/04-markdown.jpg" width="32%" alt="鸿蒙端用代码块展示 Python 示例">
</p>

## 快速上手

| 平台 | 发布包 | 安装说明 |
| --- | --- | --- |
| [HarmonyOS 0.1.57](https://github.com/ciNliuc/previous_dseasy/releases/tag/harmony-v0.1.57) | HAP、APP 压缩包 | 发布签名受设备信任策略限制。真机调试可用 DevEco Studio 配置自己的调试签名。 |
| [Android 0.1.0](https://github.com/ciNliuc/previous_dseasy/releases/tag/android-v0.1.0) | APK | 支持 Android 10 及以上。两个平台的发布页都提供 SHA-256 校验文件。 |

1. 从侧栏进入 **设置 → 接口配置**，填写自己的 DeepSeek API Key。默认地址为 `https://api.deepseek.com`，模型为 `deepseek-flash`。
2. 新建对话，打开 **联网搜索**，试着问「请比较两家气象网站对北京明天的预报，用表格列出气温和出处」。
3. 点表格中的数字角标查看来源卡片。点卡片里的网页才会打开浏览器，也可以从回答底部查看全部来源。

> 客户端不附带 API Key。发送问题或附件时，相关内容会传给你配置的服务。附件可能在选取后后台上传，开启图片推荐也可能在发送前提交图片。使用自定义地址前请确认服务可信，调用费用由服务提供方计算。

## 从回答查到原文

下图分别展示两端的联网回答。Android 浅色界面展示表格里的引用编号，鸿蒙深色界面展示点开编号后的来源卡片。不同回答的来源编号各自独立。

<p align="center">
  <img src="docs/images/android-citation-badges.png" width="32%" alt="Android 浅色模式，气温对比表中每行都带有来源编号">　
  <img src="docs/images/harmony-badge-source-card.png" width="33%" alt="HarmonyOS 深色模式，底部卡片展示来源 1 的站点、标题和摘要">
</p>

| 想做什么 | 在对话里怎么做 |
| --- | --- |
| 拆解难题 | 打开深度思考，展开或收起过程。正文支持 Markdown、表格、代码块和数学公式。 |
| 围绕资料追问 | 从加号选择图片或文档，附上问题发送。可以给这次会话单独选一张提示词卡片。 |
| 换一种输入方式 | 在「个性化」切换双行的「远古」和单行的「崭新」。前者支持按住说话，后者长按输入框可以选字、粘贴。两种布局都能朗读回答。 |
| 移除一轮问答 | 长按自己发出的文字，选择「撤回」并确认。问题和对应回复会一起移除，后续追问不再携带这一轮。 |
| 找回整段对话 | 移入归档的会话可在 30 天内复原。要在冷启动时接着聊，可在「个性化 → 重开应用后」选择「上次对话」。 |

## 近期目标

**寒假结束前，希望在一部真机上跑通初版，并为 AI 伴玩选定第一款实验游戏。** 当前仓库提供双端对话客户端。下列目标来自 [2026 年 12 月 24 日项目讨论记录 · GDR-20261224-01](docs/GDR-20261224-01.txt)，原稿仍待与会者确认。

- [ ] **初版交付**　至少适配一部鸿蒙或 Android 手机，提供多套可切换的界面预设，后端按原计划实现 cordis 架构。
- [ ] **AI 伴玩**　完成伴玩架构设计，选定首款测试游戏。以「养鱼」为候选场景，探索移动端互动与云端陪玩的配合方式。
- [ ] **市场调研**　用调研结果形成商业规划，分别说明用户如何发现产品、为什么会持续使用。
- [ ] **审核与服务**　推进应用审核和服务器准备，记录影响初版上线的问题。

本地部署 AI 仍在评估中。团队计划先记录一个月的开发消耗，再讨论部署成本。每次讨论用 GDR（Group Decision Record）记录结论、临时方案和未决问题。

## 参与开发

完整克隆仓库，保留两个工程的相对位置。Android 构建会读取鸿蒙工程中的离线渲染资源。

| 入口 | 技术栈 | 从哪里读起 |
| --- | --- | --- |
| [HarmonyOS 开发指南](DSEasy%20For%20Harmony/README.md) | ArkTS · ArkUI | 会话状态、原生能力、流式请求、签名调试 |
| [Android 开发指南](DSEasy%20For%20Android/README.md) | Java 17 · Android SDK 35 | 消息渲染、引用交互、语音和回归测试 |
| [插件 API 开发指南 0.1（预览）](docs/plugin-api/README.md) · [离线文档页](docs/plugin-api/index.html) | 声明式接口 · 双端契约 | 插件清单、动作/工具调用、适配与验收 |

修改功能时同步更新对应平台文档。涉及两端的数据格式时，写明字段变化与旧会话的兼容方式。请勿提交密钥、签名材料、个人会话或含有隐私信息的调试日志。
