package com.dseasy.app;

import static android.view.Gravity.*;

import static com.dseasy.app.Store.*;
import static com.dseasy.app.Ui.*;

import android.app.*;
import android.content.*;
import android.content.res.ColorStateList;
import android.database.Cursor;
import android.graphics.*;
import android.graphics.drawable.*;
import android.net.Uri;
import android.os.*;
import android.text.*;
import android.view.*;
import android.widget.*;

import com.dseasy.app.Ui.Glyph;

import org.json.*;

import java.io.*;
import java.util.*;

final class Settings {
    final MainActivity a;
    final ArrayDeque<String> stack = new ArrayDeque<>();
    LinearLayout body, footer;
    FrameLayout sheet;
    final Backup backup;

    Settings(MainActivity a) {
        this.a = a;
        backup = new Backup(a);
    }

    boolean showing() {
        return !stack.isEmpty();
    }

    void reset() {
        stack.clear();
        if (sheet != null) a.root.removeView(sheet);
        sheet = null;
    }

    boolean back() {
        if (!showing()) return false;
        stack.pop();
        a.hideKeyboard();
        if (!stack.isEmpty()) draw(false);
        else {
            View old = sheet;
            sheet = null;
            old.animate()
                    .translationX(a.root.getWidth())
                    .setDuration(225)
                    .setInterpolator(INOUT)
                    .withEndAction(() -> a.root.removeView(old))
                    .start();
        }
        return true;
    }

    void page(String name) {
        stack.push(name);
        draw(true);
    }

    void home() {
        a.hideKeyboard();
        page("设置");
    }

    void row(String name, String right, Runnable action) {
        LinearLayout v = a.row();
        a.pad(v, 18, 0);
        v.setBackground(a.round(a.card, 18));
        v.addView(a.single(a.tr(name), 16, a.ink), a.weight());
        TextView value = a.single(a.tr(right), 14, a.sub);
        value.setMaxWidth(a.dp(160));
        v.addView(value);
        a.gap(v, 8);
        if (action != null) {
            v.addView(a.icon("next", name, a.hint, 16, null), a.l(16, 20));
            a.click(v, action);
        }
        body.addView(v, a.l(MATCH, 57));
        a.gap(body, 3);
    }

    void note(String text) {
        TextView v = a.txt(a.tr(text), 13, a.sub);
        a.pad(v, 12, 12);
        body.addView(v);
    }

    // 以下为按鸿蒙 0.1.56 设置页对齐的分组卡片：组标题 + 一张卡片 + 行间分隔线。
    private LinearLayout groupCard;
    private boolean groupFirst;

    void section(String title) {
        groupCard = null;
        TextView h = a.txt(a.tr(title), 12, a.sub);
        a.pad(h, 4, 6);
        body.addView(h, a.l(MATCH, WRAP));
        groupCard = a.col();
        groupCard.setBackground(a.round(a.card, 14));
        body.addView(groupCard, a.l(MATCH, WRAP));
        groupFirst = true;
        a.gap(body, 4);
    }

    void sep() {
        if (groupFirst) {
            groupFirst = false;
            return;
        }
        View v = new View(a);
        v.setBackgroundColor(a.edge);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(MATCH, 1);
        lp.setMargins(a.dp(14), 0, a.dp(14), 0);
        groupCard.addView(v, lp);
    }

    void item(String icon, String name, String right, Runnable action) {
        sep();
        LinearLayout v = a.row();
        a.pad(v, 14, 0);
        if (icon != null) {
            v.addView(a.icon(icon, name, a.sub, 17, null), a.l(20, 20));
            a.gap(v, 12);
        }
        v.addView(a.single(a.tr(name), 16, a.ink), a.weight());
        if (right != null && !right.isEmpty()) {
            TextView value = a.single(a.tr(right), 14, a.hint);
            value.setMaxWidth(a.dp(150));
            v.addView(value);
            a.gap(v, 6);
        }
        if (action != null) {
            v.addView(a.icon("next", name, a.hint, 16, null), a.l(16, 20));
            a.click(v, action);
        }
        groupCard.addView(v, a.l(MATCH, 56));
    }

    void itemToggle(String icon, String name, String sub, String key, boolean def) {
        sep();
        LinearLayout v = a.row();
        a.pad(v, 14, 0);
        if (icon != null) {
            v.addView(a.icon(icon, name, a.sub, 17, null), a.l(20, 20));
            a.gap(v, 12);
        }
        LinearLayout texts = a.col();
        texts.addView(a.single(a.tr(name), 16, a.ink));
        if (sub != null && !sub.isEmpty()) texts.addView(a.txt(a.tr(sub), 12, a.sub));
        // weight() 会把高度设成 MATCH，列内文字会顶到上边，和居中的图标/开关错位。
        v.addView(texts, new LinearLayout.LayoutParams(0, WRAP, 1));
        Switch sw = new Switch(a);
        sw.setChecked(a.pref.getBoolean(key, def));
        sw.setContentDescription(name);
        v.addView(sw);
        sw.setOnCheckedChangeListener(
                (b, on) -> {
                    a.pref.edit().putBoolean(key, on).apply();
                    if (key.equals("glass")) apply();
                });
        a.click(v, sw::toggle);
        groupCard.addView(v, a.l(MATCH, sub == null ? 56 : 66));
    }

    void itemChoice(
            String icon, String name, String key, String[] names, int def, boolean rebuild) {
        int chosen = Math.max(0, Math.min(names.length - 1, a.pref.getInt(key, def)));
        item(
                icon,
                name,
                names[chosen],
                () ->
                        a.menu(
                                a.tr(name),
                                Arrays.stream(names).map(a::tr).toArray(String[]::new),
                                i -> {
                                    a.pref.edit().putInt(key, i).apply();
                                    if (rebuild) apply();
                                    else draw(false);
                                }));
    }

    void itemBusy() {
        boolean cut = a.pref.getBoolean("interrupt", false);
        item(
                "retry",
                "生成中又发消息",
                cut ? "截断" : "排队",
                () ->
                        a.wheel(
                                "生成中又发消息",
                                new String[] {"排队", "截断"},
                                cut ? 1 : 0,
                                i -> {
                                    a.pref.edit().putBoolean("interrupt", i == 1).apply();
                                    draw(false);
                                }));
    }

    void itemWheel(String icon, String name, String key, String[] names, int def, boolean rebuild) {
        int chosen = Math.max(0, Math.min(names.length - 1, a.pref.getInt(key, def)));
        item(
                icon,
                name,
                a.tr(names[chosen]),
                () ->
                        a.wheel(
                                a.tr(name),
                                Arrays.stream(names).map(a::tr).toArray(String[]::new),
                                chosen,
                                i -> {
                                    a.pref.edit().putInt(key, i).apply();
                                    if (rebuild) apply();
                                    else draw(false);
                                }));
    }

    String fontLabel() {
        if (a.pref.getBoolean("fontFollow", true)) return a.tr("系统");
        int pct = Math.round(a.pref.getFloat("fontScale", 1f) * 100);
        if (pct == 100) return a.tr("标准");
        return pct > 100
                ? a.tr("大") + " " + (pct - 100) + "%"
                : a.tr("小") + " " + (100 - pct) + "%";
    }

