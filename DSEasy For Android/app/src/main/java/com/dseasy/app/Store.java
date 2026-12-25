package com.dseasy.app;

import android.content.*;
import android.database.*;
import android.database.sqlite.*;
import android.security.keystore.*;
import android.util.Base64;

import org.json.*;

import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.util.*;
import java.util.concurrent.*;

import javax.crypto.*;
import javax.crypto.spec.GCMParameterSpec;

// Database work is serialized independently of network and view updates.
class Store extends SQLiteOpenHelper {
    static final String BASE = "https://api.deepseek.com";
    static final String SYSTEM =
            "你是 DSEasy，由 DeepSeek 驱动。用用户的语言回答，准确清晰，适度使用 Markdown。不确定时如实说明，不编造来源或结论。";
    static final String THINKING_DEFAULT =
            "回答前先明确用户目标、约束和关键事实；复杂问题先梳理解决路径，再给出结论与依据。"
                    + "优先保证准确、清晰和可验证，不展示或虚构内部思维链；信息不足时说明假设或提出必要问题。";
    static final String ROLE_DEFAULT =
            "你是一位耐心、专业、表达简洁的通用助手。尊重用户目标，不替用户臆造需求；"
                    + "回答先解决核心问题，再补充必要背景。面对不同观点保持中立，对不确定的信息如实说明。";

    final ExecutorService disk = Executors.newSingleThreadExecutor();
    final SharedPreferences prefs;
    final Context context;
    volatile String token = "";

    Store(Context c) {
        this(c, "chat.db", "settings");
    }

    Store(Context c, String database, String preferences) {
        super(c.getApplicationContext(), database, null, 1);
        context = c.getApplicationContext();
        prefs = context.getSharedPreferences(preferences, 0);
        setWriteAheadLoggingEnabled(true);
    }

    java.net.HttpURLConnection connect(java.net.URL url) throws java.io.IOException {
        return (java.net.HttpURLConnection) url.openConnection();
    }

    static JSONObject obj(Object... pairs) {
        JSONObject o = new JSONObject();
        try {
            for (int i = 0; i < pairs.length; i += 2) o.put((String) pairs[i], pairs[i + 1]);
        } catch (JSONException e) {
            throw new IllegalArgumentException(e);
        }
        return o;
    }

    static JSONArray array(String data) {
        try {
            return new JSONArray(data);
        } catch (Exception e) {
            return new JSONArray();
        }
    }

    static class Chat {
        String id = UUID.randomUUID().toString(), title = "新对话", card = "", draft = "";
        long time = System.currentTimeMillis(), deleted;
        boolean pinned, unread, locked, loaded = true;
        final List<JSONObject> rows = new ArrayList<>();
        final ArrayList<JSONObject> files = new ArrayList<>();
        final ArrayList<String> quotes = new ArrayList<>();
        final ArrayDeque<JSONObject> queue = new ArrayDeque<>();
        DeepSeek job;
        JSONObject partial;

        boolean running() {
            return job != null;
        }

        String label() {
            return title.isEmpty() ? "新对话" : title;
        }
    }

    @Override
    public void onCreate(SQLiteDatabase d) {
        d.execSQL(
                "CREATE TABLE chats(id TEXT PRIMARY KEY,title TEXT,stamp INTEGER,pinned"
                    + " INTEGER,deleted INTEGER,card TEXT,unread INTEGER,locked INTEGER)");
        d.execSQL("CREATE TABLE messages(chat TEXT,pos INTEGER,data TEXT, PRIMARY KEY(chat,pos))");
    }

    @Override
    public void onUpgrade(SQLiteDatabase d, int from, int to) {}

    List<Chat> index() {
        SQLiteDatabase db = getWritableDatabase();
        long cutoff = System.currentTimeMillis() - 30L * 86400000;
        db.beginTransaction();
        try {
            db.execSQL(
                    "DELETE FROM messages WHERE chat IN (SELECT id FROM chats WHERE deleted>0 AND"
                        + " deleted<?)",
                    new Object[] {cutoff});
            db.execSQL("DELETE FROM chats WHERE deleted>0 AND deleted<?", new Object[] {cutoff});
            db.setTransactionSuccessful();
        } finally {
            db.endTransaction();
        }
        ArrayList<Chat> all = new ArrayList<>();
        try (Cursor c = db.rawQuery("SELECT * FROM chats ORDER BY pinned DESC, stamp DESC", null)) {
            while (c.moveToNext()) {
                Chat s = new Chat();
                s.loaded = false;
                s.id = c.getString(0);
                s.title = c.getString(1);
                s.time = c.getLong(2);
                s.pinned = c.getInt(3) != 0;
                s.deleted = c.getLong(4);
                s.card = c.getString(5);
                s.unread = c.getInt(6) != 0;
                s.locked = c.getInt(7) != 0;
                all.add(s);
            }
        }
        return all;
    }

