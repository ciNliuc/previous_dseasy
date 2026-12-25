import { Colors } from './Theme';

// CodeHighlight：代码块轻量语法高亮——关键字表 + 合并正则切片段着色，零依赖、尽力而为（颜色错不影响复制）。

export class CodeSeg {
  text: string = '';
  color: string = '';
  constructor(text: string, color: string) {
    this.text = text;
    this.color = color;
  }
}

export class CodeHighlight {
  private static readonly KEYWORDS: string =
    'fun val var if else when for while do return break continue class object interface ' +
    'enum data sealed open override private public protected internal abstract ' +
    'suspend inline lateinit companion init constructor this super null true false ' +
    'package import try catch finally throw throws new static final void int long ' +
    'double float boolean char String byte short const let function typeof instanceof ' +
    'def elif pass lambda yield async await with as is in not and or from global ' +
    'struct typedef union unsigned sizeof switch case default goto extern volatile ' +
    'template namespace using public private protected smart cast';

  static split(code: string, lang: string): CodeSeg[] {
    const out: CodeSeg[] = [];
    const re = /(\/\/[^\n]*|#[^\n]*|--[^\n]*)|("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`)|(\b\d+(?:\.\d+)?\b)|([A-Za-z_$][A-Za-z0-9_$]*)|([\s\S])/g;
    const kws = CodeHighlight.KEYWORDS.split(' ');
    let m = re.exec(code);
    let last = 0;
    while (m !== null) {
      const start = m.index;
      if (start > last) {
        out.push(new CodeSeg(code.substring(last, start), Colors.textPrimary()));
      }
      if (m[1] !== undefined) {
        out.push(new CodeSeg(m[1], Colors.synComment()));
      } else if (m[2] !== undefined) {
        out.push(new CodeSeg(m[2], Colors.synString()));
      } else if (m[3] !== undefined) {
        out.push(new CodeSeg(m[3], Colors.synNumber()));
      } else if (m[4] !== undefined) {
        const word = m[4];
        if (kws.indexOf(word) >= 0) {
          out.push(new CodeSeg(word, Colors.synKeyword()));
        } else {
          const next = code.charAt(start + word.length);
          out.push(new CodeSeg(word, next === '(' ? Colors.synFunc() : Colors.textPrimary()));
        }
      } else {
        out.push(new CodeSeg(m[5] !== undefined ? m[5] : '', Colors.textPrimary()));
      }
      last = start + (m[0] !== undefined ? m[0].length : 0);
      m = re.exec(code);
    }
    if (last < code.length) {
      out.push(new CodeSeg(code.substring(last), Colors.textPrimary()));
    }
    return out;
  }
}