    void fontSizePage() {
        final float[] scale = {a.pref.getFloat("fontScale", 1f)};
        final boolean[] follow = {a.pref.getBoolean("fontFollow", true)};
        TextView bubble = a.txt(a.tr("预览文字大小"), 17, a.ink);
        a.pad(bubble, 14, 10);
        bubble.setBackground(a.round(a.soft, 18));
        LinearLayout bubbleRow = a.row();
        bubbleRow.setGravity(END);
        bubbleRow.addView(bubble);
        body.addView(bubbleRow, a.l(MATCH, WRAP));
        a.gap(body, 12);
        TextView p1 = a.txt(a.tr("你可以拖动滑块来调整字体大小。"), 17, a.ink);
        TextView p2 =
                a.txt(a.tr("如果在使用过程中存在问题或建议，可反馈给 DeepSeek 团队。"), 17, a.ink);
        body.addView(p1, a.l(MATCH, WRAP));
        a.gap(body, 10);
        body.addView(p2, a.l(MATCH, WRAP));
        a.gap(body, 18);

        LinearLayout bottom = a.col();
        a.pad(bottom, 16, 10);
        bottom.setBackground(a.round(a.card, 20));
        LinearLayout followRow = a.row();
        a.pad(followRow, 14, 0);
        followRow.addView(a.txt(a.tr("跟随系统"), 16, a.ink), a.weight());
        Switch sw = new Switch(a);
        sw.setChecked(follow[0]);
        followRow.addView(sw);
        bottom.addView(followRow, a.l(MATCH, 56));
        a.gap(bottom, 6);
        LinearLayout labels = a.row();
        labels.addView(a.txt("A", 14, a.ink), a.l(24, WRAP));
        TextView value = a.txt(fontLabel(), 11, a.sub);
        value.setGravity(CENTER);
        labels.addView(value, a.weight());
        labels.addView(a.txt("A", 21, a.ink), a.l(24, WRAP));
        bottom.addView(labels, a.l(MATCH, WRAP));
        a.gap(bottom, 2);
        SeekBar bar = new SeekBar(a);
        bar.setMax(9);
        bar.setProgress(
                follow[0]
                        ? 3
                        : Math.max(0, Math.min(9, Math.round((scale[0] * 100 - 85) / 5f))));
        bar.setProgressTintList(ColorStateList.valueOf(a.accent));
        bar.setThumbTintList(ColorStateList.valueOf(a.accent));
        bar.setEnabled(!follow[0]);
        FrameLayout sliderWrap = new FrameLayout(a);
        sliderWrap.addView(bar, a.f(MATCH, 48, CENTER));
        View mask = new View(a);
        mask.setBackgroundColor(a.card);
        mask.setAlpha(.4f);
        mask.setClickable(true);
        mask.setVisibility(follow[0] ? View.VISIBLE : View.GONE);
        sliderWrap.addView(mask, a.f(MATCH, 48, CENTER));
        bottom.addView(sliderWrap, a.l(MATCH, 48));
        final Runnable sync =
                new Runnable() {
                    public void run() {
                        float k = follow[0] ? 1f : scale[0];
                        bubble.setTextSize(17 * k);
                        p1.setTextSize(17 * k);
                        p2.setTextSize(17 * k);
                        value.setText(fontLabel());
                        bar.setEnabled(!follow[0]);
                        mask.setVisibility(follow[0] ? View.VISIBLE : View.GONE);
                        a.applyFontScale();
                    }
                };
        bar.setOnSeekBarChangeListener(
                new SeekBar.OnSeekBarChangeListener() {
                    public void onProgressChanged(SeekBar s, int progress, boolean fromUser) {
                        if (!fromUser) return;
                        scale[0] = (85 + progress * 5) / 100f;
                        a.pref.edit().putFloat("fontScale", scale[0]).apply();
                        sync.run();
                    }

                    public void onStartTrackingTouch(SeekBar s) {}

                    public void onStopTrackingTouch(SeekBar s) {}
                });
        footer = bottom;
        sw.setOnCheckedChangeListener(
                (b, on) -> {
                    follow[0] = on;
                    a.pref.edit().putBoolean("fontFollow", on).apply();
                    // 跟随系统时滑块停在 100% 并盖上蒙版，关闭后回到记住的倍率。
                    bar.setProgress(
                            on
                                    ? 3
                                    : Math.max(
                                            0,
                                            Math.min(
                                                    9,
                                                    Math.round((scale[0] * 100 - 85) / 5f))));
                    sync.run();
                });
    }

    void layoutPicker() {
        groupCard = null;
        TextView h = a.txt(a.tr("系统布局"), 13, a.sub);
        a.pad(h, 4, 6);
        body.addView(h);
        LinearLayout card = a.col();
        a.pad(card, 6, 6);
        card.setBackground(a.round(a.card, 14));
        body.addView(card, a.l(MATCH, WRAP));
        LinearLayout opts = a.row();
        opts.setGravity(CENTER);
        opts.addView(layoutOption("远古布局", false), new LinearLayout.LayoutParams(0, a.dp(44), 1));
        a.gap(opts, 4);
        opts.addView(layoutOption("崭新布局", true), new LinearLayout.LayoutParams(0, a.dp(44), 1));
        card.addView(opts, a.l(MATCH, 44));
        a.gap(card, 6);
        FrameLayout stage = new FrameLayout(a);
        stage.setBackground(a.round(a.gray, 11));
        FrameLayout.LayoutParams sl = new FrameLayout.LayoutParams(MATCH, WRAP, BOTTOM);
        sl.setMargins(a.dp(10), a.dp(16), a.dp(10), a.dp(8));
        stage.addView(previewSample(a.modern), sl);
        card.addView(stage, a.l(MATCH, 138));
        groupCard = null;
    }

    View layoutOption(String label, boolean modern) {
        boolean on = a.modern == modern;
        LinearLayout row = a.row();
        row.setGravity(CENTER);
        if (on) row.setBackground(a.round(a.soft, 12));
        row.setContentDescription(a.tr(label) + (on ? " " + a.tr("已选择") : ""));
        if (on) {
            row.addView(a.icon("check", "已选择", a.accent, 14, null), a.l(18, 18));
            a.gap(row, 5);
        }
        TextView t = a.txt(a.tr(label), 15, on ? a.accent : a.sub);
        t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        row.addView(t);
        a.click(
                row,
                () -> {
                    if (!on) {
                        a.pref.edit().putBoolean("modern", modern).apply();
                        apply();
                    }
                });
        return row;
    }

    void dataItem(String title, String desc, boolean danger, Runnable action) {
        sep();
        LinearLayout v = a.row();
        a.pad(v, 14, 0);
        LinearLayout texts = a.col();
        texts.addView(a.txt(a.tr(title), 16, danger ? 0xffe5484d : a.ink));
        TextView d = a.txt(a.tr(desc), 12, a.sub);
        d.setMaxLines(2);
        texts.addView(d);
        v.addView(texts, new LinearLayout.LayoutParams(0, WRAP, 1));
        v.addView(a.icon("next", title, a.hint, 16, null), a.l(16, 20));
        a.click(v, action);
        groupCard.addView(v, a.l(MATCH, 68));
    }

    final HashSet<Chat> exportChosen = new HashSet<>();
    final HashSet<Chat> archiveChosen = new HashSet<>();
    TextView exportCountView, exportButtonView;

