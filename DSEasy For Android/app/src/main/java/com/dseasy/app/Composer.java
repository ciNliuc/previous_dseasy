package com.dseasy.app;

import static android.view.Gravity.*;

import static com.dseasy.app.Store.*;
import static com.dseasy.app.Ui.*;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.os.*;
import android.text.*;
import android.view.*;
import android.widget.*;

import com.dseasy.app.Ui.Glyph;

import org.json.*;

import java.io.*;
import java.util.*;

final class Composer {
    final MainActivity a;
    final LinearLayout box, content, toolbar, files;
    final FrameLayout tray;
    final EditText input;
    final TextView hint, hold, queue;
    final Glyph plus, primary;
    final LinearLayout states;
    TextView think, web;
    ToolGlyphDrawable thinkGlyph, webGlyph;
    ActiveToolsIconView activeTools;
    boolean tools, voiceMode, held, ime;
    float downY;
    int gen;
    final HorizontalScrollView suggestions;

    Composer(MainActivity a) {
        this.a = a;
        box = a.col();
        box.setClipToPadding(false);
        box.setClipChildren(false);
        box.setGravity(CENTER_HORIZONTAL);
        a.pad(box, 12, 5);
        if (!a.glass) box.setBackground(a.chatFade(false));
        queue =
                a.button(
                        "",
                        a.accent,
                        () -> {
                            var q = a.current.queue;
                            if (!q.isEmpty())
                                a.menu(
                                        "待发送",
                                        q.stream()
                                                .map(o -> o.optString("text", "附件"))
                                                .toArray(String[]::new),
                                        i -> {
                                            if (i < q.size()) q.remove(q.toArray()[i]);
                                            update();
                                        });
                        });
        box.addView(queue, a.l(MATCH, 36));
        suggestions = new HorizontalScrollView(a);
        suggestions.setHorizontalScrollBarEnabled(false);
        suggestions.setVisibility(View.GONE);
        box.addView(suggestions, a.l(MATCH, 44));
        content = a.col();
        a.surface(content, a.modern ? 28 : 26, true);
        a.pad(content, a.modern ? 4 : 10, a.modern ? 4 : 7);
        box.addView(content, a.l(MATCH, WRAP));
        files = a.row();
        HorizontalScrollView sc = new HorizontalScrollView(a);
        sc.setHorizontalScrollBarEnabled(false);
        sc.addView(files);
        content.addView(sc, a.l(MATCH, WRAP));
        toolbar = a.row();
        states = a.row();
        input = a.field(a.modern ? "询问 DSEasy" : "发消息或按住说话");
        input.setMaxLines(6);
        input.setMinLines(1);
        input.setInputType(
                android.text.InputType.TYPE_CLASS_TEXT
                        | android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        a.pad(input, 6, 4);
        input.setTextSize(16);
        input.setOnFocusChangeListener(
                (v, f) -> {
                    if (f && tools) close();
                });
        hold = a.txt(a.tr("按住说话"), 16, a.ink);
        hold.setGravity(CENTER);
        hold.setTypeface(Typeface.DEFAULT_BOLD);
        hold.setVisibility(View.GONE);
        View.OnTouchListener touch =
                new View.OnTouchListener() {
                    float down;
                    Runnable begin;

                    public boolean onTouch(View v, MotionEvent e) {
                        if (hasData() || a.current.running()) return false;
                        switch (e.getActionMasked()) {
                            case MotionEvent.ACTION_DOWN -> {
                                downY = down = e.getRawY();
                                held = false;
                                begin =
                                        () -> {
                                            if (a.composer != Composer.this || hasData()) return;
                                            close();
                                            held = a.voice.begin(true);
                                        };
                                if (v == hold) begin.run();
                                else a.ui.postDelayed(begin, 320);
                            }
                            case MotionEvent.ACTION_MOVE -> {
                                if (Math.abs(e.getRawY() - down) > a.dp(10))
                                    a.ui.removeCallbacks(begin);
                                if (held) a.voice.mark(e.getRawY() < down - a.dp(66));
                            }
                            case MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                                a.ui.removeCallbacks(begin);
                                if (held) {
                                    held = false;
                                    if (e.getActionMasked() == MotionEvent.ACTION_CANCEL
                                            || a.voice.abort) a.voice.cancel();
                                    else a.voice.finish(true);
                                    a.hideKeyboard();
                                    return true;
                                }
                            }
                        }
                        return held || v == hold;
                    }
                };
        // 崭新布局已有独立语音按钮，输入框长按交给系统选字/粘贴；远古布局保留按住说话。
        if (!a.modern) input.setOnTouchListener(touch);
        hold.setOnTouchListener(touch);
        plus = a.icon("plus", "添加与工具", a.ink, 24, this::toggle);
        plus.circle = !a.modern;
        primary = a.icon("audio", "语音输入", a.ink, 24, this::primary);
        if (a.modern) {
            toolbar.addView(plus, a.l(48, 48));
            toolbar.addView(input, new LinearLayout.LayoutParams(0, WRAP, 1));
            toolbar.addView(states, a.l(WRAP, 48));
        } else {
            content.addView(input, a.l(MATCH, WRAP));
            input.setMinHeight(a.dp(45));
            input.setGravity(TOP | START);
            content.addView(hold, a.l(MATCH, 45));
            a.gap(content, 5);
            think = chip("深度思考", "think");
            web = chip("智能搜索", "web");
            thinkGlyph = new ToolGlyphDrawable("atom", false, a.accent, a.sub);
            webGlyph = new ToolGlyphDrawable("globe", false, a.accent, a.sub);
            LinearLayout chips = a.row();
            chips.addView(think, a.l(WRAP, 48));
            a.gap(chips, 6);
            chips.addView(web, a.l(WRAP, 48));
            HorizontalScrollView modes = new HorizontalScrollView(a);
            modes.setHorizontalScrollBarEnabled(false);
            modes.addView(chips);
            toolbar.addView(modes, new LinearLayout.LayoutParams(0, a.dp(48), 1));
            toolbar.addView(plus, a.l(48, 48));
        }
        toolbar.addView(primary, a.l(48, 48));
        content.addView(toolbar, a.l(MATCH, WRAP));
        hint = a.txt(a.tr("回答由 AI 生成，仅供参考"), 11, a.hint);
        hint.setGravity(CENTER);
        box.addView(hint, a.l(MATCH, 22));
        tray = new FrameLayout(a);
        a.surface(tray, 28, true);
        if (!a.modern) {
            a.page.addView(tray, a.f(MATCH, 96, BOTTOM, 12, 0, 12, 5));
            tray.setTranslationY(a.dp(144));
            tray.setVisibility(View.INVISIBLE);
            LinearLayout items = a.row();
            tray.addView(items, a.f(MATCH, MATCH, CENTER));
            String[] labels = {"相册", "拍照", "文件"}, icons = {"photo", "camera", "file"};
            for (int i = 0; i < labels.length; i++) {
                int n = i;
                FrameLayout wrap = new FrameLayout(a);
                items.addView(wrap, a.weight());
                LinearLayout tile = a.col();
                tile.setGravity(CENTER);
                a.lens(tile, 20);
                tile.addView(a.icon(icons[i], labels[i], a.ink, 21, null), a.l(24, 24));
                a.gap(tile, 5);
                tile.addView(a.txt(a.tr(labels[i]), 12, a.ink), a.l(WRAP, WRAP));
                a.click(tile, () -> pick(n));
                tile.setTranslationY(a.dp(64));
                wrap.addView(tile, a.f(64, 68, CENTER));
            }
        }
        a.change(
                input,
                s -> {
                    a.current.draft = s;
                    update();
                });
        bind();
    }

