package com.dseasy.app;

import static android.view.Gravity.*;

import static com.dseasy.app.Store.*;
import static com.dseasy.app.Ui.*;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.graphics.drawable.*;
import android.net.Uri;
import android.os.*;
import android.text.*;
import android.view.*;
import android.webkit.*;
import android.widget.*;

import com.dseasy.app.Ui.Glyph;

import org.json.*;

import java.io.*;
import java.util.*;
import java.util.regex.*;

// Only the last visible row needs to change during streaming.
final class Conversation extends BaseAdapter {
    final MainActivity a;
    final Pattern rich =
            Pattern.compile(
                    "(?s)\u0060\u0060\u0060([^\\n"
                            + "]*)\\n"
                            + "(.*?)\u0060\u0060\u0060|\\$\\$(.+?)\\$\\$|\\\\\\[(.+?)\\\\\\]");
    LinearLayout live;
    StreamingAnswer liveAnswer;
    TextView liveStatus;
    CotBlock liveCot;
    boolean hasReasoning;
    final io.noties.markwon.Markwon streamingMarkdown;
    final android.util.LruCache<JSONObject, View> cache = new android.util.LruCache<>(18);

    Conversation(MainActivity a) {
        this.a = a;
        streamingMarkdown = a.createMarkdown();
    }

    // 鸿蒙 CoT 使用的 Theme 值，不改 Android 其余控件配色。
    int cotText() {
        return a.dark ? 0xff9ba0a6 : 0xff8a8f99;
    }

    int cotPlaceholder() {
        return a.dark ? 0xff8a9099 : 0xff969ca6;
    }

    int cotDivider() {
        return a.dark ? 0xff2a2d33 : 0xfff2f3f5;
    }

    int cotBrand() {
        return a.dark ? 0xff7c93ff : 0xff4d6bfe;
    }

    public int getCount() {
        return a.current.rows.size() + (a.current.running() ? 1 : 0);
    }

    public JSONObject getItem(int i) {
        return i < a.current.rows.size() ? a.current.rows.get(i) : a.current.partial;
    }

    public long getItemId(int i) {
        return i;
    }

    static List<JSONObject> cotSteps(JSONObject m) {
        List<JSONObject> out = new ArrayList<>();
        JSONArray a = m.optJSONArray("cotSteps");
        if (a != null)
            for (int i = 0; i < a.length(); i++) {
                JSONObject o = a.optJSONObject(i);
                if (o != null) out.add(o);
            }
        return out;
    }

    static boolean hasThinkText(JSONObject m) {
        if (!m.optString("think").isEmpty()) return true;
        for (JSONObject o : cotSteps(m))
            if ("think".equals(o.optString("kind")) && !o.optString("text").isEmpty()) return true;
        return false;
    }

    static boolean hasBrowse(JSONObject m) {
        if (m.optBoolean("browseTried")) return true;
        for (JSONObject o : cotSteps(m)) if ("browse".equals(o.optString("kind"))) return true;
        JSONArray steps = m.optJSONArray("steps");
        if (steps != null)
            for (int i = 0; i < steps.length(); i++)
                if ("browse".equals(steps.optJSONObject(i).optString("type"))) return true;
        return false;
    }

    static boolean hasCotHeader(JSONObject m) {
        return hasThinkText(m) || (hasBrowse(m) && m.optString("text").isEmpty());
    }

    static boolean thinkingNow(JSONObject m, boolean loading) {
        return loading && m.optString("text").isEmpty() && hasThinkText(m);
    }

    // 对应鸿蒙 CotStep 的有序行；老 Android 数据按原 think + steps offset 保序转换。
    static final class CotLine {
        String kind = "think", text = "";
        int count;
    }

    static List<CotLine> cotLines(JSONObject m) {
        List<CotLine> out = new ArrayList<>();
        List<JSONObject> stored = cotSteps(m);
        if (!stored.isEmpty()) {
            for (JSONObject o : stored) {
                String kind = o.optString("kind");
                if ("think".equals(kind)) {
                    String text = o.optString("text").trim();
                    if (!text.isEmpty()) {
                        CotLine l = new CotLine();
                        l.text = text;
                        out.add(l);
                    }
                } else if ("search".equals(kind) || "browse".equals(kind)) {
                    CotLine l = new CotLine();
                    l.kind = kind;
                    l.count = o.optInt("count");
                    out.add(l);
                }
            }
            return out;
        }
        String think = m.optString("think");
        JSONArray events = m.optJSONArray("steps");
        if (events != null && events.length() > 0) {
            int start = 0;
            for (int i = 0; i < events.length(); i++) {
                JSONObject e = events.optJSONObject(i);
                int end = Math.min(think.length(), Math.max(start, e.optInt("offset", start)));
                if (end > start) {
                    String text = think.substring(start, end).trim();
                    if (!text.isEmpty()) {
                        CotLine l = new CotLine();
                        l.text = text;
                        out.add(l);
                    }
                    start = end;
                }
                String type = e.optString("type");
                if ("search".equals(type) || "browse".equals(type)) {
                    CotLine l = new CotLine();
                    l.kind = type;
                    l.count = e.optInt("count");
                    out.add(l);
                }
            }
            String text = think.substring(start).trim();
            if (!text.isEmpty()) {
                CotLine l = new CotLine();
                l.text = text;
                out.add(l);
            }
            return out;
        }
        JSONArray sources = m.optJSONArray("sources");
        if (sources != null && sources.length() > 0) {
            CotLine l = new CotLine();
            l.kind = "search";
            l.count = sources.length();
            out.add(l);
        }
        if (m.optBoolean("browseTried")) {
            CotLine l = new CotLine();
            l.kind = "browse";
            l.count = m.optInt("browsedPages");
            out.add(l);
        }
        String text = think.trim();
        if (!text.isEmpty()) {
            CotLine l = new CotLine();
            l.text = text;
            out.add(l);
        }
        return out;
    }

    boolean cotExpanded(JSONObject m, boolean loading) {
        if (loading) {
            if (m.optBoolean("cotManual", false)) return m.optBoolean("cotOpen", false);
            int mode = a.pref.getInt("cot", 1);
            if (mode == 2) return true;
            if (mode == 1) return thinkingNow(m, loading);
            return false;
        }
        return m.optBoolean("cotOpen", false);
    }