    void exportPickPage() {
        List<Chat> active = new ArrayList<>();
        for (Chat c : a.chats) if (c.deleted == 0) active.add(c);
        exportChosen.removeIf(c -> c.deleted != 0);
        row(
                "全选 / 取消全选",
                exportChosen.size() == active.size() && !active.isEmpty() ? "全不选" : "全选",
                () -> {
                    if (exportChosen.size() == active.size()) exportChosen.clear();
                    else exportChosen.addAll(active);
                    draw(false);
                });
        if (active.isEmpty()) note("没有可导出的会话");
        final HashMap<Chat, TextView> sizeViews = new HashMap<>();
        for (Chat c : active) {
            CheckBox box = new CheckBox(a);
            box.setChecked(exportChosen.contains(c));
            box.setButtonTintList(ColorStateList.valueOf(a.accent));
            box.setOnCheckedChangeListener(
                    (v, on) -> {
                        if (on) exportChosen.add(c);
                        else exportChosen.remove(c);
                        updateExportFooter(active.size());
                    });
            LinearLayout line = a.row();
            a.pad(line, 14, 0);
            line.setBackground(a.round(a.card, 14));
            line.addView(box);
            a.gap(line, 10);
            LinearLayout texts = a.col();
            texts.addView(a.single(c.label(), 14, a.ink));
            TextView size = a.txt(a.tr("计算中…"), 11, a.sub);
            sizeViews.put(c, size);
            texts.addView(size);
            line.addView(texts, new LinearLayout.LayoutParams(0, WRAP, 1));
            a.click(line, box::toggle);
            body.addView(line, a.l(MATCH, 58));
            a.gap(body, 6);
        }
        IO.execute(
                () -> {
                    HashMap<Chat, String> labels = new HashMap<>();
                    for (Chat c : active) labels.put(c, exportSizeLabel(c));
                    a.ui.post(
                            () -> {
                                for (Map.Entry<Chat, TextView> e : sizeViews.entrySet()) {
                                    String v = labels.get(e.getKey());
                                    if (v != null) e.getValue().setText(v);
                                }
                            });
                });
        LinearLayout foot = a.col();
        a.pad(foot, 16, 10);
        LinearLayout bar = a.row();
        bar.setGravity(CENTER);
        exportCountView = a.txt("", 11, a.sub);
        bar.addView(exportCountView, a.weight());
        exportButtonView = a.txt("导出选中", 14, Color.WHITE);
        exportButtonView.setGravity(CENTER);
        a.pad(exportButtonView, 20, 10);
        a.click(
                exportButtonView,
                () -> {
                    if (exportChosen.isEmpty()) {
                        a.toast("请先勾选对话");
                        return;
                    }
                    backup.selected = new ArrayList<>(exportChosen);
                    backup.save();
                });
        bar.addView(exportButtonView);
        foot.addView(bar);
        footer = foot;
        updateExportFooter(active.size());
    }

    void updateExportFooter(int total) {
        if (exportCountView == null) return;
        exportCountView.setText(a.tr("已选择 ") + exportChosen.size() + " / " + total);
        boolean on = !exportChosen.isEmpty();
        exportButtonView.setTextColor(on ? Color.WHITE : a.hint);
        exportButtonView.setBackground(a.round(on ? a.accent : a.gray, 20));
        exportButtonView.setEnabled(on);
    }

    String cardsLabel(int n) {
        if (a.pref.getInt("lang", 0) == 1) return n == 1 ? "1 card" : n + " cards";
        return n + " 张";
    }

    String count(int n, String unit) {
        return a.pref.getInt("lang", 0) == 1 ? String.valueOf(n) : n + " " + unit;
    }

    String archiveMeta(Chat c) {
        long left =
                Math.max(
                        1,
                        (long)
                                Math.ceil(
                                        (c.deleted + 30L * 86400000L - System.currentTimeMillis())
                                                / 86400000.0));
        String when;
        try {
            when =
                    new java.text.SimpleDateFormat(
                                    a.pref.getInt("lang", 0) == 1 ? "MMM d" : "M月d日",
                                    Locale.getDefault())
                            .format(new Date(c.deleted));
        } catch (Exception e) {
            when = "";
        }
        return a.pref.getInt("lang", 0) == 1
                ? "Deleted " + when + " · " + left + " days left"
                : "删除于 " + when + " · 剩余 " + left + " 天";
    }

    String exportSizeLabel(Chat c) {
        long bytes = 0;
        try (Cursor cur =
                a.store.getReadableDatabase()
                        .rawQuery(
                                "SELECT data FROM messages WHERE chat=? ORDER BY pos",
                                new String[] {c.id})) {
            while (cur.moveToNext()) {
                String data = cur.getString(0);
                bytes += data.length();
                try {
                    JSONArray files = new JSONObject(data).optJSONArray("files");
                    if (files == null) continue;
                    for (int i = 0; i < files.length(); i++) {
                        JSONObject f = files.optJSONObject(i);
                        if (f == null) continue;
                        String file = f.optString("file");
                        if (!file.isEmpty()) bytes += new File(a.media.dir, file).length();
                    }
                } catch (Exception ignored) {
                }
            }
        } catch (Exception ignored) {
        }
        if (bytes < 1024) return a.tr("约 ") + bytes + " B";
        if (bytes < 1024 * 1024) return a.tr("约 ") + (bytes / 1024) + " KB";
        return String.format(Locale.US, a.tr("约 %.1f MB"), bytes / 1048576d);
    }

    static String sizeLabel(long bytes) {
        return bytes < 1024 * 1024
                ? String.format(Locale.US, "%.1f KB", bytes / 1024d)
                : String.format(Locale.US, "%.1f MB", bytes / 1048576d);
    }

    void importConfirm(Uri uri, int[] st, String name) {
        LinearLayout v = a.col();
        a.pad(v, 24, 14);
        TextView fileName = a.single(name, 14, a.sub);
        fileName.setGravity(CENTER);
        v.addView(fileName, a.l(MATCH, WRAP));
        a.gap(v, 12);
        LinearLayout card = a.col();
        card.setBackground(a.round(a.gray, 14));
        a.pad(card, 16, 2);
        String[][] rows = {
            {"会话", count(st[0], "个")},
            {"提问", count(st[1], "条")},
            {"回答", count(st[2], "条")},
            {"附件", count(st[3], "个")},
            {"大小", sizeLabel(st[4])}
        };
        for (String[] r0 : rows) {
            LinearLayout r = a.row();
            r.addView(a.txt(a.tr(r0[0]), 14, a.sub), a.weight());
            r.addView(a.txt(r0[1], 14, a.ink));
            card.addView(r, a.l(MATCH, 44));
        }
        LinearLayout ok = a.row();
        ok.addView(a.icon("check", "通过", a.accent, 16, null), a.l(18, 18));
        a.gap(ok, 8);
        ok.addView(a.txt(a.tr("格式与图片校验通过"), 14, a.accent), a.weight());
        ok.addView(a.txt(a.tr("本地导入"), 13, a.sub));
        card.addView(ok, a.l(MATCH, 44));
        v.addView(card, a.l(MATCH, WRAP));
        a.gap(v, 12);
        v.addView(
                a.txt(a.tr("合并会保留现有对话并追加；替换会清空现有全部对话。"), 12, a.sub),
                a.l(MATCH, WRAP));
        a.gap(v, 14);
        final AlertDialog[] holder = new AlertDialog[1];
        TextView merge = a.txt(a.tr("合并导入"), 16, Color.WHITE);
        merge.setGravity(CENTER);
        merge.setBackground(a.round(a.accent, 14));
        a.click(
                merge,
                () -> {
                    holder[0].dismiss();
                    backup.run(uri, false);
                });
        v.addView(merge, a.l(MATCH, 50));
        a.gap(v, 4);
        TextView replace = a.txt(a.tr("替换全部"), 16, 0xffe5484d);
        replace.setGravity(CENTER);
        a.click(
                replace,
                () -> {
                    holder[0].dismiss();
                    backup.run(uri, true);
                });
        v.addView(replace, a.l(MATCH, 48));
        TextView cancel = a.txt(a.tr("取消"), 16, a.sub);
        cancel.setGravity(CENTER);
        a.click(cancel, () -> holder[0].dismiss());
        v.addView(cancel, a.l(MATCH, 44));
        holder[0] = a.dialog().setView(v).create();
        holder[0].show();
    }

