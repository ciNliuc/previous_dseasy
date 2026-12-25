// Theme：全 App 调色盘 + 玻璃配方——颜色一律取 Colors.xxx()（深浅色成对），玻璃材质按深浅色配对；applyStoredTheme 启动时把磁盘主题搬进内存。
import { Store } from '../service/Store';

export class Colors {
  // 坑：不要改颜色函数名——几十处界面按名字调用，改名等于全 App 掉色。
  static cameraControl(): string {
    return '#94000000';
  }

  // 坑：V1 按需订阅——用 Colors.xxx() 的组件必须 @StorageLink('isDark') 并真实读取一次，否则切主题不重画。
  static isDark(): boolean {
    const v = AppStorage.get<boolean>('isDark');
    return v === true;
  }

  // ---------- 基础色板：界面各部件的颜色（深色值在前 / 浅色值在后） ----------

  static bg(): string {
    return Colors.isDark() ? '#14161A' : '#FFFFFF';
  }

  static chatCanvas(): string {
    return Colors.bg();
  }

  static drawerCanvas(): string {
    return Colors.isDark() ? '#1B1D21' : '#F5F5F5';
  }

  static drawerShade(): LinearGradientOptions {
    const dark = Colors.isDark();
    return {
      direction: GradientDirection.Right,
      colors: [
        ['#00000000', 0],
        [dark ? '#08000000' : '#02000000', 0.4],
        [dark ? '#1A000000' : '#07000000', 0.75],
        [dark ? '#40000000' : '#12000000', 1]
      ]
    };
  }

  static bgAlpha(alpha: number): string {
    const base = Colors.bg();
    const a = Math.max(0, Math.min(255, Math.round(alpha * 255)));
    let hex = a.toString(16).toUpperCase();
    if (hex.length < 2) {
      hex = `0${hex}`;
    }
    return `#${hex}${base.substring(1)}`;
  }

  static textPrimary(): string {
    return Colors.isDark() ? '#E8EAED' : '#1F2329';
  }

  static textSecondary(): string {
    return Colors.isDark() ? '#9BA0A6' : '#8A8F99';
  }

  static placeholder(): string {
    return Colors.isDark() ? '#8A9099' : '#969CA6';
  }

  static brandSoft(): string {
    return Colors.isDark() ? '#2A3350' : '#EEF1FF';
  }

  static brand(): string {
    return Colors.isDark() ? '#7C93FF' : '#4D6BFE';
  }

  static record(): string {
    return Colors.isDark() ? '#FF6B70' : '#E5484D';
  }

  static userBubble(): string {
    return Colors.isDark() ? '#2F3B5C' : '#DCE6FF';
  }

  static chipBg(): string {
    return Colors.isDark() ? '#26292F' : '#F2F3F5';
  }

  static standardFill(): string {
    return Colors.isDark() ? '#26292F' : '#FFFFFF';
  }

  static standardShadow(): ShadowOptions {
    return { radius: 14, color: Colors.isDark() ? '#33000000' : '#17202736', offsetY: 3 };
  }

  // 深色下只收细白边，保持同一轮廓。
  static standardEdge(): BorderOptions {
    return { width: Colors.isDark() ? 0.5 : 1, color: Color.White };
  }

  static standardHint(): string {
    return Colors.isDark() ? '#ADB4BF' : '#656C78';
  }

  static chipActiveBg(): string {
    return Colors.isDark() ? '#2A3450' : '#E7EBFF';
  }

  static inputBg(): string {
    return Colors.isDark() ? '#1E2126' : '#FFFFFF';
  }

  static border(): string {
    return Colors.isDark() ? '#33363D' : '#E5E6EB';
  }

  static codeBg(): string {
    return Colors.isDark() ? '#26292F' : '#F6F8FA';
  }

  static divider(): string {
    return Colors.isDark() ? '#2A2D33' : '#F2F3F5';
  }

  static inlineCode(): string {
    return Colors.isDark() ? '#FF7B9C' : '#C7254E';
  }

  // ---------- 代码高亮的五种基本色 ----------

  static synKeyword(): string {
    return Colors.isDark() ? '#C792EA' : '#7C3AED';
  }

  static synString(): string {
    return Colors.isDark() ? '#8BD68C' : '#0A7D33';
  }

  static synComment(): string {
    return Colors.isDark() ? '#7D8590' : '#8A8F99';
  }

  static synNumber(): string {
    return Colors.isDark() ? '#F0B37E' : '#B45309';
  }

