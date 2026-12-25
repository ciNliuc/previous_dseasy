package com.dseasy.app;

import static android.view.Gravity.*;

import static com.dseasy.app.Store.*;
import static com.dseasy.app.Ui.*;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.net.Uri;
import android.os.*;
import android.text.*;
import android.view.*;
import android.widget.*;

import org.json.*;

import java.io.*;
import java.util.*;

// Android-only checks use an empty emulator profile. No microphone or external endpoint is used.
public class ParityCheck extends Instrumentation {
    MainActivity a;
    final Bundle result = new Bundle();
    StringBuilder checks = new StringBuilder();

    private void check(boolean ok, String label) {
        if (!ok) throw new AssertionError(label);
        checks.append(label).append('\n');
    }

    @Override
    public void onCreate(Bundle args) {
        start();
    }

    void screen(String label) throws Exception {
        waitForIdleSync();
        Thread.sleep(610);
        Bitmap b = getUiAutomation().takeScreenshot();
        try (OutputStream out = new FileOutputStream(new File(a.getCacheDir(), label + ".png"))) {
            b.compress(Bitmap.CompressFormat.PNG, 95, out);
        }
        b.recycle();
    }

    // A deterministic transport exercises the actual SSE reader without using a real credential.
    static final class LocalStore extends Store {
        final java.util.concurrent.CountDownLatch gate = new java.util.concurrent.CountDownLatch(1);

        LocalStore(Context c) {
            super(c, "parity.db", "parity");
            token = "fixture";
        }

        @Override
        java.net.HttpURLConnection connect(java.net.URL u) {
            return new java.net.HttpURLConnection(u) {
                ByteArrayOutputStream data = new ByteArrayOutputStream();

                public void connect() {}

                public boolean usingProxy() {
                    return false;
                }

                public void disconnect() {}

                public OutputStream getOutputStream() {
                    return data;
                }

                public int getResponseCode() {
                    return 200;
                }

                public InputStream getInputStream() throws IOException {
                    try {
                        gate.await(5, java.util.concurrent.TimeUnit.SECONDS);
                    } catch (InterruptedException e) {
                        throw new IOException();
                    }
                    String reply =
                            "data: invalid\n\ndata: "
                                    + obj(
                                            "choices",
                                            new JSONArray()
                                                    .put(obj("delta", obj("content", "示例回答"))))
                                    + "\n\ndata: [DONE]\n\n";
                    return new ByteArrayInputStream(reply.getBytes("UTF-8"));
                }
            };
        }
    }

    void tasks() throws Exception {
        Store original = a.store;
        LocalStore local = new LocalStore(a);
        Chat first = new Chat(), second = new Chat();
        first.locked = second.locked = true;
        try {
            local.setApi(Store.BASE, "fixture");
            local.token = "";
            local.unlock();
            check(
                    local.token.equals("fixture")
                            && !local.prefs.getString("key", "").contains("fixture"),
                    "keystore roundtrip");
            runOnMainSync(
                    () -> {
                        a.store = local;
                        a.pref = local.prefs;
                        a.open(first);
                        a.composer.input.setText("first");
                        a.send();
                        a.composer.input.setText("queued");
                        a.send();
                        a.open(second);
                        a.composer.input.setText("second");
                        a.send();
                    });
            check(
                    first.running() && second.running() && first.queue.size() == 1,
                    "parallel sessions and queued send");
            runOnMainSync(() -> a.stop(second));
            local.gate.countDown();
            for (int i = 0; i < 60 && first.running(); i++) {
                Thread.sleep(100);
                waitForIdleSync();
            }
            check(!second.running() && second.rows.size() == 1, "stop only current generation");
            check(
                    first.unread
                            && first.rows.size() == 4
                            && first.rows.get(3).optString("text").equals("示例回答"),
                    "queue drain and unread");
            runOnMainSync(
                    () -> {
                        a.open(first);
                        a.redo(3, null);
                    });
            for (int i = 0; i < 40 && first.running(); i++) {
                Thread.sleep(100);
                waitForIdleSync();
            }
            check(first.rows.get(3).getJSONArray("branches").length() == 1, "regeneration branch");
            runOnMainSync(
                    () -> {
                        a.branch(3, -1);
                        a.archive(first, true);
                    });
            check(first.deleted > 0, "archive");
            runOnMainSync(() -> a.archive(first, false));
            check(first.deleted == 0, "restore");
        } finally {
            local.gate.countDown();
            runOnMainSync(
                    () -> {
                        a.stop(first);
                        a.stop(second);
                        a.chats.remove(first);
                        a.chats.remove(second);
                        a.store = original;
                        a.pref = original.prefs;
                        a.open(new Chat());
                    });
            local.disk.submit(() -> {}).get();
            local.disk.shutdown();
            local.close();
            a.deleteDatabase("parity.db");
            a.deleteSharedPreferences("parity");
        }
    }

