package com.dseasy.app;

import static com.dseasy.app.Store.*;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.os.*;
import android.view.*;
import android.widget.*;

import org.json.*;

import java.io.*;
import java.util.*;
import java.util.concurrent.*;

// 固定合成会话与独立偏好，只在模拟器运行。逐段记录帧开销和同步调用耗时。
public final class SmoothCheck extends Instrumentation {
    MainActivity a;
    final Bundle result = new Bundle();
    final StringBuilder log = new StringBuilder();
    final List<Long> cpu = new ArrayList<>(),
            gpu = new ArrayList<>(),
            total = new ArrayList<>(),
            work = new ArrayList<>();
    int late, dropped, rounds;
    boolean glass;
    // P0 采样开关：follow=false 关闭自动贴底；offscreen=true 同时把末行滚出屏幕。
    boolean follow = true, offscreen = false;
    // P2 补测：横屏/大字号/键盘；由 -e extra true 触发，不影响默认回归。
    boolean extra = false;
    final List<long[]> phases = new ArrayList<>();
    long bodyStart, mainStart, mainBody, processStart, processBody;

    public void onCreate(Bundle b) {
        rounds = Integer.parseInt(b.getString("stream", "0"));
        glass = "true".equals(b.getString("glass"));
        follow = !"false".equals(b.getString("follow"));
        offscreen = "true".equals(b.getString("offscreen"));
        extra = "true".equals(b.getString("extra"));
        start();
    }

    void check(boolean good, String name) {
        if (!good) throw new AssertionError(name);
        log.append(name + " OK\n");
    }

    void capture(String label) throws Exception {
        Thread.sleep(550);
        View decor = a.getWindow().getDecorView();
        Bitmap b =
                Bitmap.createBitmap(decor.getWidth(), decor.getHeight(), Bitmap.Config.ARGB_8888);
        CountDownLatch copy = new CountDownLatch(1);
        PixelCopy.request(
                a.getWindow(),
                b,
                code -> {
                    if (code == PixelCopy.SUCCESS) copy.countDown();
                },
                a.ui);
        check(copy.await(3, TimeUnit.SECONDS), label);
        try (OutputStream out =
                new FileOutputStream(new File(a.getCacheDir(), "smooth-" + label + ".png"))) {
            b.compress(Bitmap.CompressFormat.PNG, 95, out);
        }
        b.recycle();
    }

    // 键盘是独立窗口，PixelCopy 只截应用窗口；这里用整屏截图证明 IME 弹出。
    void captureScreen(String label) throws Exception {
        Bitmap b = getUiAutomation().takeScreenshot();
        check(b != null, label);
        try (OutputStream out =
                new FileOutputStream(new File(a.getCacheDir(), "screen-" + label + ".png"))) {
            b.compress(Bitmap.CompressFormat.PNG, 95, out);
        }
        b.recycle();
    }

    boolean waitDrawer(float target, long timeoutMs) throws Exception {
        long end = SystemClock.uptimeMillis() + timeoutMs;
        while (SystemClock.uptimeMillis() < end) {
            final boolean[] hit = new boolean[1];
            runOnMainSync(() -> hit[0] = Math.abs(a.offset - target) < .5f);
            if (hit[0]) return true;
            Thread.sleep(20);
        }
        return false;
    }

    boolean hasText(CharSequence needle) {
        final boolean[] found = new boolean[1];
        runOnMainSync(() -> found[0] = findText(a.getWindow().getDecorView(), needle));
        return found[0];
    }

    static boolean findText(View v, CharSequence needle) {
        if (v instanceof TextView && ((TextView) v).getText() != null
                && ((TextView) v).getText().toString().contains(needle)) return true;
        if (v instanceof ViewGroup) {
            ViewGroup g = (ViewGroup) v;
            for (int i = 0; i < g.getChildCount(); i++)
                if (findText(g.getChildAt(i), needle)) return true;
        }
        return false;
    }

    static String percentile(List<Long> data, int p) {
        if (data.isEmpty()) return "-";
        Collections.sort(data);
        return String.format(Locale.US, "%.2f", data.get((data.size() * p - 1) / 100) / 1e6);
    }

