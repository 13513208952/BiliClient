package com.example.piliplus.nostalgia;

import android.app.Activity;
import android.content.ContentResolver;
import android.content.Context;
import android.os.Build;
import android.content.Intent;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.view.View;
import android.view.WindowInsets;
import android.view.WindowManager;

import androidx.annotation.Nullable;

import java.io.IOException;
import java.util.concurrent.Executor;
import java.util.concurrent.Executors;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

public final class AvailabilitySupportChannel {
    private static final String CHANNEL = "com.bilibilitakemeback/availability-support";
    private static final int IMPORT_REQUEST = 0x4151;
    private static final int EXPORT_REQUEST = 0x4152;
    private static final Executor IO = Executors.newSingleThreadExecutor();

    private final Activity activity;
    private final Context context;
    private final MethodChannel channel;
    private final RecommendationDevice device = new RecommendationDevice();
    private MethodChannel.Result pickerResult;
    private int pickerRequest;
    private boolean hanging;
    private float savedBrightness;
    private boolean savedKeepScreenOn;
    private boolean savedStatusVisible;
    private int savedUiVisibility;

    public AvailabilitySupportChannel(Activity activity, BinaryMessenger messenger) {
        this.activity = activity;
        context = activity.getApplicationContext();
        channel = new MethodChannel(messenger, CHANNEL);
        channel.setMethodCallHandler(this::handle);
    }

    private void handle(MethodCall call, MethodChannel.Result result) {
        switch (call.method) {
            case "recommendationDevice" -> run(result, () -> device.read(context));
            case "exchange" -> run(result, () -> AvailabilityStore.get(context).exchange((String) call.arguments));
            case "status" -> run(result, () -> AvailabilityStore.get(context).status());
            case "archiveAndClear" -> run(result, () -> {
                AvailabilityStore.get(context).archiveAndClear(Uri.parse((String) call.arguments));
                return null;
            });
            case "setEnabled" -> {
                if (!(call.arguments instanceof Boolean enabled)) {
                    result.error("invalid_arguments", "缺少后台验证开关值", null);
                    return;
                }
                run(result, () -> {
                    AvailabilityCollector.setEnabled(context, AvailabilityStore.get(context), enabled);
                    return null;
                });
            }
            case "setHangMode" -> {
                if (!(call.arguments instanceof Boolean enabled)) {
                    result.error("invalid_arguments", "缺少挂机模式状态", null);
                    return;
                }
                setHangMode(enabled);
                result.success(null);
            }
            case "importCandidates" -> openPicker(IMPORT_REQUEST, result);
            case "exportResults" -> openPicker(EXPORT_REQUEST, result);
            default -> result.notImplemented();
        }
    }

    public void onResume() {
        AvailabilityCollector.onWake(context, activity);
    }

    public void onStop() {
        setHangMode(false);
        AvailabilityCollector.onHidden(activity);
    }

    @SuppressWarnings("deprecation")
    private void setHangMode(boolean enabled) {
        if (hanging == enabled) return;
        hanging = enabled;
        var window = activity.getWindow();
        var attributes = window.getAttributes();
        var decor = window.getDecorView();
        int keepOn = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON;
        if (enabled) {
            savedBrightness = attributes.screenBrightness;
            savedKeepScreenOn = (attributes.flags & keepOn) != 0;
            attributes.screenBrightness = 0.06f;
            attributes.flags |= keepOn;
        } else {
            attributes.screenBrightness = savedBrightness;
            if (!savedKeepScreenOn) attributes.flags &= ~keepOn;
        }
        window.setAttributes(attributes);
        // Leave Android Back available (gesture or three-button navigation).
        if (Build.VERSION.SDK_INT >= 30) {
            var controller = window.getInsetsController();
            if (controller != null) {
                int statusBars = WindowInsets.Type.statusBars();
                if (enabled) {
                    var insets = decor.getRootWindowInsets();
                    savedStatusVisible = insets == null || insets.isVisible(statusBars);
                    controller.hide(statusBars);
                } else if (savedStatusVisible) {
                    controller.show(statusBars);
                }
            }
        } else if (enabled) {
            savedUiVisibility = decor.getSystemUiVisibility();
            decor.setSystemUiVisibility(savedUiVisibility | View.SYSTEM_UI_FLAG_FULLSCREEN);
        } else {
            decor.setSystemUiVisibility(savedUiVisibility);
        }
        AvailabilityCollector.setHangMode(enabled);
    }

    private void openPicker(int request, MethodChannel.Result result) {
        if (pickerResult != null) {
            result.error("picker_busy", "文件选择窗口已打开", null);
            return;
        }
        Intent intent = new Intent(request == IMPORT_REQUEST
                ? Intent.ACTION_OPEN_DOCUMENT : Intent.ACTION_CREATE_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE);
        if (request == IMPORT_REQUEST) {
            intent.setType("*/*");
        } else {
            intent.setType("application/x-ndjson");
            intent.putExtra(Intent.EXTRA_TITLE, "手机元数据结果.jsonl");
        }
        pickerRequest = request;
        pickerResult = result;
        try {
            activity.startActivityForResult(intent, request);
        } catch (RuntimeException unavailable) {
            pickerResult = null;
            result.error("picker_unavailable", "无法打开系统文件选择器", null);
        }
    }

    public boolean onActivityResult(int request, int resultCode, @Nullable Intent data) {
        if (pickerResult == null || request != pickerRequest) {
            return false;
        }
        MethodChannel.Result result = pickerResult;
        pickerResult = null;
        Uri uri = data == null ? null : data.getData();
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null);
        } else if (!ContentResolver.SCHEME_CONTENT.equals(uri.getScheme())) {
            result.error("invalid_document", "无法访问所选文件", null);
        } else {
            run(result, () -> {
                AvailabilityStore store = AvailabilityStore.get(context);
                if (request == IMPORT_REQUEST) {
                    return store.importCandidates(uri);
                }
                try {
                    return store.exportResults(uri);
                } catch (Exception failure) {
                    try {
                        DocumentsContract.deleteDocument(context.getContentResolver(), uri);
                    } catch (IOException | RuntimeException ignored) {
                        // Some providers do not support deleting a partial newly created document.
                    }
                    throw failure;
                }
            });
        }
        return true;
    }

    public void close() {
        onStop();
        channel.setMethodCallHandler(null);
        if (pickerResult != null) {
            pickerResult.success(null);
            pickerResult = null;
        }
    }

    private static void run(MethodChannel.Result result, Operation operation) {
        IO.execute(() -> {
            try {
                result.success(operation.execute());
            } catch (Exception failure) {
                if (failure instanceof InterruptedException) {
                    Thread.currentThread().interrupt();
                }
                result.error("availability_support_failed", failure.getMessage(), null);
            }
        });
    }

    @FunctionalInterface
    private interface Operation {
        Object execute() throws Exception;
    }
}
