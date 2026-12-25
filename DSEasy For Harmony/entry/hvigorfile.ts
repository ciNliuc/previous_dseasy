import { hapTasks } from '@ohos/hvigor-ohos-plugin';

/**
 * 文件：hvigorfile.ts —— 主模块 entry 的构建脚本
 * 【这个文件管什么】
 *   hvigor（鸿蒙官方构建工具，作用相当于安卓的 Gradle）在 entry 模块
 *   这一层的配置：把 ets 代码、资源、配置打成一个 HAP
 *   （鸿蒙的安装包，相当于安卓的 apk）。
 *
 * 【不懂代码的同学只需要知道】
 *   把根目录那份当成「总包工头说明书」，这份就是「这一个房间的施工单」：
 *   它只说一句「这个模块打成安装包，用官方标准流程」。
 *   真正精细的开关（签名、SDK 版本、混淆）都不在这里，
 *   而在 build-profile.json5 和 module.json5 里。
 *
 * 【读代码的人先看这里】
 *   - hapTasks：模块级任务集（编译 ArkTS → 打包 HAP → 签名），
 *     与根目录的 appTasks（工程级）分工不同，不能互换。
 *   - system 是内置插件，官方注明不可修改；plugins 留空表示没有额外构建逻辑。
 *   - 本文件改动极少；新增模块时复制一份、把 import 换成对应的 tasks 即可。
 */
export default {
    system: hapTasks,  /* Built-in plugin of Hvigor. It cannot be modified. */
    plugins: []        /* Custom plugin to extend the functionality of Hvigor. */
}
