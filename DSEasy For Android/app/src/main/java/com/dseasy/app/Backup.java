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
import java.time.Instant;
import java.util.*;
import java.util.zip.*;

// Exchange the v3 archive format with Harmony. Untrusted paths never become local filenames.
final class Backup {
    final MainActivity a;
    List<Chat> selected;
    volatile boolean cancel;

    Backup(MainActivity a) {
        this.a = a;
    }

    void choose(boolean subset) {
        selected = new ArrayList<>();
        ArrayList<Chat> available = new ArrayList<>();
        for (Chat s : a.chats) if (s.deleted == 0) available.add(s);
        if (available.isEmpty()) {
            a.toast("没有可以导出的会话");
            return;
        }
        if (!subset) {
            selected.addAll(available);
            save();
            return;
        }
        String[] names = available.stream().map(Chat::label).toArray(String[]::new);
        a.dialog()
                .setTitle("选择会话")
                .setMultiChoiceItems(
                        names,
                        null,
                        (d, i, on) -> {
                            if (on) selected.add(available.get(i));
                            else selected.remove(available.get(i));
                        })
                .setPositiveButton("导出", (d, i) -> save())
                .setNegativeButton("取消", null)
                .show();
    }

    void save() {
        if (selected.isEmpty()) {
            a.toast("请选择会话");
            return;
        }
        a.media.launch(
                new Intent(Intent.ACTION_CREATE_DOCUMENT)
                        .setType("application/zip")
                        .putExtra(
                                Intent.EXTRA_TITLE, "DSEasy-" + java.time.LocalDate.now() + ".zip"),
                91);
    }

    void json() {
        selected = new ArrayList<>();
        for (Chat c : a.chats) if (c.deleted == 0) selected.add(c);
        if (selected.isEmpty()) {
            a.toast("没有可以导出的会话");
            return;
        }
        a.media.launch(
                new Intent(Intent.ACTION_CREATE_DOCUMENT)
                        .setType("application/json")
                        .putExtra(Intent.EXTRA_TITLE, "DSEasy.json"),
                94);
    }

    void preview(Uri uri) {
        cancel = false;
        final String name = nameOf(uri);
        a.store.disk.execute(
                () -> {
                    try {
                        int[] st = stat(uri);
                        a.ui.post(() -> a.settings.importConfirm(uri, st, name));
                    } catch (Exception e) {
                        a.ui.post(() -> a.toast("无法读取归档：文件可能已损坏或格式不支持"));
                    }
                });
    }

    String nameOf(Uri uri) {
        try (android.database.Cursor c =
                a.getContentResolver()
                        .query(
                                uri,
                                new String[] {android.provider.OpenableColumns.DISPLAY_NAME},
                                null,
                                null,
                                null)) {
            if (c != null && c.moveToFirst()) {
                String n = c.getString(0);
                if (n != null && !n.isEmpty()) return n;
            }
        } catch (Exception ignored) {
        }
        String last = uri.getLastPathSegment();
        return last == null ? "归档包" : last;
    }