    TextView chip(String label, String pref) {
        TextView t = a.button(label, a.accent, () -> flip(pref));
        t.setTextSize(13);
        return t;
    }

    void style(TextView t, boolean on, ToolGlyphDrawable icon, boolean animate) {
        t.setBackground(
                new android.graphics.drawable.InsetDrawable(
                        a.border(on ? a.soft : a.card, 18, on ? a.accent : a.edge),
                        0,
                        a.dp(7),
                        0,
                        a.dp(7)));
        // InsetDrawable 会重置原有 padding，最后设置文字与边框间距。
        a.pad(t, a.getResources().getConfiguration().screenWidthDp < 350 ? 6 : 10, 0);
        t.setSelected(on);
        t.setTextColor(on ? a.accent : a.sub);
        icon.setState(on, animate);
        icon.setBounds(0, 0, a.dp(16), a.dp(16));
        t.setCompoundDrawables(icon, null, null, null);
        t.setCompoundDrawablePadding(a.dp(4));
    }

    void flip(String key) {
        boolean on = !a.pref.getBoolean(key, false);
        android.content.SharedPreferences.Editor edit =
                a.pref.edit().putBoolean(key, on);
        if (on) edit.putString("tool_front", "think".equals(key) ? "atom" : "globe");
        edit.apply();
        update();
    }

    boolean hasData() {
        var s = a.current;
        return !s.draft.trim().isEmpty() || !s.files.isEmpty() || !s.quotes.isEmpty();
    }

    void primary() {
        if (hasData()) a.send();
        else if (a.current.running()) a.stop(a.current);
        else if (a.modern) {
            close();
            a.voice.begin(false);
        } else {
            voiceMode = !voiceMode;
            close();
            if (voiceMode) a.hideKeyboard();
            else a.focus(input);
            update();
        }
    }

    void ime(boolean open) {
        ime = open;
        hint.setVisibility(open ? View.GONE : View.VISIBLE);
    }