    View previewChip(String label, String icon) {
        LinearLayout chip = a.row();
        chip.setGravity(CENTER);
        a.pad(chip, 8, 0);
        chip.setBackground(a.round(a.soft, 14));
        chip.addView(a.toolGlyph(icon, true, 13, a.accent, a.ink), a.l(13, 13));
        a.gap(chip, 3);
        chip.addView(a.txt(a.tr(label), 12, a.accent));
        return chip;
    }

    View previewSample(boolean modern) {
        LinearLayout wrap = a.col();
        wrap.setGravity(CENTER);
        if (modern) {
            LinearLayout row = a.row();
            a.pad(row, 14, 0);
            row.setBackground(a.border(a.card, 22, a.edge));
            row.addView(a.icon("plus", "加号", a.ink, 18, null), a.l(20, 20));
            a.gap(row, 9);
            row.addView(a.txt(a.tr("询问 DSEasy"), 14, a.hint), a.weight());
            Glyph mic = a.icon("audio", "语音", Color.WHITE, 16, null);
            mic.setBackground(a.round(a.accent, 15));
            row.addView(mic, a.l(29, 29));
            wrap.addView(row, a.l(MATCH, 44));
        } else {
            LinearLayout input = a.col();
            a.pad(input, 10, 10);
            input.setBackground(a.border(a.card, 24, a.edge));
            input.addView(a.txt(a.tr("发消息或按住说话"), 14, a.hint));
            a.gap(input, 12);
            LinearLayout row = a.row();
            row.addView(previewChip("深度思考", "atom"));
            a.gap(row, 6);
            row.addView(previewChip("智能搜索", "globe"));
            row.addView(new Space(a), a.weight());
            Glyph plus = a.icon("plus", "加号", a.ink, 13, null);
            plus.circle = true;
            row.addView(plus, a.l(21, 21));
            a.gap(row, 6);
            row.addView(a.icon("audio", "语音", a.ink, 16, null), a.l(21, 21));
            input.addView(row);
            wrap.addView(input, a.l(MATCH, WRAP));
        }
        TextView hint = a.txt(a.tr("回答由 AI 生成，仅供参考"), 10, a.hint);
        hint.setGravity(CENTER);
        wrap.addView(hint, a.l(MATCH, 18));
        return wrap;
    }

    void toggle(String name, String key, boolean def) {
        LinearLayout v = a.row();
        a.pad(v, 18, 0);
        v.setBackground(a.round(a.card, 18));
        v.addView(a.txt(a.tr(name), 16, a.ink), a.weight());
        Switch s = new Switch(a);
        s.setChecked(a.pref.getBoolean(key, def));
        s.setContentDescription(name);
        v.addView(s);
        s.setOnCheckedChangeListener(
                (b, on) -> {
                    a.pref.edit().putBoolean(key, on).apply();
                    if (key.equals("glass")) apply();
                });
        a.click(v, s::toggle);
        body.addView(v, a.l(MATCH, 57));
        a.gap(body, 3);
    }

    void apply() {
        a.build();
        a.prepareDrawer();
        a.shift(a.drawerWidth);
        draw(false);
    }

    void choice(String label, String key, String[] names, int def, boolean rebuild) {
        int chosen = a.pref.getInt(key, def);
        row(
                label,
                names[chosen],
                () ->
                        a.menu(
                                a.tr(label),
                                Arrays.stream(names).map(a::tr).toArray(String[]::new),
                                i -> {
                                    a.pref.edit().putInt(key, i).apply();
                                    if (rebuild) apply();
                                    else draw(false);
                                }));
    }

