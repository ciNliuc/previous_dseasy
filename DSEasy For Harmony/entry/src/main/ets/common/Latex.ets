// Latex：行内 LaTeX 公式 → Unicode 纯文本——结构命令拆分 + 希腊/符号/上下标四张表查表；块级公式由 RichBlock 走 KaTeX。
// 坑：匹配顺序——长命令必须先匹配（\frac 先于 \f、\alpha 先于 \a），否则长命令被短命令吃掉一半。

// ---------- 分区一：四张对照表（相当于一本小词典） ----------
const GREEK: Record<string, string> = {
  'alpha': 'α', 'beta': 'β', 'gamma': 'γ', 'delta': 'δ', 'epsilon': 'ε',
  'varepsilon': 'ε', 'zeta': 'ζ', 'eta': 'η', 'theta': 'θ', 'vartheta': 'ϑ',
  'iota': 'ι', 'kappa': 'κ', 'lambda': 'λ', 'mu': 'μ', 'nu': 'ν', 'xi': 'ξ',
  'pi': 'π', 'rho': 'ρ', 'sigma': 'σ', 'varsigma': 'ς', 'tau': 'τ',
  'upsilon': 'υ', 'phi': 'φ', 'varphi': 'φ', 'chi': 'χ', 'psi': 'ψ', 'omega': 'ω',
  'Gamma': 'Γ', 'Delta': 'Δ', 'Theta': 'Θ', 'Lambda': 'Λ', 'Xi': 'Ξ',
  'Pi': 'Π', 'Sigma': 'Σ', 'Upsilon': 'Υ', 'Phi': 'Φ', 'Psi': 'Ψ', 'Omega': 'Ω'
};

const SYMBOLS: Record<string, string> = {
  'le': '≤', 'leq': '≤', 'ge': '≥', 'geq': '≥', 'ne': '≠', 'neq': '≠',
  'times': '×', 'div': '÷', 'pm': '±', 'mp': '∓', 'cdot': '·', 'cdots': '⋯',
  'ldots': '…', 'dots': '…', 'ddots': '⋱', 'vdots': '⋮',
  'rightarrow': '→', 'to': '→', 'longrightarrow': '⟶', 'leftarrow': '←',
  'Rightarrow': '⇒', 'Leftarrow': '⇐', 'leftrightarrow': '↔',
  'Leftrightarrow': '⇔', 'mapsto': '↦', 'uparrow': '↑', 'downarrow': '↓',
  'infty': '∞', 'propto': '∝', 'sum': '∑', 'prod': '∏', 'int': '∫',
  'iint': '∬', 'iiint': '∭', 'oint': '∮', 'partial': '∂', 'nabla': '∇',
  'approx': '≈', 'equiv': '≡', 'sim': '∼', 'simeq': '≃', 'cong': '≅',
  'll': '≪', 'gg': '≫',
  'in': '∈', 'notin': '∉', 'ni': '∋', 'subset': '⊂', 'supset': '⊃',
  'subseteq': '⊆', 'supseteq': '⊇', 'cup': '∪', 'cap': '∩', 'setminus': '∖',
  'emptyset': '∅', 'varnothing': '∅', 'forall': '∀', 'exists': '∃',
  'neg': '¬', 'land': '∧', 'wedge': '∧', 'lor': '∨', 'vee': '∨',
  'oplus': '⊕', 'ominus': '⊖', 'otimes': '⊗', 'odot': '⊙',
  'perp': '⊥', 'parallel': '∥', 'angle': '∠', 'triangle': '△',
  'therefore': '∴', 'because': '∵', 'degree': '°', 'circ': '∘',
  'bullet': '•', 'ast': '∗', 'star': '⋆', 'dagger': '†',
  'lfloor': '⌊', 'rfloor': '⌋', 'lceil': '⌈', 'rceil': '⌉',
  'langle': '⟨', 'rangle': '⟩', 'vert': '|', 'mid': '∣',
  'implies': '⇒', 'iff': '⇔', 'models': '⊨', 'vdash': '⊢',
  'top': '⊤', 'bot': '⊥', 'prime': '′', 'hbar': 'ℏ', 'ell': 'ℓ',
  'quad': ' ', 'qquad': '  ', 'hline': ''
};

