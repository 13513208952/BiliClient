package com.example.piliplus;

import android.content.Context;
import android.database.sqlite.SQLiteException;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.NetworkRequest;
import android.os.SystemClock;
import android.util.Log;
import org.json.JSONException;
import org.json.JSONObject;

import androidx.annotation.Keep;
import androidx.annotation.NonNull;
import androidx.work.BackoffPolicy;
import androidx.work.Constraints;
import androidx.work.ExistingPeriodicWorkPolicy;
import androidx.work.NetworkType;
import androidx.work.PeriodicWorkRequest;
import androidx.work.WorkManager;
import androidx.work.Worker;
import androidx.work.WorkerParameters;

import java.io.ByteArrayOutputStream;
import java.io.FilterInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.time.format.DateTimeParseException;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeUnit;

@Keep // WorkManager persists the worker's class name and constructs it by reflection.
public final class AvailabilityWorker extends Worker {
    private static final String WORK_NAME = "availability-support";
    // A regular WorkManager job is subject to a shorter system window.
    private static final long BACKGROUND_MS = TimeUnit.MINUTES.toMillis(7);
    private static final long FOREGROUND_MS = TimeUnit.MINUTES.toMillis(15);
    private static final long IDLE_RETRY_MS = 20_000;
    private static final long REQUEST_MS = 30_000;
    private static final int MAX_API_BYTES = 16 * 1024 * 1024;
    private static final AvailabilityLanes LANES =
            new AvailabilityLanes(SystemClock::elapsedRealtime, FOREGROUND_MS);
    private static Network pooledWifi;

    private static synchronized Network pooledWifi(Network current) {
        // Android attaches its URL factory (and pool) to the Network object,
        // not its ID. Binder returns a new object for repeated lookups.
        if (current == null || !current.equals(pooledWifi)) pooledWifi = current;
        return pooledWifi;
    }

    static void setEnabled(Context context, AvailabilityStore store, boolean enabled)
            throws IOException, ExecutionException, InterruptedException {
        WorkManager manager = WorkManager.getInstance(context);
        if (!enabled) {
            store.setEnabled(false);
            LANES.enabledChanged(false);
            manager.cancelUniqueWork(WORK_NAME).getResult().get();
            return;
        }
        Constraints constraints = new Constraints.Builder()
                .setRequiresBatteryNotLow(true)
                .setRequiredNetworkRequest(new NetworkRequest.Builder()
                        .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                        .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                        .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
                        .build(), NetworkType.CONNECTED)
                .build();
        PeriodicWorkRequest request = new PeriodicWorkRequest.Builder(
                AvailabilityWorker.class, 15, TimeUnit.MINUTES)
                .setConstraints(constraints)
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
                .build();
        // Persist the work before reporting the setting as enabled. The worker shares this
        // monitor so its first invocation cannot see the previous setting during the change.
        synchronized (store) {
            manager.enqueueUniquePeriodicWork(WORK_NAME, ExistingPeriodicWorkPolicy.KEEP, request)
                    .getResult().get();
            store.setEnabled(true);
        }
        LANES.enabledChanged(true);
    }

    private volatile AvailabilityLanes.Lease background;

    static void onWake(Context context, Object owner) {
        LANES.wake(owner, () -> AvailabilityStore.get(context).isEnabled(),
                lease -> runForeground(context, lease));
    }

    static void onHidden(Object owner) {
        LANES.hide(owner);
    }

    static void setHangMode(boolean active) {
        LANES.setHangMode(active);
    }

    private static void runForeground(Context context, AvailabilityLanes.Lease lease) {
        AvailabilityStore store = AvailabilityStore.get(context);
        while (lease.live() && store.isEnabled()) {
            run(context, lease);
            if (!lease.live()) return;
            // Idle, network loss, or cooldown; never wait after success.
            try {
                Thread.sleep(IDLE_RETRY_MS);
            } catch (InterruptedException stopped) {
                Thread.currentThread().interrupt();
                return;
            }
        }
    }

    public AvailabilityWorker(@NonNull Context context, @NonNull WorkerParameters parameters) {
        super(context, parameters);
    }

    @NonNull
    @Override
    public Result doWork() {
        if (isHangMode()) return Result.success();
        if (!LANES.tryReserve()) return Result.retry();
        AvailabilityLanes.Lease lease =
                new AvailabilityLanes.Lease(SystemClock::elapsedRealtime, BACKGROUND_MS);
        background = lease;
        try {
            if (isStopped()) return Result.success();
            return run(getApplicationContext(), lease);
        } finally {
            background = null;
            LANES.release();
        }
    }

    private static Result run(Context context, AvailabilityLanes.Lease lease) {
        try {
            return runBatch(context, lease);
        } catch (IOException | SQLiteException failure) {
            Log.w("AvailabilityWorker", "Could not save availability progress", failure);
            return Result.retry();
        }
    }

    private static Result runBatch(Context context, AvailabilityLanes.Lease lease)
            throws IOException {
        AvailabilityStore store = AvailabilityStore.get(context);
        synchronized (store) {
            if (!store.isEnabled()) return Result.success();
        }
        ConnectivityManager networks = context.getSystemService(ConnectivityManager.class);
        while (lease.live() && store.isEnabled() && !store.isCoolingDown(isHangMode())) {
            Network wifi = pooledWifi(activeWifi(networks));
            if (wifi == null) return Result.retry();
            long aid = store.claimCandidate();
            if (aid == 0) return Result.success();
            try {
                int mask = store.pendingMask(aid);
                for (int stage = 0; stage < 4; stage++) {
                    if ((mask & (1 << stage)) == 0) continue;
                    JSONObject packet = fetch(networks, wifi, store, aid, stage, lease);
                    if (packet == null || !lease.live() || !store.isEnabled()
                            || !wifi.equals(activeWifi(networks))) return Result.retry();
                    store.checkpoint(aid, stage, packet);
                    store.clearRisk();
                }
            } catch (RiskControl risk) {
                store.recordRisk(risk.retryAfterMs, isHangMode());
                return Result.success();
            } catch (IOException | IllegalStateException transientFailure) {
                if (lease.live() && store.isEnabled() && wifi.equals(activeWifi(networks))) {
                    store.deferCandidate(aid);
                }
                return Result.retry();
            } finally {
                store.releaseCandidate(aid);
            }
        }
        return Result.success();
    }