    List<JSONObject> rows(String id) {
        List<JSONObject> out = new ArrayList<>();
        try (Cursor c =
                getReadableDatabase()
                        .rawQuery(
                                "SELECT data FROM messages WHERE chat=? ORDER BY pos",
                                new String[] {id})) {
            while (c.moveToNext())
                try {
                    out.add(new JSONObject(c.getString(0)));
                } catch (JSONException ignored) {
                }
        }
        return out;
    }

    Set<String> search(String q) {
        Set<String> ids = new HashSet<>();
        try (Cursor c =
                getReadableDatabase()
                        .rawQuery(
                                "SELECT DISTINCT chat FROM messages WHERE"
                                    + " instr(lower(data),lower(?))>0",
                                new String[] {q})) {
            while (c.moveToNext()) ids.add(c.getString(0));
        }
        return ids;
    }

    static Object[] meta(Chat s) {
        return new Object[] {
            s.id,
            s.title,
            s.time,
            s.pinned ? 1 : 0,
            s.deleted,
            s.card,
            s.unread ? 1 : 0,
            s.locked ? 1 : 0
        };
    }

    void save(Chat s, int start) {
        Object[] header = meta(s);
        // Rows are replaced as immutable snapshots, never serialized on the UI thread.
        List<JSONObject> delta =
                start < 0 ? null : new ArrayList<>(s.rows.subList(start, s.rows.size()));
        disk.execute(() -> write(header, start, delta));
    }

    void write(Object[] header, int start, List<JSONObject> delta) {
        SQLiteDatabase db = getWritableDatabase();
        db.beginTransaction();
        try {
            db.execSQL("INSERT OR REPLACE INTO chats VALUES(?,?,?,?,?,?,?,?)", header);
            if (delta != null) {
                db.execSQL(
                        "DELETE FROM messages WHERE chat=? AND pos>=?",
                        new Object[] {header[0], start});
                for (JSONObject m : delta)
                    db.execSQL(
                            "INSERT INTO messages VALUES(?,?,?)",
                            new Object[] {header[0], start++, m.toString()});
            }
            db.setTransactionSuccessful();
        } finally {
            db.endTransaction();
        }
    }

    private SecretKey secret() throws Exception {
        KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
        ks.load(null);
        if (ks.containsAlias("api")) return (SecretKey) ks.getKey("api", null);
        KeyGenerator gen = KeyGenerator.getInstance("AES", "AndroidKeyStore");
        gen.init(
                new KeyGenParameterSpec.Builder(
                                "api",
                                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                        .build());
        return gen.generateKey();
    }

    synchronized void setApi(String base, String key) throws Exception {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, secret());
        String data =
                Base64.encodeToString(cipher.doFinal(key.getBytes(StandardCharsets.UTF_8)), 2);
        boolean ok =
                prefs.edit()
                        .putString("base", base)
                        .putString("key", data)
                        .putString("iv", Base64.encodeToString(cipher.getIV(), 2))
                        .commit();
        if (!ok) throw new java.io.IOException("密钥无法保存");
        token = key;
    }

    void unlock() throws Exception {
        if (!prefs.contains("key")) return;
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(
                Cipher.DECRYPT_MODE,
                secret(),
                new GCMParameterSpec(128, Base64.decode(prefs.getString("iv", ""), 2)));
        token =
                new String(
                        cipher.doFinal(Base64.decode(prefs.getString("key", ""), 2)),
                        StandardCharsets.UTF_8);
    }

    String prompt(Chat s) {
        String p = prefs.getString("system", SYSTEM);
        JSONArray cards = array(prefs.getString("cards", "[]"));
        for (int i = 0; i < cards.length(); i++) {
            JSONObject card = cards.optJSONObject(i);
            if (card.optString("id").equals(s.card)) {
                String body = compose(card);
                if (!body.isEmpty()) p += "\n\n" + body;
                break;
            }
        }
        return p;
    }

    // 与鸿蒙 FeatureCard.compose() 同构：有酒馆字段时按段拼，否则用 prompt/旧 text。
    static String compose(JSONObject card) {
        String prompt = card.optString("prompt");
        if (prompt.isEmpty()) prompt = card.optString("text");
        boolean tavern =
                !card.optString("description").trim().isEmpty()
                        || !card.optString("personality").trim().isEmpty()
                        || !card.optString("scenario").trim().isEmpty()
                        || !card.optString("firstMes").trim().isEmpty()
                        || !card.optString("mesExample").trim().isEmpty()
                        || !card.optString("systemOverride").trim().isEmpty();
        if (!tavern) return prompt.trim();
        String[] labels = {"角色描述", "性格", "场景", "对话示例", "角色指令"};
        String[] keys = {"description", "personality", "scenario", "mesExample", "systemOverride"};
        StringBuilder b = new StringBuilder();
        for (int i = 0; i < keys.length; i++) {
            String t = card.optString(keys[i]).trim();
            if (t.isEmpty()) continue;
            if (b.length() > 0) b.append("\n\n");
            b.append(labels[i]).append("：\n").append(t);
        }
        return b.toString();
    }
}