    // 只读统计：会话/提问/回答/附件/字节数。与 read() 同样的格式校验。
    int[] stat(Uri uri) throws Exception {
        File tmp = File.createTempFile("stat", ".zip", a.getCacheDir());
        try {
            try (InputStream in = a.getContentResolver().openInputStream(uri);
                    OutputStream out = new FileOutputStream(tmp)) {
                DeepSeek.copy(in, out, 256L << 20);
            }
            int sessions = 0, questions = 0, answers = 0, attachments = 0;
            boolean zip;
            try (FileInputStream f = new FileInputStream(tmp)) {
                zip = f.read() == 'P' && f.read() == 'K';
            }
            if (!zip) {
                try (InputStream in = new FileInputStream(tmp)) {
                    JSONObject raw = new JSONObject(DeepSeek.read(in, 24 << 20));
                    JSONArray all = raw.getJSONArray("sessions");
                    sessions = all.length();
                    for (int i = 0; i < all.length(); i++) {
                        JSONArray messages = all.getJSONObject(i).getJSONArray("messages");
                        for (int j = 0; j < messages.length(); j++) {
                            String role = messages.getJSONObject(j).getString("role");
                            if (role.equals("user")) questions++;
                            else if (role.equals("assistant")) answers++;
                        }
                    }
                }
            } else
                try (ZipFile z = new ZipFile(tmp)) {
                    try (InputStream manifest = z.getInputStream(z.getEntry("manifest.json"))) {
                        if (new JSONObject(DeepSeek.read(manifest, 65536))
                                        .optInt("export_format_version")
                                != 3) throw new IOException();
                    }
                    try (InputStream idx = z.getInputStream(z.getEntry("chat_session_index.json"))) {
                        sessions = new JSONArray(DeepSeek.read(idx, 4 << 20)).length();
                    }
                    Enumeration<? extends ZipEntry> entries = z.entries();
                    while (entries.hasMoreElements()) {
                        ZipEntry e = entries.nextElement();
                        if (!e.getName().matches("chat_sessions/[^/]+\\.json")) continue;
                        JSONObject raw;
                        try (InputStream in = z.getInputStream(e)) {
                            raw = new JSONObject(DeepSeek.read(in, 24 << 20));
                        }
                        JSONArray rows = raw.getJSONArray("messages");
                        for (int i = 0; i < rows.length(); i++) {
                            JSONObject row = rows.getJSONObject(i);
                            String role = row.getString("role");
                            if ("USER".equals(role)) questions++;
                            else if ("ASSISTANT".equals(role)) answers++;
                            JSONArray parts = row.optJSONArray("fragments");
                            if (parts == null) continue;
                            for (int j = 0; j < parts.length(); j++) {
                                JSONObject block = parts.getJSONObject(j);
                                if (!"FILE".equals(block.optString("type"))) continue;
                                JSONArray files = block.optJSONArray("files");
                                if (files != null) attachments += files.length();
                            }
                        }
                    }
                }
            if (sessions <= 0) throw new IOException();
            return new int[] {
                sessions,
                questions,
                answers,
                attachments,
                (int) Math.min(Integer.MAX_VALUE, tmp.length())
            };
        } finally {
            tmp.delete();
        }
    }

    void run(Uri uri, boolean replace) {
        cancel = false;
        if (replace) for (Chat c : a.chats) a.stop(c);
        AlertDialog dialog =
                a.dialog()
                        .setTitle("导入会话")
                        .setMessage("正在处理…")
                        .setNegativeButton("取消", (d, i) -> cancel = true)
                        .setOnCancelListener(d -> cancel = true)
                        .show();
        a.store.disk.execute(
                () -> {
                    try {
                        int count = read(uri, replace);
                        a.ui.post(
                                () -> {
                                    dialog.dismiss();
                                    a.sidebar();
                                    a.toast(a.tr("已导入 ") + count + a.tr(" 个会话"));
                                });
                    } catch (Exception e) {
                        a.ui.post(
                                () -> {
                                    dialog.dismiss();
                                    a.toast(cancel ? "已取消" : "处理失败，请检查文件和存储空间");
                                });
                    }
                });
    }

    void pick() {
        // 不再按 MIME 过滤，也不强制初始目录：上次这两条限制会让系统标错类型
        // 或放在其他目录的归档直接消失。导入时按文件内容（PK / JSON）校验。
        a.media.launch(
                new Intent(Intent.ACTION_OPEN_DOCUMENT)
                        .setType("*/*")
                        .addCategory(Intent.CATEGORY_OPENABLE),
                92);
    }

    void result(int code, Intent intent) {
        if (intent == null || intent.getData() == null) return;
        Uri uri = intent.getData();
        cancel = false;
        if (code == 92) {
            preview(uri);
            return;
        }
        boolean output = code == 91 || code == 94;
        if (output && (selected == null || selected.isEmpty())) return;
        AlertDialog dialog =
                a.dialog()
                        .setTitle(output ? "导出会话" : "导入会话")
                        .setMessage("正在处理…")
                        .setNegativeButton("取消", (d, i) -> cancel = true)
                        .setOnCancelListener(d -> cancel = true)
                        .show();
        a.store.disk.execute(
                () -> {
                    try {
                        int count = code == 94 ? writeJson(uri) : output ? write(uri) : read(uri, false);
                        a.ui.post(
                                () -> {
                                    dialog.dismiss();
                                    a.sidebar();
                                    a.toast("已" + (output ? "导出" : "导入") + " " + count + " 个会话");
                                });
                    } catch (Exception e) {
                        if (output && cancel)
                            try {
                                android.provider.DocumentsContract.deleteDocument(
                                        a.getContentResolver(), uri);
                            } catch (Exception ignored) {
                            }
                        a.ui.post(
                                () -> {
                                    dialog.dismiss();
                                    a.toast(cancel ? "已取消" : "处理失败，请检查文件和存储空间");
                                });
                    }
                });
    }