    static boolean isHangMode() {
        return LANES.isHangMode();
    }

    private static Network activeWifi(ConnectivityManager networks) {
        Network active = networks.getActiveNetwork();
        if (active == null) {
            return null;
        }
        NetworkCapabilities caps = networks.getNetworkCapabilities(active);
        return caps != null
                && caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
                && !caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)
                && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
                && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) ? active : null;
    }

    private static JSONObject fetch(ConnectivityManager networks, Network wifi,
            AvailabilityStore store, long aid, int stage, AvailabilityLanes.Lease lease) throws IOException {
        // Bind DNS and sockets to this Wi-Fi Network, with no fallback to the default route.
        String route = switch (stage) {
            case 0 -> "web-interface/view?aid=" + aid;
            case 1 -> "tag/archive/tags?aid=" + aid;
            case 2 -> "v2/reply?type=1&sort=2&pn=1&oid=" + aid;
            default -> "web-interface/archive/related?aid=" + aid;
        };
        HttpURLConnection http = (HttpURLConnection) wifi.openConnection(new URL("https://api.bilibili.com/x/" + route));
        if (!lease.attach(http)) {
            http.disconnect();
            return null;
        }
        boolean consumed = false;
        try {
            http.setConnectTimeout(10_000);
            http.setReadTimeout(10_000);
            http.setInstanceFollowRedirects(false);
            http.setUseCaches(false);
            http.setRequestProperty("Accept", "application/json");
            http.setRequestProperty("Referer", "https://www.bilibili.com/");
            http.setRequestProperty("User-Agent", "BiliClient/metadata");
            if (!lease.live() || !store.isEnabled() || store.isCoolingDown(isHangMode())
                    || !wifi.equals(activeWifi(networks))) {
                return null;
            }
            long deadline = SystemClock.elapsedRealtime() + REQUEST_MS;
            int status = http.getResponseCode();
            if (isRiskCode(status)) {
                throw new RiskControl(retryAfter(http.getHeaderField("Retry-After")));
            }
            if (status != HttpURLConnection.HTTP_OK) {
                throw new IOException("Unexpected HTTP status");
            }
            try (InputStream stream = new BoundedResponse(http.getInputStream(), deadline)) {
                ByteArrayOutputStream body = new ByteArrayOutputStream();
                byte[] buffer = new byte[8192];
                for (int n; (n = stream.read(buffer)) != -1; ) body.write(buffer, 0, n);
                consumed = true;
                JSONObject packet = new JSONObject(body.toString(StandardCharsets.UTF_8.name()));
                long code = packet.getLong("code");
                if (isRiskCode(code)) throw new RiskControl(retryAfter(http.getHeaderField("Retry-After")));
                if (Math.abs(code) >= 500 && Math.abs(code) <= 599) throw new IOException("Transient API error");
                return MetadataAssist.compact(packet, stage, aid);
            } catch (JSONException malformed) {
                throw new IOException("Incomplete metadata reply", malformed);
            }
        } finally {
            if (lease.detach(http) && !consumed) http.disconnect();
        }
    }

    @Override
    public void onStopped() {
        AvailabilityLanes.Lease lease = background;
        if (lease != null) lease.cancel();
    }

    private static boolean isRiskCode(long code) {
        return code == 412 || code == 429 || code == -412 || code == -429
                || code == -352 || code == -509 || code == -799;
    }

    private static long retryAfter(String header) {
        if (header == null) {
            return 0;
        }
        String value = header.trim();
        try {
            long delay = TimeUnit.SECONDS.toMillis(Long.parseLong(value));
            long now = System.currentTimeMillis();
            return delay <= 0 ? 0 : now + Math.min(delay, Long.MAX_VALUE - now);
        } catch (NumberFormatException notSeconds) {
            try {
                return ZonedDateTime.parse(value, DateTimeFormatter.RFC_1123_DATE_TIME)
                        .toInstant().toEpochMilli();
            } catch (DateTimeParseException | ArithmeticException invalid) {
                return 0;
            }
        }
    }

    private static final class RiskControl extends IOException {
        final long retryAfterMs;

        RiskControl(long retryAfterMs) {
            this.retryAfterMs = retryAfterMs;
        }
    }

    private static final class BoundedResponse extends FilterInputStream {
        private final long deadline;
        private int consumed;

        BoundedResponse(InputStream in, long deadline) {
            super(in);
            this.deadline = deadline;
        }

        @Override
        public int read() throws IOException {
            int value = in.read();
            checkBounds(value == -1 ? 0 : 1);
            return value;
        }

        @Override
        public int read(byte[] bytes, int offset, int length) throws IOException {
            int count = in.read(bytes, offset, length);
            checkBounds(Math.max(count, 0));
            return count;
        }

        private void checkBounds(int bytesRead) throws IOException {
            consumed += bytesRead;
            if (consumed > MAX_API_BYTES || SystemClock.elapsedRealtime() > deadline) {
                throw new IOException("Availability response limit exceeded");
            }
        }
    }
}