    String cotLabel(JSONObject m, boolean loading) {
        int sec = Math.max(0, m.optInt("thinkSeconds", 0));
        boolean en = a.pref.getInt("lang", 0) == 1;
        if (thinkingNow(m, loading))
            return en ? "Thinking… (" + sec + "s)" : "深度思考中（" + sec + " 秒）";
        if (sec > 0) return en ? "Thought for " + sec + "s" : "已思考（用时 " + sec + " 秒）";
        return a.tr("已深度思考");
    }

    String status(JSONObject m) {
        String text = m.optString("status");
        return text.isEmpty() ? a.tr("正在生成…") : text;
    }

    void stream(JSONObject m) {
        if (live == null
                || live.getParent() != a.list
                || a.list.getPositionForView(live) != getCount() - 1) {
            if (a.stick) a.followLive();
            return;
        }
        String answer = m.optString("text");
        if (hasReasoning != hasCotHeader(m) || (liveAnswer == null) != answer.isEmpty()) {
            live.removeAllViews();
            render(live, m, getCount() - 1, true);
            if (a.stick) a.followLive();
            return;
        }
        if (liveStatus != null && !TextUtils.equals(liveStatus.getText(), status(m)))
            liveStatus.setText(status(m));
        if (liveCot != null) liveCot.update(m);
        if (liveAnswer != null) liveAnswer.submit(answer, m.optJSONArray("sources"));
    }

    void toggleCot(CotBlock block) {
        JSONObject m = block.loading && a.current.partial != null ? a.current.partial : block.message;
        if (m == null) return;
        boolean next = !cotExpanded(m, block.loading);
        try {
            m.put("cotOpen", next);
            m.put("cotManual", true);
            if (block.loading && a.current.partial != null) {
                a.current.partial.put("cotOpen", next);
                a.current.partial.put("cotManual", true);
            }
        } catch (JSONException ignored) {
        }
        if (block.loading) {
            block.message = m;
            if (a.current.job != null) {
                a.current.job.cotOpen = next;
                a.current.job.cotManual = true;
            }
        } else {
            a.store.save(a.current, block.pos);
        }
        block.refresh();
        if (block.loading && a.stick) a.followLive();
    }

    View cotLink(int height) {
        View line = new View(a);
        line.setBackgroundColor(cotDivider());
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(a.dp(1), a.dp(height));
        lp.leftMargin = a.dp(8);
        line.setLayoutParams(lp);
        return line;
    }

    View cotEvent(CotLine line, JSONArray sources) {
        LinearLayout block = a.col();
        View topLine = cotLink(20);
        block.addView(topLine, topLine.getLayoutParams());
        LinearLayout row = a.row();
        row.setGravity(CENTER_VERTICAL);
        FrameLayout iconBox = new FrameLayout(a);
        Glyph icon =
                a.icon("search".equals(line.kind) ? "search" : "doc", "", cotText(), 13, null);
        iconBox.addView(icon, a.f(16, 16, CENTER));
        row.addView(iconBox, a.l(18, 18));
        a.gap(row, 6);
        String label;
        if ("search".equals(line.kind)) label = a.tr("搜索到 ") + line.count + a.tr(" 个网页");
        else if (line.count > 0) label = a.tr("已浏览 ") + line.count + a.tr(" 个页面");
        else label = a.tr("网页正文未能读取，仅用搜索摘要");
        TextView text = a.txt(label, 13, cotText());
        text.setLineHeight(a.dp(19));
        row.addView(text, a.l(WRAP, WRAP));
        JSONArray src = sources;
        if (src != null && src.length() > 0) {
            a.gap(row, 6);
            int n = Math.min(3, src.length());
            for (int i = 0; i < n; i++) {
                View dot = cotSourceDot(src.optJSONObject(i));
                LinearLayout.LayoutParams lp = a.l(18, 18);
                if (i > 0) lp.leftMargin = -a.dp(7);
                row.addView(dot, lp);
            }
        }
        block.addView(row, a.l(MATCH, WRAP));
        View bottomLine = cotLink(20);
        block.addView(bottomLine, bottomLine.getLayoutParams());
        return block;
    }

    View cotThink(CotLine line) {
        FrameLayout box = new FrameLayout(a);
        LinearLayout content = a.col();
        content.setPadding(a.dp(24), 0, 0, 0);
        markdown(content, line.text, Math.round(14 * a.textScale()), true);
        box.addView(content, new FrameLayout.LayoutParams(MATCH, WRAP));
        box.addView(new CotRail(), new FrameLayout.LayoutParams(a.dp(24), MATCH));
        return box;
    }

    final class CotRail extends View {
        CotRail() {
            super(a);
        }

        @Override
        protected void onDraw(Canvas canvas) {
            Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
            float x = a.dp(8), centerY = a.dp(11);
            p.setColor(cotPlaceholder());
            canvas.drawCircle(x, centerY, a.dp(3), p);
            float top = a.dp(22);
            if (getHeight() > top) {
                p.setColor(cotDivider());
                canvas.drawRect(x - a.dp(.5f), top, x + a.dp(.5f), getHeight(), p);
            }
        }
    }

    final class CotScrollView extends ScrollView {
        CotScrollView() {
            super(a);
            setVerticalScrollBarEnabled(false);
            setFillViewport(false);
        }

        @Override
        protected void onMeasure(int w, int h) {
            super.onMeasure(w, View.MeasureSpec.makeMeasureSpec(a.dp(216), View.MeasureSpec.AT_MOST));
        }

        @Override
        public boolean onInterceptTouchEvent(MotionEvent e) {
            return false;
        }

        @Override
        public boolean onTouchEvent(MotionEvent e) {
            return false;
        }
    }

    final class CotBlock extends LinearLayout {
        JSONObject message;
        final int pos;
        final boolean loading;
        final LinearLayout header;
        final TextView label;
        final Glyph chevron;
        final FrameLayout contentHolder;
        String signature;
        boolean open, briefLive, rebuildPending;
        long lastContentBuild;
        CotScrollView scroll;

        CotBlock(JSONObject m, int pos, boolean loading) {
            super(a);
            setOrientation(VERTICAL);
            this.message = m;
            this.pos = pos;
            this.loading = loading;
            header = a.row();
            header.setGravity(CENTER_VERTICAL);
            label = a.txt("", 13, cotText());
            header.addView(label, a.l(WRAP, WRAP));
            a.gap(header, 4);
            chevron = a.icon("next", "", cotPlaceholder(), 20, null);
            header.addView(chevron, a.l(20, 20));
            addView(header, a.l(WRAP, WRAP));
            contentHolder = new FrameLayout(a);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(MATCH, WRAP);
            lp.topMargin = a.dp(8);
            addView(contentHolder, lp);
            a.click(header, () -> toggleCot(this));
            refresh();
        }

