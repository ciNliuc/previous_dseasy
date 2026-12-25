package com.dseasy.app;

import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.text.TextPaint;
import android.text.method.LinkMovementMethod;
import android.text.method.MovementMethod;
import android.text.style.ClickableSpan;
import android.text.style.ReplacementSpan;
import android.view.View;
import android.widget.TextView;

import io.noties.markwon.AbstractMarkwonPlugin;
import io.noties.markwon.MarkwonConfiguration;
import io.noties.markwon.MarkwonSpansFactory;
import io.noties.markwon.RenderProps;
import io.noties.markwon.SpanFactory;
import io.noties.markwon.core.CoreProps;
import io.noties.markwon.ext.tables.TableAwareMovementMethod;

import org.commonmark.node.Link;
import org.json.JSONArray;

import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * 正文引用角标：DeepSeek 在 answer 里写 [citation:N]，Markwon 解析前换成自定义 scheme 链接，
 * 这样表格单元格里的引用也能由 Markwon 当 Link 解析，再用自绘 ReplacementSpan + 独立 ClickableSpan 渲染成可点的圆形/胶囊数字徽标。
 */
final class Citations {
    private static final Pattern MARK = Pattern.compile("\\[citation:(\\d+)\\]");
    private static final String SCHEME = "dseasy-cite:";

    private Citations() {}

    static String strip(String text) {
        return text == null ? "" : MARK.matcher(text).replaceAll("");
    }

    /** 把 TextView 关联到当前会话和来源列表；角标点击时从 tag 取回来开来源卡片。 */
    static void mount(TextView view, Conversation owner, JSONArray sources) {
        if (view == null || owner == null) return;
        view.setTag(new Target(owner, sources == null ? new JSONArray() : sources));
    }

    /** Markwon 的表格插件不会自动包上 TableAwareMovementMethod；不包的话单元格里的链接点不到。 */
    static void enableTableClicks(TextView view) {
        if (view == null) return;
        MovementMethod current = view.getMovementMethod();
        if (current instanceof TableAwareMovementMethod) return;
        // setTextIsSelectable 会把 Markwon 的 LinkMovementMethod 换成 ArrowKeyMovementMethod，
        // 必须把可点 span 放进 LinkMovementMethod（再包一层表格感知）否则角标点了没反应。
        MovementMethod base =
                current instanceof LinkMovementMethod ? current : LinkMovementMethod.getInstance();
        view.setMovementMethod(TableAwareMovementMethod.wrap(base));
    }

    static AbstractMarkwonPlugin markdownPlugin(int badgeBg, int badgeText) {
        return new AbstractMarkwonPlugin() {
            @Override
            public String processMarkdown(String markdown) {
                if (markdown == null || !markdown.contains("[citation:")) return markdown;
                Matcher m = MARK.matcher(markdown);
                StringBuffer sb = new StringBuffer();
                while (m.find()) {
                    String n = m.group(1);
                    m.appendReplacement(
                            sb,
                            Matcher.quoteReplacement(
                                    "[" + n + "](" + SCHEME + n + ")"));
                }
                m.appendTail(sb);
                return sb.toString();
            }

            @Override
            public void configureSpansFactory(MarkwonSpansFactory.Builder builder) {
                final SpanFactory fallback = builder.requireFactory(Link.class);
                builder.setFactory(
                        Link.class,
                        (MarkwonConfiguration configuration, RenderProps props) -> {
                            String dest = CoreProps.LINK_DESTINATION.require(props);
                            if (dest != null && dest.startsWith(SCHEME)) {
                                try {
                                    int n = Integer.parseInt(dest.substring(SCHEME.length()));
                                    if (n > 0) {
                                        return new Object[] {
                                            new CitationBadgeSpan(n, badgeBg, badgeText),
                                            new CitationClickSpan(n)
                                        };
                                    }
                                } catch (NumberFormatException ignored) {
                                }
                            }
                            return fallback.getSpans(configuration, props);
                        });
            }
        };
    }

    static final class Target {
        final Conversation owner;
        final JSONArray sources;

        Target(Conversation owner, JSONArray sources) {
            this.owner = owner;
            this.sources = sources;
        }

        void open(int n) {
            if (n < 1 || sources == null || n > sources.length()) return;
            owner.citation(sources, n - 1);
        }
    }

    private static final class CitationClickSpan extends ClickableSpan {
        final int n;

        CitationClickSpan(int n) {
            this.n = n;
        }

        @Override
        public void onClick(View widget) {
            Object tag = widget.getTag();
            if (tag instanceof Target) ((Target) tag).open(n);
        }

        @Override
        public void updateDrawState(TextPaint ds) {
            ds.setUnderlineText(false);
        }
    }

    /** 标准圆形/胶囊数字徽标；取代直角文字底色。 */
    private static final class CitationBadgeSpan extends ReplacementSpan {
        private static final float HEIGHT = 0.80f;
        private static final float TEXT = 0.59f;
        private static final float PAD = 0.20f;
        private static final float MARGIN = 0.06f;
        private static final float TOP = 0.90f;
        final int n;
        final int bgColor;
        final int textColor;

        CitationBadgeSpan(int n, int bgColor, int textColor) {
            this.n = n;
            this.bgColor = bgColor;
            this.textColor = textColor;
        }

        @Override
        public int getSize(
                Paint paint, CharSequence text, int start, int end, Paint.FontMetricsInt fm) {
            float body = paint.getTextSize();
            float width = Math.max(
                    body * HEIGHT,
                    digitPaint(paint).measureText(String.valueOf(n)) + body * PAD * 2);
            return (int) Math.ceil(width + body * MARGIN * 2);
        }

        @Override
        public void draw(
                Canvas canvas,
                CharSequence text,
                int start,
                int end,
                float x,
                int top,
                int y,
                int bottom,
                Paint paint) {
            float body = paint.getTextSize();
            float height = body * HEIGHT;
            float margin = body * MARGIN;
            TextPaint digit = digitPaint(paint);
            float width = Math.max(
                    height, digit.measureText(String.valueOf(n)) + body * PAD * 2);
            float left = x + margin;
            float badgeTop = y - body * TOP;
            float radius = height / 2f;

            Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
            fill.setColor(bgColor);
            fill.setStyle(Paint.Style.FILL);
            canvas.drawRoundRect(left, badgeTop, left + width, badgeTop + height,
                    radius, radius, fill);

            digit.setColor(textColor);
            digit.setTextAlign(Paint.Align.CENTER);
            Paint.FontMetrics fm = digit.getFontMetrics();
            float baseline =
                    badgeTop + height / 2f - (fm.ascent + fm.descent) / 2f;
            canvas.drawText(String.valueOf(n), left + width / 2f, baseline, digit);
        }

        private static TextPaint digitPaint(Paint base) {
            TextPaint out = new TextPaint(base);
            out.setTextSize(base.getTextSize() * TEXT);
            Typeface face = base.getTypeface() == null ? Typeface.DEFAULT : base.getTypeface();
            out.setTypeface(Typeface.create(face, Typeface.BOLD));
            return out;
        }
    }
}
