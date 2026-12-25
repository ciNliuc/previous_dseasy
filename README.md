# DSEasy

DSEasy（知星轨）是一款由 DeepSeek 驱动的对话应用，包含 HarmonyOS 和 Android 两个原生客户端。

## 下载

| 平台 | 版本 | 发布包 |
| --- | --- | --- |
| HarmonyOS | 0.1.57 | [下载 HAP / APP](https://github.com/ciNliuc/previous_dseasy/releases/tag/harmony-v0.1.57) |
| Android | 0.1.0 | [下载 APK](https://github.com/ciNliuc/previous_dseasy/releases/tag/android-v0.1.0) |

## API Key

本仓库**不包含任何内置 API Key**。首次使用时，请在 App 的「设置 → 接口配置」中填写自己的 DeepSeek API Key。密钥只保存在本机。

## 源码目录

- [DSEasy For Harmony](<DSEasy For Harmony/README.md>)：HarmonyOS 原生客户端（ArkTS / ArkUI）。
- [DSEasy For Android](<DSEasy For Android/README.md>)：Android 原生客户端（Java）。工程会引用相邻 HarmonyOS 工程中的离线公式、图表和品牌资源，构建时请保留两个目录的相对位置。

## 公开范围

本仓库公开源码、README 和构建配置；内部协作日志、研发规范、测试证据、签名证书及口令不包含在仓库中。