        void update(JSONObject m) {
            message = m;
            refresh();
        }

        void refresh() {
            if (message == null) return;
            open = cotExpanded(message, loading);
            String labelText = cotLabel(message, loading);
            if (!TextUtils.equals(label.getText(), labelText)) {
                label.setText(labelText);
            }
            int labelColor = thinkingNow(message, loading) ? cotBrand() : cotText();
            if (label.getCurrentTextColor() != labelColor) label.setTextColor(labelColor);
            String chevronName = open ? "down" : "next";
            if (!chevronName.equals(chevron.name)) chevron.set(chevronName, cotPlaceholder());
            briefLive = loading && a.pref.getInt("cot", 1) == 1 && thinkingNow(message, true);
            if (!open) {
                if (contentHolder.getChildCount() > 0) contentHolder.removeAllViews();
                contentHolder.setVisibility(View.GONE);
                signature = null;
                scroll = null;
                return;
            }
            contentHolder.setVisibility(View.VISIBLE);
            StringBuilder key = new StringBuilder(briefLive ? "s|" : "n|");
            for (CotLine line : cotLines(message)) {
                key.append(line.kind).append(',').append(line.count).append(',').append(line.text.hashCode()).append('|');
            }
            String sig = key.toString();
            boolean first = contentHolder.getChildCount() == 0 || signature == null;
            if (first || !sig.equals(signature)) {
                long now = SystemClock.uptimeMillis();
                // 思考流按 120ms 合并渲染，头部的秒数仍然每个快照即时更新。
                if (loading && !first && now - lastContentBuild < 120) {
                    if (!rebuildPending) {
                        rebuildPending = true;
                        a.ui.postDelayed(
                                () -> {
                                    rebuildPending = false;
                                    if (getParent() == null) return;
                                    lastContentBuild = 0;
                                    refresh();
                                },
                                Math.max(1, 120 - (now - lastContentBuild)));
                    }
                    return;
                }
                contentHolder.removeAllViews();
                JSONArray messageSources = message.optJSONArray("sources");
                LinearLayout content = a.col();
                content.setPadding(0, a.dp(2), 0, 0);
                for (CotLine line : cotLines(message)) {
                    if ("think".equals(line.kind)) content.addView(cotThink(line), a.l(MATCH, WRAP));
                    else content.addView(cotEvent(line, messageSources), a.l(MATCH, WRAP));
                }
                if (briefLive) {
                    CotScrollView sc = new CotScrollView();
                    sc.addView(content, new FrameLayout.LayoutParams(MATCH, WRAP));
                    contentHolder.addView(sc, new FrameLayout.LayoutParams(MATCH, WRAP));
                    scroll = sc;
                    sc.post(() -> sc.fullScroll(View.FOCUS_DOWN));
                } else {
                    scroll = null;
                    contentHolder.addView(content, new FrameLayout.LayoutParams(MATCH, WRAP));
                }
                signature = sig;
                lastContentBuild = now;
                rebuildPending = false;
                if (loading) {
                    if (briefLive && scroll != null) scroll.post(() -> scroll.fullScroll(View.FOCUS_DOWN));
                    a.followLive();
                }
            }
        }
    }

    public View getView(int pos, View old, ViewGroup parent) {
        JSONObject m = getItem(pos);
        boolean loading = pos >= a.current.rows.size();
        if (!loading && old != null && old.getTag() == m) return old;
        if (!loading && m != null) {
            View hit = cache.get(m);
            if (hit != null && hit.getParent() == null && hit.getTag() == m) return hit;
        }
        LinearLayout row = a.col();
        row.setTag(m);
        a.pad(row, 19, 10);
        if (loading) {
            live = row;
        }
        render(row, m, pos, loading);
        if (!loading && m != null && row.getChildCount() < 20) cache.put(m, row);
        return row;
    }

