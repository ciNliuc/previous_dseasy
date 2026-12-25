package com.dseasy.app;

import static com.dseasy.app.Store.*;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.net.Uri;
import android.os.*;
import android.view.*;
import android.widget.*;

import org.json.*;

import java.io.*;
import java.util.*;
import java.util.concurrent.*;

// 对照鸿蒙 CoT：固定步骤的三档展开、计时、搜索/浏览行和旧数据回退。
public final class CotCheck extends Instrumentation {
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
        check(copy.await(3, java.util.concurrent.TimeUnit.SECONDS), label);
        try (OutputStream out = new FileOutputStream(new File(a.getCacheDir(), "cot-" + label + ".png"))) {
            b.compress(Bitmap.CompressFormat.PNG, 95, out);
        }
        b.recycle();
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
            for (int i = 0; i < g.getChildCount(); i++) if (findText(g.getChildAt(i), needle)) return true;
        }
        return false;
    }

    JSONArray steps() throws Exception {
        JSONArray s = new JSONArray();
        s.put(obj("kind", "think", "text", "先确认问题，再找相关资料。\n\n需要核对来源。"));
        s.put(obj("kind", "search", "count", 30));
        s.put(obj("kind", "think", "text", "搜索结果里提到了几个候选页面。"));
        s.put(obj("kind", "browse", "count", 3));
        s.put(obj("kind", "think", "text", "打开页面后可以确定答案。"));
        return s;
    }

    JSONArray sources() throws Exception {
        JSONArray s = new JSONArray();
        for (String host : new String[] {"a.example", "b.example", "c.example"})
            s.put(obj("url", "https://" + host + "/", "title", host, "snippet", "snippet"));
        return s;
    }

    JSONObject message(boolean open) throws Exception {
        return obj("role", "assistant", "text", "最终正文。", "think",
                "先确认问题，再找相关资料。\n\n需要核对来源。搜索结果里提到了几个候选页面。打开页面后可以确定答案。",
                "cotSteps", steps(), "thinkSeconds", 11, "cotOpen", open, "cotManual", false,
                "sources", sources(), "time", System.currentTimeMillis());
    }

    JSONObject live(boolean body) throws Exception {
        return obj("role", "assistant", "text", body ? "已经开始正文。" : "",
                "think", "先确认问题，再找相关资料。\n\n需要核对来源。搜索结果里提到了几个候选页面。打开页面后可以确定答案。",
                "cotSteps", steps(), "thinkSeconds", 5, "cotOpen", false, "cotManual", false,
                "sources", sources(), "time", System.currentTimeMillis());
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

    void clickHeader(CharSequence label) {
        runOnMainSync(() -> {
            TextView t = textView(a.getWindow().getDecorView(), label);
            if (t == null) throw new AssertionError("header label");
            View clickable = t;
            while (!clickable.isClickable() && clickable.getParent() instanceof View)
                clickable = (View) clickable.getParent();
            if (!clickable.isClickable()) throw new AssertionError("header clickable");
            clickable.performClick();
        });
    }

    DeepSeek sampleJob(JSONObject root) throws Exception {
        DeepSeek job = new DeepSeek(a.store);
        JSONObject choice = new JSONObject();
        JSONObject d = new JSONObject();
        d.put("reasoning_content", "甲");
        choice.put("delta", d);
        JSONObject body = new JSONObject();
        body.put("choices", new JSONArray().put(choice));
        job.event("data: " + body);
        JSONObject search = new JSONObject();
        JSONObject block = new JSONObject();
        block.put("type", "web_search_tool_result");
        block.put("content", new JSONArray().put(obj("url", "https://example.com", "title", "Example")));
        search.put("content_block", block);
        job.event("data: " + search);
        JSONObject search2 = new JSONObject();
        JSONObject block2 = new JSONObject();
        block2.put("type", "web_search_tool_result");
        block2.put(
                "content",
                new JSONArray()
                        .put(obj("url", "https://example.com", "title", "Example"))
                        .put(obj("url", "https://example.org", "title", "Example 2")));
        search2.put("content_block", block2);
        job.event("data: " + search2);
        JSONObject choice2 = new JSONObject();
        JSONObject d2 = new JSONObject();
        d2.put("reasoning_content", "乙");
        choice2.put("delta", d2);
        JSONObject body2 = new JSONObject();
        body2.put("choices", new JSONArray().put(choice2));
        job.event("data: " + body2);
        return job;
    }

    void setup(Chat chat, int mode) {
        setup(chat, mode, 1, false, false, true, 1f);
    }

    void setup(
            Chat chat,
            int mode,
            int theme,
            boolean modern,
            boolean glass,
            boolean fontFollow,
            float fontScale) {
        a.pref = a.getSharedPreferences("cot-test", 0);
        a.pref.edit()
                .clear()
                .putInt("cot", mode)
                .putBoolean("modern", modern)
                .putInt("theme", theme)
                .putBoolean("glass", glass)
                .putBoolean("think", true)
                .putBoolean("fontFollow", fontFollow)
                .putFloat("fontScale", fontScale)
                .apply();
        a.current = chat;
        a.chats.clear();
        a.chats.add(chat);
        a.build();
        a.bottom();
    }

    void flushStore() throws Exception {
        a.store.disk.submit(() -> {}).get();
    }

    View viewByClass(View v, String fragment) {
        if (v.getClass().getName().contains(fragment)) return v;
        if (v instanceof ViewGroup) {
            ViewGroup g = (ViewGroup) v;
            for (int i = 0; i < g.getChildCount(); i++) {
                View hit = viewByClass(g.getChildAt(i), fragment);
                if (hit != null) return hit;
            }
        }
        return null;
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

            try {
                DeepSeek job = sampleJob(null);
                JSONObject snap = job.snapshot();
                JSONArray steps = snap.optJSONArray("cotSteps");
                check(steps != null && steps.length() == 3, "data steps");
                check("think".equals(steps.getJSONObject(0).optString("kind"))
                                && "search".equals(steps.getJSONObject(1).optString("kind"))
                                && "think".equals(steps.getJSONObject(2).optString("kind")),
                        "data order");
                check("甲".equals(steps.getJSONObject(0).optString("text"))
                                && "乙".equals(steps.getJSONObject(2).optString("text")),
                        "data think chunks");
                check(steps.getJSONObject(1).optInt("count") == 2, "data count");
                job.finish();
                check(job.snapshot().optInt("thinkSeconds") == 1, "data timer finish");
            } catch (Exception e) {
                throw new AssertionError("data layer: " + e);
            }

            // 静态已完成：有 cotSteps / 计时，正常模式也应保留字段中的展开状态。
            Chat done = new Chat();
            done.rows.add(obj("role", "user", "text", "测试 CoT。"));
            done.rows.add(message(true));
            runOnMainSync(() -> setup(done, 0));
            runOnMainSync(() -> a.store.write(meta(done), 0, done.rows));
            flushStore();
            capture("done-expanded-minimal");
            check(hasText("搜索到 30 个网页"), "done search");
            check(hasText("已浏览 3 个页面"), "done browse");
            check(hasText("已思考（用时 11 秒）"), "done timer");
            clickHeader("已思考（用时 11 秒）");
            Thread.sleep(250);
            check(!done.rows.get(1).optBoolean("cotOpen"), "manual close flag");
            check(!hasText("搜索到 30 个网页"), "manual close hidden");
            clickHeader("已思考（用时 11 秒）");
            Thread.sleep(250);
            check(done.rows.get(1).optBoolean("cotOpen"), "manual open flag");
            clickHeader("已思考（用时 11 秒）");
            flushStore();
            Chat reloaded = new Chat();
            reloaded.id = done.id;
            reloaded.title = done.title;
            reloaded.rows.addAll(a.store.rows(done.id));
            check(
                    reloaded.rows.size() == 2
                            && !reloaded.rows.get(1).optBoolean("cotOpen")
                            && reloaded.rows.get(1).optJSONArray("cotSteps").length() == 5,
                    "SQLite CoT state");
            runOnMainSync(() -> setup(reloaded, 1));
            check(!hasText("搜索到 30 个网页"), "reload collapsed");
            clickHeader("已思考（用时 11 秒）");
            check(reloaded.rows.get(1).optBoolean("cotOpen"), "reload open");

            Chat collapsed = new Chat();
            collapsed.rows.add(obj("role", "user", "text", "测试折叠。"));
            collapsed.rows.add(message(false));
            runOnMainSync(() -> setup(collapsed, 2));
            capture("done-collapsed");
            check(!hasText("搜索到 30 个网页"), "collapsed content");
            check(hasText("已思考（用时 11 秒）"), "collapsed timer");

            // 旧数据回退：没有 cotSteps，保序转换 think + events offset。
            Chat legacy = new Chat();
            legacy.rows.add(obj("role", "user", "text", "旧数据。"));
            JSONObject old = obj("role", "assistant", "text", "旧正文。", "think", "旧思考第一段。\n旧思考第二段。",
                    "sources", sources(), "cotOpen", true, "cotManual", false,
                    "steps", new JSONArray().put(obj("type", "search", "count", 30, "offset", 7)),
                    "time", System.currentTimeMillis());
            legacy.rows.add(old);
            runOnMainSync(() -> setup(legacy, 1));
            capture("legacy");
            check(hasText("搜索到 30 个网页"), "legacy search");

            // 0 页浏览：鸿蒙回退到“网页正文未能读取，仅用搜索摘要”。
            Chat zero = new Chat();
            zero.rows.add(obj("role", "user", "text", "测试 0 页。"));
            JSONObject zeroMessage = obj(
                    "role", "assistant", "text", "最终正文。", "think", "网页没有可读正文。",
                    "cotSteps", new JSONArray()
                            .put(obj("kind", "think", "text", "网页没有可读正文。"))
                            .put(obj("kind", "browse", "count", 0)),
                    "thinkSeconds", 4, "cotOpen", true, "cotManual", false);
            zero.rows.add(zeroMessage);
            runOnMainSync(() -> setup(zero, 1));
            capture("zero-page");
            check(hasText("网页正文未能读取，仅用搜索摘要"), "zero fallback");
            check(!hasText("已浏览 0 个页面"), "zero no page label");

            // 同一 think 中的 fenced code（中间有空行）和表格绑定在一个 Markdown 块里。
            String codeThink = "先看代码：\n\n```java\nint a = 1;\n\nint b = 2;\n```\n\n"
                    + "| 名称 | 值 |\n|---|---|\n| A | 1 |\n| B | 2 |";
            Chat fenced = new Chat();
            fenced.rows.add(obj("role", "user", "text", "测试 quiet code。"));
            fenced.rows.add(obj(
                    "role", "assistant", "text", "最终正文。", "think", codeThink,
                    "cotSteps", new JSONArray().put(obj("kind", "think", "text", codeThink)),
                    "thinkSeconds", 6, "cotOpen", true, "cotManual", false));
            runOnMainSync(() -> setup(fenced, 1));
            capture("quiet-code");
            check(hasText("int a = 1;") && hasText("int b = 2;"), "quiet code fence");

            // 流式三档：同一 partial，思考阶段 / 开始正文。
            for (int mode = 0; mode < 3; mode++) {
                final int m = mode;
                Chat liveChat = new Chat();
                liveChat.rows.add(obj("role", "user", "text", "测试流式。"));
                runOnMainSync(() -> {
                    try {
                        liveChat.job = new DeepSeek(a.store);
                        liveChat.partial = live(false);
                        setup(liveChat, m);
                        a.messages.stream(liveChat.partial);
                    } catch (Exception e) {
                        throw new RuntimeException(e);
                    }
                });
                capture("live-thinking-" + (m == 0 ? "minimal" : m == 1 ? "brief" : "normal"));
                check(hasText("深度思考中（5 秒）"), "live timer " + m);
                if (mode == 0) check(!hasText("搜索到 30 个网页"), "mini collapsed");
                else check(hasText("搜索到 30 个网页"), "live rows " + m);
                if (mode == 1) {
                    runOnMainSync(() -> {
                        try {
                            liveChat.partial = live(true);
                            a.messages.stream(liveChat.partial);
                        } catch (Exception e) {
                            throw new RuntimeException(e);
                        }
                    });
                    capture("live-brief-body");
                    check(!hasText("搜索到 30 个网页"), "brief body collapse");
                }
                if (mode == 2) {
                    runOnMainSync(() -> {
                        try {
                            liveChat.partial = live(true);
                            a.messages.stream(liveChat.partial);
                        } catch (Exception e) {
                            throw new RuntimeException(e);
                        }
                    });
                    capture("live-normal-body");
                    check(hasText("搜索到 30 个网页"), "normal body stays open");
                    check(hasText("已思考（用时 5 秒）"), "normal body timer");
                    clickHeader("已思考（用时 5 秒）");
                    Thread.sleep(200);
                    check(
                            liveChat.job != null && liveChat.job.cotManual && !liveChat.job.cotOpen,
                            "live manual flag");
                    check(!hasText("搜索到 30 个网页"), "live manual close");
                    final Chat manualChat = liveChat;
                    runOnMainSync(() -> {
                        try {
                            JSONObject partial = live(true);
                            partial.put("cotManual", true).put("cotOpen", false);
                            manualChat.partial = partial;
                            a.messages.stream(manualChat.partial);
                        } catch (Exception e) {
                            throw new RuntimeException(e);
                        }
                    });
                    capture("live-manual-closed");
                    check(!hasText("搜索到 30 个网页"), "normal manual stays closed");
                }
            }

            // 流式中新增事件、计数变化和时间变化都要即时刷新。
            Chat dynamic = new Chat();
            dynamic.rows.add(obj("role", "user", "text", "测试流式事件。"));
            runOnMainSync(() -> {
                try {
                    dynamic.job = new DeepSeek(a.store);
                    dynamic.partial = obj(
                            "role", "assistant", "text", "", "think", "第一段。",
                            "cotSteps", new JSONArray().put(obj("kind", "think", "text", "第一段。")),
                            "thinkSeconds", 2, "cotOpen", false, "cotManual", false);
                    setup(dynamic, 1);
                    a.messages.stream(dynamic.partial);
                } catch (Exception e) {
                    throw new RuntimeException(e);
                }
            });
            check(hasText("深度思考中（2 秒）"), "timer update initial");
            runOnMainSync(() -> {
                try {
                    dynamic.partial.put("think", "第一段。\n\n第二段。").put("thinkSeconds", 3);
                    dynamic.partial.put(
                            "cotSteps",
                            new JSONArray()
                                    .put(obj("kind", "think", "text", "第一段。\n\n第二段。"))
                                    .put(obj("kind", "search", "count", 2))
                                    .put(obj("kind", "browse", "count", 0)));
                    a.messages.stream(dynamic.partial);
                } catch (Exception e) {
                    throw new RuntimeException(e);
                }
            });
            Thread.sleep(180);
            check(hasText("深度思考中（3 秒）"), "timer update");
            check(hasText("搜索到 2 个网页"), "live search row");
            check(hasText("网页正文未能读取，仅用搜索摘要"), "live zero fallback");
            capture("live-events");
            runOnMainSync(() -> {
                try {
                    ((JSONObject) dynamic.partial.getJSONArray("cotSteps").get(1)).put("count", 5);
                    a.messages.stream(dynamic.partial);
                } catch (Exception e) {
                    throw new RuntimeException(e);
                }
            });
            Thread.sleep(180);
            check(hasText("搜索到 5 个网页"), "live count update");

            // 简模式的长 CoT 在 216dp 内滚动。
            StringBuilder longThink = new StringBuilder();
            for (int i = 0; i < 40; i++)
                longThink.append("第").append(i + 1).append("段：用于测试长思考区域。\n\n");
            String longText = longThink.toString();
            Chat longChat = new Chat();
            longChat.rows.add(obj("role", "user", "text", "测试长思考。"));
            runOnMainSync(() -> {
                try {
                    longChat.job = new DeepSeek(a.store);
                    longChat.partial = obj(
                            "role", "assistant", "text", "", "think", longText,
                            "cotSteps", new JSONArray().put(obj("kind", "think", "text", longText)),
                            "thinkSeconds", 7, "cotOpen", false, "cotManual", false);
                    setup(longChat, 1);
                    a.messages.stream(longChat.partial);
                } catch (Exception e) {
                    throw new RuntimeException(e);
                }
            });
            capture("live-long");
            final int[] scrollHeight = {-1};
            runOnMainSync(() -> {
                View v = viewByClass(a.getWindow().getDecorView(), "CotScrollView");
                scrollHeight[0] = v == null ? -1 : v.getHeight();
            });
            check(
                    scrollHeight[0] > 0 && scrollHeight[0] <= a.dp(216),
                    "long CoT scroll height");

            // 停止生成时，思考中的 CoT 不应消失。
            Chat stopped = new Chat();
            stopped.rows.add(obj("role", "user", "text", "测试停止。"));
            runOnMainSync(() -> {
                try {
                    stopped.job = sampleJob(null);
                    stopped.partial = stopped.job.snapshot();
                    setup(stopped, 1);
                    a.messages.stream(stopped.partial);
                    a.stop(stopped);
                } catch (Exception e) {
                    throw new RuntimeException(e);
                }
            });
            flushStore();
            check(stopped.rows.size() == 2, "stop keeps CoT");
            check(
                    stopped.rows.get(1).optJSONArray("cotSteps") != null
                            && stopped.rows.get(1).optJSONArray("cotSteps").length() > 0,
                    "stop CoT steps");

            // 外观组合：深色、现代、玻璃、大字号、横屏。
            runOnMainSync(() -> setup(reloaded, 1, 2, false, false, true, 1f));
            capture("done-dark");
            final int[] darkColor = {0};
            runOnMainSync(() -> {
                TextView t = textView(a.getWindow().getDecorView(), "已思考（用时 11 秒）");
                darkColor[0] = t == null ? 0 : t.getCurrentTextColor();
            });
            check(darkColor[0] == 0xff9ba0a6, "dark header color");
            runOnMainSync(() -> setup(reloaded, 1, 1, true, false, true, 1f));
            capture("done-modern");
            runOnMainSync(() -> setup(reloaded, 1, 1, true, true, true, 1f));
            capture("done-glass");
            runOnMainSync(() -> setup(reloaded, 1, 1, false, false, false, 1.3f));
            capture("done-large");
            check(a.textScale() > 1.29f, "large font");
            runOnMainSync(() -> a.setRequestedOrientation(
                    android.content.pm.ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE));
            Thread.sleep(900);
            runOnMainSync(() -> setup(reloaded, 1, 1, false, false, true, 1f));
            capture("done-landscape");
            runOnMainSync(() -> a.setRequestedOrientation(
                    android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT));
            Thread.sleep(700);

            // 真鸿蒙导出的 ZIP（没有 Android 私有字段）也能恢复 ordered steps / search labels。
            File fixture = new File(a.getCacheDir(), "harmony-export-20261218.zip");
            try (InputStream in =
                            getContext().getAssets().open("harmony-export-20261218.zip");
                    OutputStream out = new FileOutputStream(fixture)) {
                DeepSeek.copy(in, out, 4L << 20);
            }
            Backup backup = new Backup(a);
            check(backup.read(Uri.fromFile(fixture), false) > 0, "harmony archive import");
            Thread.sleep(400);
            waitForIdleSync();
            Chat harmonyChat = null;
            for (Chat c : a.chats)
                if (c.title != null && c.title.contains("Messages API网页搜索工具名")) {
                    harmonyChat = c;
                    break;
                }
            check(harmonyChat != null, "harmony archive chat");
            List<JSONObject> harmonyRows = a.store.rows(harmonyChat.id);
            JSONObject harmonyAssistant = null;
            for (JSONObject row : harmonyRows)
                if ("assistant".equals(row.optString("role"))) harmonyAssistant = row;
            check(harmonyAssistant != null, "harmony archive assistant");
            JSONArray harmonySteps = harmonyAssistant.optJSONArray("cotSteps");
            check(
                    harmonySteps != null
                            && harmonySteps.length() >= 2
                            && "think".equals(harmonySteps.getJSONObject(0).optString("kind"))
                            && "search".equals(harmonySteps.getJSONObject(1).optString("kind")),
                    "harmony archive step order");
            check(harmonySteps.getJSONObject(1).optInt("count") == 14, "harmony archive search count");
            check(
                    harmonyAssistant.optJSONArray("sources") != null
                            && harmonyAssistant.optJSONArray("sources").length() == 14,
                    "harmony archive sources");
            harmonyChat.rows.addAll(harmonyRows);
            final Chat importedChat = harmonyChat;
            runOnMainSync(() -> setup(importedChat, 1));
            check(hasText("已深度思考"), "harmony archive header");
            clickHeader("已深度思考");
            Thread.sleep(250);
            capture("harmony-import");
            check(hasText("搜索到 14 个网页"), "harmony archive search row");

            result.putString("measure", log.toString());
        } catch (Throwable e) {
            result.putString("failure", log + android.util.Log.getStackTraceString(e));
        } finally {
            finish(result.containsKey("failure") ? 0 : -1, result);
        }
    }
}
