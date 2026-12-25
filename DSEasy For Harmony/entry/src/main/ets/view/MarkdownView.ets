// MarkdownView：AI 回复正文的 Markdown 排版引擎（parse 切块、build 按块排版）。
// 流式增量逐字到达按 120ms 节流重排；块级公式/流程图交 RichBlock 用 Web 渲染。

// ---------- 分区：依赖导入 ----------
import { pasteboard } from '@kit.BasicServicesKit';
import { Colors } from '../common/Theme';
import { normalizeInlineMath } from '../common/Latex';
import { CodeHighlight, CodeSeg } from '../common/CodeHighlight';
import { RichBlock } from './RichBlock';
import { LengthMetrics, promptAction } from '@kit.ArkUI';

// ---------- 分区：数据结构（块 / 行内片段） ----------
class MdBlock {
  type: string = 'p';
  text: string = '';
  lang: string = '';
  rows: string[][] = [];
}

class MdSeg {
  text: string = '';
  bold: boolean = false;
  code: boolean = false;
  cite: number = 0;
}

function splitMatrixMath(text: string): MatrixPiece[] | null {
  const re = /(\$\$[\s\S]*?\$\$|\\\[[\s\S]*?\\\]|\\\([\s\S]*?\\\)|\$[^$\n]+\$)/;
  const parts = text.split(re);
  if (parts.length <= 1) {
    return null;
  }
  const out: MatrixPiece[] = [];
  let found = false;
  for (let i = 0; i < parts.length; i++) {
    const piece = parts[i];
    if (piece === undefined || piece.length === 0) {
      continue;
    }
    const isMath = i % 2 === 1;
    if (isMath && piece.indexOf('\\begin{') >= 0) {
      found = true;
      out.push(new MatrixPiece(stripMathDelims(piece), true));
    } else {
      out.push(new MatrixPiece(piece, false));
    }
  }
  return found ? out : null;
}

function stripMathDelims(piece: string): string {
  let s = piece.trim();
  if (s.startsWith('$$') && s.endsWith('$$')) {
    return s.substring(2, s.length - 2).trim();
  }
  if (s.startsWith('\\[') && s.endsWith('\\]')) {
    return s.substring(2, s.length - 2).trim();
  }
  if (s.startsWith('\\(') && s.endsWith('\\)')) {
    return s.substring(2, s.length - 2).trim();
  }
  if (s.startsWith('$') && s.endsWith('$')) {
    return s.substring(1, s.length - 1).trim();
  }
  return s;
}

class MatrixPiece {
  text: string = '';
  math: boolean = false;

  constructor(text: string, math: boolean) {
    this.text = text;
    this.math = math;
  }
}

// ---------- 分区：组件状态（主题开关 / 输入文本 / 切块结果） ----------
@Component
export struct MarkdownView {

  @StorageLink('isDark') isDark: boolean = false;
  @Prop @Watch('onTextChange') text: string = '';
  @State private blocks: MdBlock[] = [];
  @Prop citeCount: number = 0;
  @Prop quiet: boolean = false;
  @Prop allowQuote: boolean = true;
  @StorageProp('selectionReset') resetKey: number = 0;
  @StorageProp('statusBarH') statusBarH: number = 0;
  @StorageProp('navBarH') navBarH: number = 0;
  @State private fullOpen: boolean = false;
  @State private fullType: string = 'code';
  @State private fullLang: string = '';
  @State private fullCode: string = '';
  onCite: (n: number) => void = () => {};
  onQuote: (t: string, blockText: string, blockIndex: number) => void = () => {};
  private static readonly QUOTE_ID: TextMenuItemId = TextMenuItemId.of('zhixinggui_quote');

// ---------- 分区：生命周期（首次出现 / 文字变化） ----------
  private parseTimer: number = -1;
  private parsePending: boolean = false;

  aboutToAppear(): void {
    this.blocks = MarkdownView.parse(this.text);
  }

  onTextChange(): void {
    this.requestParse();
  }

  private requestParse(): void {
    if (this.parseTimer >= 0) {
      this.parsePending = true;
      return;
    }
    this.blocks = MarkdownView.parse(this.text);
    this.parseTimer = setTimeout(() => {
      this.parseTimer = -1;
      if (this.parsePending) {
        this.parsePending = false;
        this.requestParse();
      }
    }, 120);
  }