    void render(LinearLayout row, JSONObject m, int pos, boolean loading) {
        if (m == null) return;
        if (loading) {
            liveAnswer = null;
            liveStatus = null;
            liveCot = null;
            hasReasoning = hasCotHeader(m);
        }
        boolean user = m.optString("role").equals("user");
        JSONArray branches = m.optJSONArray("branches");
        String text = m.optString("text");
        String errorText = m.optString("errorText", "");
        if (!user && m.optBoolean("error") && errorText.isEmpty()) {
            // 旧数据：错误行被 MainActivity 拼在正文末尾。能识别时拆出来单独红色显示，
            // 这样旧消息既能正常渲染公式，也不会在正文里重复出现错误文字。
            int cut = text.length();
            while (cut > 0 && Character.isWhitespace(text.charAt(cut - 1))) cut--;
            if (cut > 0) {
                int nl = text.lastIndexOf('\n', cut - 1);
                String tail = text.substring(nl + 1, cut).trim();
                if (legacyErrorLine(tail)) {
                    errorText = tail;
                    text = text.substring(0, Math.max(0, nl));
                }
            }
        }
        String plain = user ? text : Citations.strip(text);
        int font = Math.round(16 * a.textScale());
        if (user) {
            row.setGravity(END);
            JSONArray files = m.optJSONArray("files"), quotes = m.optJSONArray("quotes");
            if (files != null)
                for (int i = 0; i < files.length(); i++) {
                    row.addView(a.media.tile(files.optJSONObject(i), false), a.l(WRAP, 118));
                    a.gap(row, 6);
                }
            if (quotes != null)
                for (int i = 0; i < quotes.length(); i++) {
                    TextView q = a.txt("│ " + quotes.optString(i), 14, a.sub);
                    q.setMaxLines(4);
                    row.addView(q);
                    a.gap(row, 6);
                }
            if (!text.isEmpty()) {
                // TextView 在 ListView 里必须是 MATCH 宽度才稳定弹出选区 ActionMode；
                // 气泡外观交给外层 WRAP 容器，内层文字保持 MATCH。
                LinearLayout bubble = a.col();
                a.pad(bubble, 14, 10);
                bubble.setBackground(a.round(a.soft, 18));
                TextView v = a.txt(text, font, a.ink);
                v.setLineHeight(Math.max(a.dp(24), Math.round(v.getTextSize() * 1.5f)));
                v.setMaxWidth(
                        Math.max(
                                a.dp(80),
                                (int) (a.getResources().getDisplayMetrics().widthPixels * .79f)
                                        - a.dp(28)));
                selectable(v, text, pos, true, true);
                bubble.addView(v, a.l(MATCH, WRAP));
                row.addView(bubble, a.l(WRAP, WRAP));
            }
        } else {
            String think = m.optString("think");
            JSONArray src = m.optJSONArray("sources");
            if (hasCotHeader(m)) {
                CotBlock cot = new CotBlock(m, pos, loading);
                if (loading) liveCot = cot;
                row.addView(cot, a.l(MATCH, WRAP));
                if (!text.isEmpty()) a.gap(row, 8);
            }
            if (text.isEmpty() && loading) {
                if (!hasCotHeader(m)) {
                    LinearLayout line = a.row();
                    // 等待时没有新内容就不驱动整条列表持续重绘。
                    line.addView(a.icon("dots", "", a.accent, 18, null), a.l(18, 18));
                    a.gap(line, 9);
                    liveStatus = a.txt(status(m), 14, a.sub);
                    line.addView(liveStatus);
                    row.addView(line);
                }
            } else if (loading) {
                liveAnswer = new StreamingAnswer(this, font);
                row.addView(liveAnswer.view, a.l(MATCH, WRAP));
                liveAnswer.submit(text, src);
            } else {
                // 生成中断时也渲染已生成正文：之前整段用红色纯文本兜底，Markdown/公式全部裸露。
                if (!text.isEmpty()) markdown(row, text, font, false, src);
                if (m.optBoolean("error")) {
                    String err = errorText;
                    if (err.isEmpty() && text.isEmpty()) err = "生成中断，内容可能不完整";
                    if (!err.isEmpty()) {
                        if (!text.isEmpty()) a.gap(row, 8);
                        TextView note = a.txt(a.tr(err), 13, 0xffd54d49);
                        note.setLineSpacing(a.dp(3), 1);
                        row.addView(note, a.l(MATCH, WRAP));
                    }
                }
                if (src != null && src.length() > 0) {
                    a.gap(row, 8);
                    row.addView(sourcesChip(src), a.l(WRAP, WRAP));
                    a.gap(row, 8);
                }
                LinearLayout actions = a.row();
                final Glyph[] likeRef = new Glyph[1];
                final Glyph[] dislikeRef = new Glyph[1];
                final Glyph[] copyRef = new Glyph[1];
                copyRef[0] =
                        act(
                                actions,
                                "copy",
                                "复制",
                                () -> {
                                    a.copy(plain);
                                    Glyph g = copyRef[0];
                                    if (g == null) return;
                                    g.set("check", a.accent);
                                    g.postDelayed(
                                            () -> {
                                                if (g.getParent() != null) g.set("copy", a.sub);
                                            },
                                            1600);
                                });
                act(actions, "quote", "引用", () -> quote(plain));
                likeRef[0] =
                        act(
                                actions,
                                "like",
                                "点赞",
                                () -> {
                                    boolean on = likeRef[0].color != a.accent;
                                    likeRef[0].set("like", on ? a.accent : a.sub);
                                    likeRef[0].solid = on;
                                    if (on && dislikeRef[0] != null) {
                                        dislikeRef[0].set("dislike", a.sub);
                                        dislikeRef[0].solid = false;
                                    }
                                    if (on) a.toast("反馈成功");
                                });
                dislikeRef[0] =
                        act(
                                actions,
                                "dislike",
                                "点踩",
                                () -> {
                                    boolean on = dislikeRef[0].color != a.accent;
                                    dislikeRef[0].set("dislike", on ? a.accent : a.sub);
                                    dislikeRef[0].solid = on;
                                    if (on && likeRef[0] != null) {
                                        likeRef[0].set("like", a.sub);
                                        likeRef[0].solid = false;
                                    }
                                    if (on)
                                        a.menu(
                                                "反馈",
                                                new String[] {"有害或不安全", "信息不准确", "没有帮助", "其他"},
                                                i -> a.edit("补充反馈", "", s -> a.toast("谢谢你的评价")));
                                });
                Glyph speak = a.icon("speaker", "朗读", a.sub, 21, null);
                Voice.ReaderListener owner =
                        on ->
                                a.ui.post(
                                        () -> {
                                            if (speak.getParent() == null) return;
                                            speak.set(on ? "pause" : "speaker", a.sub);
                                            speak.setContentDescription(
                                                    a.tr(on ? "停止朗读" : "朗读"));
                                        });
                a.click(speak, () -> a.voice.read(plain, owner));
                actions.addView(speak, a.l(48, 48));
                act(
                        actions,
                        "share",
                        "分享",
                        () ->
                                a.startActivity(
                                        Intent.createChooser(
                                                new Intent(Intent.ACTION_SEND)
                                                        .setType("text/plain")
                                                        .putExtra(Intent.EXTRA_TEXT, plain),
                                                "分享")));
                FrameLayout coinButton = new FrameLayout(a);
                coinButton.setContentDescription(a.tr("用量"));
                View coin = coinStack(a.sub);
                coin.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
                coinButton.addView(
                        coin, new FrameLayout.LayoutParams(a.dp(17), a.dp(17), CENTER));
                a.click(coinButton, () -> usage(m));
                actions.addView(coinButton, a.l(48, 48));
                actions.addView(new Space(a), a.weight());
                if (branches != null && branches.length() > 0) {
                    act(actions, "back", "上一分支", () -> a.branch(pos, -1));
                    actions.addView(a.txt((branches.length() + 1) + "", 12, a.sub));
                    act(actions, "next", "下一分支", () -> a.branch(pos, 1));
                }
                act(actions, "retry", "重新生成", () -> a.redo(pos, null));
                if ((branches == null || branches.length() == 0)
                        && a.getResources().getConfiguration().screenWidthDp >= 422
                        && !a.wide) {
                    row.addView(actions, a.l(MATCH, 48));
                    return;
                }
                // 小屏或分支较多时可横滑，保留每个按钮的热区。
                HorizontalScrollView strip =
                        new HorizontalScrollView(a) {
                            @Override
                            public boolean dispatchTouchEvent(MotionEvent event) {
                                if (event.getActionMasked() == MotionEvent.ACTION_DOWN
                                        && (canScrollHorizontally(-1) || canScrollHorizontally(1)))
                                    a.eligible = false;
                                return super.dispatchTouchEvent(event);
                            }
                        };
                strip.setHorizontalScrollBarEnabled(false);
                strip.setFillViewport(true);
                strip.addView(actions, new FrameLayout.LayoutParams(WRAP, MATCH));
                row.addView(strip, a.l(MATCH, 48));
            }
        }
        if (user && branches != null && branches.length() > 0) {
            LinearLayout v = a.row();
            act(v, "back", "上一分支", () -> a.branch(pos, -1));
            v.addView(a.txt((branches.length() + 1) + a.tr(" 个分支"), 12, a.sub));
            act(v, "next", "下一分支", () -> a.branch(pos, 1));
            row.addView(v, a.l(WRAP, WRAP));
        }
    }

