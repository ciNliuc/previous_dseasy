package com.dseasy.app;

import static android.view.Gravity.*;

import static com.dseasy.app.Store.*;
import static com.dseasy.app.Ui.*;

import android.animation.ValueAnimator;
import android.app.*;
import android.content.*;
import android.content.res.Configuration;
import android.graphics.*;
import android.os.*;
import android.text.*;
import android.view.*;
import android.view.animation.DecelerateInterpolator;
import android.widget.*;

import com.dseasy.app.Ui.Glyph;

import org.json.*;

import java.io.*;
import java.util.*;

final class Sidebar {
    final MainActivity a;
    final ArrayList<Object> data = new ArrayList<>();
    final HashSet<Chat> selected = new HashSet<>();
    LinearLayout tools, foot, head, promptBox, promptPanel, promptBtn, searchBox;
    Glyph promptIcon;
    TextView promptName;
    EditText filter;
    boolean prompts;
    int seq;
    BaseAdapter adapter;

    Sidebar(MainActivity activity) {
        a = activity;
    }

    // 普通收放复用现有列表。会话原地修改也要识别，不能只比较列表长度。
    private record Entry(
            Chat chat,
            String title,
            long time,
            long deleted,
            boolean pinned,
            boolean unread,
            boolean running) {
        Entry(Chat c) {
            this(c, c.title, c.time, c.deleted, c.pinned, c.unread, c.running());
        }

        boolean matches(Chat c) {
            return c == chat
                    && Objects.equals(title, c.title)
                    && time == c.time
                    && deleted == c.deleted
                    && pinned == c.pinned
                    && unread == c.unread
                    && running == c.running();
        }
    }

    private final ArrayList<Entry> previousRows = new ArrayList<>();
    private Chat active;
    private java.time.LocalDate day;

    boolean reuse() {
        if (prompts || !selected.isEmpty() || filter.length() > 0 || filter.hasFocus())
            return false;
        boolean changed =
                a.current != active
                        || previousRows.size() != a.chats.size()
                        || !java.time.LocalDate.now().equals(day);
        for (int i = 0; !changed && i < a.chats.size(); i++)
            changed = !previousRows.get(i).matches(a.chats.get(i));
        if (changed) render("", null);
        return true;
    }

