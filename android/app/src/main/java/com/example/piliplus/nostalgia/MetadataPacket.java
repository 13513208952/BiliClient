package com.example.piliplus.nostalgia;

import org.json.JSONObject;

import java.io.IOException;

final class MetadataPacket {
    private MetadataPacket() {}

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
            JSONObject values = only(data, "aid", "title", "pubdate", "desc", "tid", "pic", "duration", "cid", "bvid");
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