  static parse(src: string): MdBlock[] {
    const blocks: MdBlock[] = [];
    const lines = src.split('\n');
    let mode = 'none';
    let fenceLang = '';
    let buf: string[] = [];

    const pushBuffer = (): void => {
      const b = new MdBlock();
      if (mode === 'fence' && fenceLang === 'mermaid') {
        b.type = 'mermaid';
      } else if (mode === 'math') {
        b.type = 'math';
      } else {
        b.type = 'code';
        b.lang = fenceLang;
      }
      b.text = buf.join('\n');
      blocks.push(b);
      buf = [];
    };

    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];
      const trimmed = line.trim();

      if (mode === 'fence') {
        if (trimmed.startsWith('```')) {
          pushBuffer();
          mode = 'none';
          fenceLang = '';
        } else {
          buf.push(line);
        }
        continue;
      }
      if (mode === 'math') {
        let closer = '';
        if (trimmed === '$$' || trimmed === '\\]') {
          closer = trimmed;
        } else if (trimmed.endsWith('$$') && trimmed.length > 2) {
          closer = '$$';
          buf.push(trimmed.substring(0, trimmed.length - 2));
        } else if (trimmed.endsWith('\\]') && trimmed.length > 2) {
          closer = '\\]';
          buf.push(trimmed.substring(0, trimmed.length - 2));
        }
        if (closer.length > 0) {
          pushBuffer();
          mode = 'none';
        } else {
          buf.push(line);
        }
        continue;
      }

      // 坑：流式半截行不「按住」等换行，先渲染靠容错兜底——块级标记都要求带结尾空格（判 '## '），
      // 半截行先当普通段、补全后才升级；代价是极小概率闪一次，收益是文字永远不卡。
      if (trimmed.startsWith('```')) {
        mode = 'fence';
        fenceLang = trimmed.substring(3).trim();
        continue;
      }
      if (trimmed === '$$' || trimmed === '\\[') {
        mode = 'math';
        continue;
      }
      if (trimmed.startsWith('$$') && trimmed.endsWith('$$') && trimmed.length > 4) {
        const b = new MdBlock();
        b.type = 'math';
        b.text = trimmed.substring(2, trimmed.length - 2);
        blocks.push(b);
        continue;
      }
      if (trimmed.startsWith('\\[') && trimmed.endsWith('\\]') && trimmed.length > 4) {
        const b = new MdBlock();
        b.type = 'math';
        b.text = trimmed.substring(2, trimmed.length - 2);
        blocks.push(b);
        continue;
      }

      if (trimmed.startsWith('|') && trimmed.indexOf('|', 1) > 0) {
        const tb = new MdBlock();
        tb.type = 'table';
        let j = i;
        while (j < lines.length && lines[j].trim().startsWith('|')) {
          const rowLine = lines[j].trim();
          const isSeparator = /^\|[\s:|-]+\|$/.test(rowLine);
          if (!isSeparator) {
            const cells: string[] = [];
            const raw = rowLine.split('|').slice(1, -1);
            for (const c of raw) {
              cells.push(MarkdownView.cleanCell(c.trim()));
            }
            if (cells.length > 0) {
              tb.rows.push(cells);
            }
          }
          j++;
        }
        if (tb.rows.length > 0) {
          blocks.push(tb);
          i = j - 1;
          continue;
        }
      }