    void show() {
        a.drawer.removeAllViews();
        LinearLayout content = a.col();
        a.drawer.addView(content, a.f(MATCH, MATCH, TOP));
        head = a.row();
        a.pad(head, 16, 8);
        content.addView(head, a.l(MATCH, 60));

        FrameLayout body = new FrameLayout(a);
        content.addView(body, new LinearLayout.LayoutParams(MATCH, 0, 1));

        ListView list = new ListView(a);
        list.setDivider(null);
        list.setVerticalScrollBarEnabled(false);
        list.setClipToPadding(false);
        // 底部浮着搜索/提示词栏，末行要能滚到它上面。
        list.setPadding(a.dp(10), 0, a.dp(10), a.dp(88));
        body.addView(list, new FrameLayout.LayoutParams(MATCH, MATCH));

        LinearLayout features = a.col();
        features.addView(feature("plugin", "插件", () -> undeveloped("插件")), a.l(MATCH, 50));
        features.addView(feature("drop", "养鱼", () -> undeveloped("养鱼")), a.l(MATCH, 50));
        features.addView(feature("link", "远程控制", () -> undeveloped("远程控制")), a.l(MATCH, 50));
        View fsep = new View(a);
        fsep.setBackgroundColor(a.edge);
        LinearLayout.LayoutParams fp = new LinearLayout.LayoutParams(MATCH, 1);
        fp.setMargins(a.dp(10), a.dp(6), a.dp(10), a.dp(2));
        features.addView(fsep, fp);
        list.addHeaderView(features, null, false);

        // ---------- 底部悬浮层（搜索 + 提示词），对齐鸿蒙的 Stack 底部叠加 ----------
        tools = a.row();
        tools.setGravity(BOTTOM);
        tools.setClipToPadding(false);
        tools.setPadding(a.dp(16), a.dp(12), a.dp(16), a.dp(14));
        body.addView(tools, a.f(MATCH, WRAP, BOTTOM));

        searchBox = a.row();
        a.surface(searchBox, 21, false);
        a.pad(searchBox, 12, 0);
        searchBox.addView(a.icon("search", "搜索", a.hint, 18, null), a.l(20, 40));
        a.gap(searchBox, 7);
        filter = a.field("搜索对话内容…");
        filter.setTextSize(14);
        filter.setSingleLine();
        searchBox.addView(filter, a.weight());
        tools.addView(searchBox, new LinearLayout.LayoutParams(0, a.dp(40)));
        a.gap(tools, 10);

        promptBox = a.col();
        promptBox.setGravity(BOTTOM);
        a.surface(promptBox, 20, false);
        promptPanel = a.col();
        promptPanel.setVisibility(View.GONE);
        promptBox.addView(promptPanel, new LinearLayout.LayoutParams(MATCH, 0, 1));
        promptBtn = a.row();
        promptBtn.setGravity(CENTER);
        promptBtn.setPadding(a.dp(14), 0, a.dp(14), 0);
        promptIcon = a.icon("prompt", "会话提示词", a.ink, 19, null);
        promptBtn.addView(promptIcon, a.l(22, 22));
        promptName = a.txt("", 14, a.ink);
        promptName.setMaxLines(1);
        promptName.setEllipsize(TextUtils.TruncateAt.END);
        promptName.setVisibility(View.GONE);
        promptBtn.addView(promptName, new LinearLayout.LayoutParams(0, WRAP, 1));
        promptBox.addView(promptBtn, a.l(MATCH, 40));
        a.click(promptBtn, this::togglePrompts);
        tools.addView(promptBox, new LinearLayout.LayoutParams(0, a.dp(40)));

        foot = a.row();
        a.pad(foot, 8, 6);
        body.addView(foot, a.f(MATCH, 56, BOTTOM, 0, 0, 0, 14));

        adapter =
                new BaseAdapter() {
                    public int getCount() {
                        return data.size();
                    }

                    public Object getItem(int pos) {
                        return data.get(pos);
                    }

                    public long getItemId(int pos) {
                        return pos;
                    }

                    public View getView(int pos, View old, ViewGroup parent) {
                        Object item = data.get(pos);
                        LinearLayout v = a.row();
                        a.pad(v, 20, 0);
                        v.setLayoutParams(
                                new AbsListView.LayoutParams(
                                        MATCH, a.dp(item instanceof String ? 40 : 52)));
                        if (item instanceof String group) {
                            v.addView(a.txt(a.tr(group), 12, a.sub));
                            return v;
                        }
                        Chat s = (Chat) item;
                        boolean on = s == a.current;
                        if (on || selected.contains(s)) v.setBackground(a.round(a.soft, 10));
                        if (!selected.isEmpty())
                            v.addView(a.txt(selected.contains(s) ? "●  " : "○  ", 16, a.accent));
                        v.addView(a.single(s.label(), 15, on ? a.accent : a.ink), a.weight());
                        if (s.unread || s.running())
                            v.addView(a.txt(s.running() ? "•••" : "●", 11, a.accent));
                        if (on && selected.isEmpty())
                            v.addView(
                                    a.icon("dots", "会话更多操作", a.accent, 20, () -> options(s, v)),
                                    a.l(36, 44));
                        v.setOnLongClickListener(
                                x -> {
                                    options(s, v);
                                    return true;
                                });
                        return a.click(
                                v,
                                () -> {
                                    if (selected.isEmpty()) a.open(s);
                                    else {
                                        if (!selected.add(s)) selected.remove(s);
                                        footer();
                                        notifyDataSetChanged();
                                    }
                                });
                    }
                };
        list.setAdapter(adapter);
        render("", null);
        a.change(
                filter,
                s -> {
                    if (prompts) {
                        buildPromptPanel(s);
                        return;
                    }
                    int rev = ++seq;
                    render(s, null);
                    if (!s.isEmpty())
                        a.ui.postDelayed(
                                () -> {
                                    if (seq != rev || a.isDestroyed()) return;
                                    a.store.disk.execute(
                                            () -> {
                                                var ids = a.store.search(s);
                                                a.ui.post(
                                                        () -> {
                                                            if (seq == rev) render(s, ids);
                                                        });
                                            });
                                },
                                180);
                });
        footer();
        applyPromptMode();
    }