    Window.OnFrameMetricsAvailableListener sample =
            (window, m, missing) -> {
                dropped += missing;
                long t = m.getMetric(FrameMetrics.TOTAL_DURATION);
                total.add(t);
                cpu.add(
                        m.getMetric(FrameMetrics.ANIMATION_DURATION)
                                + m.getMetric(FrameMetrics.LAYOUT_MEASURE_DURATION)
                                + m.getMetric(FrameMetrics.DRAW_DURATION));
                if (Build.VERSION.SDK_INT >= 31) {
                    gpu.add(m.getMetric(FrameMetrics.GPU_DURATION));
                    if (t > m.getMetric(FrameMetrics.DEADLINE)) late++;
                    if (rounds > 0)
                        phases.add(
                                new long[] {
                                    m.getMetric(FrameMetrics.INTENDED_VSYNC_TIMESTAMP),
                                    t,
                                    m.getMetric(FrameMetrics.DEADLINE),
                                    m.getMetric(FrameMetrics.LAYOUT_MEASURE_DURATION),
                                    m.getMetric(FrameMetrics.DRAW_DURATION),
                                    m.getMetric(FrameMetrics.ANIMATION_DURATION),
                                    m.getMetric(FrameMetrics.GPU_DURATION)
                                });
                }
            };

    void begin() {
        runOnMainSync(
                () -> {
                    phases.clear();
                    cpu.clear();
                    gpu.clear();
                    total.clear();
                    work.clear();
                    late = dropped = 0;
                    a.getWindow().addOnFrameMetricsAvailableListener(sample, a.ui);
                });
    }

    void end(String label) throws Exception {
        Thread.sleep(450);
        runOnMainSync(() -> a.getWindow().removeOnFrameMetricsAvailableListener(sample));
        waitForIdleSync();
        log.append(
                label
                        + " frames="
                        + total.size()
                        + " late="
                        + late
                        + " missedReports="
                        + dropped
                        + " totalP50/P95="
                        + percentile(total, 50)
                        + "/"
                        + percentile(total, 95)
                        + " uiP95="
                        + percentile(cpu, 95)
                        + " gpuP95="
                        + percentile(gpu, 95)
                        + " callP50/P95="
                        + percentile(work, 50)
                        + "/"
                        + percentile(work, 95)
                        + " ms\n");
    }

    void timed(Runnable r) {
        long start = System.nanoTime();
        r.run();
        work.add(System.nanoTime() - start);
    }

    void setup(boolean modern, boolean dark) {
        a.pref.edit()
                .clear()
                .putBoolean("modern", modern)
                .putInt("theme", dark ? 2 : 1)
                .putBoolean("think", true)
                .putBoolean("glass", glass)
                .apply();
        a.build();
    }

    // 用小于旧 3dp 阈值的触摸步长跨行，检查跟手、反向、松手吸附和回底。
    void touch(long start, int action, float y) {
        runOnMainSync(
                () -> {
                    MotionEvent e =
                            MotionEvent.obtain(
                                    start, SystemClock.uptimeMillis(), action, a.dp(7), y, 0);
                    a.dispatchTouchEvent(e);
                    e.recycle();
                });
    }

    float ratio() {
        return -a.top.getTranslationY() / a.dp(72);
    }

