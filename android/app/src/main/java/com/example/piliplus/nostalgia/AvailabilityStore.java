package com.example.piliplus.nostalgia;

import android.content.Context;
import android.content.SharedPreferences;
import android.net.Uri;
import android.util.ArrayMap;
import java.io.IOException;
import java.util.Map;
import java.util.concurrent.TimeUnit;

final class AvailabilityStore {
    private static final String ENABLED = "enabled";
    private static final String RISK_UNTIL = "risk_until_ms";
    private static final String HANG_RISK_UNTIL = "hang_risk_until_ms";
    private static final String RISK_FAILURES = "risk_failures";
    private static AvailabilityStore instance;

    static synchronized AvailabilityStore get(Context context) {
        if (instance == null) {
            instance = new AvailabilityStore(context.getApplicationContext());
        }
        return instance;
    }

    private final Context context;
    private MetadataDatabase database;
    private final SharedPreferences prefs;
    // A claim remains pending on disk until checkpointed; it survives process death.
    private final long[] claimed = new long[AvailabilityLanes.LIMIT];

    private AvailabilityStore(Context context) {
        this.context = context;
        prefs = context.getSharedPreferences("availability-support", Context.MODE_PRIVATE);
    }

    // Waking an app with collection disabled only needs SharedPreferences.
    private synchronized MetadataDatabase data() {
        if (database == null) database = new MetadataDatabase(context, claimed.length);
        return database;
    }

    // The channel serializes imports and clears. Drain worker claims before snapshotting.
    private boolean clearing;

    void archiveAndClear(Uri tree) throws Exception {
        synchronized (this) { clearing = true; }
        try {
            synchronized (this) {
                while (hasClaims()) wait();
            }
            data().archiveAndClear(tree);
        } finally {
            synchronized (this) { clearing = false; }
        }
    }

    private boolean hasClaims() {
        for (long aid : claimed) if (aid != 0) return true;
        return false;
    }

    boolean isEnabled() {
        return prefs.getBoolean(ENABLED, false);
    }

    void setEnabled(boolean enabled) throws IOException {
        if (!prefs.edit().putBoolean(ENABLED, enabled).commit()) {
            throw new IOException("无法保存后台验证开关");
        }
    }

    boolean isCoolingDown(boolean hanging) {
        long ordinaryUntil = prefs.getLong(RISK_UNTIL, 0);
        long until = hanging ? prefs.getLong(HANG_RISK_UNTIL, ordinaryUntil) : ordinaryUntil;
        return until > System.currentTimeMillis();
    }

    synchronized void recordRisk(long retryAfterMs, boolean hanging) throws IOException {
        long now = System.currentTimeMillis();
        long hangUntil = prefs.getLong(HANG_RISK_UNTIL, 0);
        long ordinaryUntil = prefs.getLong(RISK_UNTIL, 0);
        int failures = prefs.getInt(RISK_FAILURES, 0);
        // Concurrent responses under one cooldown are one episode.
        if ((hanging ? hangUntil : ordinaryUntil) <= now) {
            failures = Math.min(5, failures + 1);
            long delay = TimeUnit.MINUTES.toMillis(Math.min(120, 10 << (failures - 1)));
            ordinaryUntil = Math.max(ordinaryUntil, now + delay);
            hangUntil = now + TimeUnit.MINUTES.toMillis(5);
        }
        if (!prefs.edit().putInt(RISK_FAILURES, failures)
                .putLong(RISK_UNTIL, Math.max(ordinaryUntil, retryAfterMs))
                .putLong(HANG_RISK_UNTIL, Math.max(hangUntil, retryAfterMs)).commit()) {
            throw new IOException("Could not persist availability cooldown");
        }
    }

    synchronized void clearRisk() {
        if (prefs.contains(RISK_UNTIL) && !isCoolingDown(false)) {
            prefs.edit().remove(RISK_UNTIL).remove(HANG_RISK_UNTIL).remove(RISK_FAILURES).apply();
        }
    }

    Map<String, Object> status() {
        MetadataDatabase.Counts counts = data().counts();
        Map<String, Object> status = new ArrayMap<>(4);
        status.put("enabled", isEnabled());
        status.put("pending", counts.pending());
        status.put("results", counts.results());
        status.put("coolingDown", isCoolingDown(AvailabilityCollector.isHangMode()));
        return status;
    }

    long importCandidates(Uri uri) throws Exception {
        return data().load(uri);
    }

    synchronized long claimCandidate() {
        if (clearing) return 0;
        for (int slot = 0; slot < claimed.length; slot++) {
            if (claimed[slot] == 0) {
                long aid = data().nextCandidate(System.currentTimeMillis(), claimed);
                claimed[slot] = aid;
                return aid;
            }
        }
        throw new IllegalStateException("No verification claim slot");
    }

    synchronized void releaseCandidate(long aid) {
        for (int slot = 0; slot < claimed.length; slot++) {
            if (claimed[slot] == aid) {
                claimed[slot] = 0;
                if (clearing) notifyAll();
                return;
            }
        }
    }

    void deferCandidate(long aid) {
        data().defer(aid, System.currentTimeMillis() + TimeUnit.MINUTES.toMillis(15));
    }

    int pendingMask(long aid) {
        return data().pendingMask(aid);
    }

    void checkpoint(long aid, int stage, org.json.JSONObject packet) {
        data().checkpoint(aid, stage, packet);
    }

    String exchange(String request) throws Exception {
        return data().exchange(new org.json.JSONObject(request));
    }

    long exportResults(Uri uri) throws Exception {
        return data().export(uri);
    }
}