    void bind() {
        voiceMode = false;
        String draft = a.current.draft;
        input.setText(draft);
        input.setSelection(input.length());
        attachments();
        update();
    }

    void attachments() {
        files.removeAllViews();
        suggestions.removeAllViews();
        suggestions.setVisibility(View.GONE);
        for (JSONObject file : a.current.files) {
            View tile = a.media.tile(file, true);
            FrameLayout frame = new FrameLayout(a);
            frame.addView(tile, a.f(WRAP, 62, CENTER, 4, 6, 8, 4));
            Glyph x =
                    a.icon(
                            "close",
                            "移除附件",
                            Color.WHITE,
                            13,
                            () -> {
                                a.current.files.remove(file);
                                attachments();
                            });
            x.setBackground(a.round(0xdd232323, 12));
            frame.addView(x, a.f(22, 22, TOP | END));
            files.addView(frame, a.l(WRAP, 74));
        }
        for (String text : a.current.quotes) {
            TextView t = a.single("引用　" + text + "  ×", 13, a.sub);
            t.setMaxWidth(a.dp(210));
            a.pad(t, 10, 5);
            t.setBackground(a.round(a.gray, 14));
            files.addView(
                    a.click(
                            t,
                            () -> {
                                a.current.quotes.remove(text);
                                attachments();
                            }),
                    a.l(WRAP, 38));
        }
        ((View) files.getParent())
                .setVisibility(files.getChildCount() > 0 ? View.VISIBLE : View.GONE);
        update();
    }

    boolean lastThink, lastWeb;
    int action = -1, queued = -1;

    void update() {
        if (primary == null) return;
        input.setTextSize(16 * a.textScale());
        boolean first = action < 0,
                t = a.pref.getBoolean("think", false),
                w = a.pref.getBoolean("web", false);
        boolean filled = hasData();
        if (filled) voiceMode = false;
        int state = filled ? 1 : a.current.running() ? 2 : voiceMode ? 3 : 0;
        if (action != state) {
            action = state;
            String[] icon = {"audio", "go", "stop", "key"}, name = {"语音输入", "发送", "停止生成", "切换键盘"};
            boolean blue = a.modern || state == 1 || state == 2;
            primary.circle = !blue;
            primary.side = blue ? 21 : 24;
            primary.set(icon[state], blue ? Color.WHITE : a.ink);
            primary.setBackground(
                    blue
                            ? new android.graphics.drawable.InsetDrawable(
                                    a.round(BLUE, 24), a.dp(6))
                            : null);
            primary.setContentDescription(name[state]);
            input.setVisibility(voiceMode ? View.GONE : View.VISIBLE);
            hold.setVisibility(voiceMode ? View.VISIBLE : View.GONE);
        }
        if (first || t != lastThink || w != lastWeb) {
            lastThink = t;
            lastWeb = w;
            if (!a.modern) {
                style(think, t, thinkGlyph, !first);
                style(web, w, webGlyph, !first);
            } else {
                // 工具标记跨状态变化复用，才能播“先退后、后主体”的连续过渡。
                if (t || w) {
                    if (activeTools == null) {
                        activeTools = new ActiveToolsIconView(a, t, w, true);
                        states.removeAllViews();
                        a.click(activeTools, this::toggle);
                        states.addView(activeTools, a.l(48, 48));
                    } else {
                        activeTools.setState(t, w);
                    }
                } else if (activeTools != null) {
                    states.removeAllViews();
                    activeTools = null;
                }
            }
        }
        if (queued != a.current.queue.size()) {
            queued = a.current.queue.size();
            queue.setVisibility(queued == 0 ? View.GONE : View.VISIBLE);
            if (queued > 0) queue.setText("待发送 " + queued + " 条 · 点击移除");
        }
    }

    void suggest(JSONObject photo) {
        if (!a.pref.getBoolean("suggest", false) || a.store.token.isEmpty()) return;
        Chat chat = a.current;
        DeepSeek job = new DeepSeek(a.store);
        IO.execute(
                () -> {
                    try {
                        JSONObject question =
                                obj(
                                        "role",
                                        "user",
                                        "files",
                                        new JSONArray().put(photo),
                                        "text",
                                        "根据图片推荐四条用户可能想问的问题，每行一句，每句不超过16字，不加序号。");
                        job.stream(
                                job.request(
                                        Collections.singletonList(question), SYSTEM, false, false),
                                m -> {});
                        a.ui.post(
                                () -> {
                                    if (a.current != chat
                                            || !chat.files.contains(photo)
                                            || a.composer != this
                                            || a.isDestroyed()) return;
                                    LinearLayout chips = a.row();
                                    for (String line : job.answer.toString().split("\n")) {
                                        if (line.trim().isEmpty() || chips.getChildCount() >= 8)
                                            continue;
                                        TextView b =
                                                a.button(
                                                        line.trim(),
                                                        a.accent,
                                                        () -> {
                                                            input.setText(
                                                                    input.getText().toString()
                                                                            + line.trim());
                                                            input.setSelection(input.length());
                                                            a.focus(input);
                                                        });
                                        b.setBackground(a.round(a.soft, 18));
                                        b.setTextSize(13);
                                        chips.addView(b, a.l(WRAP, 36));
                                        a.gap(chips, 6);
                                    }
                                    suggestions.removeAllViews();
                                    suggestions.addView(chips);
                                    suggestions.setVisibility(View.VISIBLE);
                                });
                    } catch (Exception ignored) {
                        /* Suggestions are optional. The file stays available. */
                    }
                });
    }