    @Override
    public void onStart() {
        String last = null;
        boolean modern = false, glass = false, suggest = false;
        int theme = 0;
        try {
            a =
                    (MainActivity)
                            startActivitySync(
                                    new Intent(getTargetContext(), MainActivity.class)
                                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            for (int i = 0; i < 50 && !a.ready; i++) Thread.sleep(100);
            check(a.ready, "launch");
            last = a.pref.getString("last", "");
            modern = a.modern;
            glass = a.glass;
            theme = a.pref.getInt("theme", 0);
            suggest = a.pref.getBoolean("suggest", false);
            runOnMainSync(
                    () -> {
                        a.pref.edit()
                                .putBoolean("modern", false)
                                .putBoolean("glass", false)
                                .putBoolean("suggest", false)
                                .putInt("theme", 1)
                                .apply();
                        a.build();
                    });
            try (var f = a.getAssets().open("render.html")) {
                check(f.available() > 100, "local assets");
            }
            Chat c = new Chat();
            c.title = "测试 · 行程规划";
            JSONObject user = obj("role", "user", "text", "周末想去杭州，帮我安排一天。");
            DeepSeek stream = new DeepSeek(a.store);
            JSONObject body =
                    stream.request(Collections.singletonList(user), "system", true, false);
            check(
                    body.getString("reasoning_effort").equals("high") && body.getBoolean("stream"),
                    "chat parameters");
            body = stream.request(Collections.singletonList(user), "system", false, true);
            check(
                    body.getJSONArray("tools").length() == 2
                            && body.getJSONArray("messages")
                                    .getJSONObject(0)
                                    .getString("role")
                                    .equals("latest_reminder"),
                    "search parameters");
            stream.event("data: invalid");
            stream.event(
                    "data: "
                            + obj(
                                    "choices",
                                    new JSONArray()
                                            .put(
                                                    obj(
                                                            "delta",
                                                            obj(
                                                                    "reasoning_content",
                                                                    "比较路线。",
                                                                    "content",
                                                                    "建议从西湖出发。")))));
            stream.event(
                    "data: "
                            + obj(
                                    "delta",
                                    obj(
                                            "type",
                                            "citations_delta",
                                            "citation",
                                            obj("url", "https://example.org", "title", "样例来源"))));
            stream.event(
                    "data: " + obj("usage", obj("cache_read_input_tokens", 12, "input_tokens", 8)));
            stream.event(
                    "data: "
                            + obj(
                                    "delta",
                                    obj("title", "杭州一日游"),
                                    "usage",
                                    obj("output_tokens", 4)));
            check(
                    stream.event("data: [DONE]")
                            && stream.answer.length() > 0
                            && stream.sources.size() == 1
                            && stream.usage == 24
                            && stream.title.equals("杭州一日游"),
                    "SSE + sources + usage");
            c.rows.add(user);
            JSONObject assistant = stream.snapshot();
            assistant.put(
                    "text",
                    "## 杭州一日游\n\n"
                        + "早上沿着**西湖**散步，下午去看茶园。\n\n"
                        + "| 时段 | 地点 |\n"
                        + "|---|---|\n"
                        + "| 上午 | 苏堤 |\n"
                        + "| 下午 | 龙井 |\n\n"
                        + "带上水和轻便的鞋，预留半小时返程。");
            assistant.put("thinkSeconds", 3).put("cotOpen", true).put("cotManual", true);
            JSONArray snapshotSteps = assistant.optJSONArray("cotSteps");
            check(snapshotSteps != null && snapshotSteps.length() > 0, "CoT steps recorded");
            c.rows.add(assistant);
            a.store.write(meta(c), 0, c.rows);
            check(a.store.rows(c.id).size() == 2, "SQLite roundtrip");
            File zip = new File(a.getCacheDir(), "check.zip");
            Backup backup = new Backup(a);
            backup.selected = Collections.singletonList(c);
            check(
                    backup.write(Uri.fromFile(zip)) == 1 && backup.read(Uri.fromFile(zip), false) == 1,
                    "v3 export and import");
            zip.delete();
            waitForIdleSync();
            Chat clone = a.chats.get(a.chats.size() - 1);
            check(
                    clone.title.equals(c.title)
                            && a.store
                                    .rows(clone.id)
                                    .get(1)
                                    .getString("text")
                                    .equals(assistant.getString("text")),
                    "v3 message integrity");
            JSONObject v3Message = a.store.rows(clone.id).get(1);
            check(
                    v3Message.optJSONArray("cotSteps") != null
                            && v3Message.optJSONArray("cotSteps").length() == snapshotSteps.length()
                            && v3Message.optInt("thinkSeconds") == 3
                            && v3Message.optBoolean("cotOpen")
                            && v3Message.optBoolean("cotManual"),
                    "v3 CoT state");
            check(
                    backup.writeJson(Uri.fromFile(zip)) == 1 && backup.read(Uri.fromFile(zip), false) == 1,
                    "JSON archive roundtrip");
            zip.delete();
            waitForIdleSync();
            Chat json = a.chats.get(a.chats.size() - 1);
            check(
                    a.store.rows(json.id).get(0).getString("text").equals(user.getString("text")),
                    "JSON integrity");
            JSONObject jsonMessage = a.store.rows(json.id).get(1);
            check(
                    jsonMessage.optJSONArray("cotSteps") != null
                            && jsonMessage.optJSONArray("cotSteps").length() == snapshotSteps.length()
                            && jsonMessage.optInt("thinkSeconds") == 3
                            && jsonMessage.optBoolean("cotOpen")
                            && jsonMessage.optBoolean("cotManual"),
                    "JSON CoT state");
            byte[] card =
                    obj("data", obj("name", "样例", "description", "只用来测试导入。"))
                            .toString()
                            .getBytes("UTF-8");
            check(
                    Settings.parseCard(new ByteArrayInputStream(card))
                            .optString("name")
                            .equals("样例"),
                    "Tavern JSON");
            ByteArrayOutputStream png = new ByteArrayOutputStream();
            DataOutputStream chunk = new DataOutputStream(png);
            chunk.writeLong(0x89504e470d0a1a0aL);
            byte[] encoded = android.util.Base64.encode(card, 2);
            chunk.writeInt(encoded.length + 5);
            chunk.writeBytes("tEXtccv3\0");
            chunk.write(encoded);
            chunk.writeInt(0);
            check(
                    Settings.parseCard(new ByteArrayInputStream(png.toByteArray()))
                            .optString("name")
                            .equals("样例"),
                    "Tavern PNG");
            runOnMainSync(
                    () -> {
                        a.chats.remove(json);
                        a.chats.remove(clone);
                        a.open(c);
                    });
            screen("answer");
            runOnMainSync(
                    () -> {
                        a.current.files.add(
                                obj("mime", "text/plain", "file", "fixture", "name", "行程.txt"));
                        a.composer.attachments();
                    });
            check(a.composer.action == 1, "attachment only sends");
            runOnMainSync(
                    () -> {
                        a.current.files.clear();
                        a.composer.attachments();
                        a.composer.toggle();
                    });
            screen("tools");
            check(a.composer.tools, "tools open");
            runOnMainSync(() -> a.composer.close());
            Thread.sleep(500);
            runOnMainSync(
                    () -> {
                        a.pref.edit().putBoolean("modern", true).apply();
                        a.build();
                        a.composer.toggle();
                    });
            screen("menu");
            runOnMainSync(
                    () -> {
                        a.composer.close();
                        a.drawer(true);
                    });
            screen("drawer");
            runOnMainSync(
                    () -> {
                        a.settings.home();
                        a.settings.page("个性化");
                    });
            screen("layout");
            runOnMainSync(
                    () -> {
                        a.settings.page("实验性设置");
                        a.settings.back();
                    });
            check(a.settings.stack.peek().equals("个性化"), "one-level back");
            runOnMainSync(
                    () -> {
                        a.settings.reset();
                        a.pref.edit().putBoolean("glass", true).apply();
                        a.build();
                    });
            screen("glass");
            check(a.glass, "experimental opt in");
            runOnMainSync(() -> a.open(new Chat()));
            a.store.disk.submit(() -> {}).get();
            for (String id : new String[] {c.id, clone.id, json.id}) {
                a.store.getWritableDatabase().delete("messages", "chat=?", new String[] {id});
                a.store.getWritableDatabase().delete("chats", "id=?", new String[] {id});
            }
            runOnMainSync(
                    () -> {
                        a.pref.edit()
                                .putBoolean("modern", true)
                                .putBoolean("glass", false)
                                .putInt("theme", 1)
                                .apply();
                        a.build();
                    });
            screen("home");
            runOnMainSync(
                    () -> {
                        a.media.target = a.current;
                        a.media.camera();
                    });
            Thread.sleep(2300);
            screen("camera");
            runOnMainSync(() -> a.media.toggleOptions(true));
            screen("options");
            runOnMainSync(() -> a.dismiss.run());
            Thread.sleep(500);
            check(!a.media.options && a.media.cameraPanel != null, "camera option back");
            runOnMainSync(() -> a.media.shoot());
            Thread.sleep(2800);
            screen("photo");
            check(
                    a.media.cameraPanel == null
                            && !a.current.files.isEmpty()
                            && a.composer.action == 1,
                    "CameraX capture to draft");
            JSONObject image = a.current.files.get(0);
            runOnMainSync(() -> a.media.viewer(image, true));
            screen("viewer");
            runOnMainSync(
                    () -> {
                        a.closeLayer();
                        a.media.file(image).delete();
                        a.current.files.clear();
                        a.pref.edit().putInt("theme", 2).putBoolean("modern", false).apply();
                        a.build();
                    });
            screen("dark");
            check(a.dark, "night theme");
            Chat large = new Chat();
            large.title = "长会话验证";
            for (int i = 0; i < 1812; i++)
                large.rows.add(
                        obj(
                                "role",
                                i % 2 == 0 ? "user" : "assistant",
                                "text",
                                i + "  题目和解答。\n\n" + (i % 2 == 0 ? "如何计算？" : "将已知量逐步代入，再检查单位。")));
            runOnMainSync(
                    () -> {
                        a.pref.edit().putInt("theme", 1).apply();
                        a.build();
                        a.open(large);
                    });
            Thread.sleep(750);
            check(a.list.getLastVisiblePosition() == 1811, "1812 messages at latest row");
            List<Long> frames = Collections.synchronizedList(new ArrayList<>());
            List<Long> uiFrames = Collections.synchronizedList(new ArrayList<>());
            List<Long> gpu = Collections.synchronizedList(new ArrayList<>());
            Window.OnFrameMetricsAvailableListener sample =
                    (window, m, n) -> {
                        frames.add(m.getMetric(FrameMetrics.TOTAL_DURATION));
                        uiFrames.add(
                                m.getMetric(FrameMetrics.LAYOUT_MEASURE_DURATION)
                                        + m.getMetric(FrameMetrics.DRAW_DURATION)
                                        + m.getMetric(FrameMetrics.ANIMATION_DURATION));
                        if (Build.VERSION.SDK_INT >= 31)
                            gpu.add(m.getMetric(FrameMetrics.GPU_DURATION));
                    };
            runOnMainSync(() -> a.getWindow().addOnFrameMetricsAvailableListener(sample, a.ui));
            for (int i = 0; i < 3; i++) {
                runOnMainSync(() -> a.drawer(true));
                Thread.sleep(550);
                check(a.offset == a.drawerWidth, "drawer opened");
                runOnMainSync(() -> a.drawer(false));
                Thread.sleep(550);
                check(a.offset == 0, "drawer closed");
            }
            runOnMainSync(() -> a.getWindow().removeOnFrameMetricsAvailableListener(sample));
            Collections.sort(frames);
            int n = frames.size();
            check(
                    n > 5,
                    "frames="
                            + n
                            + " p50="
                            + frames.get(n / 2) / 1000000.0
                            + "ms p95="
                            + frames.get(95 * n / 100) / 1000000.0
                            + "ms max="
                            + frames.get(n - 1) / 1000000.0
                            + "ms\n");
            Collections.sort(uiFrames);
            Collections.sort(gpu);
            checks.append(
                    "layout+draw+animation p95="
                            + uiFrames.get(95 * n / 100) / 1000000.0
                            + "ms GPU p95="
                            + (gpu.isEmpty() ? 0 : gpu.get(95 * n / 100) / 1000000.0)
                            + "ms\n");
            tasks();
            result.putString("checks", checks.toString());
        } catch (Throwable error) {
            result.putString(
                    "failure", checks.toString() + android.util.Log.getStackTraceString(error));
        } finally {
            if (a != null && last != null)
                a.pref.edit()
                        .putBoolean("modern", modern)
                        .putBoolean("glass", glass)
                        .putInt("theme", theme)
                        .putBoolean("suggest", suggest)
                        .putString("last", last)
                        .commit();
            finish(result.containsKey("failure") ? 0 : -1, result);
        }
    }
}
