// 工具组的升起与收回共用时序，调用方只负责各入口的位移和触摸范围。
export class ToolWave {
  static readonly lift: number = 96;
  static readonly panelMs: number = 340;
  static readonly itemMs: number = 300;
  static readonly gapMs: number = 48;

  static item(open: boolean, index: number, count: number): AnimateParam {
    const order = open ? index : count - 1 - index;
    return {
      duration: ToolWave.itemMs, delay: order * ToolWave.gapMs,
      curve: open ? Curve.EaseOut : Curve.EaseInOut
    };
  }

  static trigger(): AnimateParam {
    return { duration: 230, curve: Curve.EaseOut };
  }

  static panel(open: boolean): AnimateParam {
    return { duration: ToolWave.panelMs, curve: open ? Curve.EaseOut : Curve.EaseInOut };
  }
}