    void timeline(LinearLayout container, JSONObject message, String text) {
        LinearLayout steps = a.col();
        JSONArray events = message.optJSONArray("steps");
        int start = 0, n = events == null ? 0 : events.length();
        for (int i = 0; i <= n; i++) {
            JSONObject e = i == n ? null : events.optJSONObject(i);
            int end =
                    e == null
                            ? text.length()
                            : Math.min(text.length(), Math.max(start, e.optInt("offset")));
            if (end > start) {
                LinearLayout line = a.row();
                line.setGravity(TOP);
                TextView dot = a.txt("●", 9, a.hint);
                a.pad(dot, 3, 6);
                line.addView(dot, a.l(20, WRAP));
                TextView t = a.txt("", 14, a.sub);
                t.setLineSpacing(a.dp(4), 1);
                t.setTextIsSelectable(true);
                a.markdown.setMarkdown(t, text.substring(start, end).trim());
                line.addView(t, a.l(MATCH, WRAP));
                steps.addView(line);
                start = end;
            }
            if (e != null) {
                boolean search = e.optString("type").equals("search");
                LinearLayout line = a.row();
                line.addView(
                        a.icon(search ? "search" : "wifi", search ? "搜索" : "浏览", a.sub, 16, null),
                        a.l(20, 38));
                line.addView(
                        a.txt(
                                a.tr(search ? "  搜索到 " : "  已浏览 ")
                                        + e.optInt("count")
                                        + a.tr(" 个网页"),
                                13,
                                a.sub));
                // 鸿蒙 cotRow：搜索/浏览事件后面带最多 3 个来源站点圆点。
                JSONArray sources = message.optJSONArray("sources");
                if (sources != null && sources.length() > 0) {
                    a.gap(line, 6);
                    int dots = Math.min(3, sources.length());
                    for (int k = 0; k < dots; k++) {
                        line.addView(siteAvatar(sources.optJSONObject(k), 18, 9), a.l(18, 18));
                    }
                }
                steps.addView(line);
            }
        }
        container.addView(steps);
        a.gap(container, 10);
    }

    static boolean legacyErrorLine(String s) {
        if (s.isEmpty() || s.length() > 200) return false;
        if (s.startsWith("接口返回错误 ")) return true;
        return s.equals("请先配置 API 密钥")
                || s.equals("请检查 API 密钥或接口权限")
                || s.equals("账户余额不足")
                || s.equals("请求过于频繁，稍后再试")
                || s.equals("未收到回答，请重试")
                || s.equals("生成中断，请检查接口配置")
                || s.equals("请求无法完成，请检查设置")
                || s.equals("文件超出大小限制")
                || s.equals("附件不可用")
                || s.contains("请求发起失败")
                || s.contains("连接中断");
    }

    Glyph act(LinearLayout v, String k, String label, Runnable action) {
        Glyph g = a.icon(k, label, a.sub, k.equals("speaker") ? 21 : 19, action);
        v.addView(g, a.l(48, 48));
        return g;
    }

    View coinStack(int color) {
        return new View(a) {
            @Override
            protected void onDraw(Canvas canvas) {
                float w = getWidth(), h = getHeight();
                float ew = w * 12f / 18f, eh = h * 5f / 18f;
                float[] cy = {h * 13f / 18f, h * 10f / 18f, h * 9f / 18f};
                int[] alpha = {102, 178, 255};
                Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
                paint.setColor(color);
                for (int i = 0; i < 3; i++) {
                    paint.setAlpha(alpha[i]);
                    canvas.drawOval(
                            (w - ew) / 2f, cy[i] - eh / 2f, (w + ew) / 2f, cy[i] + eh / 2f, paint);
                }
            }
        };
    }

    View usageRing(int pct) {
        return new View(a) {
            @Override
            protected void onDraw(Canvas canvas) {
                float sw = a.dp(2);
                float cx = getWidth() / 2f, cy = getHeight() / 2f;
                float r = Math.min(getWidth(), getHeight()) / 2f - sw / 2f;
                Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
                p.setStyle(Paint.Style.STROKE);
                p.setStrokeWidth(sw);
                p.setStrokeCap(Paint.Cap.ROUND);
                p.setColor(a.edge);
                canvas.drawCircle(cx, cy, r, p);
                if (pct > 0) {
                    p.setColor(a.accent);
                    canvas.drawArc(
                            new RectF(cx - r, cy - r, cx + r, cy + r),
                            -90,
                            360f * Math.min(100, pct) / 100f,
                            false,
                            p);
                }
            }
        };
    }

    void usage(JSONObject m) {
        int hit = m.optInt("hit"), miss = m.optInt("miss"), out = m.optInt("out");
        boolean peak = peakNow();
        double ph = peak ? 0.04 : 0.02, pm = peak ? 2 : 1, po = peak ? 8 : 4;
        double ch = hit * ph / 1000000d, cm = miss * pm / 1000000d, co = out * po / 1000000d;
        int pct = (int) Math.min(100, Math.round((hit + miss) / 1000000d * 100));

        LinearLayout v = a.col();
        GradientDrawable sheet = new GradientDrawable();
        sheet.setColor(a.card);
        float corner = a.dp(24);
        sheet.setCornerRadii(new float[] {corner, corner, corner, corner, 0, 0, 0, 0});
        v.setBackground(sheet);
        v.setPadding(a.dp(20), a.dp(12), a.dp(20), a.dp(16));
        v.setElevation(a.dp(16));

        LinearLayout head = a.row();
        head.setGravity(CENTER_VERTICAL);
        head.addView(coinStack(a.ink), a.l(18, 18));
        a.gap(head, 6);
        TextView title = a.txt(a.tr("本轮消耗额度"), 16, a.ink);
        title.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        head.addView(title, a.weight());
        TextView total = a.txt(money(ch + cm + co) + a.tr(" 元"), 22, a.ink);
        total.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        head.addView(total);
        v.addView(head, a.l(MATCH, 44));

        TextView note =
                a.txt(
                        a.tr(
                                peak
                                        ? "按「高峰时段」价格估算，仅供参考"
                                        : "按「空闲时段」价格估算（高峰期的一半），仅供参考"),
                        12,
                        a.sub);
        note.setPadding(0, a.dp(4), 0, a.dp(12));
        v.addView(note);

        LinearLayout box = a.col();
        box.setBackground(a.round(a.gray, 16));
        a.pad(box, 16, 4);
        if (hit + miss + out > 0) {
            usageBlock(box, "输入", "缓存命中", ph, hit, ch);
            usageBlock(box, "输入", "缓存未命中", pm, miss, cm);
            usageBlock(box, "输出", "", po, out, co);
        } else {
            TextView none = a.txt(a.tr("这条回答没有记录到用量（可能是老数据，或当时没走 Messages 链路）"), 13, a.sub);
            a.pad(none, 6, 14);
            box.addView(none);
        }
        v.addView(box, a.l(MATCH, WRAP));

        LinearLayout ctxRow = a.row();
        ctxRow.setGravity(CENTER);
        ctxRow.addView(usageRing(pct), a.l(20, 20));
        a.gap(ctxRow, 8);
        ctxRow.addView(a.txt(a.tr("截止到本轮，上下文已占用 ") + pct + "%", 12, a.sub));
        LinearLayout.LayoutParams ctxLp = a.l(MATCH, WRAP);
        ctxLp.topMargin = a.dp(14);
        ctxLp.bottomMargin = a.dp(6);
        v.addView(ctxRow, ctxLp);

        Dialog[] holder = new Dialog[1];
        LinearLayout close = a.row();
        close.setGravity(CENTER);
        close.setBackground(a.round(a.soft, 22));
        a.click(
                close,
                () -> {
                    if (holder[0] != null) holder[0].dismiss();
                });
        close.addView(a.txt(a.tr("知道了"), 15, a.accent));
        LinearLayout.LayoutParams closeLp = a.l(MATCH, 44);
        closeLp.topMargin = a.dp(8);
        v.addView(close, closeLp);
        holder[0] = a.bottomSheetWrap(v);
    }

