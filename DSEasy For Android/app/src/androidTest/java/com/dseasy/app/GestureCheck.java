package com.dseasy.app;

import static com.dseasy.app.Store.*;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.os.*;
import android.text.*;
import android.text.style.*;
import android.view.*;
import android.widget.*;

import java.io.*;
import java.util.concurrent.*;

// 对照鸿蒙：双击只切上下栏、不触选词；长按 AI 正文/用户气泡都能起选区并锁住抽屉右滑。
public final class GestureCheck extends Instrumentation {
    MainActivity a;
    final Bundle result = new Bundle();
    final StringBuilder log = new StringBuilder();

    @Override
    public void onCreate(Bundle b) {
        start();
    }

    void check(boolean good, String name) {
        if (!good) throw new AssertionError(name);
        log.append(name + " OK\n");
    }

    void capture(String label) throws Exception {
        Thread.sleep(550);
        View decor = a.getWindow().getDecorView();
        Bitmap b = Bitmap.createBitmap(decor.getWidth(), decor.getHeight(), Bitmap.Config.ARGB_8888);
        CountDownLatch copy = new CountDownLatch(1);
        PixelCopy.request(a.getWindow(), b, code -> {
            if (code == PixelCopy.SUCCESS) copy.countDown();
        }, a.ui);
        check(copy.await(3, TimeUnit.SECONDS), label);
        try (OutputStream out = new FileOutputStream(new File(a.getCacheDir(), "gesture-" + label + ".png"))) {
            b.compress(Bitmap.CompressFormat.PNG, 95, out);
        }
        b.recycle();
    }

    void captureFull(String label) throws Exception {
        Thread.sleep(550);
        Bitmap b = getUiAutomation().takeScreenshot();
        check(b != null, label + " screenshot");
        try (OutputStream out = new FileOutputStream(new File(a.getCacheDir(), "gesture-" + label + "-full.png"))) {
            b.compress(Bitmap.CompressFormat.PNG, 95, out);
        }
        b.recycle();
    }

    Chat chat = new Chat();

    void setup() {
        setup(false);
    }

    void setup(boolean modern) {
        a.pref = a.getSharedPreferences("gesture-test", 0);
        a.pref.edit().clear()
                .putBoolean("modern", modern)
                .putBoolean("think", false)
                .putBoolean("web", false)
                .putInt("theme", 1)
                .putBoolean("glass", false)
                .putBoolean("fontFollow", true)
                .putInt("lang", 0)
                .apply();
        chat = new Chat();
        chat.title = "手势";
        chat.rows.add(obj("role", "user", "text", "长按用户文本，选择这一段。", "time", System.currentTimeMillis()));
        chat.rows.add(obj("role", "assistant", "text", "长按助手文本，选择这一段。", "time", System.currentTimeMillis()));
        chat.rows.add(obj("role", "assistant", "text", "```\ncode select target\n```", "time", System.currentTimeMillis()));
        // 继承上一轮测试可能留在 Activity 上的选区。
        runOnMainSync(
                () -> {
                    if (a.textActionMode != null) a.textActionMode.finish();
                    a.textActionMode = null;
                    a.textSelecting = false;
                });
        a.current = chat;
        a.chats.clear();
        a.chats.add(chat);
        runOnMainSync(() -> a.build());
    }

    TextView textView(View v, CharSequence needle) {
        if (v instanceof TextView && ((TextView) v).getText() != null
                && ((TextView) v).getText().toString().contains(needle)) return (TextView) v;
        if (v instanceof ViewGroup) {
            ViewGroup g = (ViewGroup) v;
            for (int i = 0; i < g.getChildCount(); i++) {
                TextView hit = textView(g.getChildAt(i), needle);
                if (hit != null) return hit;
            }
        }
        return null;
    }

    TextView find(CharSequence needle) {
        final TextView[] out = new TextView[1];
        runOnMainSync(() -> out[0] = textView(a.getWindow().getDecorView(), needle));
        return out[0];
    }

    float[] center(TextView t) {
        final float[][] out = new float[1][2];
        runOnMainSync(() -> {
            int[] loc = new int[2];
            t.getLocationInWindow(loc);
            out[0][0] = loc[0] + t.getWidth() / 2f;
            out[0][1] = loc[1] + t.getHeight() / 2f;
        });
        return out[0];
    }

    void send(int action, float x, float y, long downTime, long eventTime) {
        runOnMainSync(() -> {
            MotionEvent ev = MotionEvent.obtain(downTime, eventTime, action, x, y, 0);
            ev.setSource(InputDevice.SOURCE_TOUCHSCREEN);
            a.dispatchTouchEvent(ev);
            ev.recycle();
        });
    }