    void drag() throws Exception {
        runOnMainSync(() -> a.list.setSelection(1100));
        Thread.sleep(400);
        long t = SystemClock.uptimeMillis();
        float y = a.page.getHeight() * .6f;
        touch(t, MotionEvent.ACTION_DOWN, y);
        for (int i = 0; i < 29; i++) {
            y -= a.dp(2);
            touch(t, MotionEvent.ACTION_MOVE, y);
            Thread.sleep(20);
        }
        float part = ratio();
        log.append("slow=" + part + "\n");
        check(part > .2f && part < .95f, "slow partial hide");
        for (int i = 0; i < 14; i++) {
            y += a.dp(2);
            touch(t, MotionEvent.ACTION_MOVE, y);
            Thread.sleep(20);
        }
        check(ratio() < part && ratio() >= 0, "reverse in place");
        for (int i = 0; i < 19; i++) {
            y -= a.dp(2);
            touch(t, MotionEvent.ACTION_MOVE, y);
            Thread.sleep(20);
        }
        Thread.sleep(180);
        touch(t, MotionEvent.ACTION_UP, y);
        Thread.sleep(400);
        runOnMainSync(
                () ->
                        log.append(
                                "settle="
                                        + ratio()
                                        + " box="
                                        + a.composer.box.getTranslationY()
                                        + "/"
                                        + a.composer.box.getHeight()
                                        + " moving="
                                        + a.motion.moving
                                        + " locked="
                                        + a.motion.locked()
                                        + "\n"));
        check(
                ratio() > .99f
                        && a.composer.box.getTranslationY() >= a.composer.box.getHeight() - 1,
                "both hidden");
        t = SystemClock.uptimeMillis();
        touch(t, MotionEvent.ACTION_DOWN, y);
        for (int i = 0; i < 30; i++) {
            y += a.dp(2);
            touch(t, MotionEvent.ACTION_MOVE, y);
            Thread.sleep(20);
        }
        Thread.sleep(180);
        touch(t, MotionEvent.ACTION_UP, y);
        Thread.sleep(450);
        runOnMainSync(
                () ->
                        log.append(
                                "restore="
                                        + ratio()
                                        + " moving="
                                        + a.motion.moving
                                        + " locked="
                                        + a.motion.locked()
                                        + "\n"));
        check(ratio() == 0 && a.composer.box.getTranslationY() == 0, "both restored");
        runOnMainSync(a::bottom);
        Thread.sleep(350);
        check(!a.list.canScrollVertically(1), "jump bottom");
    }

    String streamRound(Chat chat) throws Exception {
        runOnMainSync(
                () -> {
                    chat.job = new DeepSeek(a.store);
                    chat.partial = obj("text", "", "role", "assistant");
                    a.refresh();
                });
        Thread.sleep(520);
        String para = "**路线建议** 沿着河岸向东，先看樱花，再去公园。\n\n";
        StringBuilder answer = new StringBuilder();
        begin();
        runOnMainSync(
                () -> {
                    mainStart = Debug.threadCpuTimeNanos();
                    processStart = android.os.Process.getElapsedCpuTime();
                });
        for (int i = 0; i < 60; i++) {
            if (i == 15)
                runOnMainSync(
                        () -> {
                            bodyStart = System.nanoTime();
                            mainBody = Debug.threadCpuTimeNanos();
                            processBody = android.os.Process.getElapsedCpuTime();
                        });
            if (i >= 15) answer.append(para);
            JSONObject m =
                    obj("role", "assistant", "think", "先找适合步行的路线。", "text", answer.toString());
            runOnMainSync(
                    () ->
                            timed(
                                    () -> {
                                        chat.partial = m;
                                        a.messages.stream(m);
                                    }));
            Thread.sleep(64);
        }
        end("stream");
        runOnMainSync(
                () -> {
                    long done = Debug.threadCpuTimeNanos();
                    long processDone = android.os.Process.getElapsedCpuTime();
                    log.append(
                            String.format(
                                    Locale.US,
                                    "cpuMs mainWait=%.2f mainBody=%.2f mainTotal=%.2f"
                                        + " processWait=%d processBody=%d processTotal=%d%n",
                                    (mainBody - mainStart) / 1e6,
                                    (done - mainBody) / 1e6,
                                    (done - mainStart) / 1e6,
                                    processBody - processStart,
                                    processDone - processBody,
                                    processDone - processStart));
                });
        if (!offscreen) {
            final CharSequence[] copy = new CharSequence[1];
            runOnMainSync(() -> copy[0] = a.messages.liveAnswer.view.getText());
            CharSequence rendered = copy[0];
            check(
                    rendered.toString()
                            .replace("\n", "")
                            .equals(answer.toString().replace("**", "").replace("\n", "")),
                    "live markdown exact");
            if (follow) check(!a.list.canScrollVertically(1), "stream bottom");
        }
        return answer.toString();
    }