    void usageBlock(
            LinearLayout box, String title, String sub, double price, int tokens, double cost) {
        if (box.getChildCount() > 0) {
            View d = new View(a);
            d.setBackgroundColor(a.edge);
            box.addView(d, a.l(MATCH, 1));
        }
        LinearLayout row = a.row();
        a.pad(row, 0, 12);
        LinearLayout left = a.col();
        TextView t = a.txt(a.tr(title), 15, a.ink);
        t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        left.addView(t);
        if (!sub.isEmpty()) left.addView(a.txt(a.tr(sub), 12, a.sub));
        row.addView(left, a.l(92, WRAP));
        LinearLayout lines = a.col();
        lines.addView(usageLine("单价", money(price) + a.tr(" 元 / 百万 tokens")));
        lines.addView(usageLine("用量", thousands(tokens) + " tokens"));
        lines.addView(usageLine("金额", money(cost) + a.tr(" 元")));
        row.addView(lines, new LinearLayout.LayoutParams(0, WRAP, 1));
        box.addView(row, a.l(MATCH, WRAP));
    }

    View usageLine(String label, String value) {
        LinearLayout r = a.row();
        r.addView(a.txt(a.tr(label), 13, a.sub), a.l(44, 24));
        TextView tv = a.txt(value, 13, a.ink);
        tv.setGravity(END | CENTER_VERTICAL);
        r.addView(tv, a.weight());
        return r;
    }

    static boolean peakNow() {
        Calendar c = Calendar.getInstance();
        int d = c.get(Calendar.DAY_OF_WEEK);
        if (d == Calendar.SATURDAY || d == Calendar.SUNDAY) return false;
        int h = c.get(Calendar.HOUR_OF_DAY);
        return (h >= 9 && h < 12) || (h >= 14 && h < 18);
    }

    static String money(double v) {
        String t = String.format(Locale.US, "%.8f", v);
        while (t.indexOf('.') >= 0 && t.endsWith("0")) t = t.substring(0, t.length() - 1);
        if (t.endsWith(".")) t = t.substring(0, t.length() - 1);
        return t;
    }

    static String thousands(long v) {
        String raw = Long.toString(v);
        StringBuilder b = new StringBuilder();
        for (int i = 0; i < raw.length(); i++) {
            if (i > 0 && (raw.length() - i) % 3 == 0) b.append(',');
            b.append(raw.charAt(i));
        }
        return b.toString();
    }

    // Android 15 可视选区与抽屉的右滑手势互抢：进 ActionMode 即锁抽屉，结束即释放。
    void selectable(TextView t, String full, int pos, boolean user, boolean withQuote) {
        t.setTextIsSelectable(true);
        t.setCustomSelectionActionModeCallback(
                new ActionMode.Callback() {
                    public boolean onCreateActionMode(ActionMode mode, Menu menu) {
                        a.textSelecting = true;
                        a.textActionMode = mode;
                        if (withQuote) menu.add(0, 1728, 0, a.tr("引用"));
                        if (user) {
                            menu.add(0, 1730, 0, a.tr("撤回"));
                            menu.add(0, 1729, 0, a.tr("编辑后重新发送"));
                        }
                        return true;
                    }

                    public boolean onPrepareActionMode(ActionMode mode, Menu menu) {
                        return false;
                    }

                    public boolean onActionItemClicked(ActionMode mode, MenuItem item) {
                        if (item.getItemId() == 1728 && withQuote) {
                            int start = t.getSelectionStart(), end = t.getSelectionEnd();
                            if (start >= 0 && end >= 0) {
                                String picked =
                                        t.getText()
                                                .subSequence(
                                                        Math.min(start, end),
                                                        Math.max(start, end))
                                                .toString();
                                if (!picked.isEmpty()) quote(picked);
                            }
                            mode.finish();
                            return true;
                        }
                        if (item.getItemId() == 1730 && user) {
                            mode.finish();
                            if (a.current.running()) {
                                a.toast("正在生成，完成后再撤回");
                            } else {
                                a.confirm(
                                        "撤回这条消息？",
                                        "撤回后，这条消息和对应的回答会一起移除，后续上下文也不再包含它们。",
                                        "撤回",
                                        () -> a.withdraw(pos));
                            }
                            return true;
                        }
                        if (item.getItemId() == 1729 && user) {
                            mode.finish();
                            a.edit("编辑消息", full, edited -> a.redo(pos, edited));
                            return true;
                        }
                        return false;
                    }

                    public void onDestroyActionMode(ActionMode mode) {
                        if (a.textActionMode == mode) {
                            a.textActionMode = null;
                            a.textSelecting = false;
                        }
                    }
                });
    }

    void quote(String text) {
        if (!text.isEmpty() && !a.current.quotes.contains(text)) a.current.quotes.add(text);
        a.composer.attachments();
        a.showBars(true);
        a.bottom();
        a.focus(a.composer.input);
    }

