package com.dseasy.app;

import static com.dseasy.app.Store.*;

import android.os.SystemClock;
import android.util.Base64;

import org.json.*;

import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.*;
import java.util.function.Consumer;

// One instance per generation, including cancellation, search sources and usage.
final class DeepSeek {
    final String base, token;
    final File dir;
    volatile HttpURLConnection active;
    volatile boolean cancelled;
    final StringBuilder answer = new StringBuilder(), thinking = new StringBuilder();
    final LinkedHashMap<String, JSONObject> sources = new LinkedHashMap<>();
    // 引用角标只在展示层出现：citations_delta 先攒着，等 text 块 stop 时插到块尾（含尾空白之前）。
    private boolean textBlockOpen;
    private int textBlockIndex = -1;
    private final LinkedHashSet<Integer> pendingCites = new LinkedHashSet<>();
    private final StringBuilder pendingTextTail = new StringBuilder();
    String title = "", status = "";
    final ArrayList<JSONObject> events = new ArrayList<>();
    // 有序 CoT 步骤，字段语义对齐鸿蒙 CotStep（kind=think/search/browse）。
    final ArrayList<JSONObject> cotSteps = new ArrayList<>();
    final long thinkStartedAt = SystemClock.elapsedRealtime();
    boolean finished, cotOpen, cotManual;
    int pages;

    void appendThinking(String chunk) {
        if (chunk == null || chunk.isEmpty()) return;
        thinking.append(chunk);
        JSONObject last = cotSteps.isEmpty() ? null : cotSteps.get(cotSteps.size() - 1);
        if (last != null && "think".equals(last.optString("kind"))) {
            cotSteps.set(cotSteps.size() - 1, obj("kind", "think", "text", last.optString("text") + chunk));
        } else {
            cotSteps.add(obj("kind", "think", "text", chunk));
        }
    }

    int thinkSeconds() {
        long elapsed = SystemClock.elapsedRealtime() - thinkStartedAt;
        if (finished && thinking.length() > 0)
            return Math.max(1, Math.round(elapsed / 1000f));
        return (int) Math.max(0, elapsed / 1000);
    }

    void finish() {
        finished = true;
    }

    void eventAt(String type, int count) {
        int last = events.size() - 1;
        JSONObject step = obj("type", type, "count", count, "offset", thinking.length());
        if (last >= 0
                && events.get(last).optString("type").equals(type)
                && events.get(last).optInt("offset") == thinking.length()) events.set(last, step);
        else events.add(step);
        int previous = -1;
        for (int i = cotSteps.size() - 1; i >= 0; i--) {
            JSONObject candidate = cotSteps.get(i);
            if ("think".equals(candidate.optString("kind"))) continue;
            previous = i;
            break;
        }
        if (previous >= 0 && type.equals(cotSteps.get(previous).optString("kind"))) {
            cotSteps.set(previous, obj("kind", type, "count", count));
        } else {
            cotSteps.add(obj("kind", type, "count", count));
        }
    }

    long usage, last, hit, miss, output;
    // A server file ID is valid only for its original endpoint and credential.
    final Store store;
    final Set<String> usedFiles = new HashSet<>();
    boolean fallback;

    static class Expired extends IOException {}

    void generate(
            List<JSONObject> rows,
            String prompt,
            boolean think,
            boolean web,
            Consumer<JSONObject> update)
            throws Exception {
        try {
            stream(request(rows, prompt, think, web), update);
        } catch (Expired expired) {
            if (cancelled || answer.length() != 0 || usedFiles.isEmpty()) throw expired;
            var editor = store.prefs.edit();
            for (String key : usedFiles) editor.remove(key);
            editor.apply();
            fallback = true;
            stream(request(rows, prompt, think, web), update);
        }
    }