    void draw(boolean enter) {
        if (sheet != null) a.root.removeView(sheet);
        sheet = new FrameLayout(a);
        sheet.setClickable(true);
        sheet.setBackgroundColor(a.gray);
        a.root.addView(sheet, a.f(MATCH, MATCH, TOP));
        String name = stack.peek();
        LinearLayout base = a.col();
        sheet.addView(base, a.f(MATCH, MATCH, TOP));
        LinearLayout header = a.row();
        a.pad(header, 14, 0);
        FrameLayout backBtn = new FrameLayout(a);
        a.surface(backBtn, 20, false);
        backBtn.addView(a.icon("back", "返回", a.ink, 18, null), a.f(18, 18, CENTER));
        a.click(backBtn, this::back);
        header.addView(backBtn, a.l(40, 40));
        a.gap(header, 4);
        TextView heading = a.txt(a.tr(name), 18, a.ink);
        heading.setGravity(CENTER);
        heading.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        header.addView(heading, a.weight());
        if (name.equals("归档")) {
            final List<Chat> headerArchived = new ArrayList<>();
            for (Chat c : a.chats) if (c.deleted > 0) headerArchived.add(c);
            if (!headerArchived.isEmpty()) {
                TextView all =
                        a.txt(
                                archiveChosen.size() == headerArchived.size()
                                        ? a.tr("取消全选")
                                        : a.tr("全选"),
                                14,
                                a.accent);
                all.setPadding(a.dp(8), a.dp(8), a.dp(8), a.dp(8));
                a.click(
                        all,
                        () -> {
                            if (archiveChosen.size() == headerArchived.size())
                                archiveChosen.clear();
                            else {
                                archiveChosen.clear();
                                archiveChosen.addAll(headerArchived);
                            }
                            draw(false);
                        });
                header.addView(all);
            }
            header.addView(new View(a), a.l(44, 1));
        } else {
            a.gap(header, 44);
        }
        LinearLayout.LayoutParams headerLp = new LinearLayout.LayoutParams(MATCH, a.dp(40));
        headerLp.topMargin = a.dp(8);
        base.addView(header, headerLp);
        ScrollView scroll = new ScrollView(a);
        body = a.col();
        body.setPadding(a.dp(16), a.dp(8), a.dp(16), a.dp(14));
        scroll.addView(body);
        base.addView(scroll, new LinearLayout.LayoutParams(MATCH, 0, 1));
        footer = null;
        switch (name) {
            case "设置" -> {
                section("账户");
                item("key", "接口配置", "", this::api);
                item("prompt", "预填提示词", "", () -> page("预填提示词"));
                item("file", "数据管理", "", () -> page("数据管理"));
                section("应用");
                itemWheel("translate", "语言", "lang", new String[] {"中文（简体）", "English"}, 0, true);
                itemWheel("sun", "外观", "theme", new String[] {"系统", "浅色", "深色"}, 0, true);
                item("font", "字体大小", fontLabel(), () -> page("字体大小"));
                item("settings", "个性化", "", () -> page("个性化"));
                section("语音");
                itemChoice("speaker", "朗读音色", "voice", new String[] {"Stella", "Tide", "系统朗读"}, 0, false);
                section("关于");
                item("retry", "检查更新", "0.1.0", () -> a.toast("已是最新版本"));
                item("atom", "驱动模型", "deepseek-flash", null);
                item("prompt", "关于 DSEasy", "", () -> page("关于 DSEasy"));
                groupCard = null;
                a.gap(body, 14);
                body.addView(a.txt("内容由 AI 生成，请仔细甄别", 11, a.hint));
                body.addView(a.txt("DSEasy · 由 DeepSeek 驱动", 11, a.hint));
            }
            case "关于 DSEasy" -> {
                row("累计用量", a.pref.getLong("tokens", 0) + " tokens", () -> page("用量统计"));
                note("DSEasy  ·  Android 0.1.0");
                note(
                        a.pref.getInt("lang", 0) == 1
                                ? "Chats and attachments are stored on this device. Requests,"
                                      + " including selected images, documents and voice input, go"
                                      + " to the HTTPS service you configure. Exported archives are"
                                      + " unencrypted."
                                : "会话和附件保存在此设备。对话、所选文件和语音请求将提交到你配置的 HTTPS 服务。导出的归档不加密，请妥善保管。");
                note("CameraX · AndroidX · Markwon · KaTeX · Mermaid");
            }
            case "用量统计" -> {
                row("输入 · 缓存命中", "" + a.pref.getLong("hit", 0), null);
                row("输入 · 未命中", "" + a.pref.getLong("miss", 0), null);
                row("输出", "" + a.pref.getLong("out", 0), null);
                note("按本机对话响应返回的 token 数统计，不含语音、文件上传和辅助请求。");
            }
            case "个性化" -> {
                layoutPicker();
                section("启动");
                itemChoice("clock", "重开应用后", "startup",
                        new String[] {"新对话", "上次对话"}, 1, false);
                section("图片与提问");
                itemToggle("photo", "图片提示词", "上传图片后自动给出推荐提问", "suggest", false);
                section("生成与交互");
                itemBusy();
                itemWheel("think", "思维链显示", "cot", new String[] {"极简", "简", "正常"}, 1, false);
                itemToggle("vibrate", "触感反馈", null, "haptic", true);
                section("外观与功能");
                item("plugin", "插件管理", "", () -> plugins(false));
                item("settings", "实验性设置", a.glass ? "沉浸光感" : "标准", () -> page("实验性设置"));
                groupCard = null;
            }
            case "字体大小" -> fontSizePage();
            case "实验性设置" -> {
                if (Build.VERSION.SDK_INT >= 31) toggle("沉浸光感", "glass", false);
                note(
                        Build.VERSION.SDK_INT >= 31
                                ? "开启后，顶部和输入栏会柔化背后的对话内容。可能增加耗电和滚动时的绘制开销。关闭后恢复标准白底和轻投影。"
                                : "沉浸光感需要 Android 12 或以上版本。");
            }
            case "预填提示词" -> presetPage();
            case "系统提示词" -> systemEditor();
            case "编辑思考提示词" -> cardEditorPage(false);
            case "编辑角色卡" -> cardEditorPage(true);
            case "数据管理" -> {
                section("导出");
                dataItem(
                        "导出全部会话",
                        "生成 v3 ZIP 备份（与 DeepSeek 官方导出同格式），含所有对话与图片；不含 API Key",
                        false,
                        () -> backup.choose(false));
                dataItem(
                        "选择会话导出",
                        "勾选要备份的对话，每行会显示它大概占多大",
                        false,
                        () -> {
                            exportChosen.clear();
                            page("选择要导出的会话");
                        });
                dataItem(
                        "导出文字归档",
                        "纯文字 JSON，仅保留文字、推理与来源；便于查看与检索",
                        false,
                        backup::json);
                section("导入");
                dataItem(
                        "从归档文件导入",
                        "支持本应用备份（JSON）和 DeepSeek 导出（ZIP）；导入前会先显示归档信息",
                        false,
                        backup::pick);
                section("恢复");
                dataItem(
                        "归档",
                        "查看 30 天内删除的对话，可批量复原",
                        false,
                        () -> {
                            archiveChosen.clear();
                            page("归档");
                        });
                section("危险操作");
                dataItem(
                        "清空全部会话",
                        "全部移入归档，30 天内可复原；API Key 与设置会保留",
                        true,
                        () ->
                                a.confirm(
                                        "清空全部会话",
                                        "所有对话将移入归档，30 天内可以恢复。",
                                        "移入归档",
                                        () -> {
                                            for (Chat c : a.chats)
                                                if (c.deleted == 0) {
                                                    a.stop(c);
                                                    c.deleted = System.currentTimeMillis();
                                                    a.store.save(c, -1);
                                                }
                                            a.fresh();
                                            a.sidebar();
                                            draw(false);
                                        }));
                groupCard = null;
                a.gap(body, 10);
                body.addView(
                        a.txt(a.tr("提示：导出文件请自己保存好，导入时合并不会覆盖现有对话。"), 11, a.sub));
            }
            case "选择要导出的会话" -> exportPickPage();
            case "归档" -> {
                archiveChosen.removeIf(c -> c.deleted == 0);
                List<Chat> archived = new ArrayList<>();
                for (Chat c : a.chats) if (c.deleted > 0) archived.add(c);
                archived.sort((x, y) -> Long.compare(y.deleted, x.deleted));
                LinearLayout info = a.row();
                info.addView(a.icon("clock", "保留期限", a.sub, 15, null), a.l(16, 16));
                a.gap(info, 8);
                info.addView(
                        a.txt(a.tr("删除的对话会保留 30 天，过期后自动删除。"), 12, a.sub),
                        a.weight());
                a.pad(info, 18, 0);
                body.addView(info, a.l(MATCH, WRAP));
                a.gap(body, 10);
                if (archived.isEmpty()) {
                    LinearLayout empty = a.col();
                    empty.setGravity(CENTER);
                    a.pad(empty, 24, 60);
                    empty.addView(a.icon("archive", "归档", a.hint, 40, null), a.l(40, 40));
                    a.gap(empty, 10);
                    TextView emptytitle = a.txt(a.tr("没有可复原的对话"), 16, a.ink);
                    emptytitle.setGravity(CENTER);
                    empty.addView(emptytitle);
                    a.gap(empty, 6);
                    TextView emptysub =
                            a.txt(a.tr("删除后会进入归档，30 天内可以复原。"), 12, a.sub);
                    emptysub.setGravity(CENTER);
                    empty.addView(emptysub);
                    body.addView(empty, a.l(MATCH, WRAP));
                    break;
                }
                for (Chat c : archived) {
                    boolean on = archiveChosen.contains(c);
                    LinearLayout row = a.row();
                    a.pad(row, 12, 0);
                    row.setBackground(
                            on
                                    ? a.border(a.soft, 14, a.accent)
                                    : a.border(a.card, 14, a.edge));
                    FrameLayout box = new FrameLayout(a);
                    if (on) {
                        box.setBackground(a.round(a.accent, 11));
                        box.addView(
                                a.icon("check", "已选择", Color.WHITE, 13, null),
                                a.f(13, 13, CENTER));
                    } else {
                        box.setBackground(a.border(Color.TRANSPARENT, 11, a.edge));
                    }
                    row.addView(box, a.l(22, 22));
                    a.gap(row, 12);
                    LinearLayout texts = a.col();
                    texts.addView(a.single(c.label(), 15, a.ink));
                    a.gap(texts, 3);
                    texts.addView(a.single(archiveMeta(c), 12, a.sub));
                    row.addView(texts, new LinearLayout.LayoutParams(0, WRAP, 1));
                    a.click(
                            row,
                            () -> {
                                if (!archiveChosen.add(c)) archiveChosen.remove(c);
                                draw(false);
                            });
                    body.addView(row, a.l(MATCH, 64));
                    a.gap(body, 8);
                }
                LinearLayout afoot = a.col();
                a.pad(afoot, 14, 10);
                TextView btn =
                        a.txt(
                                "复原选中 (" + archiveChosen.size() + ")",
                                16,
                                archiveChosen.isEmpty() ? a.hint : Color.WHITE);
                btn.setGravity(CENTER);
                btn.setBackground(a.round(archiveChosen.isEmpty() ? a.gray : a.accent, 23));
                btn.setEnabled(!archiveChosen.isEmpty());
                a.click(
                        btn,
                        () -> {
                            if (archiveChosen.isEmpty()) return;
                            for (Chat c : archiveChosen) {
                                c.deleted = 0;
                                a.store.save(c, -1);
                            }
                            archiveChosen.clear();
                            a.sidebar();
                            a.toast("已复原");
                            draw(false);
                        });
                afoot.addView(btn, a.l(MATCH, 46));
                footer = afoot;
            }
        }
        if (footer != null) base.addView(footer, a.l(MATCH, WRAP));
        if (enter) {
            sheet.setTranslationX(a.root.getWidth());
            sheet.animate().translationX(0).setDuration(240).setInterpolator(OUT).start();
        }
    }

