package com.example.piliplus.nostalgia;

import android.app.ActivityManager;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.BatteryManager;
import android.os.PowerManager;
import android.os.Process;
import android.os.SystemClock;

import java.util.HashMap;
import java.util.Map;

final class RecommendationDevice {
    private long time, cpu;

    // Called on the channel's serial I/O executor, never the Android UI thread.
    Map<String, Object> read(Context context) {
        ActivityManager.MemoryInfo memory = new ActivityManager.MemoryInfo();
        context.getSystemService(ActivityManager.class).getMemoryInfo(memory);
        PowerManager power = context.getSystemService(PowerManager.class);
        Intent battery = context.registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
        int level = battery == null ? -1 : battery.getIntExtra(BatteryManager.EXTRA_LEVEL, -1);
        int scale = battery == null ? 0 : battery.getIntExtra(BatteryManager.EXTRA_SCALE, 0);
        int status = battery == null ? 0 : battery.getIntExtra(BatteryManager.EXTRA_STATUS, 0);
        long now = SystemClock.uptimeMillis();
        long used = Process.getElapsedCpuTime();
        boolean idle = time != 0 && now - time >= 1000 && (used - cpu) * 4 < now - time;
        if (time == 0 || now - time >= 1000) {
            time = now;
            cpu = used;
        }
        Map<String, Object> values = new HashMap<>();
        values.put("total", memory.totalMem);
        values.put("available", memory.availMem);
        values.put("saving", power.isPowerSaveMode());
        values.put("battery", scale > 0 && level >= 0 ? level * 100 / scale : -1);
        values.put("charging", status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL);
        values.put("idle", idle && !memory.lowMemory && power.getCurrentThermalStatus() < PowerManager.THERMAL_STATUS_MODERATE);
        return values;
    }
}