  static synFunc(): string {
    return Colors.isDark() ? '#7AA2F7' : '#1D4ED8';
  }

  static sessionActive(): string {
    return Colors.isDark() ? '#2A3450' : '#EFF3FE';
  }

  static sheetBg(): string {
    return Colors.isDark() ? '#14161A' : '#F7F8FA';
  }

  static pageBg(): string {
    return Colors.isDark() ? '#14161A' : '#F2F3F5';
  }

  static cardBg(): string {
    return Colors.isDark() ? '#1E2126' : '#FFFFFF';
  }

  // ---------- 固定材质（弹层和附件） ----------

  static glassColorMode(): ThemeColorMode {
    return Colors.isDark() ? ThemeColorMode.DARK : ThemeColorMode.LIGHT;
  }

  static glassTintThick(): string {
    return Colors.isDark() ? '#7A131619' : '#7AFFFFFF';
  }

  static glassBlurThin(): BlurStyle {
    return BlurStyle.COMPONENT_THIN;
  }

  static glassBlurThick(): BlurStyle {
    return BlurStyle.COMPONENT_THICK;
  }

  static glassEdge(): string {
    return Colors.isDark() ? '#2EFFFFFF' : '#B3FFFFFF';
  }

  static glassEdgeWidth(): number {
    return 0.25;
  }

  static glassShadow(): string {
    return Colors.isDark() ? '#73000000' : '#12000000';
  }

  static glassRadiusThin(): number {
    return 44;
  }

  static glassRadiusThick(): number {
    return 64;
  }

  static glassSaturation(): number {
    return 1.5;
  }

  static glassBrightness(): number {
    return 1.02;
  }

  // ---------- 设置类面板 ----------

  static panelBg(): string {
    return Colors.isDark() ? '#1C1F24' : '#FFFFFF';
  }

  static panelBlur(): BlurStyle {
    return BlurStyle.COMPONENT_THICK;
  }

  static panelEdge(): string {
    return Colors.isDark() ? '#26FFFFFF' : '#14000000';
  }

  static cardShadow(): string {
    return Colors.isDark() ? '#33000000' : '#14000000';
  }

  static panelShadow(): string {
    return Colors.isDark() ? '#66000000' : '#1F000000';
  }

  // ---------- 小控件 ----------

  static floatEdge(): string {
    return Colors.isDark() ? '#33FFFFFF' : '#1A000000';
  }

  static toolEdge(): string {
    return Colors.isDark() ? '#667C93FF' : '#334D6BFE';
  }

  static glassChip(): string {
    return Colors.isDark() ? '#4026292F' : '#4DFFFFFF';
  }

  static glassChipActive(): string {
    return Colors.isDark() ? '#4D2A3450' : '#59E7EBFF';
  }

  static pressed(): string {
    return Colors.isDark() ? '#1FFFFFFF' : '#0F000000';
  }

  // ---------- 侧栏材质 ----------

  static liquidTint(): string {
    return Colors.isDark() ? '#2EFFFFFF' : '#26FFFFFF';
  }

  static liquidSaturation(): number {
    return Colors.isDark() ? 1.35 : 2.2;
  }

  static liquidBrightness(): number {
    return Colors.isDark() ? 1.0 : 1.05;
  }

  static liquidTintOnSolid(): string {
    return Colors.isDark() ? '#26FFFFFF' : '#0F000000';
  }

  static liquidEdgeOnSolid(): string {
    return Colors.isDark() ? '#33FFFFFF' : '#1A000000';
  }

  static liquidEdge(): string {
    return Colors.isDark() ? '#3DFFFFFF' : '#1A000000';
  }

  static liquidShadow(): string {
    return Colors.isDark() ? '#66000000' : '#1F000000';
  }

  static auroraBlue(): string {
    return Colors.isDark() ? '#3D4D6BFE' : '#294D6BFE';
  }

  static auroraViolet(): string {
    return Colors.isDark() ? '#339B6BFF' : '#1F9B6BFF';
  }

  static auroraTeal(): string {
    return Colors.isDark() ? '#263CC8C8' : '#1A3CC8C8';
  }
}

// ---------- 启动时恢复主题（磁盘 → 内存，App 启动时调用一次） ----------
export function applyStoredTheme(): void {
  const mode = Store.themeMode;
  const sysDark = AppStorage.get<boolean>('systemDark') === true;
  const dark = mode === 'dark' || (mode === 'system' && sysDark);
  AppStorage.setOrCreate('themeMode', mode);
  AppStorage.setOrCreate('isDark', dark);
}
