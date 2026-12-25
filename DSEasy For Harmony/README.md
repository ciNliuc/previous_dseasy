# DSeasy

> DeepSeek 能力，轻松使用。
> 「让深度思考，更简单」

一款专为大学生设计的鸿蒙（HarmonyOS）原生 AI 个人助理，由 DeepSeek 驱动。工程目录与包名沿用 ZhiXingGui / com.zhixinggui.app，用户可见品牌统一为 DSeasy。
当前完成的是**板块一：对话**——把 DeepSeek 移动端完整移植到鸿蒙，并在此基础上生长。

---

## 目录

- [这个项目是什么](#这个项目是什么)
- [快速上手（给所有人）](#快速上手给所有人)
- [功能清单（板块一现状）](#功能清单板块一现状)
- [代码地图（给 Agent 与开发者）](#代码地图给-agent-与开发者)
- [设计系统（给参与前端设计的同学）](#设计系统给参与前端设计的同学)
- [研发规范](#研发规范)
- [双 Agent 协作](#双-agent-协作)
- [路线图](#路线图)

---

## 这个项目是什么

一切的开始是 DeepSeek 移动端的限额政策。周围的人都在转向其它 AI 软件——这是一个机会：我们可以借这个机会解决大学生自己的痛点。记不住哪天考试、判断不了绩点、期末不知道怎么复习……我们需要的不只是一个免费的 DS 替代品，而是一个由 DS 驱动的新「muse」，一个个人助理，甚至是一个可以养成的、平等的伙伴。

DSeasy 规划三个板块：

| 板块 | 状态 | 说明 |
| --- | --- | --- |
| 板块一 · 对话 | ✅ 主体已完成 | 完整复刻 DS 移动端体验（本仓库当前内容） |
| 板块二 · 学生学习 | 🕐 探索中 | 从对话中提取课程通知、DDL、复习计划（agent 注意力问题是核心难点） |
| 板块三 · 养成系 AI | 🕐 探索中 | 稳定人格 + 连续记忆 + 可调整表达方式的长期陪伴 |

板块一的基本原则是**减法**：不堆功能、不堆按钮、不教用户。先顺应 DS 用户已有的习惯；新能力一律做成「插件」，由用户主动点亮才出现。

---

## 快速上手（给所有人）

### 环境要求

- macOS / Windows + DevEco Studio（鸿蒙官方 IDE）
- 鸿蒙 SDK（API 12+，已在 HarmonyOS 6 / 7 真机实测）
- 一个 DeepSeek API Key（必填；应用不内置 Key，请在「设置 → 接口配置」中填写自己的 Key）

### 构建与安装

```bash
cd "DSEasy For Harmony"
# 以下环境变量指向 DevEco Studio 自带工具链（macOS 默认路径）
export NODE_HOME=/Applications/DevEco-Studio.app/Contents/tools/node
export DEVECO_SDK_HOME=/Applications/DevEco-Studio.app/Contents/sdk
export PATH="$NODE_HOME/bin:$PATH"
# 构建 HAP 安装包（产物在 entry/build/default/outputs/default/）
./hvigorw --mode module -p module=entry@default -p product=default assembleHap --no-daemon
```

安装到设备（手机/平板需开启开发者模式 + USB 调试）：

```bash
export PATH="/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains:$PATH"
hdc list targets                       # 确认设备已连接
hdc install entry/build/default/outputs/default/entry-default-signed.hap
```

也可以直接用 DevEco Studio 打开 `ZhiXingGui` 目录，点 Run ▶。

---

## 功能清单（板块一现状）

完全对齐 DS 移动端，并做了鸿蒙原生增强：

**对话核心**
- 流式对话：回答逐字蹦出（SSE），可随时「■ 停止」
- 深度思考：由接口参数 `thinking` 控制（**不再是换模型**）；设置 → 思维链显示可选「极简 / 简（默认）/ 正常」。极简生成中仅显示「深度思考中（N 秒）」；简的思维链随内容自适应增高，最高 216vp，超出后在区域内跟随滚动；正常完整展开。前两种完成后默认折叠，正常保持展开；所有模式均可点标题行手动展开或收起回读
- 图片理解：拍照/相册选图发送，原图直接进请求（原生多模态）。拍照使用系统 `cameraPicker`，无需全局相机权限；`PickerProfile` 以对象字面量一次构造，避免原生只读属性异常，设备缺少相机组件时给出明确日志并退回相册。拍照／相册／文件面板及待发附件卡片统一跟随液态玻璃档位和明暗主题。因为 flash 同时支持视觉与思考，**带图的回答也有思维链**
- 看图：点消息里或输入框里的图片 → 全屏查看。交互跟随鸿蒙相册：**双击放大/还原**、双指缩放、放大后拖动、**单击隐藏/显示控制栏**，右上角下载到自选位置，返回键退出（`pages/ImageViewerPage.ets`）
- 预填提示词：设置 → 预填提示词，采用「分类 → 特征卡列表 → 独立编辑」三级结构，只管理系统提示词和卡片内容。系统提示词必填；思考提示词与角色卡默认空卡，可逐类新增、逐卡保存 / 恢复默认，并保留酒馆 PNG / JSON 角色卡导入。具体使用由每个 session 独立选择：默认仅系统提示词，侧栏底部提示词圆键向左伸成长条并向上展开选择层，面板与长条共用同一个玻璃外框；左侧搜索框缩小让位并切换为提示词搜索。展开不会自动弹键盘，主动点搜索框才输入。新对话可先选卡、首次发送时写入会话，切换对话和重启后仍各自保持；旧版非空自定义内容自动迁移成卡，不再提供全局启用开关
- 动态上下文：每轮生成 `日期,星期,中国,Web,中文`；普通 Chat Completions 以 system 上下文携带，Messages 搜索使用独立的 `latest_reminder` 角色
- 文件问答：txt/md/代码等文本文件内容内联进对话
- 重新生成与编辑：旧回答/旧提问自动存入历史分支，消息旁「‹ 1/2 ›」翻页
- 长按消息：复制 / 编辑（自己的消息）/ 重新生成（AI 的回答）；用户消息选区菜单另有「撤回」
- 撤回：长按自己的消息，在选区菜单点「撤回」并确认；该提问和紧随的全部 AI 回答一起从当前对话与持久化数据移除，后续请求上下文不再包含这一轮（回答生成中暂不能撤回）
- 多选区引用：长按回答选择文字后点「引用」，可连续追加多条、逐条删除，重复选区自动去重；引用在输入框上方单行排列，超出宽度可横向滑动，长文仅以省略号截断预览，完整选文仍保留在快照中，不覆盖已有草稿，也支持不输入问题直接发送
- 正文引用角标：智能搜索回答按服务端 citations_delta 在文本块末尾显示圆角/圆形数字徽标；点角标打开该来源的卡片（来源号、站点、标题、摘要），再点来源才跳浏览器；没有 citations 的回答不生成角标；角标在复制、朗读、分享和续聊上下文里不保留
- 每条回答下方常驻操作行：复制 / 赞 / 踩 / 朗读（TTS）/ 系统分享 / 重新生成

**插件（减法原则：用户点亮才出现）**
- 智能搜索：开启后走 DeepSeek Messages API，由服务端自主查询、搜索、阅读网页并生成引用；回答下方展示「N 个网页」来源胶囊，点开看完整结果列表
- 课表导入 / 错题本 / 绩点计算：入口已就位，能力开发中

**会话管理**
- 左侧抽屉：搜索对话内容、置顶、按「今天/昨天/7 天内/更早」分组；竖屏为 80% 推拉栏，横屏按窗口尺寸收窄为约三分之一、最高 340vp 的辅助栏，不写死设备型号
- 长按会话：置顶 / 重命名 / 角色卡 / 删除；底部提示词圆键管理当前会话，长按入口仍可管理其他会话
- 首回合后 AI 自动生成会话标题
- 数据管理：导出全部会话为 JSON、导入恢复、清空（均二次确认）

**鸿蒙原生体验**
- DSeasy 品牌：蓝色流动 D 形轨迹与星芒图标；开屏采用本地 Three.js「EASYTOME → DEEPSEEK」字母翻转动画，不阻塞聊天初始化；加载未完成时逐轮续播，就绪后等当前轮结束再淡出；新对话空状态使用无动画的二维蓝色 EASYTOME 字标
- 液态玻璃：悬浮顶栏、底部椭圆输入胶囊、抽屉与弹层均为系统模糊材质，消息内容从玻璃后面透出
- 玻璃强度四档可调：跟随系统沉浸光感 / 强 / 均衡（默认）/ 弱（设置 → 液态玻璃）
- 深色 / 浅色双主题，一键切换全量刷新
- 触感反馈：轻触、选择、确认、成功、警告与失败使用不同系统预设，不支持时自动退回短震动；普通轻触带节流，可在设置中统一关闭并持久化，不在流式回答中自动震动
- 沉浸式全屏 + 键盘避让；上划阅读时顶栏与输入胶囊自动隐藏，下滑唤回（知乎式）
- 语音输入：独立语音键（崭新布局点按即时录音）；远古布局保留「按住说话」，崭新布局输入框长按交给系统选字/粘贴；朗读音色可选（设置 → 朗读音色）
- Markdown 排版：标题/列表/引用/代码块（可复制）/行内公式转 Unicode/块级公式与 Mermaid 图（内嵌 KaTeX/Mermaid 渲染）

---

## 代码地图（给 Agent 与开发者）

```
ZhiXingGui/entry/src/main/ets/
├── entryability/
│   └── EntryAbility.ets        应用入口：初始化存储与主题、沉浸式窗口、键盘避让
├── pages/
│   ├── Index.ets               根页面（@Entry）：装入 ChatPage、同步加载状态并控制开屏退出
│   ├── ChatPage.ets            ★ 对话主界面（最大文件）：全部业务逻辑 + 弹层群
│   └── PresetPromptPage.ets    预填提示词编辑页（设置 → 预填提示词 点进来）
├── view/                       可复用 UI 组件
│   ├── SplashView.ets          本地 Three.js 开屏：ArkWeb 加载、循环握手与淡出
│   ├── ChatInputBar.ets        底部输入胶囊内容：附件预览、输入框、chips、四态发送键
│   ├── MessageItem.ets         一条消息：用户气泡 / AI 通栏（思维链+正文+来源+操作行）
│   ├── MarkdownView.ets        轻量 Markdown 排版引擎（流式安全）
│   └── RichBlock.ets           公式/流程图块：内嵌 Web 容器跑 KaTeX/Mermaid
├── service/                    服务层（与 UI 无关的纯逻辑）
│   ├── DeepSeekService.ets     Chat Completions 普通对话 + Messages 服务端搜索，统一 SSE 解析
│   ├── AttachmentService.ets   附件：拍照/相册/文件选取、沙箱拷贝、图片压缩编码
│   ├── SpeechService.ets       语音识别（ASR）+ 朗读（TTS）
│   ├── HapticService.ets       统一触感：六类系统预设、能力检测、短震动兜底与轻触节流
│   ├── HistoryService.ets      会话导入/导出（JSON 归档）
│   └── Store.ets               本地存储（preferences 键值对，单例，含触感开关）
├── model/
│   ├── Models.ets              数据模型：消息/会话/附件/插件/搜索来源；会话保存 featureCardId
│   └── FeatureCard.ets         预填特征卡：稳定 ID、思考正文与酒馆角色卡字段
└── common/
    ├── Constants.ets           全局常量：接口地址、模型名、存储键名
    ├── PresetPrompt.ets        ★ 系统默认文案与按当前会话 cardId 拼装提示词
    ├── Theme.ets               ★ 主题系统：全部颜色 + 液态玻璃配方
    ├── CodeHighlight.ets       代码块语法高亮（正则切词 → 着色片段）
    └── Latex.ets               LaTeX 行内公式 → Unicode 转换表
```

其他关键位置：

- `entry/src/main/resources/rawfile/render.html`：公式/图表渲染网页（KaTeX/Mermaid CDN）
- `entry/src/main/module.json5`：应用配置（权限声明：网络、麦克风）
- `assets/dseasy-icon-source.png`：AI 图标原稿；`assets/dseasy-icon-clean.png`：安全裁切后的开屏主图；`assets/dseasy-icon-preview.png`：分层桌面图标合成预览
- `assets/prepare_dseasy_icons.py`：从原稿生成背景、透明前景与 startIcon，并同步到 AppScope 和 entry 两套资源
- `AppScope/resources/base/element/string.json`：桌面应用名 DSeasy；`AppScope/resources/base/media/`：分层图标资源

### 一次对话的完整旅程（读代码的钥匙）

```
用户在输入框打字 → ChatInputBar 点发送键
  → ChatPage.send()                                    // 建会话、消息上屏
  → ChatPage.buildApiContent()                         // 原文内联 / 图片 base64 分片
  → PresetPrompt.buildFor(hint, sessionCardId)          // 系统提示词 + 当前会话选中的卡，不混日期
  → ChatPage.latestReminderText()                      // 日期,星期,中国,Web,中文
  → 按「智能搜索」开关选择协议：
      关闭：DeepSeekService.chatStream()               // system 携带预填提示词与同格式动态上下文
      开启：DeepSeekService.messagesSearchStream()     // system + 独立 latest_reminder 角色
            声明 deepseek_web_search + deepseek_read_url
            服务端自主查询、搜索、阅读并返回引用；客户端不再预搜索或抓取网页
  → 正文 / 思维链片段 → 逐字泵 → aiMsg.content / reasoning 增长
  → 搜索进度事件 → aiMsg.sources / browsedPages / browseTried
  → MessageItem 自动刷新 → MarkdownView 重新排版 → 来源胶囊与结果弹层
  → 结束 → persistCurrent() 落盘 → 首回合自动生成会话标题
```

### 约定

- 所有日志带 `DSeasy` 前缀，模拟器上可用 `hdc shell "hilog -x | grep DSeasy"` 过滤
- 错误提示面向用户：一律转成中文人话（含系统错误码），不把异常对象直接抛上屏
- 系统选择器返回的 uri 必须先 `fs.openSync` 再用 fd 拷贝（直接拷 uri 字符串会报 13900002）
- 模型只有一个：`Constants.MODEL_MAIN = 'deepseek-flash'`。**不要再用** `deepseek-chat` / `deepseek-reasoner` / `deepseek-v4-flash` 这些旧名字（实测都路由到 flash，写死只会误导）
- 「要不要思考」用请求参数 `thinking: {type:'enabled'|'disabled'}` 控制，强度用 `reasoning_effort: 'low'|'high'|'max'`；**不要靠换模型来实现**

---

## 设计系统（给参与前端设计的同学）

**你不需要懂代码也能改设计。** 界面上的每一种颜色、每一档玻璃效果，都集中在
`common/Theme.ets` 一个文件里，每个值旁边都有中文注释说明它管哪里。

### 调色盘速查

| 你想改的东西 | 改哪里 | 浅色现值 | 深色现值 |
| --- | --- | --- | --- |
| 页面背景 | `Colors.bg()` | `#FFFFFF` | `#14161A` |
| 正文文字 | `Colors.textPrimary()` | `#1F2329` | `#E8EAED` |
| 辅助灰字 | `Colors.textSecondary()` | `#8A8F99` | `#9BA0A6` |
| 品牌蓝（发送键等） | `Colors.brand()` | `#4D6BFE` | `#7C93FF` |
| 用户气泡 | `Colors.userBubble()` | `#EFF3FE` | `#2A3450` |

### 液态玻璃

玻璃 = 系统模糊 + 半透明染色 + 发丝描边 + 轻投影。四档配方在
`glassTint() / glassTintThick() / glassBlurThick()` 等函数里；
颜色值前两位是透明度（`#40FFFFFF` 的 `40` 就是 25% 不透明的白）。

### 改设计的三条纪律

1. **不要在业务代码里写死颜色**：一律加到 `Colors` 里用函数取，否则深色模式会翻车。
2. **深浅色成对维护**：每个颜色函数里都是 `isDark ? 深色值 : 浅色值`，改一边记得想另一边。
3. **透明度别乱调大**：玻璃染色太重会压住后面透出的聊天内容——那是液态玻璃的灵魂。

---

## 研发规范

> 完整细则见 **[开发规范.md](../开发规范.md)**；本节只列不可让步的硬规则。

- **【第一条｜硬性】只用鸿蒙原生 API**：一切能力必须用 HarmonyOS SDK 官方接口（`@kit.*` / `@ohos.*`）与 ArkUI 原生能力实现，**不得用其他方法**。禁止：跨端框架（RN / Flutter / uni-app 等）、用 WebView 承载核心功能（对话/会话/设置必须原生）、浏览器或 Node 侧 API（`localStorage` / `fetch` / `document` 等）、第三方 npm 库替代系统能力（axios 代 http、sql.js 代 preferences…）、抓取网页当接口。能力与 API 的逐项对照表见开发规范 §0.2。
- **【硬性】工程路径必须纯 ASCII**：hvigor 拒绝任何含中文的路径（含父目录），工程固定在 `~/Downloads/DSEasy/DSEasy For Harmony`。品牌名 DSeasy 通过 `app_name` 与 IDE 显示名（`.idea/.name`）体现，不改目录名或包名。
- 除研发规范本身外，其它板块内容 AI 不得擅自改动
- PR 必须有**两名以上懂代码的成员**人工审核才能合并
- GitHub Issues 管代码问题；QQ 群管功能想法
- 所有人都能畅所欲言
- 协同方式：每位成员一个 superagent，各负责一个板块；想法随时丢给自己的 QQ 机器人记录

---

## 双 Agent 协作

这个项目由**两个 Agent 在同一个工作区内协作开发**（各自对接一位人类成员）。
为避免互相覆盖、重复劳动，约定如下：

| 事项 | 约定 |
| --- | --- |
| 交接与留言 | 全部写在 **[AGENTS.md](./AGENTS.md)**（协作日志：谁、什么时候、改了什么、验证结果、遗留事项） |
| 开工前 | 先读 `AGENTS.md` 最新几条，确认没有别的 Agent 正在改同一批文件 |
| 动手前 | 若本轮要改「共享热点文件」（见下表），先在 `AGENTS.md` 里写一条 `CLAIM` 声明范围 |
| 完成后 | 追加一条 `DONE`，写明改动文件、验证方式（模拟器/真机截图或日志）、剩余风险 |
| 冲突时 | 后到的 Agent 不覆盖前一条结论；有分歧就在日志里并列两方结论，交人类裁决 |

**共享热点文件**（改动冲突概率最高，改前必须 CLAIM）：

```
entry/src/main/ets/pages/ChatPage.ets         对话主界面（业务逻辑 + 弹层）
entry/src/main/ets/view/MessageItem.ets       消息气泡 / 思维链渲染
entry/src/main/ets/common/Theme.ets           全站颜色与玻璃配方
entry/src/main/ets/common/Constants.ets       模型名 / 存储键
```

---

## 路线图

- [x] 板块一：DS 移动端体验的鸿蒙完整移植（本仓库现状）
- [ ] 补充完善「开发规范」文档
- [ ] 收集痛点、具体问题、总结灵感、设计功能（探索阶段，做加法）
- [ ] 板块二：学生学习 agent（注意力机制：提取可回溯、关键信息高亮、写入前确认、不确定标「待确认」）
- [ ] 板块三：养成系 AI 探索（云端记忆与拟人聊天）
- [ ] 寒假：整合阶段，做减法

---

*内容由 AI 生成，请仔细甄别 · DSeasy · 由 DeepSeek 驱动*