    String uploadOnce(File f, String name, String mime) throws Exception {
        byte[] identity =
                java.security.MessageDigest.getInstance("SHA-256")
                        .digest((base + "\n" + token).getBytes(StandardCharsets.UTF_8));
        String k = "file." + Base64.encodeToString(identity, Base64.NO_WRAP) + f.getName();
        usedFiles.add(k);
        String cached = store.prefs.getString(k, null);
        if (cached != null) return cached;
        String value = upload(f, name, mime, false).getString("id");
        store.prefs.edit().putString(k, value).apply();
        return value;
    }

    DeepSeek(Store db) {
        store = db;
        base = db.prefs.getString("base", BASE);
        token = db.token;
        dir = new File(db.context.getFilesDir(), "media");
    }

    void cancel() {
        cancelled = true;
        HttpURLConnection conn = active;
        if (conn != null) new Thread(conn::disconnect).start();
    }

    HttpURLConnection post(String path, String type, boolean messages) throws Exception {
        if (cancelled) throw new InterruptedIOException();
        if (token.isEmpty()) throw new IOException("请先配置 API 密钥");
        HttpURLConnection c = store.connect(new URL(base + path));
        active = c;
        c.setInstanceFollowRedirects(false);
        c.setConnectTimeout(20000);
        c.setReadTimeout(180000);
        c.setRequestMethod("POST");
        c.setDoOutput(true);
        c.setRequestProperty("Content-Type", type);
        if (messages) {
            c.setRequestProperty("x-api-key", token);
            c.setRequestProperty("anthropic-beta", "files-api-2025-04-14");
            c.setRequestProperty("anthropic-version", "2023-06-01");
        } else c.setRequestProperty("Authorization", "Bearer " + token);
        return c;
    }

    InputStream response(HttpURLConnection c) throws IOException {
        int n = c.getResponseCode();
        if (n == 400) {
            try (InputStream in = c.getErrorStream()) {
                String detail = in == null ? "" : read(in, 65536);
                if (detail.contains("file_ids do not exist")
                        || detail.contains("not created under your account")) throw new Expired();
            }
        }
        if (n / 100 != 2)
            throw new IOException(
                    switch (n) {
                        case 401, 403 -> "请检查 API 密钥或接口权限";
                        case 402 -> "账户余额不足";
                        case 429 -> "请求过于频繁，稍后再试";
                        default -> "接口返回错误 " + n;
                    });
        return c.getInputStream();
    }

    JSONObject upload(File f, String name, String mime, boolean speech) throws Exception {
        String boundary = "DSEasy" + UUID.randomUUID();
        HttpURLConnection c =
                post(
                        speech ? "/v1/tools/asr" : "/anthropic/v1/files",
                        "multipart/form-data; boundary=" + boundary,
                        !speech);
        byte[] h =
                ("--"
                                + boundary
                                + "\r\nContent-Disposition: form-data; name=\"file\"; filename=\""
                                + name.replaceAll("[^a-zA-Z0-9._-]", "_")
                                + "\"\r\nContent-Type: "
                                + mime
                                + "\r\n\r\n")
                        .getBytes(StandardCharsets.UTF_8);
        byte[] end = ("\r\n--" + boundary + "--\r\n").getBytes(StandardCharsets.UTF_8);
        c.setFixedLengthStreamingMode(h.length + f.length() + end.length);
        try {
            try (OutputStream out = c.getOutputStream();
                    InputStream in = new FileInputStream(f)) {
                out.write(h);
                copy(in, out, 32L << 20);
                out.write(end);
            }
            try (InputStream in = response(c)) {
                return new JSONObject(read(in, 2 << 20));
            }
        } finally {
            c.disconnect();
        }
    }

    static long copy(InputStream in, OutputStream out, long max) throws IOException {
        byte[] b = new byte[32768];
        long total = 0;
        for (int n; (n = in.read(b)) != -1; ) {
            if ((total += n) > max) throw new IOException("文件超出大小限制");
            out.write(b, 0, n);
        }
        return total;
    }