    static String iso(long t) {
        return Instant.ofEpochMilli(t).toString();
    }

    static long time(String s) {
        try {
            return Instant.parse(s).toEpochMilli();
        } catch (Exception e) {
            return System.currentTimeMillis();
        }
    }

    static void entry(ZipOutputStream z, String path, byte[] data) throws Exception {
        CRC32 crc = new CRC32();
        crc.update(data);
        ZipEntry e = new ZipEntry(path);
        e.setMethod(ZipEntry.STORED);
        e.setSize(data.length);
        e.setCrc(crc.getValue());
        z.putNextEntry(e);
        z.write(data);
        z.closeEntry();
    }

    static void addSources(JSONArray dest, JSONArray src) {
        for (int i = 0; src != null && i < src.length(); i++) {
            Object item = src.opt(i);
            if (!(item instanceof JSONObject)) continue;
            JSONObject source = (JSONObject) item;
            String url = source.optString("url");
            boolean exists = false;
            for (int j = 0; j < dest.length(); j++)
                if (url.equals(dest.optJSONObject(j).optString("url"))) {
                    exists = true;
                    break;
                }
            if (!exists) dest.put(source);
        }
    }

    JSONObject searchFragment(JSONArray sources) {
        return obj(
                "type", "TOOL_SEARCH",
                "results", sources,
                "status", "FINISHED",
                "queries", new JSONArray());
    }

    JSONObject openFragment(JSONArray sources) {
        JSONObject source = sources != null && sources.length() > 0 ? sources.optJSONObject(0) : null;
        return obj(
                "type", "TOOL_OPEN",
                "status", "FINISHED",
                "url", source == null ? JSONObject.NULL : source.optString("url"),
                "title", source == null ? JSONObject.NULL : source.optString("title"),
                "snippet", JSONObject.NULL,
                "site_name", JSONObject.NULL,
                "published_at", JSONObject.NULL);
    }

