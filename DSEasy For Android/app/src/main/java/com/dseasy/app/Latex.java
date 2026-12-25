package com.dseasy.app;

import java.util.*;
import java.util.regex.*;

// 行内 LaTeX → Unicode。块级公式仍由 Conversation 交给本地 KaTeX 渲染；
// 这里只处理 `\(...\)` / `$...$` 这类行内公式，避免 Android 正文露出原始反斜杠。
final class Latex {
    private static final Map<String, String> GREEK = new HashMap<>();
    private static final Map<String, String> SYMBOLS = new HashMap<>();
    private static final Map<String, String> SUP = new HashMap<>();
    private static final Map<String, String> SUB = new HashMap<>();
    private static final Map<String, String> ACCENTS = new HashMap<>();

    private static final Pattern FRACTION = Pattern.compile("\\\\[dt]?frac");
    private static final Pattern SQRT = Pattern.compile("\\\\sqrt\\s*(\\[[^\\]]*\\])?\\s*");
    private static final Pattern ACCENT = Pattern.compile("\\\\(hat|bar|overline|vec|dot|ddot|tilde)\\s*");
    private static final Pattern TEXT_WRAPPER =
            Pattern.compile(
                    "\\\\(text|textbf|textit|textrm|textsf|mathrm|mathbf|mathit|mathsf|mathtt|mathcal|mathbb|mathfrak|boldsymbol|bm|operatorname|emph)\\s*");
    private static final Pattern COMMAND = Pattern.compile("\\\\([a-zA-Z]+)");
    private static final Pattern ESCAPED = Pattern.compile("\\\\([^a-zA-Z])");
    private static final Pattern MATRIX =
            Pattern.compile("\\\\begin\\{([a-zA-Z*]+)\\}([\\s\\S]*?)\\\\end\\{\\1\\}");
    private static final Pattern MATH_BRACKET =
            Pattern.compile(Pattern.quote("\\[") + "([\\s\\S]*?)" + Pattern.quote("\\]"));
    private static final Pattern MATH_PAREN =
            Pattern.compile(Pattern.quote("\\(") + "([\\s\\S]*?)" + Pattern.quote("\\)"));
    private static final Pattern MATH_DOLLAR2 =
            Pattern.compile(Pattern.quote("$$") + "([^$]+)" + Pattern.quote("$$"));
    private static final Pattern MATH_DOLLAR1 = Pattern.compile("(?<!\\\\)\\$([^$\\n]+)\\$");

