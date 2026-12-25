import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { wantAgent, WantAgent } from '@kit.AbilityKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';

// 后台保活：生成期间申请长时任务（dataTransfer）维持后台运行资格，切后台不中断流式输出。
// 坑：必须 module.json5 配 backgroundModes + KEEP_BACKGROUND_RUNNING 权限，start/stop 成对、调用幂等。
export class BackgroundKeepAlive {
  private static running: boolean = false;
  private static agent: WantAgent | null = null;

  static async start(context: common.UIAbilityContext): Promise<void> {
    if (BackgroundKeepAlive.running) {
      return;
    }
    try {
      if (BackgroundKeepAlive.agent === null) {
        const info: wantAgent.WantAgentInfo = {
          wants: [
            {
              bundleName: context.abilityInfo.bundleName,
              abilityName: context.abilityInfo.name
            }
          ],
          actionType: wantAgent.OperationType.START_ABILITY,
          requestCode: 0,
          actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
        };
        BackgroundKeepAlive.agent = await wantAgent.getWantAgent(info);
      }
      await backgroundTaskManager.startBackgroundRunning(
        context,
        backgroundTaskManager.BackgroundMode.DATA_TRANSFER,
        BackgroundKeepAlive.agent as WantAgent
      );
      BackgroundKeepAlive.running = true;
      console.info('知星轨 保活 已申请长时任务（dataTransfer）');
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`知星轨 保活 申请失败 code=${err.code} msg=${err.message}`);
    }
  }

  static async stop(context: common.UIAbilityContext): Promise<void> {
    if (!BackgroundKeepAlive.running) {
      return;
    }
    try {
      await backgroundTaskManager.stopBackgroundRunning(context);
      BackgroundKeepAlive.running = false;
      console.info('知星轨 保活 已结束长时任务');
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`知星轨 保活 结束失败 code=${err.code} msg=${err.message}`);
      // 失败也要清 running 标记，否则下一轮永远申请不了
      BackgroundKeepAlive.running = false;
    }
  }
}