    static String read(InputStream in, int max) throws IOException {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        copy(in, b, max);
        return b.toString("UTF-8");
    }

    Object content(JSONObject m, boolean messages) throws Exception {
        String text = m.optString("text");
        if ("assistant".equals(m.optString("role"))) text = Citations.strip(text);
        JSONArray files = m.optJSONArray("files"), quotes = m.optJSONArray("quotes");
        if (quotes != null)
            for (int i = quotes.length() - 1; i >= 0; i--)
                text = "> " + quotes.getString(i).replace("\n", "\n> ") + "\n\n" + text;
        if (files == null || files.length() == 0) return text;
        JSONArray parts = new JSONArray();
        for (int i = 0; i < files.length(); i++) {
            JSONObject a = files.getJSONObject(i);
            String name = a.getString("name"), mime = a.getString("mime");
            File f = new File(dir, a.getString("file"));
            if (!f.isFile() || !f.getCanonicalFile().getParentFile().equals(dir.getCanonicalFile()))
                throw new IOException("附件不可用");
            if (mime.startsWith("image/")) {
                if (messages && !fallback)
                    try {
                        String id = uploadOnce(f, name, mime);
                        parts.put(
                                obj("type", "image", "source", obj("type", "file", "file_id", id)));
                        continue;
                    } catch (IOException e) {
                        if (cancelled) throw e;
                    }
                ByteArrayOutputStream b = new ByteArrayOutputStream();
                try (InputStream in = new FileInputStream(f)) {
                    copy(in, b, 12 << 20);
                }
                String data = Base64.encodeToString(b.toByteArray(), Base64.NO_WRAP);
                parts.put(
                        messages
                                ? obj(
                                        "type",
                                        "image",
                                        "source",
                                        obj("type", "base64", "media_type", mime, "data", data))
                                : obj(
                                        "type",
                                        "image_url",
                                        "image_url",
                                        obj("url", "data:" + mime + ";base64," + data)));
            } else if (isText(a)) {
                try (InputStream in = new FileInputStream(f)) {
                    text += "\n\n【" + name + "】\n" + read(in, 512 << 10);
                }
            } else {
                String id = uploadOnce(f, name, mime);
                parts.put(obj("type", "document", "source", obj("type", "file", "file_id", id)));
            }
        }
        if (!text.isEmpty()) parts.put(obj("type", "text", "text", text));
        return parts;
    }

    static boolean isText(JSONObject a) {
        return a.optString("mime").startsWith("text/")
                || a.optString("name")
                        .matches(
                                "(?i).*\\.(txt|md|json|csv|xml|py|c|cpp|ts|js|java|kt|html|log|yml|yaml)$");
    }

    JSONObject request(List<JSONObject> rows, String prompt, boolean think, boolean search)
            throws Exception {
        boolean messages = search;
        for (JSONObject row : rows) {
            JSONArray files = row.optJSONArray("files");
            if (files != null)
                for (int i = 0; i < files.length(); i++) {
                    JSONObject a = files.getJSONObject(i);
                    if (!isText(a)) messages = true;
                }
        }
        String reminder =
                new SimpleDateFormat("yyyy-MM-dd,EEEE", Locale.CHINA).format(new Date())
                        + ",中国,Web,中文";
        JSONArray history = new JSONArray();
        JSONObject body =
                obj(
                        "model",
                        "deepseek-flash",
                        "stream",
                        true,
                        "messages",
                        history,
                        "thinking",
                        obj("type", think ? "enabled" : "disabled"));
        if (messages) {
            JSONArray tools = new JSONArray();
            for (String t :
                    search
                            ? new String[] {"deepseek_read_url", "deepseek_web_search"}
                            : new String[] {"deepseek_read_url"})
                tools.put(obj("type", t, "name", t));
            body.put("system", prompt)
                    .put("tools", tools)
                    .put("safety_check", obj("level", "high"));
            if (rows.size() == 1) body.put("title", obj("enabled", true));
        } else {
            history.put(obj("role", "system", "content", prompt + "\n" + reminder));
            body.put("stream_options", obj("include_usage", true));
            if (think) body.put("reasoning_effort", "high");
        }
        for (int i = 0; i < rows.size(); i++) {
            JSONObject m = rows.get(i);
            if (m.optBoolean("error")) continue;
            if (messages && i == rows.size() - 1)
                history.put(obj("role", "latest_reminder", "content", reminder));
            history.put(obj("role", m.getString("role"), "content", content(m, messages)));
        }
        return body;
    }

