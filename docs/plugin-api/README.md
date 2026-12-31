# DSEasy 插件开发指南

**开发者预览 0.1 · 2026-12-30**　面向插件作者、原生客户端和运行时开发者。本文由 DSEasy 项目维护。DeepSeek Harness 下文简称 DSH。

用一个声明描述功能，把实现留在经过审核的宿主中。搜图入口可以同时出现在侧栏和加号里。移除其中一个入口，另一个仍可用。模型要调用工具，必须走独立的注册和授权流程。

> 当前提供可校验的移动接口草案和可运行的桌面参考。鸿蒙、Android 加载器和插件市场尚未按此规范验收。本文不承诺直接安装 DSH 的 npm 插件。

| 你想完成什么 | 阅读顺序 |
| --- | --- |
| 做一个入口 | [首次接入](README.md) → [清单与界面](manifest.md) |
| 写一个模型工具 | [调用与错误](calls.md) → [DeepSeek API 适配](deepseek.md) |
| 实现手机端运行时 | [项目结构](architecture.md) → [上下文与生命周期](runtime.md) |
| 评审或发布 | [兼容与验收](compatibility.md) |

## 首次接入

解压完整文档包，在包含 `package.json` 的目录运行。示例使用 Node.js 24，首次安装开发依赖需要访问 npm。校验和示例执行均可离线完成，不需要 API Key。依赖只用于开发机，两个客户端都无需打包 Node.js。

```sh
npm ci --ignore-scripts --omit=optional --no-audit --no-fund
npm test
node checks/validate.cjs plugin examples/image-search.json examples/count.json
node checks/validate.cjs pair examples/count.json examples/call.json examples/ok.json
```

检查仅针对声明和样例，不能证明平台授权、安全隔离或设备兼容。最后一条输出 `PASS pair × 3`，代表一个清单、一个调用和一个结果通过配对检查。将结果中的数字 `3` 改成字符串 `"3"`，再次运行应失败。只检查 JSON 结构无法发现这种跨文件错误。

## 第一个界面动作

[搜图清单](examples/image-search.json)只声明打开页面。用户选图、授权、上传和检索都在宿主页面内完成。宿主必须先绑定同名的原生处理器。

```json
{
  "apiVersion": "0.1",
  "name": "org.example.images",
  "version": "1.0.0",
  "displayName": "搜图",
  "inject": ["host.image-search.v1"],
  "permissions": ["ui.present"],
  "actions": [{
    "id": "open",
    "label": "搜图",
    "icon": "search",
    "slots": ["sidebar.quick", "composer.more", "welcome.recommend", "chat.orbit"]
  }]
}
```

```sh
node checks/validate.cjs pair examples/image-search.json examples/open.json examples/opened.json
```

准备自己的插件时替换示例命名空间，保留稳定 ID，选择需要的插槽。将声明、原生处理器、授权说明和测试样例一并提交给宿主维护者审核。单独复制 JSON 不会获得执行能力。

## 第一个模型工具

[计数清单](examples/count.json)声明参数和输出类型。[参考插件](examples/counter.cjs)用真实的 `defineTool` 实现 Unicode 码点计数。[调用](examples/call.json)中的「你好🌱」返回整数 3，面向模型的文本是「3」。这两种表示各有用途。

安装可选的 DSH 依赖后执行集成检查。如包源暂时没有指定预览版本，请使用已安装的同版本发行包，勿以跳过测试代替通过。

```sh
npm ci --include=optional --ignore-scripts --no-audit --no-fund
npm run test:dsh
```

检查在内存中创建 Cordis 上下文及 DSH 工具服务，覆盖依赖等待、工具注册、参数错误、取消、拒绝、清理与重新加载。不会启动桌面端、访问模型或修改设备数据。

## 规范的效力

“必须”表示通过该项兼容性检查的条件，“建议”表示允许等效实现，“实验”表示后续可能替换。0.1 只约定插件边界。Agent 记忆、上下文压缩、工作流、会话存储及传输方案保留实验空间。各版本支持范围见[兼容与验收](compatibility.md)。