      const b = new MdBlock();
      // 坑：标题必须先判 ### 再判 ## 再判 #，顺序反了长标记会被短标记前缀吃掉
      if (trimmed.startsWith('### ')) {
        b.type = 'h3';
        b.text = trimmed.substring(4);
      } else if (trimmed.startsWith('## ')) {
        b.type = 'h2';
        b.text = trimmed.substring(3);
      } else if (trimmed.startsWith('# ')) {
        b.type = 'h1';
        b.text = trimmed.substring(2);
      } else if (trimmed.startsWith('> ')) {
        b.type = 'quote';
        b.text = trimmed.substring(2);
      } else if (trimmed.startsWith('- ') || trimmed.startsWith('* ')) {
        b.type = 'li';
        b.text = trimmed.substring(2);
      } else if (/^\d+\.\s/.test(trimmed)) {
        b.type = 'li';
        b.text = trimmed.replace(/^\d+\.\s/, '');
      } else if (trimmed.length === 0) {
        continue;
      } else {
        b.type = 'p';
        b.text = trimmed;
      }
      blocks.push(b);
    }
    if (mode !== 'none') {
      pushBuffer();
    }
    const out: MdBlock[] = [];
    for (const b of blocks) {
      if (b.type === 'code' || b.type === 'math' || b.type === 'mermaid') {
        out.push(b);
        continue;
      }
      const pieces = splitMatrixMath(b.text);
      if (pieces === null) {
        b.text = normalizeInlineMath(b.text);
        out.push(b);
        continue;
      }
      for (const piece of pieces) {
        if (piece.text.trim().length === 0) {
          continue;
        }
        const nb = new MdBlock();
        if (piece.math) {
          nb.type = 'math';
          nb.text = piece.text;
        } else {
          nb.type = b.type;
          nb.text = normalizeInlineMath(piece.text);
        }
        out.push(nb);
      }
    }
    return out;
  }

  static parseInline(text: string, citeCount: number = 0): MdSeg[] {
    const segs: MdSeg[] = [];
    // [citation:N] 是服务端引用在正文里的标记；旧模型也可能直接写 [N]，两者都收成圆形/胶囊数字徽标。
    const re = /\*\*(.+?)\*\*|`([^`]+)`|\[citation:(\d+)\]|\[(\d{1,2})\]/g;
    let last = 0;
    let m = re.exec(text);
    while (m !== null) {
      const hit = m as RegExpExecArray;
      if (hit.index > last) {
        const plain = new MdSeg();
        plain.text = text.substring(last, hit.index);
        segs.push(plain);
      }
      const seg = new MdSeg();
      if (hit[1] !== undefined) {
        seg.text = hit[1];
        seg.bold = true;
      } else if (hit[2] !== undefined) {
        seg.text = hit[2];
        seg.code = true;
      } else {
        const raw = hit[3] !== undefined ? hit[3] : hit[4];
        const n = parseInt(raw);
        if (n >= 1 && n <= citeCount) {
          // 角标内留白把底纹撑成接近圆形；外层再留透明间隙，避免相邻角标连成一条。
          seg.text = `\u00A0${n}\u00A0`;
          seg.cite = n;
        } else {
          seg.text = hit[0];
        }
      }
      if (seg.cite > 0) {
        const prevSeg = segs.length > 0 ? segs[segs.length - 1] : undefined;
        if (prevSeg === undefined || !prevSeg.text.endsWith('\u200A')) {
          const before = new MdSeg();
          before.text = '\u200A';
          segs.push(before);
        }
        segs.push(seg);
        const after = new MdSeg();
        after.text = '\u200A';
        segs.push(after);
      } else {
        segs.push(seg);
      }
      last = re.lastIndex;
      m = re.exec(text);
    }
    if (last < text.length) {
      const tail = new MdSeg();
      tail.text = text.substring(last);
      segs.push(tail);
    }
    return segs;
  }

  static copyCode(code: string): void {
    const board = pasteboard.getSystemPasteboard();
    board.setDataSync(pasteboard.createPlainTextData(code));
    promptAction.showToast({ message: '代码已复制' });
  }

  @Builder
  richText(text: string, size: number, color: string, bold: boolean, blockIndex: number) {
    Text() {
      ForEach(MarkdownView.parseInline(text, this.citeCount), (seg: MdSeg) => {
        if (seg.cite > 0) {
          Span(seg.text)
            .fontSize(Math.max(9, Math.round(size * 0.63)))
            .fontColor(Colors.brand())
            .fontWeight(FontWeight.Medium)
            // 圆角胶囊：标准化的圆形/胶囊角标，沿用主题蓝而不是直角文字底色。
            .textBackgroundStyle({ color: Colors.brandSoft(), radius: 20 })
            .baselineOffset(LengthMetrics.vp(4))
            .onClick(() => {
              this.onCite(seg.cite);
            })
        } else {
          Span(seg.text)
            .fontSize(seg.code ? size - 1 : size)
            .fontColor(seg.code ? Colors.inlineCode() : color)
            .fontWeight(bold || seg.bold ? FontWeight.Bold : FontWeight.Normal)
            .fontFamily(seg.code ? 'monospace' : '')
        }
      }, (seg: MdSeg, index: number) => `${index}_${seg.cite}_${seg.text.length}`)
    }
    .lineHeight(Math.round(size * 1.6))
    .width('100%')
    .copyOption(CopyOptions.LocalDevice)
    .priorityGesture(
      TapGesture({ count: 2 })
        .onAction(() => {
          const t = AppStorage.get<number>('barToggleTick');
          AppStorage.setOrCreate('barToggleTick', (t !== undefined ? t : 0) + 1);
        })
    )
    // 坑：菜单全文必须与实际显示的 Span 一致（角标也会显示为数字），否则引用选区错位。
    .editMenuOptions(this.selectionMenu(MarkdownView.plainOf(text, this.citeCount), blockIndex))
    .onTextSelectionChange((start: number, end: number) => {
      console.info(`知星轨 选区变化 ${start}-${end}`);
      AppStorage.setOrCreate('textSelecting', end > start);
    })
  }

  private proseGroups(): MdBlock[] {
    const out: MdBlock[] = [];
    let buffer: MdBlock | null = null;
    let lastLi = false;
    const push = (): void => {
      if (buffer !== null) {
        out.push(buffer);
        buffer = null;
      }
      lastLi = false;
    };
    for (const b of this.blocks) {
      const prose = b.type === 'p' || b.type === 'li';
      if (!prose) {
        push();
        out.push(b);
        continue;
      }
      if (buffer === null) {
        buffer = new MdBlock();
        buffer.type = 'p';
        buffer.text = b.type === 'li' ? `• ${b.text}` : b.text;
      } else {
        const sep = (b.type === 'li' && lastLi) ? '\n' : '\n\n';
        buffer.text = `${buffer.text}${sep}${b.type === 'li' ? '• ' : ''}${b.text}`;
      }
      lastLi = b.type === 'li';
    }
    push();
    return out;
  }

  private static plainOf(text: string, citeCount: number = 0): string {
    return MarkdownView.parseInline(text, citeCount).map((seg: MdSeg) => seg.text).join('');
  }

  private selectionMenu(full: string, blockIndex: number): EditMenuOptions {
    return {
      onCreateMenu: (menuItems: Array<TextMenuItem>): Array<TextMenuItem> => {
        const out: Array<TextMenuItem> = menuItems.slice(0);
        if (this.allowQuote) {
          out.push({ content: '引用', id: MarkdownView.QUOTE_ID });
        }
        return out;
      },
      onMenuItemClick: (menuItem: TextMenuItem, range: TextRange): boolean => {
        if (`${menuItem.content}` !== '引用') {
          return false;
        }
        const s0 = range.start !== undefined ? range.start : 0;
        const e0 = range.end !== undefined ? range.end : full.length;
        let picked = full.slice(s0, e0).trim();
        if (picked.length === 0) {
          picked = full.trim();
        }
        if (picked.length > 0) {
          this.onQuote(picked, full, blockIndex);
        }
        return true;
      }
    };
  }

  private static cleanCell(raw: string): string {
    let t = normalizeInlineMath(raw);
    t = t.replace(/\$/g, '');
    t = t.replace(/\\(?:text|mathrm|mathbf|mathit|operatorname)\{([^{}]*)\}/g, '$1');
    t = t.replace(/\\[a-zA-Z]+\{([^{}]*)\}/g, '$1');
    t = t.replace(/\\([a-zA-Z]+)/g, '$1');
    t = t.replace(/\\([_%&#{}])/g, '$1');
    return t.replace(/\s+/g, ' ').trim();
  }

  private colWeight(rows: string[][], c: number): number {
    let maxLen = 1;
    for (const row of rows) {
      if (c < row.length && row[c].length > maxLen) {
        maxLen = row[c].length;
      }
    }
    return Math.min(6, Math.max(1, Math.round(maxLen / 4)));
  }

  @Builder
  tableView(b: MdBlock, blockIndex: number) {
    Column() {
      ForEach(b.rows, (row: string[], rIdx: number) => {
        Row() {
          ForEach(row, (cell: string, cIdx: number) => {
            Column() {
              this.richText(cell, this.quiet ? 13 : 14, this.bodyColor(), rIdx === 0, blockIndex)
            }
            .padding({ left: 8, right: 8, top: 6, bottom: 6 })
            .layoutWeight(this.colWeight(b.rows, cIdx))
          }, (cell: string, cIdx: number) => `${rIdx}_${cIdx}_${cell.length}`)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .backgroundColor(rIdx === 0 ? Colors.chipBg() : Color.Transparent)
        .border({
          width: { bottom: rIdx === b.rows.length - 1 ? 0 : 0.5 },
          color: Colors.divider()
        })
      }, (row: string[], rIdx: number) => `${rIdx}_${row.length}`)
    }
    .width('100%')
    .borderRadius(8)
    .border({ width: 0.5, color: Colors.divider() })
    .clip(true)
  }

// ---------- 分区：界面渲染（build） ----------
  private bodyColor(): string {
    return this.quiet ? Colors.textSecondary() : Colors.textPrimary();
  }

  private fullscreenLabel(): string {
    if (this.fullType === 'mermaid') {
      return 'mermaid';
    }
    return this.fullLang.length > 0 ? this.fullLang : 'code';
  }

  private openFullscreen(type: string, lang: string, code: string): void {
    this.fullType = type;
    this.fullLang = lang;
    this.fullCode = code;
    this.fullOpen = true;
  }

  // 代码块 / Mermaid 共用标题框：左边形式，右边复制和全屏。
  @Builder
  codeHeader(label: string, code: string, type: string) {
    Row() {
      Text(label.length > 0 ? label : 'code')
        .fontSize(this.quiet ? 11 : 12)
        .fontColor(Colors.textSecondary())
        .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.rectangle_on_rectangle'))
        .fontSize(this.quiet ? 15 : 16)
        .fontColor([Colors.textSecondary()])
        .padding(6)
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          MarkdownView.copyCode(code);
        })
      SymbolGlyph($r('sys.symbol.fullscreen'))
        .fontSize(this.quiet ? 15 : 16)
        .fontColor([Colors.textSecondary()])
        .padding(6)
        .clickEffect({ level: ClickEffectLevel.LIGHT })
        .onClick(() => {
          this.openFullscreen(type, label.length > 0 ? label : 'code', code);
        })
    }
    .width('100%')
    .padding({ left: 12, right: 4, top: this.quiet ? 4 : 6, bottom: this.quiet ? 4 : 6 })
    .border({ width: { bottom: 0.5 }, color: Colors.divider() })
  }

  @Builder
  fullscreenCodeBody() {
    Scroll() {
      Scroll() {
        Text() {
          ForEach(CodeHighlight.split(this.fullCode, this.fullLang), (seg: CodeSeg, i: number) => {
            Span(seg.text)
              .fontSize(14)
              .fontFamily('monospace')
              .fontColor(seg.color)
          }, (seg: CodeSeg, i: number) => `${i}_${seg.text.length}`)
        }
        .lineHeight(22)
        .padding({ left: 16, right: 16, top: 10, bottom: 16 + this.navBarH })
        .copyOption(CopyOptions.LocalDevice)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
    }
    .scrollable(ScrollDirection.Vertical)
    .scrollBar(BarState.Off)
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  fullscreenViewer() {
    Column() {
      Row() {
        Text(this.fullscreenLabel())
          .fontSize(14)
          .fontColor(Colors.textSecondary())
          .layoutWeight(1)
        SymbolGlyph($r('sys.symbol.rectangle_on_rectangle'))
          .fontSize(18)
          .fontColor([Colors.textSecondary()])
          .padding(8)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            MarkdownView.copyCode(this.fullCode);
          })
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(18)
          .fontColor([Colors.textPrimary()])
          .padding(8)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            this.fullOpen = false;
          })
      }
      .width('100%')
      .padding({ left: 16, right: 6, top: this.statusBarH + 8, bottom: 8 })

      if (this.fullType === 'mermaid') {
        Scroll() {
          RichBlock({ type: 'mermaid', code: this.fullCode })
        }
        .scrollable(ScrollDirection.Vertical)
        .scrollBar(BarState.Off)
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 8, right: 8, bottom: this.navBarH + 12 })
      } else {
        this.fullscreenCodeBody()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Colors.bg())
  }

  build() {
    Column({ space: this.quiet ? 8 : 10 }) {
      ForEach(this.proseGroups(), (b: MdBlock, index: number) => {
        if (b.type === 'math') {
          RichBlock({ type: b.type, code: b.text })
        } else if (b.type === 'mermaid') {
          Column() {
            this.codeHeader('mermaid', b.text, 'mermaid')
            RichBlock({ type: 'mermaid', code: b.text })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .borderRadius(10)
          .backgroundColor(Colors.codeBg())
          .border({ width: 0.5, color: Colors.border() })
          .clip(true)
        } else if (b.type === 'code') {
          Column() {
            this.codeHeader(b.lang.length > 0 ? b.lang : 'code', b.text, 'code')

            Scroll() {
              Text() {
                ForEach(CodeHighlight.split(b.text, b.lang), (seg: CodeSeg, i: number) => {
                  Span(seg.text)
                    .fontSize(this.quiet ? 12 : 13)
                    .fontFamily('monospace')
                    .fontColor(seg.color)
                }, (seg: CodeSeg, i: number) => `${i}_${seg.text.length}`)
              }
                .lineHeight(this.quiet ? 18 : 20)
                .padding({ left: 12, right: 12, top: this.quiet ? 4 : 6, bottom: this.quiet ? 8 : 10 })
                .copyOption(CopyOptions.LocalDevice)
                .editMenuOptions(this.selectionMenu(b.text, index))
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .borderRadius(10)
          .backgroundColor(Colors.codeBg())
          .border({ width: 0.5, color: Colors.border() })
          .clip(true)
        } else if (b.type === 'h1') {
          this.richText(b.text, this.quiet ? 18 : 21, this.bodyColor(), true, index)
        } else if (b.type === 'h2') {
          this.richText(b.text, this.quiet ? 16 : 19, this.bodyColor(), true, index)
        } else if (b.type === 'h3') {
          this.richText(b.text, this.quiet ? 15 : 17, this.bodyColor(), true, index)
        } else if (b.type === 'quote') {
          Row() {
            this.richText(b.text, this.quiet ? 14 : 15, Colors.textSecondary(), false, index)
          }
          .width('100%')
          .padding({ left: 10 })
          .border({ width: { left: 3 }, color: Colors.border() })
        } else if (b.type === 'li') {
          Row({ space: 8 }) {
            Text('•')
              .fontSize(this.quiet ? 13 : 15)
              .fontColor(this.quiet ? Colors.textSecondary() : Colors.brand())
            Column() {
              this.richText(b.text, this.quiet ? 14 : 16, this.bodyColor(), false, index)
            }
            .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        } else if (b.type === 'table') {
          this.tableView(b, index)
        } else {
          this.richText(b.text, this.quiet ? 14 : 16, this.bodyColor(), false, index)
        }
      // key 性能关键别随便改：用「主题_类型_长度」而非全文——全文会让 key 每进一个字就变、整块反复销毁重建（闪烁+卡顿）
      }, (b: MdBlock, index: number) => {
        // 坑：公式/流程图 key 不带 resetKey，否则每次点击都会重挂 Web 容器、公式闪一下
        const rebuildToken = (b.type === 'math' || b.type === 'mermaid') ? 0 : this.resetKey;
        return `${this.isDark ? 'd' : 'l'}_${rebuildToken}_${index}_${b.type}_${b.text.length}`;
      })
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .opacity(this.isDark ? 1 : 1)
    .bindContentCover(this.fullOpen, this.fullscreenViewer(), {
      modalTransition: ModalTransition.DEFAULT,
      backgroundColor: Colors.bg(),
      onDisappear: () => {
        this.fullOpen = false;
      }
    })
  }
}