    private int sourceNumber(String url) {
        int n = 1;
        for (String key : sources.keySet()) {
            if (key.equals(url)) return n;
            n++;
        }
        return 0;
    }

    private void addCitation(JSONObject citation, int blockIndex) {
        if (citation == null) return;
        String url = citation.optString("url");
        if (!url.startsWith("http")) return;
        sources.putIfAbsent(url, citation);
        int n = sourceNumber(url);
        if (n > 0 && textBlockOpen
                && (blockIndex < 0 || textBlockIndex < 0 || blockIndex == textBlockIndex))
            pendingCites.add(n);
    }

    private void beginTextBlock(int index, JSONObject block) {
        textBlockOpen = true;
        textBlockIndex = index;
        pendingCites.clear();
        pendingTextTail.setLength(0);
        JSONArray citations = block == null ? null : block.optJSONArray("citations");
        if (citations != null)
            for (int i = 0; i < citations.length(); i++)
                addCitation(citations.optJSONObject(i), index);
    }

    private void emitText(String text) {
        if (text == null || text.isEmpty()) return;
        int end = text.length();
        while (end > 0) {
            char c = text.charAt(end - 1);
            if (c == ' ' || c == '\t' || c == '\n' || c == '\r') end--;
            else break;
        }
        if (end > 0) {
            if (pendingTextTail.length() > 0) {
                answer.append(pendingTextTail);
                pendingTextTail.setLength(0);
            }
            answer.append(text, 0, end);
        }
        pendingTextTail.append(text, end, text.length());
    }

    private void flushTextBlock() {
        if (!textBlockOpen) return;
        for (int n : pendingCites)
            answer.append("[citation:").append(n).append(']');
        answer.append(pendingTextTail);
        pendingCites.clear();
        pendingTextTail.setLength(0);
        textBlockOpen = false;
        textBlockIndex = -1;
    }