    static String hostOf(String url) {
        String h = url == null ? "" : url;
        int p = h.indexOf("://");
        if (p >= 0) h = h.substring(p + 3);
        int slash = h.indexOf('/');
        if (slash >= 0) h = h.substring(0, slash);
        if (h.startsWith("www.")) h = h.substring(4);
        return h;
    }

    View sourcesChip(JSONArray src) {
        LinearLayout chip = a.row();
        chip.setGravity(CENTER_VERTICAL);
        chip.setPadding(a.dp(12), a.dp(7), a.dp(12), a.dp(7));
        chip.setBackground(a.round(a.dark ? 0xff26292f : 0xfff2f3f5, 16));
        int n = Math.min(3, src.length());
        for (int i = 0; i < n; i++) {
            chip.addView(siteAvatar(src.optJSONObject(i), 18, 9), a.l(18, 18));
        }
        a.gap(chip, 8);
        chip.addView(a.txt(src.length() + a.tr(" 个网页"), 13, a.sub));
        a.gap(chip, 2);
        chip.addView(a.icon("next", "查看来源", a.hint, 18, null), a.l(18, 18));
        return a.click(chip, () -> sources(src));
    }

    final Map<String, Bitmap> siteIcons = Collections.synchronizedMap(new HashMap<>());
    final Set<String> siteIconMiss = Collections.synchronizedSet(new HashSet<>());

    static int siteColor(String host) {
        int[] palette = {0xff4d6bfe, 0xff00b96b, 0xffff7a45, 0xff9e4dff, 0xffe5484d, 0xff0e9f8a};
        int sum = 0;
        for (int c = 0; c < host.length(); c++) sum += host.charAt(c);
        return palette[sum % palette.length];
    }

    View cotSourceDot(JSONObject src) {
        View dot = siteAvatar(src, 18, 9);
        if (dot instanceof FrameLayout) {
            GradientDrawable ring = new GradientDrawable();
            ring.setShape(GradientDrawable.OVAL);
            ring.setColor(Color.TRANSPARENT);
            ring.setStroke(a.dp(1.5f), a.bg);
            ((FrameLayout) dot).setForeground(ring);
        }
        return dot;
    }

    View siteAvatar(JSONObject src, int size, int textSize) {
        String host = hostOf(src.optString("url"));
        String letter = host.isEmpty() ? "?" : host.substring(0, 1).toUpperCase(Locale.ROOT);
        FrameLayout box = new FrameLayout(a);
        box.setBackground(a.round(siteColor(host), size / 2f));
        box.setClipToOutline(true);
        TextView t = a.txt(letter, textSize, Color.WHITE);
        t.setGravity(CENTER);
        t.setTypeface(Typeface.DEFAULT_BOLD);
        box.addView(t, a.f(MATCH, MATCH, CENTER));
        ImageView icon = new ImageView(a);
        icon.setScaleType(ImageView.ScaleType.CENTER_CROP);
        // favicon 有透明底；铺白圆底并盖住字母，避免字母从图标里透出来。
        icon.setBackground(a.round(Color.WHITE, size / 2f));
        icon.setClipToOutline(true);
        icon.setVisibility(View.GONE);
        box.addView(icon, a.f(MATCH, MATCH, CENTER));
        String url = src.optString("site_icon");
        if (url.isEmpty() && !host.isEmpty()) url = "https://" + host + "/favicon.ico";
        loadSiteIcon(icon, url);
        return box;
    }

    void loadSiteIcon(ImageView view, String url) {
        if (url == null || url.isEmpty() || siteIconMiss.contains(url)) return;
        Bitmap cached = siteIcons.get(url);
        if (cached != null) {
            view.setImageBitmap(cached);
            view.setVisibility(View.VISIBLE);
            ViewGroup parent = (ViewGroup) view.getParent();
            if (parent != null && parent.getChildCount() > 1)
                parent.getChildAt(0).setVisibility(View.INVISIBLE);
            return;
        }
        IO.execute(
                () -> {
                    java.net.HttpURLConnection c = null;
                    try {
                        c = (java.net.HttpURLConnection) new java.net.URL(url).openConnection();
                        c.setConnectTimeout(4000);
                        c.setReadTimeout(4000);
                        c.setInstanceFollowRedirects(true);
                        try (java.io.InputStream in = c.getInputStream()) {
                            Bitmap b = BitmapFactory.decodeStream(in);
                            if (b == null) throw new java.io.IOException();
                            siteIcons.put(url, b);
                            a.ui.post(
                                    () -> {
                                        view.setImageBitmap(b);
                                        view.setVisibility(View.VISIBLE);
                                        ViewGroup parent = (ViewGroup) view.getParent();
                                        if (parent != null && parent.getChildCount() > 1)
                                            parent.getChildAt(0).setVisibility(View.INVISIBLE);
                                    });
                        }
                    } catch (Exception e) {
                        siteIconMiss.add(url);
                    } finally {
                        if (c != null) c.disconnect();
                    }
                });
    }

    void openSource(JSONObject src) {
        Uri u = Uri.parse(src.optString("url"));
        if ("https".equals(u.getScheme()) || "http".equals(u.getScheme()))
            try {
                a.startActivity(new Intent(Intent.ACTION_VIEW, u));
            } catch (Exception e) {
                a.toast("无法打开链接");
            }
    }

    void citation(JSONArray sources, int focus) {
        sources(sources, focus);
    }

    // 鸿蒙 sourcesSheet：65% 底部面板，站点圆点 / 域名 / 标题 / 摘要 / 序号。
    void sources(JSONArray s) {
        sources(s, -1);
    }

