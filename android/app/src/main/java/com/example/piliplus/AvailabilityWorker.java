package com.example.piliplus;

import android.content.Context;

import androidx.annotation.Keep;
import androidx.annotation.NonNull;
import androidx.work.Worker;
import androidx.work.WorkerParameters;

import com.example.piliplus.nostalgia.AvailabilityCollector;

@Keep // WorkManager persists this fully qualified class name across upgrades.
public final class AvailabilityWorker extends Worker {
    private final AvailabilityCollector collector = new AvailabilityCollector();

    public AvailabilityWorker(@NonNull Context context, @NonNull WorkerParameters parameters) {
        super(context, parameters);
    }

    @NonNull
    @Override
    public Result doWork() {
        return collector.runBackground(getApplicationContext(), this::isStopped);
    }

    @Override
    public void onStopped() {
        collector.cancelBackground();
    }
}