    void card(JSONArray cards, int n, JSONObject c) {
        a.edit(
                "卡片名称",
                c.optString("name"),
                name ->
                        a.edit(
                                "提示词",
                                c.optString("text"),
                                text -> {
                                    try {
                                        cards.put(
                                                n,
                                                obj(
                                                        "id",
                                                        c.optString("id"),
                                                        "name",
                                                        name,
                                                        "text",
                                                        text));
                                        saveCards(cards);
                                    } catch (Exception e) {
                                        a.toast("保存失败");
                                    }
                                }));
    }

    static JSONObject parseCard(InputStream in) throws Exception {
        BufferedInputStream b = new BufferedInputStream(in);
        b.mark(10);
        DataInputStream data = new DataInputStream(b);
        String json = null;
        if (data.readLong() == 0x89504e470d0a1a0aL) {
            int total = 0;
            while (total < (20 << 20)) {
                int size = data.readInt(), type = data.readInt();
                if (size < 0 || size > (20 << 20)) throw new IOException();
                total += size + 12;
                if (type == 0x49454e44) break;
                byte[] block = new byte[size];
                data.readFully(block);
                data.readInt();
                if (type == 0x74455874 && size > 6 && size < (2 << 20)) {
                    String tag = new String(block, 0, 5, "US-ASCII");
                    if ((tag.equals("chara") || tag.equals("ccv3\0"))) {
                        int start = tag.equals("chara") ? 6 : 5;
                        json =
                                new String(
                                        android.util.Base64.decode(block, start, size - start, 0),
                                        "UTF-8");
                        if (start == 5) break;
                    }
                }
            }
        } else {
            b.reset();
            json = DeepSeek.read(b, 2 << 20);
        }
        if (json == null) throw new IOException();
        JSONObject o = new JSONObject(json);
        if (o.optJSONObject("data") != null) o = o.getJSONObject("data");
        String name = o.optString("name", "").trim();
        StringBuilder tags = new StringBuilder();
        JSONArray tagArray = o.optJSONArray("tags");
        if (tagArray != null) {
            for (int i = 0; i < tagArray.length(); i++) {
                if (tags.length() > 0) tags.append(", ");
                tags.append(tagArray.optString(i));
            }
        } else if (!o.optString("tags").isEmpty()) tags.append(o.optString("tags"));
        String sys = o.optString("system_prompt").trim(),
                post = o.optString("post_history_instructions").trim();
        String override = (sys.isEmpty() ? "" : sys) + (sys.isEmpty() || post.isEmpty() ? "" : "\n\n") + post;
        JSONObject c =
                obj(
                        "id",
                        "tavern_" + System.currentTimeMillis() + "_" + (int) (Math.random() * 1000),
                        "kind",
                        "role",
                        "name",
                        name.isEmpty() ? "未命名角色卡" : name,
                        "prompt",
                        "",
                        "description",
                        o.optString("description", ""),
                        "personality",
                        o.optString("personality", ""),
                        "scenario",
                        o.optString("scenario", ""),
                        "firstMes",
                        o.optString("first_mes", ""),
                        "mesExample",
                        o.optString("mes_example", ""),
                        "systemOverride",
                        override,
                        "tags",
                        tags.toString(),
                        "source",
                        "tavern");
        if (compose(c).trim().isEmpty()) throw new IOException();
        return c;
    }

    void importCard(Uri uri) {
        IO.execute(
                () -> {
                    try (InputStream in = a.getContentResolver().openInputStream(uri)) {
                        JSONObject c = parseCard(in);
                        a.ui.post(
                                () -> {
                                    String body = compose(c);
                                    a.confirm(
                                            "导入角色卡",
                                            c.optString("name")
                                                    + "\n\n"
                                                    + body.substring(0, Math.min(300, body.length())),
                                            "添加",
                                            () -> {
                                                JSONArray all =
                                                        array(a.pref.getString("cards", "[]"));
                                                all.put(c);
                                                roleOpen = true;
                                                saveCards(all);
                                            });
                                });
                    } catch (Exception e) {
                        a.ui.post(() -> a.toast("未能读取角色卡，请选择有效的 PNG 或 JSON"));
                    }
                });
    }


    // ---------- 预填提示词（对齐鸿蒙 PresetPromptPage：分类 → 特征卡 → 独立编辑） ----------
    boolean thinkingOpen, roleOpen;
    JSONObject draft;

    JSONArray cards() {
        return array(a.pref.getString("cards", "[]"));
    }

    static String kindOf(JSONObject c) {
        return "thinking".equals(c.optString("kind")) ? "thinking" : "role";
    }

    JSONArray cardsOf(String kind) {
        JSONArray all = cards(), hit = new JSONArray();
        for (int i = 0; i < all.length(); i++) {
            JSONObject c = all.optJSONObject(i);
            if (c != null && kindOf(c).equals(kind)) hit.put(c);
        }
        return hit;
    }

    JSONObject newCard(String kind) {
        return obj(
                "id", "feature_" + System.currentTimeMillis(),
                "kind", kind,
                "name", kind.equals("role") ? "新角色卡" : "新思考提示词",
                "prompt", "");
    }

    void openCard(JSONObject c) {
        draft = c;
        page("编辑" + (kindOf(c).equals("role") ? "角色卡" : "思考提示词"));
    }

    static void putCard(JSONObject o, String k, Object v) {
        try {
            o.putOpt(k, v);
        } catch (JSONException ignored) {
        }
    }

    void deleteCard(JSONObject c) {
        a.confirm(
                "删除提示词卡",
                "使用这张卡的会话将仅使用系统提示词。",
                "删除",
                () -> {
                    JSONArray all = cards();
                    for (int i = 0; i < all.length(); i++) {
                        JSONObject x = all.optJSONObject(i);
                        if (x != null && x.optString("id").equals(c.optString("id"))) {
                            all.remove(i);
                            break;
                        }
                    }
                    a.pref.edit().putString("cards", all.toString()).apply();
                    a.toast("已删除");
                    draw(false);
                });
    }

    void presetPage() {
        TextView intro =
                a.txt(a.tr("系统提示词每次请求都会携带。这里只创建和管理思考提示词、角色卡；具体使用哪张，由每个对话独立选择。"), 13, a.sub);
        intro.setLineSpacing(a.dp(4), 1);
        intro.setPadding(a.dp(4), 0, a.dp(4), a.dp(4));
        body.addView(intro, a.l(MATCH, WRAP));
        a.gap(body, 10);

        LinearLayout sys = a.row();
        a.pad(sys, 14, 0);
        a.surface(sys, 16, false);
        TextView sysTitle = a.txt(a.tr("系统提示词"), 16, a.ink);
        sysTitle.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        sys.addView(sysTitle);
        a.gap(sys, 8);
        sys.addView(a.txt(a.tr("必填"), 11, a.accent));
        a.gap(sys, 8);
        sys.addView(a.icon("next", "系统提示词", a.hint, 13, null), a.l(14, 18));
        a.click(sys, () -> page("系统提示词"));
        body.addView(sys, a.l(MATCH, 56));
        a.gap(body, 12);

        presetCategory("thinking");
        presetCategory("role");

        TextView foot =
                a.txt(a.tr("日期、地区等环境信息仍由程序自动提供；名称和正文需在编辑页内保存，选卡结果随会话保存。"), 12, a.hint);
        foot.setLineSpacing(a.dp(3), 1);
        a.pad(foot, 4, 4);
        body.addView(foot, a.l(MATCH, WRAP));
    }