    void sources(JSONArray s, int focus) {
        if (s == null) s = new JSONArray();
        boolean focused = focus >= 0 && focus < s.length();
        LinearLayout v = a.col();
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(a.card);
        float r = a.dp(24);
        bg.setCornerRadii(new float[] {r, r, r, r, 0, 0, 0, 0});
        v.setBackground(bg);
        v.setPadding(a.dp(20), a.dp(12), a.dp(20), a.dp(24));

        LinearLayout head = a.row();
        TextView title = a.txt(focused ? a.tr("来源 ") + (focus + 1) : a.tr("搜索结果"), 17, a.ink);
        title.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        head.addView(title, a.weight());
        final Dialog[] holder = new Dialog[1];
        head.addView(a.icon("close", "关闭", a.sub, 14, () -> holder[0].dismiss()), a.l(30, 30));
        v.addView(head, a.l(MATCH, 44));

        ScrollView scroll = new ScrollView(a);
        LinearLayout list = a.col();
        int first = focused ? focus : 0;
        int last = focused ? focus + 1 : s.length();
        for (int i = first; i < last; i++) {
            final JSONObject src = s.optJSONObject(i);
            if (src == null) continue;
            LinearLayout row = a.row();
            row.setGravity(TOP);
            row.setPadding(0, a.dp(10), 0, a.dp(10));
            row.addView(siteAvatar(src, 30, 13), a.l(30, 30));
            a.gap(row, 10);
            LinearLayout texts = a.col();
            texts.addView(a.txt(hostOf(src.optString("url")), 12, a.sub));
            a.gap(texts, 4);
            TextView t = a.txt(src.optString("title"), 15, a.ink);
            t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            t.setMaxLines(2);
            t.setEllipsize(TextUtils.TruncateAt.END);
            texts.addView(t);
            String snippet = src.optString("snippet");
            if (!snippet.isEmpty()) {
                a.gap(texts, 4);
                TextView sn = a.txt(snippet, 13, a.sub);
                sn.setMaxLines(2);
                sn.setEllipsize(TextUtils.TruncateAt.END);
                texts.addView(sn);
            }
            row.addView(texts, new LinearLayout.LayoutParams(0, WRAP, 1));
            a.gap(row, 8);
            TextView num = a.txt(String.valueOf(i + 1), 11, a.sub);
            num.setGravity(CENTER);
            num.setBackground(a.round(a.gray, 10));
            row.addView(num, a.l(20, 20));
            a.click(row, () -> openSource(src));
            list.addView(row, a.l(MATCH, WRAP));
            a.gap(list, 2);
        }
        scroll.addView(list);
        v.addView(scroll, new LinearLayout.LayoutParams(MATCH, 0, 1));
        holder[0] = a.bottomSheet(v, focused ? .35f : .65f);
    }

    void markdown(LinearLayout v, String s, int font) {
        markdown(v, s, font, false, null);
    }

    void markdown(LinearLayout v, String s, int font, boolean quiet) {
        markdown(v, s, font, quiet, null);
    }

    void markdown(LinearLayout v, String s, int font, boolean quiet, JSONArray sources) {
        Matcher mat = rich.matcher(s);
        int pos = 0;
        while (mat.find()) {
            prose(v, s.substring(pos, mat.start()), font, quiet, sources);
            String language = mat.group(1) == null ? "math" : mat.group(1).trim();
            String src =
                    mat.group(2) != null
                            ? mat.group(2)
                            : mat.group(3) != null ? mat.group(3) : mat.group(4);
            block(v, language, src, false, quiet);
            pos = mat.end();
        }
        prose(v, s.substring(pos), font, quiet, sources);
    }

    void prose(LinearLayout v, String s, int font) {
        prose(v, s, font, false, null);
    }

    void prose(LinearLayout v, String s, int font, boolean quiet) {
        prose(v, s, font, quiet, null);
    }

    void prose(LinearLayout v, String s, int font, boolean quiet, JSONArray sources) {
        if (s.trim().isEmpty()) return;
        TextView t = a.txt("", font, quiet ? cotText() : a.ink);
        t.setLineSpacing(a.dp(6), 1);
        t.setLinkTextColor(quiet ? cotText() : a.accent);
        io.noties.markwon.Markwon md = quiet ? a.quietMarkdown : a.markdown;
        if (sources != null) Citations.mount(t, this, sources);
        s = Latex.normalizeInlineMath(s);
        md.setMarkdown(t, s.trim());
        selectable(t, s, -1, false, true);
        if (sources != null) Citations.enableTableClicks(t);
        v.addView(t, a.l(MATCH, WRAP));
    }

    void block(LinearLayout parent, String lang, String data, boolean full) {
        block(parent, lang, data, full, false);
    }

    void block(LinearLayout parent, String lang, String data, boolean full, boolean quiet) {
        LinearLayout box = a.col();
        box.setBackground(a.border(a.gray, 15, a.edge));
        a.pad(box, 12, quiet ? 4 : 6);
        LinearLayout h = a.row();
        h.addView(
                a.single(
                        lang.isEmpty() ? (quiet ? "code" : "代码") : lang,
                        quiet ? 11 : 13,
                        quiet ? cotText() : a.sub),
                a.weight());
        act(h, "copy", "复制源码", () -> a.copy(data));
        act(
                h,
                full ? "close" : "expand",
                full ? "关闭" : "全屏",
                () -> {
                    if (full) {
                        a.closeLayer();
                        return;
                    }
                    ScrollView sc = new ScrollView(a);
                    LinearLayout wrap = a.col();
                    wrap.setBackgroundColor(a.bg);
                    sc.addView(wrap);
                    block(wrap, lang, data, true, quiet);
                    sc.setBackgroundColor(a.bg);
                    a.popup(sc, a.f(MATCH, MATCH, TOP));
                });
        box.addView(h, a.l(MATCH, quiet ? 32 : 40));
        if (lang.equals("math") || lang.equals("mermaid")) {
            WebView web = new WebView(a);
            web.getSettings().setJavaScriptEnabled(true);
            web.getSettings().setBlockNetworkLoads(true);
            web.getSettings().setAllowFileAccess(false);
            web.getSettings().setAllowContentAccess(false);
            web.setBackgroundColor(a.gray);
            web.setWebViewClient(
                    new WebViewClient() {
                        public boolean shouldOverrideUrlLoading(WebView w, WebResourceRequest req) {
                            return true;
                        }

                        public void onPageFinished(WebView w, String url) {
                            w.evaluateJavascript(
                                    "render("
                                            + JSONObject.quote(lang)
                                            + ","
                                            + JSONObject.quote(data)
                                            + ","
                                            + a.dark
                                            + ")",
                                    null);
                        }
                    });
            web.loadUrl("file:///android_asset/render.html");
            box.addView(web, a.l(MATCH, full ? 560 : lang.equals("math") ? 110 : 280));
        } else {
            HorizontalScrollView sc = new HorizontalScrollView(a);
            TextView code = a.txt(data, quiet ? 12 : 14, quiet ? cotText() : a.ink);
            code.setTypeface(Typeface.MONOSPACE);
            selectable(code, data, -1, false, false);
            sc.addView(code);
            box.addView(sc, a.l(MATCH, WRAP));
        }
        a.gap(parent, quiet ? 6 : 10);
        parent.addView(box, a.l(MATCH, WRAP));
        a.gap(parent, quiet ? 6 : 10);
    }
}