    void tap(TextView t) {
        float[] p = center(t);
        long down = SystemClock.uptimeMillis();
        send(MotionEvent.ACTION_DOWN, p[0], p[1], down, down);
        try { Thread.sleep(35); } catch (InterruptedException ignored) {}
        long up = SystemClock.uptimeMillis();
        send(MotionEvent.ACTION_UP, p[0], p[1], down, up);
    }

    void doubleTap(TextView t) throws Exception {
        tap(t);
        Thread.sleep(70);
        tap(t);
        Thread.sleep(500);
    }

    void longPress(TextView t) throws Exception {
        float[] p = center(t);
        long down = SystemClock.uptimeMillis();
        send(MotionEvent.ACTION_DOWN, p[0], p[1], down, down);
        Thread.sleep(700);
        long up = SystemClock.uptimeMillis();
        send(MotionEvent.ACTION_UP, p[0], p[1], down, up);
        Thread.sleep(500);
    }

    boolean selected(TextView t) {
        final boolean[] out = new boolean[1];
        runOnMainSync(() -> {
            int start = t.getSelectionStart(), end = t.getSelectionEnd();
            out[0] = start >= 0 && end >= 0 && end > start;
        });
        return out[0];
    }

    String menuTitles() {
        final StringBuilder out = new StringBuilder();
        runOnMainSync(() -> {
            if (a.textActionMode == null) return;
            Menu menu = a.textActionMode.getMenu();
            for (int i = 0; i < menu.size(); i++) {
                if (menu.getItem(i).getTitle() != null) out.append(menu.getItem(i).getTitle()).append('|');
            }
        });
        return out.toString();
    }

    boolean inputFocused() {
        final boolean[] out = new boolean[1];
        runOnMainSync(() -> out[0] = a.composer.input.hasFocus());
        return out[0];
    }

