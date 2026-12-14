package com.example.piliplus.nostalgia;

import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteStatement;
import android.net.Uri;
import android.provider.DocumentsContract;

import org.json.JSONObject;
import org.json.JSONArray;

import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.OutputStreamWriter;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.Objects;

final class MetadataDatabase {
    private static final String FORMAT = "bili-metadata-1";
    private final String nextQuery;
    private final Context context;
    private final SQLiteDatabase db;

    MetadataDatabase(Context context, int slots) {
        nextQuery = "SELECT coalesce((SELECT av FROM queue WHERE mask<>0 AND due <= ? "
                + "AND av NOT IN (" + String.join(",", Collections.nCopies(slots, "?"))
                + ") ORDER BY due, av DESC LIMIT 1), 0)";
        this.context = context;
        db = context.openOrCreateDatabase("metadata-assist.db", Context.MODE_PRIVATE, null);
        db.enableWriteAheadLogging();
        db.execSQL("CREATE TABLE IF NOT EXISTS discoveries(av INTEGER,stage INTEGER,packet TEXT NOT NULL,PRIMARY KEY(av,stage))");
        db.execSQL("CREATE TABLE IF NOT EXISTS batch(id TEXT PRIMARY KEY)");
        db.execSQL("CREATE TABLE IF NOT EXISTS queue(av INTEGER PRIMARY KEY,mask INTEGER NOT NULL,due INTEGER NOT NULL DEFAULT 0,attempt INTEGER NOT NULL DEFAULT 0)");
        db.execSQL("CREATE INDEX IF NOT EXISTS metadata_ready ON queue(due,av DESC) WHERE mask<>0");
        db.execSQL("CREATE TABLE IF NOT EXISTS results(av INTEGER,stage INTEGER,packet TEXT NOT NULL,PRIMARY KEY(av,stage))");
    }

    // Keep feed discoveries separate from assigned work and its completion masks.
    String exchange(JSONObject request) throws Exception {
        JSONArray push = request.getJSONArray("push");
        if (push.length() > 0) {
            db.beginTransactionNonExclusive();
            try (SQLiteStatement insert = db.compileStatement("INSERT OR REPLACE INTO discoveries VALUES(?,?,?)")) {
                for (int i = 0; i < push.length(); i++) {
                    JSONObject card = push.getJSONObject(i);
                    long aid = card.getLong("aid");
                    insert.bindLong(1, aid);
                    insert.bindLong(2, 0);
                    insert.bindString(3, MetadataPacket.compact(new JSONObject().put("code", 0).put("data", card), 0, aid).toString());
                    insert.executeInsert();
                    JSONArray tags = card.optJSONArray("tags");
                    if (tags == null) continue;
                    JSONArray items = new JSONArray();
                    for (int j = 0; j < tags.length(); j++) items.put(new JSONObject().put("tag_name", tags.getString(j)));
                    insert.bindLong(2, 1);
                    insert.bindString(3, new JSONObject().put("code", 0).put("data", items).toString());
                    insert.executeInsert();
                }
                db.setTransactionSuccessful();
            } finally {
                db.endTransaction();
            }
        }
        String id = batch();
        long after = id != null && id.equals(request.optString("batch")) ? request.optLong("after") : 0;
        JSONArray cards = new JSONArray();
        try (Cursor rows = db.rawQuery("SELECT rowid,packet FROM results WHERE rowid>? AND stage=0 ORDER BY rowid LIMIT 128", new String[]{Long.toString(after)})) {
            while (rows.moveToNext()) {
                after = rows.getLong(0);
                JSONObject card = new JSONObject(rows.getString(1)).optJSONObject("data");
                if (card != null) cards.put(card);
            }
        }
        JSONArray ids = request.getJSONArray("lookup");
        if (ids.length() > 0) {
            String[] args = new String[ids.length()];
            for (int i = 0; i < args.length; i++) args[i] = ids.getString(i);
            String params = String.join(",", Collections.nCopies(args.length, "?"));
            try (Cursor rows = db.rawQuery("SELECT av,packet FROM results WHERE stage=0 AND av IN (" + params + ")", args)) {
                while (rows.moveToNext()) {
                    JSONObject packet = new JSONObject(rows.getString(1));
                    int code = packet.optInt("code");
                    JSONObject card = packet.optJSONObject("data");
                    if (card != null) cards.put(card);
                    else if (code == -404 || code == 62002 || code == 62004 || code == 62012)
                        cards.put(new JSONObject().put("aid", rows.getLong(0)).put("invalid", true));
                }
            }
        }
        return new JSONObject().put("batch", id == null ? "" : id).put("after", after).put("cards", cards).toString();
    }

    private String exportBatch() throws IOException {
        String id = batch();
        if (id != null) return id;
        try (Cursor rows = db.rawQuery("SELECT 1 FROM discoveries LIMIT 1", null)) {
            if (!rows.moveToFirst()) throw new IOException("尚未导入任务");
        }
        return java.util.UUID.randomUUID().toString().replace("-", "");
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
                try (SQLiteStatement insert = db.compileStatement("INSERT OR IGNORE INTO queue(av,mask) VALUES(?,?)")) {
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
        String id = exportBatch();
        try (OutputStream stream = Objects.requireNonNull(context.getContentResolver().openOutputStream(uri, "wt"))) {
            return writeBatch(stream, id, false);
        }
    }

    void archiveAndClear(Uri tree) throws Exception {
        String id = exportBatch();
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
            db.execSQL("DELETE FROM discoveries");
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
                : "SELECT av,stage,packet FROM results UNION ALL SELECT av,stage,packet FROM discoveries d "
                + "WHERE NOT EXISTS (SELECT 1 FROM results r WHERE r.av=d.av AND r.stage=d.stage) ORDER BY av DESC,stage";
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

    record Counts(long pending, long results) {}

    Counts counts() {
        try (Cursor rows = db.rawQuery(
                "SELECT count(*), coalesce(sum(mask=0),0), (SELECT count(*) FROM discoveries d WHERE stage=0 "
                + "AND NOT EXISTS (SELECT 1 FROM queue q WHERE q.av=d.av)) FROM queue", null)) {
            rows.moveToFirst();
            long completed = rows.getLong(1);
            return new Counts(rows.getLong(0) - completed, completed + rows.getLong(2));
        }
    }

    long nextCandidate(long now, long[] claimed) {
        try (SQLiteStatement next = db.compileStatement(nextQuery)) {
            next.bindLong(1, now);
            for (int i = 0; i < claimed.length; i++) next.bindLong(i + 2, claimed[i]);
            return next.simpleQueryForLong();
        }
    }

    void defer(long aid, long due) {
        db.execSQL("UPDATE queue SET due=?,attempt=attempt+1 WHERE av=?", new Object[]{due, aid});
    }

    int pendingMask(long aid) {
        try (SQLiteStatement query = db.compileStatement("SELECT mask FROM queue WHERE av=?")) {
            query.bindLong(1, aid);
            return (int) query.simpleQueryForLong();
        }
    }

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
}
