package com.example.piliplus;

import android.provider.DocumentsContract;
import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.net.Uri;

import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.OutputStreamWriter;
import java.nio.charset.StandardCharsets;
import java.util.Objects;
final class MetadataAssist {
    private static final String FORMAT = "bili-metadata-1";
    private static MetadataAssist instance;

    static synchronized MetadataAssist get(Context context) {
        if (instance == null) instance = new MetadataAssist(context.getApplicationContext());
        return instance;
    }

    private final Context context;
    private final SQLiteDatabase db;
    private MetadataAssist(Context context) {
        this.context = context;
        db = context.openOrCreateDatabase("metadata-assist.db", Context.MODE_PRIVATE, null);
        db.enableWriteAheadLogging();
        db.execSQL("CREATE TABLE IF NOT EXISTS batch(id TEXT PRIMARY KEY)");
        db.execSQL("CREATE TABLE IF NOT EXISTS queue(av INTEGER PRIMARY KEY,mask INTEGER NOT NULL,due INTEGER NOT NULL DEFAULT 0,attempt INTEGER NOT NULL DEFAULT 0)");
        db.execSQL("CREATE INDEX IF NOT EXISTS metadata_ready ON queue(due,av DESC) WHERE mask<>0");
        db.execSQL("CREATE TABLE IF NOT EXISTS results(av INTEGER,stage INTEGER,packet TEXT NOT NULL,PRIMARY KEY(av,stage))");
    }

    private String batch() {
        try (Cursor rows = db.rawQuery("SELECT id FROM batch", null)) {
            return rows.moveToFirst() ? rows.getString(0) : null;
        }
    }

    int load(Uri uri) throws Exception {
        try (InputStream stream = Objects.requireNonNull(context.getContentResolver().openInputStream(uri));
             BufferedReader reader = new BufferedReader(new InputStreamReader(stream, StandardCharsets.UTF_8))) {
            JSONObject header = new JSONObject(reader.readLine());
            String id = header.getString("batch");
            if (!FORMAT.equals(header.getString("format")) || !id.matches("[0-9a-f]{32}")) throw new IOException("任务文件格式错误");
            String previous = batch();
            if (previous != null && !previous.equals(id)) throw new IOException("此文件不属于当前手机批次");
            int count = 0;
            db.beginTransactionNonExclusive();
            try {
                db.execSQL("INSERT OR IGNORE INTO batch VALUES(?)", new Object[]{id});
                boolean finished = false;
                try (android.database.sqlite.SQLiteStatement insert = db.compileStatement("INSERT OR IGNORE INTO queue(av,mask) VALUES(?,?)")) {
                    for (String line; (line = reader.readLine()) != null; ) {
                        JSONObject item = new JSONObject(line);
                        if (finished) throw new IOException("任务结束标记后仍有数据");
                        if (item.optBoolean("end")) { finished = true; continue; }
                        long aid = item.getLong("av");
                        int mask = item.getInt("mask");
                        if (aid <= 0 || mask < 1 || mask > 15) throw new IOException("任务记录无效");
                        insert.bindLong(1, aid);
                        insert.bindLong(2, mask);
                        if (insert.executeInsert() != -1) count++;
                    }
                }
                if (!finished) throw new IOException("任务文件不完整");
                db.setTransactionSuccessful();
            } finally {
                db.endTransaction();
            }
            return count;
        }
    }

    int export(Uri uri) throws Exception {
        String id = batch();
        if (id == null) throw new IOException("尚未导入任务");
        try (OutputStream stream = Objects.requireNonNull(context.getContentResolver().openOutputStream(uri, "wt"))) {
            return writeBatch(stream, id, false);
        }
    }