    void header() {
        head.removeAllViews();
        if (!selected.isEmpty()) {
            TextView count =
                    a.txt(a.tr("已选择") + " " + selected.size() + " " + a.tr("个对话"), 16, a.ink);
            head.addView(count, a.weight());
            Glyph x =
                    a.icon(
                            "close",
                            "退出多选",
                            a.ink,
                            16,
                            () -> {
                                selected.clear();
                                footer();
                                adapter.notifyDataSetChanged();
                            });
            a.surface(x, 20, false);
            head.addView(x, a.l(40, 40));
            return;
        }
        LinearLayout pill = a.row();
        a.pad(pill, 14, 0);
        a.surface(pill, 20, false);
        pill.addView(a.icon("plugin", "手机版 DSH", a.ink, 17, null), a.l(18, 18));
        a.gap(pill, 8);
        pill.addView(a.txt("手机版 DSH", 14, a.ink));
        a.click(pill, this::dsh);
        head.addView(pill, a.l(WRAP, 40));
        head.addView(new Space(a), a.weight());
        Glyph gear = a.icon("settings", "设置", a.ink, 20, () -> a.settings.home());
        a.surface(gear, 20, false);
        head.addView(gear, a.l(40, 40));
    }

    void dsh() {
        a.dialog()
                .setTitle(a.tr("进入 DSH 模式？"))
                .setMessage(a.tr("手机版 DSH 尚未开发完成。"))
                .setNegativeButton(a.tr("取消"), null)
                .setPositiveButton(a.tr("进入"), (d, w) -> undeveloped("手机版 DSH"))
                .show();
    }

    void footer() {
        header();
        if (selected.isEmpty()) {
            foot.setVisibility(View.GONE);
            tools.setVisibility(View.VISIBLE);
            foot.removeAllViews();
            return;
        }
        if (prompts) closePrompts();
        tools.setVisibility(View.GONE);
        foot.setVisibility(View.VISIBLE);
        foot.removeAllViews();
        boolean allPinned = true;
        for (Chat c : selected)
            if (!c.pinned) {
                allPinned = false;
                break;
            }
        final boolean unpin = allPinned;
        LinearLayout pin = a.row();
        pin.setGravity(CENTER);
        pin.addView(a.icon("pin", unpin ? "取消置顶" : "置顶", a.ink, 18, null), a.l(24, 24));
        a.gap(pin, 8);
        pin.addView(a.txt(unpin ? "取消置顶" : "置顶", 16, a.ink));
        a.click(
                pin,
                () -> {
                    int n = selected.size();
                    a.confirm(
                            unpin ? "取消置顶？" : "置顶这些对话？",
                            unpin
                                    ? a.tr("将把选中的 ") + n + a.tr(" 个对话取消置顶。")
                                    : a.tr("将把选中的 ") + n + a.tr(" 个对话置顶，置顶的对话会排在最前面。"),
                            unpin ? "取消置顶" : "置顶",
                            () -> {
                                for (Chat c : selected) {
                                    c.pinned = !unpin;
                                    a.store.save(c, -1);
                                }
                                selected.clear();
                                footer();
                                render(filter.getText().toString(), null);
                            });
                });
        foot.addView(pin, a.weight());
        View div = new View(a);
        div.setBackgroundColor(a.edge);
        foot.addView(div, a.l(1, 24));
        LinearLayout del = a.row();
        del.setGravity(CENTER);
        del.addView(a.icon("trash", "归档", 0xffe5484d, 18, null), a.l(24, 24));
        a.gap(del, 8);
        del.addView(a.txt("归档", 16, 0xffe5484d));
        a.click(
                del,
                () ->
                        a.confirm(
                                "归档选中的对话",
                                "归档后会进入「归档」，30 天内可以复原。",
                                "归档",
                                () -> {
                                    boolean currentDeleted = selected.contains(a.current);
                                    for (Chat c : selected) {
                                        c.deleted = System.currentTimeMillis();
                                        a.store.save(c, -1);
                                    }
                                    selected.clear();
                                    if (currentDeleted) a.fresh();
                                    else a.sidebar();
                                }));
        foot.addView(del, a.weight());
    }

