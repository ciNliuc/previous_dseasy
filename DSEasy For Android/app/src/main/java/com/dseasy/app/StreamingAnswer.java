package com.dseasy.app;

import android.os.SystemClock;
import android.text.*;
import android.text.style.*;
import android.widget.*;

// 同一回答只保留一份待解析快照。Markdown 的跨段引用需要看到完整文本。
final class StreamingAnswer {
    static final int INTERVAL_MS = 120;
    final TextView view;
    final MainActivity a;
    final Conversation owner;
    final DeepSeek job;
    private String pending, submitted;
    private int submittedSources = -1;
    private boolean scheduled, parsing;
    private long lastParse;

    StreamingAnswer(Conversation owner, int font) {
        this.owner = owner;
        this.a = owner.a;
        this.job = a.current.job;
        view = a.txt("", font, a.ink);
        view.setLinkTextColor(a.accent);
        view.setLineSpacing(a.dp(6), 1);
        view.setBreakStrategy(android.graphics.text.LineBreaker.BREAK_STRATEGY_SIMPLE);
    }

    boolean current() {
        return !a.isDestroyed()
                && a.messages == owner
                && a.current.job == job
                && owner.liveAnswer == this;
    }

    void submit(String text) {
        submit(text, null);
    }

    void submit(String text, org.json.JSONArray sources) {
        int count = sources == null ? 0 : sources.length();
        if (text.equals(submitted) && count == submittedSources) return;
        pending = submitted = text;
        submittedSources = count;
        if (sources != null) Citations.mount(view, owner, sources);
        pump();
    }

    private void pump() {
        if (parsing || scheduled || pending == null || !current()) return;
        long wait = lastParse + INTERVAL_MS - SystemClock.uptimeMillis();
        if (wait > 0) {
            scheduled = true;
            a.ui.postDelayed(
                    () -> {
                        scheduled = false;
                        pump();
                    },
                    wait);
            return;
        }
        String text = pending;
        pending = null;
        PrecomputedText.Params params = view.getTextMetricsParams();
        parsing = true;
        lastParse = SystemClock.uptimeMillis();
        a.markdownWorker.execute(
                () -> {
                    Spanned part;
                    try {
                        part = owner.streamingMarkdown.toMarkdown(text);
                    } catch (RuntimeException e) {
                        part = new SpannedString(text);
                    }
                    // 链接、列表及表格需要 Markwon 绑定 TextView。普通段落在后台先完成字形测量。
                    PrecomputedText measured = null;
                    if (part.nextSpanTransition(-1, part.length(), ClickableSpan.class)
                                    == part.length()
                            && part.nextSpanTransition(-1, part.length(), ParagraphStyle.class)
                                    == part.length()
                            && part.nextSpanTransition(-1, part.length(), ReplacementSpan.class)
                                    == part.length()) {
                        try {
                            measured = PrecomputedText.create(part, params);
                        } catch (IllegalArgumentException ignored) {
                            // 设备不接受该字体参数时仍走 Markwon 的完整绑定。
                        }
                    }
                    PrecomputedText prepared = measured;
                    Spanned ready = part;
                    a.root.postOnAnimation(
                            () -> {
                                parsing = false;
                                if (!current() || !view.isAttachedToWindow()) return;
                                if (prepared != null
                                        && view.getMovementMethod() == null
                                        && params.equals(view.getTextMetricsParams())) {
                                    view.setText(prepared, TextView.BufferType.NORMAL);
                                } else a.markdown.setParsedMarkdown(view, ready);
                                Citations.enableTableClicks(view);
                                if (a.stick && view.isLayoutRequested()) a.followLive();
                                pump();
                            });
                });
    }
}
