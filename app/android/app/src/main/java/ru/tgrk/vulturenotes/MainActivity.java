package ru.tgrk.vulturenotes;

import android.content.ContentResolver;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import android.os.SystemClock;
import android.view.InputDevice;
import android.view.KeyEvent;
import android.view.MotionEvent;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;


public class MainActivity extends FlutterActivity {
    private static final String CHANNEL = "linwood.dev/butterfly";
    private static final String STYLUS_CHANNEL = "linwood.dev/butterfly/stylus";
    private static final long STYLUS_DEBOUNCE_MS = 180L;

    // Android 14+ (API 34) stylus button keycodes declared as ints for minSdk 24 safety.
    private static final int KEYCODE_STYLUS_BUTTON_PRIMARY_COMPAT = 308;
    private static final int KEYCODE_STYLUS_BUTTON_SECONDARY_COMPAT = 309;
    private static final int KEYCODE_STYLUS_BUTTON_TERTIARY_COMPAT = 310;
    private static final int KEYCODE_STYLUS_BUTTON_TAIL_COMPAT = 311;
    // Huawei M-Pencil double-tap keycodes (715 on EMUI/HarmonyOS, KEYCODE_F20 = 333).
    private static final int KEYCODE_HUAWEI_STYLUS_DOUBLE_TAP = 715;
    private static final int KEYCODE_F20_COMPAT = 333;

    private Map<String, Object> importIntent;
    @Nullable
    private MethodChannel stylusChannel;
    private long lastStylusEventTimeMs = 0L;

    @Override
    @Nullable
    public String getInitialRoute() {
        if (handleIntent(getIntent())) {
            return "/intent";
        }
        return super.getInitialRoute();
    }

    @Override
    protected void onNewIntent(@NonNull Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        if (handleIntent(intent) && getFlutterEngine() != null) {
            getFlutterEngine().getNavigationChannel().pushRoute("/intent");
        }
    }

    private boolean handleIntent(Intent intent) {
        String action = intent.getAction();
        String type = intent.getType();

        if (!Intent.ACTION_VIEW.equals(action)
                && !Intent.ACTION_EDIT.equals(action)
                && !Intent.ACTION_SEND.equals(action)) {
            return false;
        }
        Uri uri = intent.getData();
        if (uri == null) {
            uri = getParcelableExtraStream(intent);
        }
        if (uri == null && intent.getClipData() != null && intent.getClipData().getItemCount() > 0) {
            uri = intent.getClipData().getItemAt(0).getUri();
        }
        if (uri != null) {
            String scheme = uri.getScheme();
            if (!ContentResolver.SCHEME_CONTENT.equals(scheme)
                    && !ContentResolver.SCHEME_FILE.equals(scheme)
                    && !ContentResolver.SCHEME_ANDROID_RESOURCE.equals(scheme)) {
                return false;
            }
            if (type == null) {
                type = getContentResolver().getType(uri);
            }
            setImportIntent(type != null ? type : "application/octet-stream", uri.toString());
            return true;
        }
        if (Intent.ACTION_SEND.equals(action)) {
            String text = intent.getStringExtra(Intent.EXTRA_TEXT);
            if (text != null) {
                setImportIntent(type != null ? type : "text/plain", text.getBytes(StandardCharsets.UTF_8));
                return true;
            }
        }
        return false;
    }

    private void setImportIntent(String type, Object source) {
        Map<String, Object> payload = new HashMap<>();
        payload.put("type", type);
        payload.put("source", source);
        importIntent = payload;
    }

    @Nullable
    @SuppressWarnings("deprecation")
    private Uri getParcelableExtraStream(Intent intent) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri.class);
        }
        return intent.getParcelableExtra(Intent.EXTRA_STREAM);
    }

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);
        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), CHANNEL)
                .setMethodCallHandler((call, result) -> {
                    if (call.method.equals("getImportIntent")) {
                        result.success(importIntent);
                    } else {
                        result.notImplemented();
                    }
                });
        stylusChannel = new MethodChannel(
                flutterEngine.getDartExecutor().getBinaryMessenger(),
                STYLUS_CHANNEL
        );
    }

    @Override
    public void cleanUpFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        stylusChannel = null;
        super.cleanUpFlutterEngine(flutterEngine);
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        if (event != null && isStylusButtonKeyEvent(event)) {
            if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
                notifyStylusButtonPressed("key", event.getKeyCode(), event.getSource());
            }
            return true;
        }
        return super.dispatchKeyEvent(event);
    }

    @Override
    public boolean dispatchGenericMotionEvent(MotionEvent event) {
        if (event != null && event.getActionMasked() == MotionEvent.ACTION_BUTTON_PRESS) {
            int actionIndex = event.getActionIndex();
            int toolType = event.getToolType(actionIndex);
            int actionButton = event.getActionButton();
            boolean isStylusBarrelButton =
                    actionButton == MotionEvent.BUTTON_STYLUS_PRIMARY
                            || actionButton == MotionEvent.BUTTON_STYLUS_SECONDARY;
            if (toolType == MotionEvent.TOOL_TYPE_STYLUS && isStylusBarrelButton) {
                notifyStylusButtonPressed("motion", actionButton, event.getSource());
            }
        }
        return super.dispatchGenericMotionEvent(event);
    }

    private boolean isStylusButtonKeyEvent(@NonNull KeyEvent event) {
        int keyCode = event.getKeyCode();
        switch (keyCode) {
            case KEYCODE_STYLUS_BUTTON_PRIMARY_COMPAT:
            case KEYCODE_STYLUS_BUTTON_SECONDARY_COMPAT:
            case KEYCODE_STYLUS_BUTTON_TERTIARY_COMPAT:
            case KEYCODE_STYLUS_BUTTON_TAIL_COMPAT:
            case KEYCODE_HUAWEI_STYLUS_DOUBLE_TAP:
                return true;
            case KEYCODE_F20_COMPAT:
                int source = event.getSource();
                boolean isStylusSource =
                        (source & InputDevice.SOURCE_STYLUS) == InputDevice.SOURCE_STYLUS
                                || (source & InputDevice.SOURCE_BLUETOOTH_STYLUS)
                                        == InputDevice.SOURCE_BLUETOOTH_STYLUS;
                return isStylusSource
                        || (event.getAction() == KeyEvent.ACTION_DOWN
                                && event.getRepeatCount() == 0);
            default:
                return false;
        }
    }

    private void notifyStylusButtonPressed(@NonNull String source, int code, int inputSource) {
        long now = SystemClock.uptimeMillis();
        if (now - lastStylusEventTimeMs < STYLUS_DEBOUNCE_MS) {
            return;
        }
        lastStylusEventTimeMs = now;
        if (stylusChannel == null) {
            return;
        }
        Map<String, Object> args = new HashMap<>();
        args.put("source", source);
        args.put("code", code);
        args.put("inputSource", inputSource);
        runOnUiThread(() -> {
            MethodChannel channel = stylusChannel;
            if (channel != null) {
                channel.invokeMethod("stylusButtonPressed", args);
            }
        });
    }
}