    void options(Chat c, View anchor) {
        boolean pinned = c.pinned;
        String[] labels = {"重命名", pinned ? "取消置顶" : "置顶", "多选", "移入归档"};
        Runnable[] acts = {
            () -> a.rename(c),
            () -> {
                c.pinned = !pinned;
                a.store.save(c, -1);
                render(filter.getText().toString(), null);
            },
            () -> {
                selected.add(c);
                footer();
                adapter.notifyDataSetChanged();
            },
            () -> a.confirm("移入归档", "30 天内可以恢复。", "归档", () -> a.archive(c, true))
        };
        a.popupMenu(anchor, labels, acts);
    }

    LinearLayout feature(String icon, String name, Runnable action) {
        LinearLayout row = a.row();
        a.pad(row, 20, 0);
        row.addView(a.icon(icon, name, a.ink, 20, null), a.l(22, 20));
        a.gap(row, 14);
        row.addView(a.txt(a.tr(name), 16, a.ink), a.weight());
        a.click(row, action);
        return row;
    }

    void undeveloped(String name) {
        a.dialog()
                .setTitle(a.tr(name))
                .setMessage(a.tr("尚未开发，敬请期待。"))
                .setPositiveButton(a.tr("知道了"), null)
                .show();
    }

    // ---------- 提示词浮层（对齐鸿蒙 drawerPromptPicker） ----------

    void togglePrompts() {
        prompts = !prompts;
        filter.setText("");
        filter.setHint(a.tr(prompts ? "搜索" : "搜索对话内容…"));
        elseRenderSessions();
        applyPromptMode(true);
    }

    void closePrompts() {
        prompts = false;
        filter.setText("");
        filter.setHint(a.tr("搜索对话内容…"));
        applyPromptMode(true);
    }

    void elseRenderSessions() {
        if (!prompts) render("", null);
    }

    void buildPromptPanel(String q) {
        promptPanel.removeAllViews();
        a.pad(promptPanel, 12, 8);
        TextView title = a.txt(a.tr("选择提示词"), 16, a.ink);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        promptPanel.addView(title);
        TextView sub =
                a.txt(a.tr("当前：") + cardName(a.current.card) + " · " + a.tr("仅这个对话生效"), 11, a.sub);
        sub.setMaxLines(1);
        sub.setEllipsize(TextUtils.TruncateAt.END);
        promptPanel.addView(sub);
        a.gap(promptPanel, 6);
        ScrollView sc = new ScrollView(a);
        LinearLayout cardsBox = a.col();

        cardsBox.addView(sectionLabel("系统提示词"));
        cardsBox.addView(option("", "仅系统提示词", a.current.card.isEmpty()), a.l(MATCH, 44));

        JSONArray cards = array(a.pref.getString("cards", "[]"));
        String key = q == null ? "" : q.trim().toLowerCase(Locale.ROOT);
        boolean any = false;
        for (String kind : new String[] {"thinking", "role"}) {
            ArrayList<JSONObject> hit = new ArrayList<>();
            for (int i = 0; i < cards.length(); i++) {
                JSONObject c = cards.optJSONObject(i);
                if (c == null) continue;
                String k = "thinking".equals(c.optString("kind")) ? "thinking" : "role";
                if (!k.equals(kind)) continue;
                String name = c.optString("name");
                if (!key.isEmpty() && !name.toLowerCase(Locale.ROOT).contains(key)) continue;
                hit.add(c);
                any = true;
            }
            if (hit.isEmpty()) continue;
            cardsBox.addView(sectionLabel(kind.equals("thinking") ? "思考提示词" : "角色卡"));
            for (JSONObject c : hit) {
                String id = c.optString("id"), name = c.optString("name");
                cardsBox.addView(option(id, name, id.equals(a.current.card)), a.l(MATCH, 44));
            }
        }
        if (!any) {
            TextView empty =
                    a.txt(!key.isEmpty() ? "没有匹配的提示词" : "还没有特征卡，去「设置 → 预填提示词」里创建", 12, a.sub);
            a.pad(empty, 12, 12);
            cardsBox.addView(empty);
        }
        sc.addView(cardsBox);
        promptPanel.addView(sc, new LinearLayout.LayoutParams(MATCH, 0, 1));
    }

