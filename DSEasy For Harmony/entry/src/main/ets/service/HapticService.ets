import { vibrator } from '@kit.SensorServiceKit';

/**
 * 统一触感反馈：只服务明确的用户操作，不在流式输出或自动任务中触发。
 * 系统预设不可用时退回短时长震动；任何失败都只记日志，不影响业务动作。
 */
export class HapticService {
  private static lastTapAt: number = 0;

  private static play(label: string, effectId: string, fallbackMs: number,
    usage: vibrator.Usage, throttleTap: boolean = false, forceTime: boolean = false): void {
    if (AppStorage.get<boolean>('hapticEnabled') === false) {
      return;
    }
    const now = Date.now();
    if (throttleTap && now - HapticService.lastTapAt < 55) {
      return;
    }
    if (throttleTap) {
      HapticService.lastTapAt = now;
    }

    let presetSupported = false;
    try {
      presetSupported = !forceTime && vibrator.isSupportEffectSync(effectId);
    } catch (e) {
      // 老系统或不完整能力设备直接走 time 兜底，不阻断操作。
      console.warn(`知星轨 触感 ${label} 预设检测失败: ${JSON.stringify(e)}`);
    }

    const effect: vibrator.VibrateEffect = presetSupported
      ? { type: 'preset', effectId: effectId, count: 1 }
      : { type: 'time', duration: fallbackMs };
    const mode = presetSupported ? `preset:${effectId}` : `time:${fallbackMs}ms`;
    try {
      vibrator.startVibration(effect, { id: 0, usage: usage })
        .then(() => {
          console.info(`知星轨 触感 ${label} ${mode}`);
        })
        .catch((e: Error) => {
          console.warn(`知星轨 触感 ${label} 触发失败: ${e.message}`);
        });
    } catch (e) {
      console.warn(`知星轨 触感 ${label} 触发异常: ${JSON.stringify(e)}`);
    }
  }

  /** 普通开关、轻量选择；55ms 节流避免连续点击堆叠。 */
  static tap(): void {
    HapticService.play('轻触', vibrator.HapticFeedback.EFFECT_SOFT, 12, 'physicalFeedback', true);
  }

  /** 长按、引用等“选中了一个对象”的反馈。 */
  static selection(): void {
    HapticService.play('选择', vibrator.HapticFeedback.EFFECT_SHARP, 20, 'physicalFeedback');
  }

  /** 发送、停止、重新生成等明确确认动作。 */
  static confirm(): void {
    HapticService.play('确认', vibrator.HapticFeedback.EFFECT_HARD, 28, 'physicalFeedback');
  }

  /** 已成功完成的复制、保存、导入或导出。 */
  static success(): void {
    HapticService.play('成功', vibrator.HapticFeedback.EFFECT_NOTICE_SUCCESS, 45, 'notification');
  }

  /** 用户即将执行删除、清空或覆盖等危险操作。
   *  坑：系统 haptic.notice.warning 预设在真机上是三连振；危险确认只给一次明确震动（65ms 单脉冲）。 */
  static warning(): void {
    HapticService.play('警告', vibrator.HapticFeedback.EFFECT_NOTICE_WARNING, 65, 'notification', false, true);
  }

  /** 已发生的录音、朗读、导入或导出失败；用户主动取消不触发。 */
  static failure(): void {
    HapticService.play('失败', vibrator.HapticFeedback.EFFECT_NOTICE_FAILURE, 90, 'notification');
  }
}
