import { appTasks } from '@ohos/hvigor-ohos-plugin';

/**
 * 文件：hvigorfile.ts —— 工程级构建脚本（根目录）
 * 【这个文件管什么】
 *   hvigor（鸿蒙官方构建工具，作用相当于安卓的 Gradle）的项目级配置。
 *   它决定「整个工程按什么规则编译、打包、签名」。
 *
 * 【不懂代码的同学只需要知道】
 *   把它想成装修队的「总包工头说明书」：
 *   真正的刷墙砌砖（编译、压缩、签名）由官方工具自己完成，
 *   这张纸只负责说一句「按官方标准流程来」。
 *   所以它正文只有 4 行，平时几乎不用改。
 *   改它属于「动地基」：改错会让整个工程构建失败，非必要别碰。
 *
 * 【读代码的人先看这里】
 *   - appTasks：工程级任务集（构建 App 包 / 汇总各模块的 HAP），
 *     来自 @ohos/hvigor-ohos-plugin，由 DevEco 自动装配，不用手写依赖。
 *   - 主模块 entry 用的是 entry/hvigorfile.ts 里的 hapTasks，两者别搞混：
 *     根目录管「整个工程」，entry 目录管「这一个安装包」。
 *   - system 字段是内置插件，官方注明不可修改；
 *     plugins 是自定义插件的扩展位，本工程没有自定义构建逻辑，所以留空数组。
 *   - 真要改构建行为，优先改 build-profile.json5（声明式配置），
 *     而不是往这里写代码。
 */
export default {
    system: appTasks,  /* Built-in plugin of Hvigor. It cannot be modified. */
    plugins: []        /* Custom plugin to extend the functionality of Hvigor. */
}