    View sectionLabel(String title) {
        TextView t = a.txt(a.tr(title), 12, a.sub);
        a.pad(t, 2, 6);
        return t;
    }

    View option(String id, String name, boolean on) {
        LinearLayout row = a.row();
        a.pad(row, 12, 0);
        if (on) row.setBackground(a.round(a.soft, 12));
        TextView t = a.txt(a.tr(name), 15, on ? a.accent : a.ink);
        if (on) t.setTypeface(Typeface.DEFAULT_BOLD);
        row.addView(t, a.weight());
        if (on) row.addView(a.icon("check", "已选择", a.accent, 18, null), a.l(22, 22));
        a.click(row, () -> applyCard(id));
        return row;
    }

    String cardName(String id) {
        if (id == null || id.isEmpty()) return "仅系统提示词";
        JSONArray cards = array(a.pref.getString("cards", "[]"));
        for (int i = 0; i < cards.length(); i++) {
            JSONObject c = cards.optJSONObject(i);
            if (c != null && id.equals(c.optString("id"))) return c.optString("name");
        }
        return "仅系统提示词";
    }

    void applyCard(String id) {
        Chat s = a.current;
        String name = cardName(id);
        if (id.equals(s.card)) {
            closePrompts();
            return;
        }
        if (s.rows.isEmpty()) {
            setCard(s, id);
            a.toast(a.tr("已切换为「") + name + a.tr("」"));
            closePrompts();
            return;
        }
        a.confirm(
                "切换提示词？",
                a.tr("只影响之后的回答，已有 ") + s.rows.size() + a.tr(" 条消息不变。"),
                "切换",
                () -> {
                    setCard(s, id);
                    a.toast(a.tr("已切换为「") + name + a.tr("」，只影响之后的回答"));
                    closePrompts();
                });
    }

    void setCard(Chat s, String id) {
        s.card = id;
        if (a.chats.contains(s)) a.store.save(s, -1);
    }

    boolean landscape() {
        return a.getResources().getConfiguration().orientation
                == Configuration.ORIENTATION_LANDSCAPE;
    }

    ValueAnimator promptAnim;

    void applyPromptMode() {
        applyPromptMode(false);
    }