    void streamEdges(Chat chat) throws Exception {
        // 新任务重用同一末行时，旧任务迟到的快照不能覆盖新任务。
        runOnMainSync(
                () -> {
                    a.messages.liveAnswer.submit("旧快照");
                    chat.job = new DeepSeek(a.store);
                    chat.partial = obj("role", "assistant", "think", "第一步", "text", "");
                    a.refresh();
                });
        Thread.sleep(240);
        runOnMainSync(
                () -> {
                    for (int i = 0; i < 16; i++) {
                        chat.partial = obj("role", "assistant", "think", "步骤" + i, "text", "");
                        a.messages.stream(chat.partial);
                    }
                });
        Thread.sleep(300);
        check(hasText("步骤15"), "reasoning latest");
        runOnMainSync(
                () -> {
                    chat.partial =
                            obj(
                                    "role",
                                    "assistant",
                                    "think",
                                    "步骤15",
                                    "text",
                                    "1. **第一项**\n"
                                            + "2. [资料](https://example.com)\n\n"
                                            + "|项目|条数|\n"
                                            + "|---|---|\n"
                                            + "|示例|3|");
                    a.messages.stream(chat.partial);
                });
        Thread.sleep(550);
        CharSequence text = a.messages.liveAnswer.view.getText();
        check(
                text.toString().contains("第一项")
                        && text.toString().contains("资料")
                        && !text.toString().contains("旧快照")
                        && text instanceof android.text.Spanned
                        && ((android.text.Spanned) text)
                                        .getSpans(
                                                0,
                                                text.length(),
                                                android.text.style.ClickableSpan.class)
                                        .length
                                > 0,
                "rich fallback and stale job");
        runOnMainSync(
                () -> {
                    a.stick = false;
                    a.list.setSelection(1110);
                });
        Thread.sleep(300);
        int pos = a.list.getFirstVisiblePosition();
        runOnMainSync(
                () -> {
                    chat.partial = obj("role", "assistant", "text", "已到末尾");
                    a.messages.stream(chat.partial);
                });
        Thread.sleep(250);
        check(!a.stick && a.list.getFirstVisiblePosition() == pos, "reading position stable");
        runOnMainSync(a::bottom);
        Thread.sleep(650);
        check(a.messages.liveAnswer.view.getText().toString().equals("已到末尾"), "latest after jump");
    }

    void report(boolean body) {
        int missed = 0;
        long cost = 0, over = 0;
        List<Long> budgets = new ArrayList<>(),
                layout = new ArrayList<>(),
                draw = new ArrayList<>(),
                anim = new ArrayList<>(),
                graphics = new ArrayList<>(),
                times = new ArrayList<>();
        for (long[] f : phases) {
            if ((f[0] >= bodyStart) != body) continue;
            if (f[1] > f[2]) missed++;
            over += Math.max(0, f[1] - f[2]);
            times.add(f[1]);
            budgets.add(f[2]);
            layout.add(f[3]);
            draw.add(f[4]);
            anim.add(f[5]);
            graphics.add(f[6]);
            cost += f[3] + f[4] + f[5];
        }
        log.append(
                String.format(
                        Locale.US,
                        "%s frames=%d late=%d uiSum=%.2f overSum=%.2f total95=%s layout95=%s"
                                + " draw95=%s anim95=%s gpu95=%s budget50=%s ms%n",
                        body ? "body" : "waiting",
                        times.size(),
                        missed,
                        cost / 1e6,
                        over / 1e6,
                        percentile(times, 95),
                        percentile(layout, 95),
                        percentile(draw, 95),
                        percentile(anim, 95),
                        percentile(graphics, 95),
                        percentile(budgets, 50)));
    }