    void pick(int i) {
        close();
        a.ui.postDelayed(
                () -> {
                    if (a.composer == this) a.media.pick(i);
                },
                a.modern ? 160 : 300);
    }

    void toggle() {
        if (tools) {
            close();
            return;
        }
        a.hideKeyboard();
        if (a.motion.hidden != 0) {
            a.motion.cancel();
            a.motion.apply(0);
        }
        tools = true;
        if (!a.modern) {
            animate(true);
            return;
        }
        LinearLayout menu = a.col();
        a.pad(menu, 8, 8);
        a.surface(menu, 28, false);
        String[] names = {"拍照", "照片", "文件", "插件", "深度思考", "联网搜索"};
        String[] icons = {"camera", "photo", "clip", "plugin", "think", "wifi"};
        for (int i = 0; i < names.length; i++) {
            int n = i;
            boolean active = (n == 4 && lastThink) || (n == 5 && lastWeb);
            LinearLayout row = a.row();
            row.setPadding(a.dp(6), a.dp(5), a.dp(10), a.dp(5));
            FrameLayout badge = new FrameLayout(a);
            if (active) badge.setBackground(a.round(a.soft, 19));
            if (n >= 4) {
                badge.addView(
                        a.toolGlyph(n == 4 ? "atom" : "globe", active, 23, a.accent, a.ink),
                        a.f(23, 23, CENTER));
            } else {
                badge.addView(a.icon(icons[i], names[i], a.ink, 20, null), a.f(24, 24, CENTER));
            }
            row.addView(badge, a.l(38, 38));
            a.gap(row, 12);
            TextView label = a.txt(a.tr(names[i]), 16, active ? a.accent : a.ink);
            label.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            row.addView(label, a.weight());
            if (active) row.addView(a.icon("check", "已开启", a.accent, 16, null), a.l(22, 22));
            a.click(
                    row,
                    () -> {
                        if (n < 3) pick(n == 0 ? 1 : n == 1 ? 0 : 2);
                        else {
                            close();
                            if (n == 3) a.settings.plugins(true);
                            else flip(n == 4 ? "think" : "web");
                        }
                    });
            menu.addView(row, a.l(MATCH, 54));
        }
        ScrollView sc = new ScrollView(a);
        sc.addView(menu);
        a.surface(sc, 28, false);
        a.popup(sc, a.f(212, WRAP, BOTTOM | START, 12, 10, 0, 27));
        a.dismiss = this::close;
        a.overlay.setOnClickListener(v -> close());
    }

    void animate(boolean open) {
        int ticket = ++gen;
        tray.setVisibility(View.VISIBLE);
        plus.animate().rotation(open ? 45 : 0).setDuration(230).setInterpolator(OUT).start();
        box.animate()
                .translationY(open ? -a.dp(96) : 0)
                .setDuration(340)
                .setInterpolator(open ? OUT : INOUT)
                .start();
        tray.animate()
                .translationY(open ? 0 : a.dp(144))
                .setDuration(340)
                .setInterpolator(open ? OUT : INOUT)
                .withEndAction(
                        () -> {
                            if (ticket == gen && !tools) tray.setVisibility(View.INVISIBLE);
                        })
                .start();
        LinearLayout items = (LinearLayout) tray.getChildAt(0);
        for (int i = 0; i < 3; i++)
            a.wave(((FrameLayout) items.getChildAt(i)).getChildAt(0), open, i, 3, 64);
        hint.animate()
                .alpha(open ? 0 : 1)
                .setStartDelay(open ? 0 : 340)
                .setDuration(open ? 60 : 110)
                .start();
        a.list.setPadding(0, a.dp(72), 0, box.getHeight() + a.dp(open ? 108 : 12));
        if (a.stick) a.bottom();
    }

    boolean back() {
        if (tools) {
            close();
            return true;
        }
        if (voiceMode) {
            voiceMode = false;
            update();
            return true;
        }
        return false;
    }

    void close() {
        if (!tools) return;
        tools = false;
        if (a.modern) a.closeLayer();
        else animate(false);
    }
}