    void archiveAndClear(Uri tree) throws Exception {
        String id = batch();
        if (id == null) throw new IOException("尚未导入任务");
        android.content.ContentResolver resolver = context.getContentResolver();
        Uri parent = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree));
        String prefix = "metadata-" + id + "-" + System.currentTimeMillis();
        for (boolean pending : new boolean[]{true, false}) {
            String name = prefix + (pending ? "-pending.jsonl" : "-results.jsonl");
            Uri document = DocumentsContract.createDocument(resolver, parent, "application/octet-stream", name);
            if (document == null) throw new IOException("无法建立归档文件");
            try {
                ArchiveCheck.writeAndVerify(
                        () -> resolver.openOutputStream(document, "wt"),
                        () -> resolver.openInputStream(document),
                        output -> writeBatch(output, id, pending));
            } catch (Exception failure) {
                try {
                    DocumentsContract.deleteDocument(resolver, document);
                } catch (Exception cleanup) {
                    failure.addSuppressed(cleanup);
                }
                throw failure;
            }
        }
        db.beginTransaction();
        try {
            db.execSQL("DELETE FROM results");
            db.execSQL("DELETE FROM queue");
            db.execSQL("DELETE FROM batch");
            db.setTransactionSuccessful();
        } finally {
            db.endTransaction();
        }
    }

    private int writeBatch(OutputStream stream, String id, boolean pending) throws Exception {
        String sql = pending ? "SELECT av,mask FROM queue WHERE mask<>0 ORDER BY av DESC"
                : "SELECT av,stage,packet FROM results ORDER BY av DESC,stage";
        BufferedWriter out = new BufferedWriter(new OutputStreamWriter(stream, StandardCharsets.UTF_8));
        try (Cursor rows = db.rawQuery(sql, null)) {
            out.write(new JSONObject().put("format", FORMAT).put("batch", id).toString());
            out.newLine();
            int count = 0;
            while (rows.moveToNext()) {
                if (pending) {
                    out.write("{\"av\":" + rows.getLong(0) + ",\"mask\":" + rows.getInt(1) + "}");
                } else {
                    out.write("{\"av\":" + rows.getLong(0) + ",\"stage\":" + rows.getInt(1) + ",\"packet\":");
                    out.write(rows.getString(2));
                    out.write('}');
                }
                out.newLine();
                count++;
            }
            out.write("{\"end\":true}\n");
            out.flush();
            return count;
        }
    }

    SQLiteDatabase database() { return db; }

    void checkpoint(long aid, int stage, JSONObject packet) {
        db.beginTransactionNonExclusive();
        try {
            db.execSQL("INSERT OR IGNORE INTO results VALUES(?,?,?)", new Object[]{aid, stage, packet.toString()});
            db.execSQL("UPDATE queue SET mask=mask & ?,due=0 WHERE av=?", new Object[]{~(1 << stage), aid});
            db.setTransactionSuccessful();
        } finally {
            db.endTransaction();
        }
    }

    private static JSONObject only(JSONObject source, String... fields) throws org.json.JSONException {
        JSONObject result = new JSONObject();
        if (source != null) for (String key : fields) if (source.has(key)) result.put(key, source.get(key));
        return result;
    }

    private static JSONObject reply(JSONObject item) throws org.json.JSONException {
        JSONObject result = only(item, "oid", "rpid", "mid", "ctime");
        result.put("content", only(item.optJSONObject("content"), "message"));
        JSONObject member = item.optJSONObject("member");
        JSONObject person = only(member, "uname");
        if (member != null) person.put("level_info", only(member.optJSONObject("level_info"), "current_level"));
        return result.put("member", person);
    }

    static JSONObject compact(JSONObject packet, int stage, long av) throws org.json.JSONException, IOException {
        int code = packet.getInt("code");
        JSONObject result = new JSONObject().put("code", code);
        if (code != 0) return result;
        Object raw = packet.opt("data");
        if (stage == 0) {
            if (!(raw instanceof JSONObject data) || data.optLong("aid") != av) throw new IOException("详情 AV 不匹配");
            JSONObject values = only(data, "aid", "title", "pubdate", "desc");
            values.put("owner", only(data.optJSONObject("owner"), "mid", "name"));
            values.put("stat", only(data.optJSONObject("stat"), "view", "like", "favorite", "share", "reply", "coin"));
            return result.put("data", values);
        }
        if (stage == 2 && raw instanceof JSONObject data) {
            JSONObject values = new JSONObject().put("page", only(data.optJSONObject("page"), "num"));
            JSONObject top = data.optJSONObject("top");
            if (top != null) {
                JSONObject reduced = new JSONObject();
                for (String key : new String[]{"upper","admin"}) {
                    JSONObject entry = top.optJSONObject(key);
                    if (entry != null) reduced.put(key, reply(entry));
                }
                values.put("top", reduced);
            }
            for (String key : new String[]{"top_reply","replies"}) {
                org.json.JSONArray rows = data.optJSONArray(key);
                if (rows == null) continue;
                org.json.JSONArray reduced = new org.json.JSONArray();
                for (int i = 0; i < rows.length(); i++) reduced.put(reply(rows.getJSONObject(i)));
                values.put(key, reduced);
            }
            return result.put("data", values);
        }
        if (raw instanceof org.json.JSONArray rows) {
            org.json.JSONArray reduced = new org.json.JSONArray();
            for (int i = 0; i < rows.length(); i++) reduced.put(only(rows.getJSONObject(i), stage == 1 ? "tag_name" : "aid"));
            return result.put("data", reduced);
        }
        return result.put("data", JSONObject.NULL);
    }
}