    public void onStart() {
        try {
            a =
                    (MainActivity)
                            startActivitySync(
                                    new Intent(getTargetContext(), MainActivity.class)
                                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            for (int i = 0; i < 130 && (!a.ready || a.splash != null); i++) Thread.sleep(100);
            check(a.ready && a.splash == null, "launch");
            runOnMainSync(
                    () ->
                            a.setRequestedOrientation(
                                    android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT));
            Thread.sleep(1000);
            Chat chat = new Chat();
            chat.title = "城市里的春天";
            for (int i = 0; i < 600; i++) {
                chat.rows.add(obj("role", "user", "text", "周末想去看花，有什么建议？"));
                chat.rows.add(
                        obj(
                                "role",
                                "assistant",
                                "think",
                                "示例",
                                "text",
                                "**建议早上出发**，先沿河散步，再去植物园。\n\n"
                                        + "- **河畔步道** 适合拍倒影，清晨人少。\n"
                                        + "- **植物园** 可以慢慢逛，午后在树下休息。\n\n"
                                        + "记得带水和一件轻外套。"));
            }
            runOnMainSync(
                    () -> {
                        a.pref = a.getSharedPreferences("smooth-test", 0);
                        a.current = chat;
                        a.chats.clear();
                        a.chats.add(chat);
                        for (int i = 0; i < 180; i++) {
                            Chat c = new Chat();
                            c.title = "假期计划 " + i;
                            a.chats.add(c);
                        }
                        setup(false, false);
                        log.append(
                                "refresh="
                                        + a.getWindowManager().getDefaultDisplay().getRefreshRate()
                                        + "\n");
                    });
            if (extra) {
                capture("extra-legacy");
                runOnMainSync(
                        () ->
                                a.setRequestedOrientation(
                                        android.content.pm.ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE));
                Thread.sleep(1200);
                capture("extra-landscape");
                runOnMainSync(
                        () ->
                                a.setRequestedOrientation(
                                        android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT));
                Thread.sleep(1200);
                runOnMainSync(
                        () -> {
                            a.pref.edit()
                                    .putBoolean("fontFollow", false)
                                    .putFloat("fontScale", 1.3f)
                                    .apply();
                            a.build();
                        });
                Thread.sleep(800);
                capture("extra-large");
                runOnMainSync(
                        () -> {
                            a.pref.edit()
                                    .putBoolean("fontFollow", true)
                                    .putFloat("fontScale", 1f)
                                    .apply();
                            a.build();
                        });
                Thread.sleep(700);
                runOnMainSync(() -> a.focus(a.composer.input));
                Thread.sleep(1200);
                capture("extra-keyboard");
                captureScreen("extra-keyboard");
                // P3 蓝底透光：临时把画布换成高饱和蓝，验证局部采样没有糊成灰；只在测试进程生效。
                runOnMainSync(
                        () -> {
                            a.bg = 0xff2f6bff;
                            a.root.setBackgroundColor(a.bg);
                            a.list.invalidate();
                        });
                Thread.sleep(800);
                capture("extra-blue");
                // 玻璃节点把 a.bg 烘进记录；测试换底色后轻移顶栏一次，强制窄环/中心节点重录再还原。
                runOnMainSync(
                        () -> {
                            a.top.setTranslationY(-a.dp(1));
                            a.list.invalidate();
                        });
                Thread.sleep(250);
                runOnMainSync(
                        () -> {
                            a.top.setTranslationY(0);
                            a.list.invalidate();
                        });
                Thread.sleep(250);
                runOnMainSync(() -> a.list.setSelection(0));
                Thread.sleep(700);
                capture("extra-blue-top");
                result.putString("measure", log.toString());
                return;
            }
            if (rounds > 0) {
                check(Build.VERSION.SDK_INT >= 31, "FrameMetrics deadlines");
                Thread.sleep(750);
                for (int n = 0; n < rounds; n++) {
                    runOnMainSync(
                            () -> {
                                a.stick = true;
                                a.bottom();
                                if (!follow) {
                                    a.stick = false;
                                    if (offscreen) a.list.setSelection(1110);
                                }
                            });
                    Thread.sleep(260);
                    streamRound(chat);
                    report(false);
                    report(true);
                    runOnMainSync(
                            () -> {
                                chat.job = null;
                                chat.partial = null;
                                a.refresh();
                                a.stick = true;
                                a.bottom();
                                if (!follow) {
                                    a.stick = false;
                                    if (offscreen) a.list.setSelection(1110);
                                }
                            });
                    Thread.sleep(500);
                }
                result.putString("measure", log.toString());
                return;
            }
            if (glass) {
                check(a.glass, "experimental glass enabled");
                runOnMainSync(
                        () -> {
                            a.stick = false;
                            a.list.setSelectionFromTop(1161, -a.dp(144));
                            a.jump.setVisibility(View.VISIBLE);
                        });
                capture("glass");
                runOnMainSync(() -> a.list.scrollListBy(a.dp(111)));
                capture("shift");
                runOnMainSync(a::bottom);
            }
            capture("legacy");
            check(a.list.getLastVisiblePosition() == 1199, "last row");
            begin();
            for (int i = 0; i < 5; i++) {
                runOnMainSync(() -> timed(() -> a.drawer(true)));
                check(waitDrawer(a.drawerWidth, 2000), "open");
                runOnMainSync(() -> a.drawer(false));
                check(waitDrawer(0, 2000), "close");
            }
            end("drawer");
            begin();
            CountDownLatch done = new CountDownLatch(1);
            a.list.postOnAnimation(
                    new Runnable() {
                        int i;

                        public void run() {
                            timed(() -> a.list.scrollListBy(a.dp(i < 60 ? -46 : 46)));
                            if (++i < 120) a.list.postOnAnimation(this);
                            else done.countDown();
                        }
                    });
            check(done.await(40, TimeUnit.SECONDS), "120 scroll steps");
            end("scroll");
            String answer = streamRound(chat);
            capture("stream");
            streamEdges(chat);
            runOnMainSync(
                    () -> {
                        chat.job = null;
                        chat.partial = null;
                        setup(true, false);
                    });
            capture("modern");
            drag();
            runOnMainSync(
                    () -> {
                        a.composer.toggle();
                    });
            capture("tools");
            runOnMainSync(() -> a.composer.close());
            runOnMainSync(() -> setup(true, true));
            capture("dark");
            runOnMainSync(() -> setup(false, false));
            Thread.sleep(450);
            drag();
            runOnMainSync(
                    () -> {
                        a.composer.toggle();
                    });
            capture("tray");
            runOnMainSync(() -> a.composer.close());
            Thread.sleep(550);
            check(
                    a.composer.box.getTranslationY() == 0
                            && a.composer.tray.getVisibility() != View.VISIBLE,
                    "tray restored");
            runOnMainSync(
                    () -> {
                        chat.rows.add(obj("role", "assistant", "text", answer.toString() + answer));
                        a.refresh();
                    });
            Thread.sleep(750);
            check(
                    a.list.getLastVisiblePosition() == 1200 && !a.list.canScrollVertically(1),
                    "multi-screen final answer");
            runOnMainSync(
                    () -> {
                        chat.rows.clear();
                        chat.rows.add(obj("role", "user", "text", "周末想去看花，怎么安排半日游？"));
                        chat.rows.add(
                                obj(
                                        "role",
                                        "assistant",
                                        "think",
                                        "示例",
                                        "text",
                                        "**上午沿河散步，中午去植物园。** 两个地方之间可以骑车，慢慢逛也来得及。\n\n"
                                                + "**08:30　河畔步道**\n\n沿东岸往南走，太阳在身后，拍花和水面倒影都很合适。\n\n"
                                                + "**10:00　植物园**\n\n从南门进，先看樱花，再去温室。预留半小时在树荫下休息。"));
                        chat.rows.add(obj("role", "user", "text", "如果下雨呢？"));
                        chat.rows.add(
                                obj(
                                        "role",
                                        "assistant",
                                        "text",
                                        "可以把路线倒过来，**先逛温室**。等雨停再沿河走，遇到大雨就留在室内。"));
                        setup(true, false);
                    });
            capture("chat");
            runOnMainSync(() -> a.drawer(true));
            capture("drawer");
            runOnMainSync(() -> a.drawer(false));
            Thread.sleep(400);
            runOnMainSync(() -> setup(false, true));
            capture("night");
            result.putString("measure", log.toString());
        } catch (Throwable e) {
            result.putString("failure", log + android.util.Log.getStackTraceString(e));
        } finally {
            finish(result.containsKey("failure") ? 0 : -1, result);
        }
    }
}