const SUP: Record<string, string> = {
  '0': '⁰', '1': '¹', '2': '²', '3': '³', '4': '⁴', '5': '⁵', '6': '⁶',
  '7': '⁷', '8': '⁸', '9': '⁹', '+': '⁺', '-': '⁻', '=': '⁼', '(': '⁽',
  ')': '⁾', 'n': 'ⁿ', 'i': 'ⁱ', 'a': 'ᵃ', 'b': 'ᵇ', 'c': 'ᶜ', 'd': 'ᵈ',
  'e': 'ᵉ', 'f': 'ᶠ', 'g': 'ᵍ', 'h': 'ʰ', 'j': 'ʲ', 'k': 'ᵏ', 'l': 'ˡ',
  'm': 'ᵐ', 'o': 'ᵒ', 'p': 'ᵖ', 'r': 'ʳ', 's': 'ˢ', 't': 'ᵗ', 'u': 'ᵘ',
  'v': 'ᵛ', 'w': 'ʷ', 'x': 'ˣ', 'y': 'ʸ', 'z': 'ᶻ', 'T': 'ᵀ', '′': '′'
};

const SUB: Record<string, string> = {
  '0': '₀', '1': '₁', '2': '₂', '3': '₃', '4': '₄', '5': '₅', '6': '₆',
  '7': '₇', '8': '₈', '9': '₉', '+': '₊', '-': '₋', '=': '₌', '(': '₍',
  ')': '₎', 'a': 'ₐ', 'e': 'ₑ', 'h': 'ₕ', 'i': 'ᵢ', 'j': 'ⱼ', 'k': 'ₖ',
  'l': 'ₗ', 'm': 'ₘ', 'n': 'ₙ', 'o': 'ₒ', 'p': 'ₚ', 'r': 'ᵣ', 's': 'ₛ',
  't': 'ₜ', 'u': 'ᵤ', 'v': 'ᵥ', 'x': 'ₓ'
};

// ---------- 分区二：读参数（readGroup） ----------
function readGroup(s: string, i: number): [string, number] {
  if (i >= s.length) {
    return ['', i];
  }
  if (s[i] === '{') {
    let depth = 0;
    for (let j = i; j < s.length; j++) {
      if (s[j] === '{') {
        depth++;
      } else if (s[j] === '}') {
        depth--;
        if (depth === 0) {
          return [s.substring(i + 1, j), j + 1];
        }
      }
    }
    return [s.substring(i + 1), s.length];
  }
  return [s[i], i + 1];
}

// ---------- 分区三：整段字符映射（mapChars，给上标/下标共用） ----------
function mapChars(s: string, map: Record<string, string>, fallbackPrefix: string): string {
  let out = '';
  let allMapped = true;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (map[c] !== undefined) {
      out += map[c];
    } else if (c === ' ') {
    } else {
      allMapped = false;
      break;
    }
  }
  return allMapped ? out : fallbackPrefix + s;
}

// ---------- 分区四：结构命令（分数 / 根号 / 重音 / 字体包装） ----------
function replaceFracs(s: string): string {
  let out = '';
  let i = 0;
  while (i < s.length) {
    const rest = s.substring(i);
    // 坑：正则必须从当前位置 ^ 匹配，保证 i 每次都前进，否则死循环。
    const m = /^\\[dt]?frac/.exec(rest);
    if (m !== null) {
      let j = i + m[0].length;
      while (j < s.length && s[j] === ' ') {
        j++;
      }
      const a = readGroup(s, j);
      j = a[1];
      while (j < s.length && s[j] === ' ') {
        j++;
      }
      const b = readGroup(s, j);
      j = b[1];
      out += `(${a[0]})/(${b[0]})`;
      i = j;
    } else {
      out += s[i];
      i++;
    }
  }
  return out;
}

function replaceSqrts(s: string): string {
  let out = '';
  let i = 0;
  while (i < s.length) {
    const rest = s.substring(i);
    const m = /^\\sqrt\s*(\[[^\]]*\])?\s*/.exec(rest);
    if (m !== null) {
      let j = i + m[0].length;
      const g = readGroup(s, j);
      j = g[1];
      const nRaw = m[1];
      if (nRaw !== undefined) {
        const n = mapChars(nRaw.substring(1, nRaw.length - 1), SUP, '');
        out += `${n}√(${g[0]})`;
      } else {
        out += `√(${g[0]})`;
      }
      i = j;
    } else {
      out += s[i];
      i++;
    }
  }
  return out;
}

function replaceAccents(s: string): string {
  const accents: Record<string, string> = {
    'hat': '̂', 'bar': '̄', 'overline': '̄', 'vec': '⃗',
    'dot': '̇', 'ddot': '̈', 'tilde': '̃'
  };
  let out = '';
  let i = 0;
  while (i < s.length) {
    const rest = s.substring(i);
    const m = /^\\(hat|bar|overline|vec|dot|ddot|tilde)\s*/.exec(rest);
    if (m !== null) {
      const j0 = i + m[0].length;
      const g = readGroup(s, j0);
      const mark = accents[m[1]];
      let combined = '';
      for (let k = 0; k < g[0].length; k++) {
        combined += g[0][k] + mark;
      }
      out += combined;
      i = g[1];
    } else {
      out += s[i];
      i++;
    }
  }
  return out;
}