    void applyPromptMode(boolean animate) {
        if (promptBox == null) return;
        float density = a.getResources().getDisplayMetrics().density;
        int dw = Math.round(a.drawerWidth / Math.max(1f, density));
        int contentW = Math.max(0, dw - 32);
        int searchW;
        int promptW;
        if (prompts) {
            searchW = Math.max(96, Math.min(132, Math.round(contentW * .42f)));
            promptW = Math.max(40, contentW - 10 - searchW);
        } else {
            searchW = Math.max(0, contentW - 50);
            promptW = 40;
        }
        LinearLayout.LayoutParams sl = (LinearLayout.LayoutParams) searchBox.getLayoutParams();
        LinearLayout.LayoutParams pl = (LinearLayout.LayoutParams) promptBox.getLayoutParams();
        LinearLayout.LayoutParams bl = (LinearLayout.LayoutParams) promptBtn.getLayoutParams();
        int endSearch = a.dp(searchW), endPromptW = a.dp(promptW);
        int endPromptH = a.dp(prompts ? (landscape() ? 254 : 354) : 40);
        int endBtnH = a.dp(prompts ? 44 : 40);
        if (promptAnim != null) promptAnim.cancel();
        boolean noAnim = !animate || promptBox.getHeight() == 0;
        if (noAnim) {
            sl.width = endSearch;
            pl.width = endPromptW;
            pl.height = endPromptH;
            bl.height = endBtnH;
            searchBox.setLayoutParams(sl);
            promptBox.setLayoutParams(pl);
            promptBtn.setLayoutParams(bl);
            promptPanel.setVisibility(prompts ? View.VISIBLE : View.GONE);
        } else {
            // 鸿蒙：左右宽度 220ms EaseOut，面板下沿 180ms 滑入；收起时内容直接移除。
            int s0 = sl.width, pw0 = pl.width, ph0 = pl.height, bh0 = bl.height;
            ValueAnimator va = ValueAnimator.ofFloat(0f, 1f);
            va.setDuration(220);
            va.setInterpolator(new DecelerateInterpolator());
            va.addUpdateListener(
                    v -> {
                        float f = (float) v.getAnimatedValue();
                        sl.width = Math.round(s0 + (endSearch - s0) * f);
                        pl.width = Math.round(pw0 + (endPromptW - pw0) * f);
                        pl.height = Math.round(ph0 + (endPromptH - ph0) * f);
                        bl.height = Math.round(bh0 + (endBtnH - bh0) * f);
                        searchBox.setLayoutParams(sl);
                        promptBox.setLayoutParams(pl);
                        promptBtn.setLayoutParams(bl);
                    });
            promptAnim = va;
            va.start();
            float panelH = a.dp(landscape() ? 210 : 310);
            if (prompts) {
                promptPanel.setVisibility(View.VISIBLE);
                promptPanel.setTranslationY(panelH);
                promptPanel
                        .animate()
                        .translationY(0)
                        .setDuration(180)
                        .setInterpolator(new DecelerateInterpolator())
                        .start();
            } else {
                promptPanel
                        .animate()
                        .translationY(panelH)
                        .setDuration(180)
                        .setInterpolator(new DecelerateInterpolator())
                        .withEndAction(
                                () -> {
                                    if (!prompts) {
                                        promptPanel.setVisibility(View.GONE);
                                        promptPanel.setTranslationY(0);
                                    }
                                })
                        .start();
            }
        }
        promptIcon.set("prompt", prompts ? a.accent : a.ink);
        promptName.setVisibility(prompts ? View.VISIBLE : View.GONE);
        promptName.setText(cardName(a.current.card));
        if (prompts) buildPromptPanel(filter.getText().toString());
    }

    void render(String q, Set<String> ids) {
        data.clear();
        if (q.isEmpty()) {
            active = a.current;
            day = java.time.LocalDate.now();
            previousRows.clear();
            for (Chat chat : a.chats) previousRows.add(new Entry(chat));
        }
        String key = q.toLowerCase(Locale.ROOT);
        Calendar cal = Calendar.getInstance();
        cal.set(Calendar.HOUR_OF_DAY, 0);
        cal.set(Calendar.MINUTE, 0);
        cal.set(Calendar.SECOND, 0);
        cal.set(Calendar.MILLISECOND, 0);
        long today = cal.getTimeInMillis();
        String previous = "";
        ArrayList<Chat> ordered = new ArrayList<>(a.chats);
        ordered.sort(
                Comparator.<Chat, Boolean>comparing(c -> !c.pinned)
                        .thenComparingLong(c -> -c.time));
        for (Chat c : ordered) {
            if (c.deleted > 0
                    || (!key.isEmpty()
                            && !c.label().toLowerCase(Locale.ROOT).contains(key)
                            && (ids == null || !ids.contains(c.id)))) continue;
            long days = (today - c.time + 86399999L) / 86400000;
            String group =
                    c.pinned
                            ? "置顶"
                            : days <= 0 ? "今天" : days == 1 ? "昨天" : days <= 7 ? "7 天内" : "更早";
            if (!group.equals(previous)) data.add(group);
            previous = group;
            data.add(c);
        }
        if (data.isEmpty()) data.add(q.isEmpty() ? "暂无历史对话" : "没有匹配的对话");
        adapter.notifyDataSetChanged();
    }
}