    static {
        putAll(
                GREEK,
                "alpha", "α", "beta", "β", "gamma", "γ", "delta", "δ", "epsilon", "ε",
                "varepsilon", "ε", "zeta", "ζ", "eta", "η", "theta", "θ", "vartheta", "ϑ",
                "iota", "ι", "kappa", "κ", "lambda", "λ", "mu", "μ", "nu", "ν", "xi", "ξ",
                "pi", "π", "rho", "ρ", "sigma", "σ", "varsigma", "ς", "tau", "τ",
                "upsilon", "υ", "phi", "φ", "varphi", "φ", "chi", "χ", "psi", "ψ",
                "omega", "ω", "Gamma", "Γ", "Delta", "Δ", "Theta", "Θ", "Lambda", "Λ",
                "Xi", "Ξ", "Pi", "Π", "Sigma", "Σ", "Upsilon", "Υ", "Phi", "Φ",
                "Psi", "Ψ", "Omega", "Ω");
        putAll(
                SYMBOLS,
                "le", "≤", "leq", "≤", "ge", "≥", "geq", "≥", "ne", "≠", "neq", "≠",
                "times", "×", "div", "÷", "pm", "±", "mp", "∓", "cdot", "·", "cdots", "⋯",
                "ldots", "…", "dots", "…", "ddots", "⋱", "vdots", "⋮",
                "rightarrow", "→", "to", "→", "longrightarrow", "⟶", "leftarrow", "←",
                "Rightarrow", "⇒", "Leftarrow", "⇐", "leftrightarrow", "↔", "left", "", "right", "",
                "Leftrightarrow", "⇔", "mapsto", "↦", "uparrow", "↑", "downarrow", "↓",
                "infty", "∞", "propto", "∝", "sum", "∑", "prod", "∏", "int", "∫",
                "iint", "∬", "iiint", "∭", "oint", "∮", "partial", "∂", "nabla", "∇",
                "approx", "≈", "equiv", "≡", "sim", "∼", "simeq", "≃", "cong", "≅",
                "ll", "≪", "gg", "≫", "in", "∈", "notin", "∉", "ni", "∋", "subset", "⊂",
                "supset", "⊃", "subseteq", "⊆", "supseteq", "⊇", "cup", "∪", "cap", "∩",
                "setminus", "∖", "emptyset", "∅", "varnothing", "∅", "forall", "∀",
                "exists", "∃", "neg", "¬", "land", "∧", "wedge", "∧", "lor", "∨", "vee", "∨",
                "oplus", "⊕", "ominus", "⊖", "otimes", "⊗", "odot", "⊙", "perp", "⊥",
                "parallel", "∥", "angle", "∠", "triangle", "△", "therefore", "∴",
                "because", "∵", "degree", "°", "circ", "∘", "rightleftharpoons", "⇌",
                "leftrightharpoons", "⇌", "bullet", "•", "ast", "∗", "star", "⋆",
                "dagger", "†", "lfloor", "⌊", "rfloor", "⌋", "lceil", "⌈", "rceil", "⌉",
                "langle", "⟨", "rangle", "⟩", "vert", "|", "mid", "∣", "implies", "⇒",
                "iff", "⇔", "models", "⊨", "vdash", "⊢", "top", "⊤", "bot", "⊥",
                "prime", "′", "hbar", "ℏ", "ell", "ℓ", "quad", " ", "qquad", "  ", "hline", "");
        putAll(
                SUP,
                "0", "⁰", "1", "¹", "2", "²", "3", "³", "4", "⁴", "5", "⁵", "6", "⁶",
                "7", "⁷", "8", "⁸", "9", "⁹", "+", "⁺", "-", "⁻", "=", "⁼", "(", "⁽",
                ")", "⁾", "n", "ⁿ", "i", "ⁱ", "a", "ᵃ", "b", "ᵇ", "c", "ᶜ", "d", "ᵈ",
                "e", "ᵉ", "f", "ᶠ", "g", "ᵍ", "h", "ʰ", "j", "ʲ", "k", "ᵏ", "l", "ˡ",
                "m", "ᵐ", "o", "ᵒ", "p", "ᵖ", "r", "ʳ", "s", "ˢ", "t", "ᵗ", "u", "ᵘ",
                "v", "ᵛ", "w", "ʷ", "x", "ˣ", "y", "ʸ", "z", "ᶻ", "T", "ᵀ", "′", "′");
        putAll(
                SUB,
                "0", "₀", "1", "₁", "2", "₂", "3", "₃", "4", "₄", "5", "₅", "6", "₆",
                "7", "₇", "8", "₈", "9", "₉", "+", "₊", "-", "₋", "=", "₌", "(", "₍",
                ")", "₎", "a", "ₐ", "e", "ₑ", "h", "ₕ", "i", "ᵢ", "j", "ⱼ", "k", "ₖ",
                "l", "ₗ", "m", "ₘ", "n", "ₙ", "o", "ₒ", "p", "ₚ", "r", "ᵣ", "s", "ₛ",
                "t", "ₜ", "u", "ᵤ", "v", "ᵥ", "x", "ₓ");
        putAll(
                ACCENTS,
                "hat", "̂", "bar", "̄", "overline", "̄", "vec", "⃗", "dot", "̇",
                "ddot", "̈", "tilde", "̃");
    }

    private static void putAll(Map<String, String> map, String... pairs) {
        for (int i = 0; i + 1 < pairs.length; i += 2) {
            map.put(pairs[i], pairs[i + 1]);
        }
    }

    private Latex() {}

    private static final class Group {
        final String text;
        final int end;

        Group(String text, int end) {
            this.text = text;
            this.end = end;
        }
    }

    private static Group readGroup(String s, int i) {
        if (i >= s.length()) return new Group("", i);
        if (s.charAt(i) == '{') {
            int depth = 0;
            for (int j = i; j < s.length(); j++) {
                char c = s.charAt(j);
                if (c == '{') depth++;
                else if (c == '}') {
                    depth--;
                    if (depth == 0) {
                        return new Group(s.substring(i + 1, j), j + 1);
                    }
                }
            }
            return new Group(s.substring(i + 1), s.length());
        }
        return new Group(String.valueOf(s.charAt(i)), i + 1);
    }