    void parse(JSONObject o) throws Exception {
        if (o.has("error")) throw new IOException("生成中断，请检查接口配置");
        String eventType = o.optString("type");
        int eventIndex = o.optInt("index", -1);
        JSONArray choices = o.optJSONArray("choices");
        if (choices != null && choices.length() > 0) {
            JSONObject d = choices.getJSONObject(0).optJSONObject("delta");
            if (d != null) {
                if (!d.isNull("content")) answer.append(d.optString("content"));
                if (!d.isNull("reasoning_content"))
                    appendThinking(d.optString("reasoning_content"));
            }
        }
        JSONObject d = o.optJSONObject("delta"), b = o.optJSONObject("content_block");
        if (d != null) {
            String deltaText = d.optString("text");
            if (!deltaText.isEmpty()) emitText(deltaText);
            appendThinking(d.optString("thinking"));
            if (!d.isNull("title")) title = d.optString("title");
            addCitation(d.optJSONObject("citation"), eventIndex);
        }
        if (b != null) {
            if ("content_block_start".equals(eventType)) {
                flushTextBlock();
                if ("text".equals(b.optString("type"))) beginTextBlock(eventIndex, b);
            }
            switch (b.optString("type")) {
                case "text" -> emitText(b.optString("text"));
                case "thinking" -> appendThinking(b.optString("thinking"));
                case "server_tool_use" -> status = "正在检索网页…";
                case "web_fetch_tool_result" -> {
                    status = "已阅读 " + (++pages) + " 个页面";
                    eventAt("browse", pages);
                }
                case "web_search_tool_result" -> {
                    int before = sources.size();
                    JSONArray items = b.optJSONArray("content");
                    if (items != null)
                        for (int j = 0; j < items.length(); j++) {
                            JSONObject s = items.getJSONObject(j);
                            if (s.optString("url").startsWith("https://"))
                                sources.put(s.getString("url"), s);
                        }
                    status = "已找到 " + sources.size() + " 个网页";
                    if (sources.size() > before) eventAt("search", sources.size());
                }
            }
        }
        if ("content_block_stop".equals(eventType) && textBlockOpen
                && (eventIndex < 0 || textBlockIndex < 0 || eventIndex == textBlockIndex))
            flushTextBlock();
        JSONObject u = o.optJSONObject("usage");
        if (u == null && o.optJSONObject("message") != null)
            u = o.getJSONObject("message").optJSONObject("usage");
        if (u != null) {
            hit =
                    Math.max(
                            hit,
                            u.optLong(
                                    "prompt_cache_hit_tokens",
                                    u.optLong("cache_read_input_tokens")));
            miss =
                    Math.max(
                            miss,
                            u.optLong(
                                    "prompt_cache_miss_tokens",
                                    u.has("prompt_tokens")
                                            ? u.optLong("prompt_tokens") - hit
                                            : u.optLong("input_tokens")
                                                    + u.optLong("cache_creation_input_tokens")));
            output = Math.max(output, u.optLong("completion_tokens", u.optLong("output_tokens")));
            usage = Math.max(usage, Math.max(u.optLong("total_tokens"), hit + miss + output));
        }
    }

    JSONObject snapshot() {
        return obj(
                "role",
                "assistant",
                "text",
                answer.toString(),
                "think",
                thinking.toString(),
                "sources",
                new JSONArray(sources.values()),
                "steps",
                new JSONArray(events),
                "cotSteps",
                new JSONArray(cotSteps),
                "thinkSeconds",
                thinkSeconds(),
                "cotOpen",
                cotOpen,
                "cotManual",
                cotManual,
                "status",
                status,
                "usage",
                usage,
                "hit",
                hit,
                "miss",
                miss,
                "out",
                output,
                "time",
                System.currentTimeMillis());
    }

    boolean event(String line) throws Exception {
        if (!line.startsWith("data:")) return false;
        String data = line.substring(5).trim();
        if (data.equals("[DONE]")) return true;
        if (!data.isEmpty())
            try {
                parse(new JSONObject(data));
            } catch (JSONException malformed) {
                /* Skip only this SSE frame. */
            }
        return false;
    }

    void stream(JSONObject body, Consumer<JSONObject> update) throws Exception {
        textBlockOpen = false;
        textBlockIndex = -1;
        pendingCites.clear();
        pendingTextTail.setLength(0);
        boolean msg = body.has("tools");
        HttpURLConnection c =
                post(msg ? "/anthropic/v1/messages" : "/chat/completions", "application/json", msg);
        c.setRequestProperty("Accept", "text/event-stream");
        try {
            byte[] payload = body.toString().getBytes(StandardCharsets.UTF_8);
            c.setFixedLengthStreamingMode(payload.length);
            try (OutputStream out = c.getOutputStream()) {
                out.write(payload);
            }
            try (BufferedReader in =
                    new BufferedReader(
                            new InputStreamReader(response(c), StandardCharsets.UTF_8))) {
                String line;
                while (!cancelled && (line = in.readLine()) != null) {
                    if (event(line)) break;
                    if (SystemClock.elapsedRealtime() - last >= 64) {
                        update.accept(snapshot());
                        last = SystemClock.elapsedRealtime();
                    }
                }
            }
            flushTextBlock();
            if (answer.length() == 0 && !cancelled) throw new IOException("未收到回答，请重试");
        } finally {
            c.disconnect();
            active = null;
        }
    }
}