    int write(Uri u) throws Exception {
        try (ZipOutputStream zip =
                new ZipOutputStream(
                        new BufferedOutputStream(a.getContentResolver().openOutputStream(u)))) {
            entry(
                    zip,
                    "manifest.json",
                    obj("export_format_version", 3).toString().getBytes("UTF-8"));
            JSONArray index = new JSONArray();
            for (Chat s : selected) {
                JSONArray messages = new JSONArray();
                int seq = 0;
                for (JSONObject m : a.store.rows(s.id)) {
                    if (cancel) throw new InterruptedIOException();
                    seq++;
                    JSONArray parts = new JSONArray();
                    boolean user = m.optString("role").equals("user");
                    JSONArray messageSources = m.optJSONArray("sources");
                    if (!user) {
                        JSONArray cs = m.optJSONArray("cotSteps");
                        if (cs != null && cs.length() > 0) {
                            boolean searchEmitted = false;
                            JSONObject lastThink = null;
                            for (int k = 0; k < cs.length(); k++) {
                                JSONObject step = cs.optJSONObject(k);
                                if (step == null) continue;
                                String kind = step.optString("kind");
                                if ("think".equals(kind)) {
                                    JSONObject part =
                                            obj("type", "THINK", "content", step.optString("text"));
                                    parts.put(part);
                                    lastThink = part;
                                } else if ("search".equals(kind) && !searchEmitted) {
                                    if (messageSources != null && messageSources.length() > 0) {
                                        parts.put(searchFragment(messageSources));
                                        searchEmitted = true;
                                    }
                                } else if ("browse".equals(kind)) {
                                    parts.put(openFragment(messageSources));
                                }
                            }
                            if (!searchEmitted && messageSources != null && messageSources.length() > 0)
                                parts.put(searchFragment(messageSources));
                            if (lastThink != null && m.optInt("thinkSeconds") > 0)
                                lastThink.put("elapsed_secs", m.optInt("thinkSeconds"));
                        } else {
                            if (!m.optString("think").isEmpty()) {
                                JSONObject part =
                                        obj("type", "THINK", "content", m.optString("think"));
                                if (m.optInt("thinkSeconds") > 0)
                                    part.put("elapsed_secs", m.optInt("thinkSeconds"));
                                parts.put(part);
                            }
                            if (messageSources != null && messageSources.length() > 0)
                                parts.put(searchFragment(messageSources));
                        }
                    }
                    parts.put(
                            obj(
                                    "type",
                                    user ? "REQUEST" : "RESPONSE",
                                    "content",
                                    m.optString("text")));
                    JSONArray files = m.optJSONArray("files"), items = new JSONArray();
                    if (files != null)
                        for (int i = 0; i < files.length(); i++) {
                            JSONObject file = files.getJSONObject(i);
                            File local = a.media.file(file);
                            if (!local.isFile()) continue;
                            boolean image = file.optString("mime").startsWith("image/");
                            String path =
                                    "chat_sessions/"
                                            + s.id
                                            + "_files/"
                                            + seq
                                            + "_"
                                            + i
                                            + (image ? ".jpg" : ".dat");
                            byte[] bytes = java.nio.file.Files.readAllBytes(local.toPath());
                            entry(zip, path, bytes);
                            items.put(
                                    obj(
                                            "id",
                                            seq + "_" + i,
                                            "file_name",
                                            file.getString("name"),
                                            "file_size",
                                            bytes.length,
                                            "is_image",
                                            image,
                                            "export_path",
                                            path,
                                            "mime",
                                            file.optString("mime")));
                        }
                    if (items.length() > 0) parts.put(obj("type", "FILE", "files", items));
                    messages.put(
                            obj(
                                    "id",
                                    seq,
                                    "parent_id",
                                    seq == 1 ? JSONObject.NULL : seq - 1,
                                    "role",
                                    user ? "USER" : "ASSISTANT",
                                    "status",
                                    "FINISHED",
                                    "inserted_at",
                                    iso(m.optLong("time", s.time)),
                                    "thinking_enabled",
                                    !m.optString("think").isEmpty(),
                                    "search_enabled",
                                    m.optJSONArray("sources") != null
                                            && m.optJSONArray("sources").length() > 0,
                                    "accumulated_token_usage",
                                    m.optLong("usage"),
                                    "fragments",
                                    parts,
                                    "quotes",
                                    m.optJSONArray("quotes"),
                                    "cotSteps",
                                    m.optJSONArray("cotSteps"),
                                    "thinkSeconds",
                                    m.optInt("thinkSeconds"),
                                    "cotOpen",
                                    m.optBoolean("cotOpen"),
                                    "cotManual",
                                    m.optBoolean("cotManual"),
                                    "steps",
                                    m.optJSONArray("steps")));
                }
                JSONObject session =
                        obj(
                                "id",
                                s.id,
                                "title",
                                s.title,
                                "pinned",
                                s.pinned,
                                "updated_at",
                                iso(s.time),
                                "inserted_at",
                                iso(s.time),
                                "message_count",
                                seq);
                index.put(new JSONObject(session.toString()));
                session.put("messages", messages).put("current_message_id", seq);
                entry(zip, "chat_sessions/" + s.id + ".json", session.toString().getBytes("UTF-8"));
            }
            entry(zip, "chat_session_index.json", index.toString().getBytes("UTF-8"));
        }
        return selected.size();
    }

    int writeJson(Uri uri) throws Exception {
        try (Writer out =
                new BufferedWriter(
                        new OutputStreamWriter(
                                a.getContentResolver().openOutputStream(uri), "UTF-8"))) {
            out.write(
                    "{\"app\":\"dseasy\",\"version\":1,\"exportedAt\":"
                            + System.currentTimeMillis()
                            + ",\"sessions\":[");
            int count = 0;
            for (Chat c : selected) {
                if (cancel) throw new InterruptedIOException();
                JSONArray messages = new JSONArray();
                for (JSONObject m : a.store.rows(c.id)) {
                    messages.put(
                            obj(
                                    "role",
                                    m.optString("role"),
                                    "id",
                                    UUID.randomUUID().toString(),
                                    "content",
                                    m.optString("text"),
                                    "reasoning",
                                    m.optString("think"),
                                    "sources",
                                    m.optJSONArray("sources"),
                                    "cotSteps",
                                    m.optJSONArray("cotSteps"),
                                    "thinkSeconds",
                                    m.optInt("thinkSeconds"),
                                    "cotOpen",
                                    m.optBoolean("cotOpen"),
                                    "cotManual",
                                    m.optBoolean("cotManual"),
                                    "steps",
                                    m.optJSONArray("steps"),
                                    "createdAt",
                                    m.optLong("time", c.time)));
                }
                if (count++ > 0) out.write(",");
                out.write(
                        obj(
                                        "id",
                                        c.id,
                                        "title",
                                        c.title,
                                        "createdAt",
                                        c.time,
                                        "updatedAt",
                                        c.time,
                                        "pinned",
                                        c.pinned,
                                        "messages",
                                        messages)
                                .toString());
            }
            out.write("]}");
            return count;
        }
    }