function replaceTextWrappers(s: string): string {
  let out = '';
  let i = 0;
  while (i < s.length) {
    const rest = s.substring(i);
    const m = /^\\(text|textbf|textit|textrm|textsf|mathrm|mathbf|mathit|mathsf|mathtt|mathcal|mathbb|mathfrak|boldsymbol|bm|operatorname|emph)\s*/.exec(rest);
    if (m !== null) {
      const j0 = i + m[0].length;
      const g = readGroup(s, j0);
      out += g[0];
      i = g[1];
    } else {
      out += s[i];
      i++;
    }
  }
  return out;
}

// ---------- 分区五：主入口（latexToUnicode） ----------
function expandMatrixEnv(src: string): string {
  return src.replace(/\\begin\{([a-zA-Z*]+)\}([\s\S]*?)\\end\{\1\}/g,
    (m: string, env: string, body: string) => {
      const cleaned = body.replace(/^\s*\{[a-zA-Z|]*\}/, '');
      const rows = cleaned.split(/\\\\/);
      const out: string[] = [];
      for (const row of rows) {
        const cells = row.split('&');
        const trimmed: string[] = [];
        for (const cell of cells) {
          const t = latexInner(cell);
          if (t.length > 0) {
            trimmed.push(t);
          }
        }
        if (trimmed.length > 0) {
          out.push(trimmed.join(' '));
        }
      }
      if (out.length === 0) {
        return m;
      }
      const open = env === 'vmatrix' ? '|' : '[';
      const close = env === 'vmatrix' ? '|' : ']';
      return `${open}${out.join('; ')}${close}`;
    });
}

function latexInner(src: string): string {
  let s = src.trim();
  if (s.length === 0) {
    return '';
  }
  s = replaceFracs(s);
  s = replaceSqrts(s);
  s = replaceAccents(s);
  s = replaceTextWrappers(s);
  s = s.replace(/\\([a-zA-Z]+)/g, (m: string, name: string) => {
    if (GREEK[name] !== undefined) {
      return GREEK[name];
    }
    if (SYMBOLS[name] !== undefined) {
      return SYMBOLS[name];
    }
    return name;
  });
  return s.replace(/[{}]/g, '').replace(/\s+/g, ' ').trim();
}

export function latexToUnicode(src: string): string {
  let s = expandMatrixEnv(src);
  for (let pass = 0; pass < 3; pass++) {
    s = replaceFracs(s);
    s = replaceSqrts(s);
    s = replaceAccents(s);
    s = replaceTextWrappers(s);
  }
  s = s.replace(/\\([a-zA-Z]+)/g, (m: string, name: string) => {
    if (GREEK[name] !== undefined) {
      return GREEK[name];
    }
    if (SYMBOLS[name] !== undefined) {
      return SYMBOLS[name];
    }
    return name;
  });
  s = s.replace(/\\([^a-zA-Z])/g, (m: string, c: string) => c);
  s = s.replace(/\^\{([^}]*)\}/g, (m: string, p: string) => mapChars(p, SUP, '^'));
  s = s.replace(/\^([0-9a-zA-Z+\-=()′])/g, (m: string, p: string) => mapChars(p, SUP, '^'));
  s = s.replace(/_\{([^}]*)\}/g, (m: string, p: string) => mapChars(p, SUB, '_'));
  s = s.replace(/_([0-9a-zA-Z+\-=()])/g, (m: string, p: string) => mapChars(p, SUB, '_'));
  s = s.replace(/[ \t]{2,}/g, ' ').trim();
  return s;
}

// ---------- 分区六：行内公式定界符识别（normalizeInlineMath） ----------
export function normalizeInlineMath(text: string): string {
  let s = text;
  // 坑：$$…$$ 必须早于 $…$ 处理，否则 $$ 被当成两个连续的 $。
  s = s.replace(/\\\[([\s\S]*?)\\\]/g, (m: string, p: string) => latexToUnicode(p));
  s = s.replace(/\\\(([\s\S]*?)\\\)/g, (m: string, p: string) => latexToUnicode(p));
  s = s.replace(/\$\$([^$]+)\$\$/g, (m: string, p: string) => latexToUnicode(p));
  s = s.replace(/\$([^$\n]+)\$/g, (m: string, p: string) => latexToUnicode(p));
  return s;
}