    void presetCategory(String kind) {
        boolean role = kind.equals("role");
        boolean open = role ? roleOpen : thinkingOpen;
        JSONArray list = cardsOf(kind);
        LinearLayout card = a.col();
        a.surface(card, 16, false);
        a.pad(card, 14, 0);
        body.addView(card, a.l(MATCH, WRAP));

        LinearLayout head = a.row();
        TextView catTitle = a.txt(a.tr(role ? "角色卡" : "思考提示词"), 16, a.ink);
        catTitle.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        head.addView(catTitle);
        a.gap(head, 8);
        head.addView(a.txt(a.tr("特征卡 · 可选"), 11, a.sub));
        a.gap(head, 8);
        head.addView(a.txt(cardsLabel(list.length()), 11, a.hint));
        a.gap(head, 8);
        head.addView(a.icon(open ? "up" : "down", "折叠", a.hint, 13, null), a.l(16, 18));
        a.click(
                head,
                () -> {
                    if (role) roleOpen = !roleOpen;
                    else thinkingOpen = !thinkingOpen;
                    draw(false);
                });
        card.addView(head, a.l(MATCH, 56));

        if (open) {
            if (list.length() == 0) {
                TextView empty = a.txt(a.tr("还没有特征卡，请先新增一张。"), 13, a.sub);
                a.pad(empty, 4, 8);
                card.addView(empty, a.l(MATCH, WRAP));
            }
            for (int i = 0; i < list.length(); i++) {
                JSONObject c = list.optJSONObject(i);
                if (c == null) continue;
                LinearLayout row = a.row();
                a.pad(row, 4, 0);
                row.addView(
                        a.single(c.optString("name", "未命名特征卡"), 15, a.ink), a.weight());
                row.addView(a.icon("next", "编辑", a.hint, 15, null), a.l(15, 18));
                a.click(row, () -> openCard(c));
                row.setOnLongClickListener(
                        v -> {
                            deleteCard(c);
                            return true;
                        });
                card.addView(row, a.l(MATCH, 46));
                View d = new View(a);
                d.setBackgroundColor(a.edge);
                card.addView(d, a.l(MATCH, 1));
            }
            a.gap(card, 12);
            TextView add = a.txt("＋ " + a.tr(role ? "新增角色卡" : "新增思考提示词"), 14, a.accent);
            add.setGravity(CENTER);
            add.setBackground(a.round(a.gray, 12));
            a.click(add, () -> openCard(newCard(kind)));
            card.addView(add, a.l(MATCH, 42));
            if (role) {
                a.gap(card, 8);
                TextView imp = a.txt("↓ " + a.tr("导入酒馆角色卡（PNG / JSON）"), 14, a.ink);
                imp.setGravity(CENTER);
                imp.setBackground(a.border(a.card, 12, a.edge));
                a.click(
                        imp,
                        () ->
                                a.media.launch(
                                        new Intent(Intent.ACTION_OPEN_DOCUMENT)
                                                .addCategory(Intent.CATEGORY_OPENABLE)
                                                .setType("*/*"),
                                        93));
                card.addView(imp, a.l(MATCH, 42));
            }
            a.gap(card, 14);
        }
        a.gap(body, 20);
    }

    void systemEditor() {
        TextView label = a.txt(a.tr("系统提示词内容"), 13, a.sub);
        a.pad(label, 4, 4);
        body.addView(label);
        EditText input = a.field("请输入提示词内容");
        input.setText(a.pref.getString("system", SYSTEM));
        input.setTextSize(15);
        input.setGravity(TOP | START);
        input.setSingleLine(false);
        input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        input.setBackground(a.border(a.card, 12, a.edge));
        a.pad(input, 12, 12);
        body.addView(input, a.l(MATCH, 320));
        TextView hint = a.txt(a.tr("定义助手身份与长期规则，不能为空。"), 12, a.sub);
        a.pad(hint, 4, 8);
        body.addView(hint);
        a.gap(body, 12);
        LinearLayout foot = a.col();
        a.pad(foot, 16, 10);
        foot.addView(
                editorButtons(
                        () -> {
                            input.setText(SYSTEM);
                            a.toast("已恢复当前项默认草稿，记得保存");
                        },
                        () -> {
                            String v = input.getText().toString().trim();
                            if (v.isEmpty()) {
                                a.toast("系统提示词不能为空");
                                return;
                            }
                            a.pref.edit().putString("system", v).apply();
                            a.toast("系统提示词已保存");
                            back();
                        }),
                a.l(MATCH, 44));
        footer = foot;
    }