    @Override
    public void onStart() {
        try {
            a = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            for (int i = 0; i < 130 && (!a.ready || a.splash != null); i++) Thread.sleep(100);
            check(a.ready && a.splash == null, "launch");
            runOnMainSync(() -> a.setRequestedOrientation(
                    android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT));
            Thread.sleep(800);
            setup();
            Thread.sleep(800);
            TextView ai = find("长按助手文本");
            TextView user = find("长按用户文本");
            check(ai != null && user != null, "message text views");
            check(!inputFocused(), "input idle");
            capture("initial");

            // 双击：收起/展开上下栏，不能触达可选中文字的选词。
            doubleTap(ai);
            check(a.motion.hidden > .99f && !a.motion.barsVisible, "double tap hides bars");
            check(!selected(ai) && !a.textSelecting && a.textActionMode == null,
                    "double tap does not start a selection");
            capture("bars-hidden");
            captureFull("bars-hidden");
            ai = find("长按助手文本");
            doubleTap(ai);
            check(a.motion.hidden < .01f && a.motion.barsVisible, "double tap shows bars");
            check(!selected(ai) && !a.textSelecting && a.textActionMode == null,
                    "double tap leaves no selection");
            capture("bars-shown");

            // 用户气泡同样双击收栏。
            user = find("长按用户文本");
            doubleTap(user);
            check(a.motion.hidden > .99f && !a.motion.barsVisible, "user bubble double tap hides bars");
            check(!selected(user), "user bubble double tap no word selection");
            user = find("长按用户文本");
            doubleTap(user);
            check(a.motion.hidden < .01f && a.motion.barsVisible, "user bubble double tap shows bars");

            // 用户气泡长按：现在走 Android 选区，不再弹旧的长按菜单。
            longPress(user);
            check(selected(user), "user long press selects text");
            check(a.textSelecting && a.textActionMode != null && a.selectionLocked(),
                    "user selection action mode");
            String userMenu = menuTitles();
            check(userMenu.contains("引用") && userMenu.contains("编辑后重新发送"), "user selection menu");
            check(userMenu.contains("撤回"), "user selection menu includes withdraw");
            capture("select-user");
            captureFull("select-user");

            // 切到 AI 正文选区：新 ActionMode 正常建立，旧选区退出。
            ai = find("长按助手文本");
            longPress(ai);
            check(selected(ai), "AI long press selects text");
            check(a.textSelecting && a.textActionMode != null && a.selectionLocked(),
                    "AI selection action mode");
            String aiMenu = menuTitles();
            check(aiMenu.contains("引用") && !aiMenu.contains("编辑后重新发送")
                    && !aiMenu.contains("撤回"), "AI selection menu");
            capture("select-ai");
            captureFull("select-ai");

            // 代码块文本同样可长按选区。
            TextView code = find("code select target");
            check(code != null, "code text view");
            longPress(code);
            check(selected(code), "code long press selects text");
            check(a.textSelecting && a.textActionMode != null, "code selection action mode");
            check(menuTitles().contains("复制"), "code selection menu");
            capture("select-code");

            // 有选区时，右滑选区不能拉出侧栏。
            float[] p = center(code);
            long down = SystemClock.uptimeMillis();
            for (int i = 0; i <= 8; i++) {
                long move = SystemClock.uptimeMillis();
                send(i == 0 ? MotionEvent.ACTION_DOWN : MotionEvent.ACTION_MOVE,
                        p[0] + i * 12f, p[1], down, move);
            }
            long up = SystemClock.uptimeMillis();
            send(MotionEvent.ACTION_UP, p[0] + 96f, p[1], down, up);
            Thread.sleep(200);
            check(a.offset < 1f, "selection drag does not open drawer");

            // 崭新布局同测：双击收放 + 用户气泡/正文长按选区。
            setup(true);
            Thread.sleep(800);
            ai = find("长按助手文本");
            user = find("长按用户文本");
            check(ai != null && user != null, "modern message text views");
            check(!inputFocused(), "modern input idle");
            doubleTap(ai);
            check(a.motion.hidden > .99f && !a.motion.barsVisible, "modern double tap hides bars");
            check(!selected(ai) && a.textActionMode == null, "modern double tap no word selection");
            ai = find("长按助手文本");
            doubleTap(ai);
            check(a.motion.hidden < .01f && a.motion.barsVisible, "modern double tap shows bars");
            longPress(user);
            check(selected(user) && a.textSelecting && a.textActionMode != null,
                    "modern user selection action mode");
            check(menuTitles().contains("撤回"), "modern user selection menu includes withdraw");
            capture("modern-select-user");

            // 对照鸿蒙 0.1.57 的崩溃路径：远古语音模式引用后，Android 输入框应显示并聚焦，不能崩溃。
            setup(false);
            Thread.sleep(800);
            runOnMainSync(() -> {
                a.current.quotes.clear();
                a.current.files.clear();
                a.current.draft = "";
                a.composer.bind();
                a.composer.primary();
            });
            Thread.sleep(400);
            final boolean[] voiceMode = new boolean[1], inputHidden = new boolean[1];
            runOnMainSync(() -> {
                voiceMode[0] = a.composer.voiceMode;
                inputHidden[0] = a.composer.input.getVisibility() != View.VISIBLE;
            });
            check(voiceMode[0], "legacy voice mode entered");
            check(inputHidden[0], "composer input hidden in voice mode");
            // 选区菜单的「引用」最终都走 Conversation.quote()，这里直接覆盖它的 focus 链路。
            runOnMainSync(() -> a.messages.quote("语音模式引用测试"));
            Thread.sleep(800);
            final boolean[] quoteAdded = new boolean[1], voiceAfter = new boolean[1],
                    inputVisible = new boolean[1], focusAfter = new boolean[1];
            runOnMainSync(() -> {
                quoteAdded[0] = a.current.quotes.contains("语音模式引用测试");
                voiceAfter[0] = a.composer.voiceMode;
                inputVisible[0] = a.composer.input.getVisibility() == View.VISIBLE;
                focusAfter[0] = a.composer.input.hasFocus();
            });
            check(quoteAdded[0], "quote added from voice mode");
            check(!voiceAfter[0], "voice mode exits after quote");
            check(inputVisible[0], "composer input visible after quote");
            check(focusAfter[0], "composer input focused after quote");
            capture("quote-from-voice");

            // 引用角标：Markwon 链接 span、TextView tag 和表格感知 movement method 必须齐全。
            setup(false);
            Thread.sleep(250);
            runOnMainSync(() -> {
                Chat c = new Chat();
                c.title = "引用";
                c.rows.add(obj("role", "user", "text", "问"));
                c.rows.add(obj(
                        "role", "assistant", "text", "正文引用[citation:1]。",
                        "sources", new org.json.JSONArray().put(
                                obj("url", "https://example.com/", "title", "Example"))));
                a.current = c;
                a.chats.clear();
                a.chats.add(c);
                a.build();
            });
            Thread.sleep(500);
            TextView cite = find("正文引用");
            check(cite != null, "citation message rendered");
            runOnMainSync(() -> {
                check(cite.getTag() instanceof Citations.Target, "citation target tag");
                check(cite.getMovementMethod()
                                instanceof io.noties.markwon.ext.tables.TableAwareMovementMethod,
                        "citation movement method");
                Spanned sp = (Spanned) cite.getText();
                check(sp.getSpans(0, sp.length(), ClickableSpan.class).length > 0,
                        "citation clickable span");
                check(sp.getSpans(0, sp.length(), ReplacementSpan.class).length > 0,
                        "citation badge span");
                check(!sp.toString().contains("[citation:"), "citation token not shown");
            });
            check(Citations.strip("a[citation:1]b").equals("ab"), "citation strip");
            result.putString("measure", log.toString());
        } catch (Throwable e) {
            result.putString("failure", log + android.util.Log.getStackTraceString(e));
        } finally {
            finish(result.containsKey("failure") ? 0 : -1, result);
        }
    }
}