    private static String mapChars(String s, Map<String, String> map, String fallbackPrefix) {
        StringBuilder out = new StringBuilder();
        boolean allMapped = true;
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            String mapped = map.get(String.valueOf(c));
            if (mapped != null) {
                out.append(mapped);
            } else if (c != ' ') {
                allMapped = false;
                break;
            }
        }
        return allMapped ? out.toString() : fallbackPrefix + s;
    }

    private static String replaceFracs(String s) {
        StringBuilder out = new StringBuilder();
        Matcher m = FRACTION.matcher(s);
        int i = 0;
        while (i < s.length()) {
            m.region(i, s.length());
            if (m.lookingAt()) {
                int j = i + m.group().length();
                while (j < s.length() && s.charAt(j) == ' ') j++;
                Group a = readGroup(s, j);
                j = a.end;
                while (j < s.length() && s.charAt(j) == ' ') j++;
                Group b = readGroup(s, j);
                j = b.end;
                out.append('(').append(a.text).append(")/(").append(b.text).append(')');
                i = j;
            } else {
                out.append(s.charAt(i++));
            }
        }
        return out.toString();
    }

    private static String replaceSqrts(String s) {
        StringBuilder out = new StringBuilder();
        Matcher m = SQRT.matcher(s);
        int i = 0;
        while (i < s.length()) {
            m.region(i, s.length());
            if (m.lookingAt()) {
                int j = i + m.group().length();
                Group g = readGroup(s, j);
                j = g.end;
                String raw = m.group(1);
                if (raw != null) {
                    String n = mapChars(raw.substring(1, raw.length() - 1), SUP, "");
                    out.append(n).append('√').append('(').append(g.text).append(')');
                } else {
                    out.append('√').append('(').append(g.text).append(')');
                }
                i = j;
            } else {
                out.append(s.charAt(i++));
            }
        }
        return out.toString();
    }

    private static String replaceAccents(String s) {
        StringBuilder out = new StringBuilder();
        Matcher m = ACCENT.matcher(s);
        int i = 0;
        while (i < s.length()) {
            m.region(i, s.length());
            if (m.lookingAt()) {
                int j = i + m.group().length();
                Group g = readGroup(s, j);
                String mark = ACCENTS.get(m.group(1));
                if (mark == null) mark = "";
                for (int k = 0; k < g.text.length(); k++) {
                    out.append(g.text.charAt(k)).append(mark);
                }
                i = g.end;
            } else {
                out.append(s.charAt(i++));
            }
        }
        return out.toString();
    }

    private static String replaceTextWrappers(String s) {
        StringBuilder out = new StringBuilder();
        Matcher m = TEXT_WRAPPER.matcher(s);
        int i = 0;
        while (i < s.length()) {
            m.region(i, s.length());
            if (m.lookingAt()) {
                int j = i + m.group().length();
                Group g = readGroup(s, j);
                out.append(g.text);
                i = g.end;
            } else {
                out.append(s.charAt(i++));
            }
        }
        return out.toString();
    }

    private static String replaceCommands(String s, Map<String, String> map) {
        Matcher m = COMMAND.matcher(s);
        StringBuffer out = new StringBuffer();
        while (m.find()) {
            String value = map.get(m.group(1));
            m.appendReplacement(out, Matcher.quoteReplacement(value != null ? value : m.group(1)));
        }
        m.appendTail(out);
        return out.toString();
    }

    private static String replaceSup(String s) {
        Matcher braced = Pattern.compile("\\^\\{([^}]*)\\}").matcher(s);
        StringBuffer out = new StringBuffer();
        while (braced.find()) {
            braced.appendReplacement(
                    out, Matcher.quoteReplacement(mapChars(braced.group(1), SUP, "^")));
        }
        braced.appendTail(out);
        Matcher m = Pattern.compile("\\^([0-9a-zA-Z+\\-=()′])").matcher(out.toString());
        StringBuffer sb = new StringBuffer();
        while (m.find()) {
            m.appendReplacement(
                    sb, Matcher.quoteReplacement(mapChars(m.group(1), SUP, "^")));
        }
        m.appendTail(sb);
        return sb.toString();
    }

    private static String replaceSub(String s) {
        Matcher braced = Pattern.compile("_\\{([^}]*)\\}").matcher(s);
        StringBuffer out = new StringBuffer();
        while (braced.find()) {
            braced.appendReplacement(
                    out, Matcher.quoteReplacement(mapChars(braced.group(1), SUB, "_")));
        }
        braced.appendTail(out);
        Matcher m = Pattern.compile("_([0-9a-zA-Z+\\-=()])").matcher(out.toString());
        StringBuffer sb = new StringBuffer();
        while (m.find()) {
            m.appendReplacement(
                    sb, Matcher.quoteReplacement(mapChars(m.group(1), SUB, "_")));
        }
        m.appendTail(sb);
        return sb.toString();
    }

    private static String expandMatrixEnv(String src) {
        Matcher m = MATRIX.matcher(src);
        StringBuffer out = new StringBuffer();
        while (m.find()) {
            String env = m.group(1);
            String body = m.group(2).replaceFirst("^\\s*\\{[a-zA-Z|]*\\}", "");
            String[] rows = body.split("\\\\\\\\");
            List<String> lines = new ArrayList<>();
            for (String row : rows) {
                String[] cells = row.split("&");
                List<String> trimmed = new ArrayList<>();
                for (String cell : cells) {
                    String t = latexInner(cell);
                    if (!t.isEmpty()) trimmed.add(t);
                }
                if (!trimmed.isEmpty()) {
                    lines.add(String.join(" ", trimmed));
                }
            }
            String replacement =
                    lines.isEmpty()
                            ? m.group()
                            : (env.equals("vmatrix") ? "|" : "[")
                                    + String.join("; ", lines)
                                    + (env.equals("vmatrix") ? "|" : "]");
            m.appendReplacement(out, Matcher.quoteReplacement(replacement));
        }
        m.appendTail(out);
        return out.toString();
    }

    private static String latexInner(String src) {
        String s = src.trim();
        if (s.isEmpty()) return "";
        s = replaceFracs(s);
        s = replaceSqrts(s);
        s = replaceAccents(s);
        s = replaceTextWrappers(s);
        s = replaceCommands(s, SYMBOLS);
        s = replaceCommands(s, GREEK);
        return s.replace("{", "").replace("}", "").replaceAll("\\s+", " ").trim();
    }

    static String latexToUnicode(String src) {
        String s = expandMatrixEnv(src);
        for (int pass = 0; pass < 3; pass++) {
            s = replaceFracs(s);
            s = replaceSqrts(s);
            s = replaceAccents(s);
            s = replaceTextWrappers(s);
        }
        s = replaceCommands(s, SYMBOLS);
        s = replaceCommands(s, GREEK);
        s = s.replace("^{∘}", "°").replace("^∘", "°");
        s = ESCAPED.matcher(s).replaceAll("$1");
        s = replaceSup(s);
        s = replaceSub(s);
        s = s.replaceAll("[ \\t]{2,}", " ").trim();
        return s;
    }

    private static String replaceMath(Pattern pattern, String s) {
        Matcher m = pattern.matcher(s);
        StringBuffer out = new StringBuffer();
        while (m.find()) {
            m.appendReplacement(out, Matcher.quoteReplacement(latexToUnicode(m.group(1))));
        }
        m.appendTail(out);
        return out.toString();
    }

    private static String normalizeSegment(String s) {
        s = replaceMath(MATH_BRACKET, s);
        s = replaceMath(MATH_PAREN, s);
        s = replaceMath(MATH_DOLLAR2, s);
        s = replaceMath(MATH_DOLLAR1, s);
        return s;
    }

    // 正文里的行内公式定界符全部转成 Unicode；行内 code span 保持原样，交给 Markdown 渲染器。
    static String normalizeInlineMath(String text) {
        if (text == null || text.isEmpty()) return text;
        StringBuilder out = new StringBuilder();
        int i = 0;
        while (i < text.length()) {
            if (text.charAt(i) == '`') {
                int j = i;
                while (j < text.length() && text.charAt(j) == '`') j++;
                String fence = text.substring(i, j);
                int close = text.indexOf(fence, j);
                if (close >= 0) {
                    out.append(text, i, close + fence.length());
                    i = close + fence.length();
                } else {
                    out.append(text, i, text.length());
                    i = text.length();
                }
            } else {
                int next = text.indexOf('`', i);
                int end = next < 0 ? text.length() : next;
                out.append(normalizeSegment(text.substring(i, end)));
                i = end;
            }
        }
        return out.toString();
    }
}