    void readJson(File file, List<Chat> imported) throws Exception {
        try (FileInputStream in = new FileInputStream(file)) {
            JSONObject raw = new JSONObject(DeepSeek.read(in, 24 << 20));
            JSONArray all = raw.getJSONArray("sessions");
            for (int i = 0; i < all.length(); i++) {
                if (cancel) throw new InterruptedIOException();
                JSONObject item = all.getJSONObject(i);
                Chat c = new Chat();
                c.title = item.optString("title", "新对话");
                c.pinned = item.optBoolean("pinned");
                c.time = item.optLong("updatedAt", c.time);
                JSONArray messages = item.getJSONArray("messages");
                for (int j = 0; j < messages.length(); j++) {
                    JSONObject m = messages.getJSONObject(j);
                    String role = m.getString("role");
                    if (!role.equals("user") && !role.equals("assistant")) throw new IOException();
                    c.rows.add(
                            obj(
                                    "role",
                                    role,
                                    "text",
                                    m.getString("content"),
                                    "think",
                                    m.optString("reasoning"),
                                    "sources",
                                    m.optJSONArray("sources"),
                                    "cotSteps",
                                    m.optJSONArray("cotSteps"),
                                    "thinkSeconds",
                                    m.optInt("thinkSeconds"),
                                    "cotOpen",
                                    m.optBoolean("cotOpen"),
                                    "cotManual",
                                    m.optBoolean("cotManual"),
                                    "steps",
                                    m.optJSONArray("steps"),
                                    "time",
                                    m.optLong("createdAt", c.time)));
                }
                imported.add(c);
            }
        }
    }