    EditText editorField(
            String label, String value, String hint, int height, boolean single) {
        TextView l = a.txt(a.tr(label), 13, a.sub);
        a.pad(l, 4, 4);
        body.addView(l);
        EditText e = a.field(hint);
        e.setText(value);
        e.setTextSize(15);
        e.setGravity(single ? CENTER_VERTICAL | START : TOP | START);
        e.setSingleLine(single);
        e.setInputType(
                single
                        ? InputType.TYPE_CLASS_TEXT
                        : InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        e.setBackground(a.border(a.card, 12, a.edge));
        a.pad(e, 12, single ? 4 : 12);
        body.addView(e, a.l(MATCH, height));
        a.gap(body, 10);
        return e;
    }

    LinearLayout editorButtons(Runnable restore, Runnable save) {
        LinearLayout row = a.row();
        row.setGravity(CENTER);
        TextView r = a.txt(a.tr("恢复默认"), 15, a.ink);
        r.setGravity(CENTER);
        r.setBackground(a.border(a.gray, 12, a.edge));
        a.click(r, restore);
        row.addView(r, new LinearLayout.LayoutParams(0, a.dp(44), 1));
        a.gap(row, 12);
        TextView s = a.txt(a.tr("保存"), 15, Color.WHITE);
        s.setGravity(CENTER);
        s.setBackground(a.round(a.accent, 12));
        a.click(s, save);
        row.addView(s, new LinearLayout.LayoutParams(0, a.dp(44), 1));
        return row;
    }

    void cardEditorPage(boolean role) {
        if (draft == null) draft = newCard(role ? "role" : "thinking");
        putCard(draft, "kind", role ? "role" : "thinking");
        EditText name =
                editorField("特征卡名称", draft.optString("name"), "请输入特征卡名称", 48, true);
        name.addTextChangedListener(
                new TextWatcher() {
                    public void beforeTextChanged(CharSequence s, int a1, int b, int c) {}

                    public void onTextChanged(CharSequence s, int a1, int b, int c) {}

                    public void afterTextChanged(Editable e) {
                        putCard(draft, "name", e.toString());
                    }
                });
        if (role) {
            field("角色描述 · 人设", "description", "这个人是谁、什么身份、说话方式如何", 160);
            field("性格", "personality", "几个词即可，例如：冷静、嘴硬心软、爱用反问", 72);
            field("场景 / 世界观", "scenario", "对话发生在哪、有什么前提", 100);
            field("开场白（可选）", "firstMes", "这段只作素材保存，暂不自动插入对话", 100);
            field("对话示例（可选）", "mesExample", "几轮示范对话，教模型这个角色怎么说话", 140);
            field("补充指令（可选）", "systemOverride", "这张卡自己的额外规则，会接在系统提示词里", 110);
            EditText tags =
                    editorField("标签（可选）", draft.optString("tags"), "用逗号分隔，例如：科幻, 悬疑", 48, true);
            tags.addTextChangedListener(
                    new TextWatcher() {
                        public void beforeTextChanged(CharSequence s, int a1, int b, int c) {}

                        public void onTextChanged(CharSequence s, int a1, int b, int c) {}

                        public void afterTextChanged(Editable e) {
                            putCard(draft, "tags", e.toString());
                        }
                    });
            if (!draft.optString("prompt").trim().isEmpty()) {
                field("旧版正文（保留）", "prompt", "", 90);
            }
        } else {
            field("提示词内容", "prompt", "请输入提示词内容", 320);
        }
        TextView hint =
                a.txt(
                        a.tr(
                                role
                                        ? "保存后，在侧栏底部提示词入口为每个对话单独选用。"
                                        : "保存后可在对话中选用；每个对话最多选择一张思考提示词或角色卡。"),
                        12,
                        a.sub);
        hint.setLineSpacing(a.dp(3), 1);
        a.pad(hint, 4, 4);
        body.addView(hint, a.l(MATCH, WRAP));
        a.gap(body, 12);
        final boolean isRole = role;
        LinearLayout foot = a.col();
        a.pad(foot, 16, 10);
        foot.addView(
                editorButtons(
                        () -> {
                            if (isRole) {
                                putCard(draft, "name", "默认角色卡");
                                putCard(draft, "prompt", "");
                                putCard(draft, "description", ROLE_DEFAULT);
                                putCard(draft, "personality", "");
                                putCard(draft, "scenario", "");
                                putCard(draft, "firstMes", "");
                                putCard(draft, "mesExample", "");
                                putCard(draft, "systemOverride", "");
                                putCard(draft, "tags", "");
                            } else {
                                putCard(draft, "name", "默认思考提示词");
                                putCard(draft, "prompt", THINKING_DEFAULT);
                            }
                            a.toast("已恢复当前项默认草稿，记得保存");
                            draw(false);
                        },
                        () -> {
                            String n = draft.optString("name").trim();
                            if (n.isEmpty()) {
                                a.toast("请填写特征卡名称");
                                return;
                            }
                            putCard(draft, "name", n);
                            if (isRole) {
                                boolean hasBody =
                                        !draft.optString("description").trim().isEmpty()
                                                || !draft.optString("prompt").trim().isEmpty()
                                                || !draft.optString("scenario").trim().isEmpty()
                                                || !draft.optString("systemOverride").trim().isEmpty();
                                if (!hasBody) {
                                    a.toast("至少填写「角色描述」或「补充指令」");
                                    return;
                                }
                            } else if (draft.optString("prompt").trim().isEmpty()) {
                                a.toast("请填写提示词内容");
                                return;
                            }
                            JSONArray all = cards();
                            boolean found = false;
                            for (int i = 0; i < all.length(); i++) {
                                JSONObject c = all.optJSONObject(i);
                                if (c != null
                                        && c.optString("id").equals(draft.optString("id"))) {
                                    try {
                                        all.put(i, draft);
                                    } catch (JSONException ignored) {
                                    }
                                    found = true;
                                    break;
                                }
                            }
                            if (!found) all.put(draft);
                            a.pref.edit().putString("cards", all.toString()).apply();
                            if (isRole) roleOpen = true;
                            else thinkingOpen = true;
                            a.toast("特征卡已保存，下次对话生效");
                            back();
                        }),
                a.l(MATCH, 44));
        footer = foot;
    }

    void field(String label, String key, String hint, int height) {
        EditText e = editorField(label, draft.optString(key), hint, height, false);
        e.addTextChangedListener(
                new TextWatcher() {
                    public void beforeTextChanged(CharSequence s, int a1, int b, int c) {}

                    public void onTextChanged(CharSequence s, int a1, int b, int c) {}

                    public void afterTextChanged(Editable ed) {
                        putCard(draft, key, ed.toString());
                    }
                });
    }

    void saveCards(JSONArray cards) {
        a.pref.edit().putString("cards", cards.toString()).apply();
        draw(false);
    }

    void api() {
        LinearLayout v = a.col();
        a.pad(v, 24, 10);
        EditText base = a.field("https://api.deepseek.com"),
                key = a.field(a.store.token.isEmpty() ? "输入 API Key" : "已保存，留空保持不变");
        base.setSingleLine();
        base.setText(a.pref.getString("base", BASE));
        key.setSingleLine();
        key.setInputType(129);
        v.addView(a.txt("HTTPS 接口地址", 13, a.sub));
        v.addView(base, a.l(MATCH, 50));
        a.gap(v, 14);
        v.addView(a.txt("API Key", 13, a.sub));
        v.addView(key, a.l(MATCH, 50));
        v.addView(a.txt("发送时，对话、所选文件和录音将提交给配置的服务。切换地址需重新填写密钥。", 13, a.sub));
        var d =
                a.dialog()
                        .setTitle("接口配置")
                        .setView(v)
                        .setPositiveButton("保存", null)
                        .setNegativeButton("取消", null)
                        .setNeutralButton(
                                "清除密钥",
                                (x, i) -> {
                                    a.store.token = "";
                                    a.pref.edit().remove("key").remove("iv").apply();
                                    if (showing()) draw(false);
                                })
                        .show();
        d.getButton(-1)
                .setOnClickListener(
                        x -> {
                            String url = base.getText().toString().trim().replaceAll("/+$", ""),
                                    s = key.getText().toString().trim();
                            Uri parsed = Uri.parse(url);
                            if (!"https".equals(parsed.getScheme())
                                    || parsed.getHost() == null
                                    || parsed.getUserInfo() != null
                                    || parsed.getQuery() != null
                                    || parsed.getFragment() != null) {
                                base.setError("请输入有效的 HTTPS 地址");
                                return;
                            }
                            if (s.isEmpty()
                                    && (a.store.token.isEmpty()
                                            || !url.equals(a.pref.getString("base", BASE)))) {
                                key.setError("请填写密钥");
                                return;
                            }
                            String token = s.isEmpty() ? a.store.token : s;
                            a.store.disk.execute(
                                    () -> {
                                        try {
                                            a.store.setApi(url, token);
                                            a.ui.post(
                                                    () -> {
                                                        d.dismiss();
                                                        if (showing()) draw(false);
                                                        a.toast("已保存");
                                                    });
                                        } catch (Exception e) {
                                            a.ui.post(() -> a.toast("密钥保存失败"));
                                        }
                                    });
                        });
    }

    void plugins(boolean popup) {
        LinearLayout v = a.col();
        a.pad(v, 20, 16);
        if (!popup) {
            GradientDrawable bg = new GradientDrawable();
            bg.setColor(a.card);
            float r = a.dp(24);
            bg.setCornerRadii(new float[] {r, r, r, r, 0, 0, 0, 0});
            v.setBackground(bg);
        }
        TextView h = a.txt("插件", 19, a.ink);
        h.setTypeface(Typeface.DEFAULT_BOLD);
        v.addView(h);
        a.gap(v, 4);
        v.addView(a.txt(a.tr("插件功能还没设计好，这里暂时是空的"), 12, a.sub));
        a.gap(v, 12);
        LinearLayout empty = a.col();
        empty.setGravity(CENTER);
        a.pad(empty, 0, 16);
        empty.addView(a.icon("plugin", "插件", a.hint, 28, null), a.l(28, 28));
        a.gap(empty, 8);
        TextView emptyTitle = a.txt(a.tr("还没有插件"), 15, a.ink);
        emptyTitle.setGravity(CENTER);
        empty.addView(emptyTitle);
        a.gap(empty, 4);
        TextView sub = a.txt(a.tr("插件功能还在设计中，之后会在这里出现"), 12, a.sub);
        sub.setGravity(CENTER);
        empty.addView(sub);
        v.addView(empty, a.l(MATCH, WRAP));
        if (!popup) {
            a.bottomSheet(v, .60f);
            return;
        }
        a.media.expandPlugin(v, Math.round(a.page.getHeight() * .60f), () -> {});
    }
}