    int read(Uri uri, boolean replace) throws Exception {
        File tmp = File.createTempFile("import", ".zip", a.getCacheDir());
        List<File> added = new ArrayList<>();
        List<Chat> imported = new ArrayList<>();
        boolean success = false;
        try {
            try (InputStream in = a.getContentResolver().openInputStream(uri);
                    OutputStream out = new FileOutputStream(tmp)) {
                DeepSeek.copy(in, out, 256L << 20);
            }
            boolean zip;
            try (FileInputStream f = new FileInputStream(tmp)) {
                zip = f.read() == 'P' && f.read() == 'K';
            }
            if (!zip) readJson(tmp, imported);
            else
                try (ZipFile z = new ZipFile(tmp)) {
                    try (InputStream manifest = z.getInputStream(z.getEntry("manifest.json"))) {
                        if (new JSONObject(DeepSeek.read(manifest, 65536))
                                        .optInt("export_format_version")
                                != 3) throw new IOException();
                    }
                    HashSet<String> expected = new HashSet<>();
                    try (InputStream idx =
                            z.getInputStream(z.getEntry("chat_session_index.json"))) {
                        JSONArray index = new JSONArray(DeepSeek.read(idx, 4 << 20));
                        for (int i = 0; i < index.length(); i++)
                            expected.add(index.getJSONObject(i).getString("id"));
                    }
                    if (z.size() > 10000) throw new IOException();
                    long total = 0;
                    Enumeration<? extends ZipEntry> entries = z.entries();
                    while (entries.hasMoreElements()) {
                        if (cancel) throw new InterruptedIOException();
                        ZipEntry e = entries.nextElement();
                        if (!e.getName().matches("chat_sessions/[^/]+\\.json")) continue;
                        String data;
                        try (InputStream in = z.getInputStream(e)) {
                            data = DeepSeek.read(in, 24 << 20);
                        }
                        if ((total += data.length()) > 256L << 20) throw new IOException();
                        JSONObject raw = new JSONObject(data);
                        if (!expected.remove(raw.getString("id"))) throw new IOException();
                        Chat s = new Chat();
                        s.title = raw.optString("title", "新对话");
                        s.time = time(raw.optString("updated_at"));
                        s.pinned = raw.optBoolean("pinned");
                        JSONArray rows = raw.getJSONArray("messages");
                        for (int i = 0; i < rows.length(); i++) {
                            JSONObject row = rows.getJSONObject(i);
                            if (!Arrays.asList("USER", "ASSISTANT").contains(row.getString("role")))
                                throw new IOException();
                            JSONArray parts = row.getJSONArray("fragments"),
                                    files = new JSONArray(),
                                    sources = new JSONArray(),
                                    cotSteps = new JSONArray();
                            StringBuilder text = new StringBuilder(), think = new StringBuilder();
                            int elapsedSeconds = 0;
                            for (int j = 0; j < parts.length(); j++) {
                                JSONObject block = parts.getJSONObject(j);
                                switch (block.optString("type")) {
                                    case "REQUEST", "RESPONSE" ->
                                            text.append(block.optString("content"));
                                    case "THINK" -> {
                                        String content = block.optString("content");
                                        think.append(content);
                                        cotSteps.put(obj("kind", "think", "text", content));
                                        elapsedSeconds += block.optInt("elapsed_secs", 0);
                                    }
                                    case "TOOL_SEARCH" -> {
                                        JSONArray results = block.optJSONArray("results");
                                        int count = results == null ? 0 : results.length();
                                        addSources(sources, results);
                                        cotSteps.put(obj("kind", "search", "count", count));
                                    }
                                    case "TOOL_OPEN", "READ_LINK" -> {
                                        cotSteps.put(obj("kind", "browse", "count", 1));
                                        String url = block.optString("url");
                                        if (!url.isEmpty())
                                            addSources(
                                                    sources,
                                                    new JSONArray()
                                                            .put(
                                                                    obj(
                                                                            "url", url,
                                                                            "title",
                                                                            block.optString("title"),
                                                                            "snippet",
                                                                            block.optString("snippet"))));
                                    }
                                    case "FILE" -> {
                                        JSONArray refs = block.getJSONArray("files");
                                        for (int k = 0; k < refs.length(); k++) {
                                            JSONObject f = refs.getJSONObject(k);
                                            ZipEntry attachment =
                                                    z.getEntry(f.optString("export_path"));
                                            if (attachment == null) continue;
                                            File dest =
                                                    new File(
                                                            a.media.dir,
                                                            UUID.randomUUID().toString()
                                                                    + (f.optBoolean("is_image")
                                                                            ? ".jpg"
                                                                            : ".dat"));
                                            added.add(dest);
                                            try (InputStream in = z.getInputStream(attachment);
                                                    OutputStream out = new FileOutputStream(dest)) {
                                                total += DeepSeek.copy(in, out, 32L << 20);
                                                if (total > 256L << 20) throw new IOException();
                                            }
                                            files.put(
                                                    obj(
                                                            "file",
                                                            dest.getName(),
                                                            "name",
                                                            f.optString("file_name"),
                                                            "mime",
                                                            f.optString(
                                                                    "mime",
                                                                    f.optBoolean("is_image")
                                                                            ? "image/jpeg"
                                                                            : "application/octet-stream")));
                                        }
                                    }
                                }
                            }
                            s.rows.add(
                                    obj(
                                            "role",
                                            row.getString("role").toLowerCase(Locale.ROOT),
                                            "text",
                                            text.toString(),
                                            "think",
                                            think.toString(),
                                            "files",
                                            files,
                                            "sources",
                                            sources,
                                            "cotSteps",
                                            row.optJSONArray("cotSteps") != null
                                                    ? row.optJSONArray("cotSteps")
                                                    : cotSteps,
                                            "thinkSeconds",
                                            row.has("thinkSeconds")
                                                    ? row.optInt("thinkSeconds")
                                                    : elapsedSeconds,
                                            "cotOpen",
                                            row.optBoolean("cotOpen"),
                                            "cotManual",
                                            row.optBoolean("cotManual"),
                                            "steps",
                                            row.optJSONArray("steps"),
                                            "quotes",
                                            row.optJSONArray("quotes"),
                                            "time",
                                            time(row.optString("inserted_at"))));
                        }
                        imported.add(s);
                    }
                    if (!expected.isEmpty()) throw new IOException();
                }
            if (imported.isEmpty()) throw new IOException();
            var db = a.store.getWritableDatabase();
            db.beginTransaction();
            try {
                if (replace) {
                    db.delete("chats", null, null);
                    db.delete("messages", null, null);
                }
                for (Chat c : imported) {
                    if (cancel) throw new InterruptedIOException();
                    a.store.write(meta(c), 0, c.rows);
                    c.rows.clear();
                    c.loaded = false;
                }
                db.setTransactionSuccessful();
            } finally {
                db.endTransaction();
            }
            success = true;
            a.ui.post(
                    () -> {
                        if (replace) {
                            a.chats.clear();
                        }
                        a.chats.addAll(imported);
                        if (replace) a.fresh();
                    });
            return imported.size();
        } finally {
            tmp.delete();
            if (!success) for (File f : added) f.delete();
        }
    }
}
