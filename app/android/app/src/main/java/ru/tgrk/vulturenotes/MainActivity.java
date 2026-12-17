package ru.tgrk.vulturenotes;

import android.Manifest;
import android.content.ContentResolver;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.media.AudioAttributes;
import android.media.MediaPlayer;
import android.media.MediaRecorder;
import android.media.PlaybackParams;
import android.net.Uri;
import android.os.Build;
import android.os.SystemClock;
import android.util.Log;
import android.view.InputDevice;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.WindowManager;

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
    private static final String WAKELOCK_CHANNEL = "ru.tgrk.vulturenotes/wakelock";
    private static final String AUDIO_CHANNEL = "ru.tgrk.vulturenotes/audio";
    private static final String STYLUS_LOG_TAG = "VultureStylus";
    private static final int REQUEST_CODE_RECORD_AUDIO = 4201;
    // 350ms debounce prevents Huawei M-Pencil rapid double-events (~200-300ms apart)
    // from double-toggling Pen -> Eraser -> Pen.
    private static final long STYLUS_DEBOUNCE_MS = 350L;

    // Android 14+ (API 34) stylus button keycodes declared as ints for minSdk 24 safety.
    private static final int KEYCODE_STYLUS_BUTTON_PRIMARY_COMPAT = 308;
    private static final int KEYCODE_STYLUS_BUTTON_SECONDARY_COMPAT = 309;
    private static final int KEYCODE_STYLUS_BUTTON_TERTIARY_COMPAT = 310;
    private static final int KEYCODE_STYLUS_BUTTON_TAIL_COMPAT = 311;
    // Huawei M-Pencil vendor keycodes on EMUI/HarmonyOS (718 = M-Pencil 2/3 double-tap;
    // 714..719 cover HarmonyOS stylus variants; KEYCODE_F20 = 333).
    private static final int KEYCODE_HUAWEI_STYLUS_714 = 714;
    private static final int KEYCODE_HUAWEI_STYLUS_715 = 715;
    private static final int KEYCODE_HUAWEI_STYLUS_716 = 716;
    private static final int KEYCODE_HUAWEI_STYLUS_717 = 717;
    private static final int KEYCODE_HUAWEI_STYLUS_DOUBLE_TAP = 718;
    private static final int KEYCODE_HUAWEI_STYLUS_719 = 719;
    private static final int KEYCODE_F20_COMPAT = 333;

    private Map<String, Object> importIntent;
    @Nullable
    private MethodChannel stylusChannel;
    private long lastStylusEventTimeMs = 0L;
    private boolean lastHoverStylusButtonDown = false;
    @Nullable
    private MediaRecorder audioRecorder;
    @Nullable
    private MediaPlayer audioPlayer;
    @Nullable
    private String currentRecordingPath;
    private long recordingStartElapsedMs = 0L;
    private long recordingAccumulatedMs = 0L;
    private boolean recordingPaused = false;
    private float currentPlaybackRate = 1.0f;
    @Nullable
    private MethodChannel.Result pendingRecordResult;
    @Nullable
    private String pendingRecordPath;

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
        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), WAKELOCK_CHANNEL)
                .setMethodCallHandler((call, result) -> {
                    if (!"setEnabled".equals(call.method)) {
                        result.notImplemented();
                        return;
                    }
                    boolean enabled = false;
                    if (call.arguments instanceof Boolean) {
                        enabled = (Boolean) call.arguments;
                    } else if (call.arguments instanceof Map) {
                        Object raw = ((Map<?, ?>) call.arguments).get("enabled");
                        if (raw instanceof Boolean) {
                            enabled = (Boolean) raw;
                        }
                    }
                    final boolean keepAwake = enabled;
                    runOnUiThread(() -> {
                        if (keepAwake) {
                            getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                        } else {
                            getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                        }
                        result.success(true);
                    });
                });
        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), AUDIO_CHANNEL)
                .setMethodCallHandler(this::handleAudioMethodCall);
    }

    @Override
    public void cleanUpFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        stylusChannel = null;
        lastHoverStylusButtonDown = false;
        releaseAudioResources();
        super.cleanUpFlutterEngine(flutterEngine);
    }

    @Override
    protected void onDestroy() {
        releaseAudioResources();
        super.onDestroy();
    }

    @Override
    public void onRequestPermissionsResult(
            int requestCode,
            @NonNull String[] permissions,
            @NonNull int[] grantResults
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode == REQUEST_CODE_RECORD_AUDIO && pendingRecordResult != null) {
            MethodChannel.Result result = pendingRecordResult;
            String path = pendingRecordPath;
            pendingRecordResult = null;
            pendingRecordPath = null;
            boolean granted = grantResults.length > 0
                    && grantResults[0] == PackageManager.PERMISSION_GRANTED;
            if (granted && path != null) {
                startMediaRecorder(path, result);
            } else {
                result.error("PERMISSION_DENIED", "Microphone permission denied", null);
            }
        }
    }

    private void handleAudioMethodCall(
            @NonNull io.flutter.plugin.common.MethodCall call,
            @NonNull MethodChannel.Result result
    ) {
        Map<?, ?> args = call.arguments instanceof Map ? (Map<?, ?>) call.arguments : null;
        switch (call.method) {
            case "startRecording": {
                String path = args != null && args.get("path") instanceof String
                        ? (String) args.get("path")
                        : null;
                if (path == null || path.isEmpty()) {
                    result.error("INVALID_ARGS", "Recording path is required", null);
                    return;
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M
                        && checkSelfPermission(Manifest.permission.RECORD_AUDIO)
                        != PackageManager.PERMISSION_GRANTED) {
                    if (pendingRecordResult != null) {
                        pendingRecordResult.error(
                                "PERMISSION_CANCELLED",
                                "Superseded by newer recording request",
                                null
                        );
                    }
                    pendingRecordResult = result;
                    pendingRecordPath = path;
                    requestPermissions(
                            new String[]{Manifest.permission.RECORD_AUDIO},
                            REQUEST_CODE_RECORD_AUDIO
                    );
                    return;
                }
                startMediaRecorder(path, result);
                break;
            }
            case "pauseRecording": {
                if (audioRecorder != null && !recordingPaused
                        && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    try {
                        audioRecorder.pause();
                        recordingAccumulatedMs += Math.max(
                                0L,
                                SystemClock.elapsedRealtime() - recordingStartElapsedMs
                        );
                        recordingPaused = true;
                    } catch (Exception ignored) {
                        // Keep consistent state on OEM quirks.
                    }
                }
                result.success(true);
                break;
            }
            case "resumeRecording": {
                if (audioRecorder != null && recordingPaused
                        && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    try {
                        audioRecorder.resume();
                        recordingStartElapsedMs = SystemClock.elapsedRealtime();
                        recordingPaused = false;
                    } catch (Exception ignored) {
                        // Keep consistent state on OEM quirks.
                    }
                }
                result.success(true);
                break;
            }
            case "stopRecording": {
                long durationMs = getActiveRecordingDurationMs();
                String path = currentRecordingPath != null ? currentRecordingPath : "";
                stopAndReleaseRecorder();
                Map<String, Object> payload = new HashMap<>();
                payload.put("path", path);
                payload.put("durationMs", (int) Math.max(0L, durationMs));
                result.success(payload);
                break;
            }
            case "playAudio": {
                String path = args != null && args.get("path") instanceof String
                        ? (String) args.get("path")
                        : null;
                if (path == null || path.isEmpty()) {
                    result.error("INVALID_ARGS", "Audio path is required", null);
                    return;
                }
                int positionMs = getIntArg(args, "positionMs", 0);
                float rate = getFloatArg(args, "rate", 1.0f);
                playMediaFile(path, positionMs, rate, result);
                break;
            }
            case "pauseAudio": {
                if (audioPlayer != null && audioPlayer.isPlaying()) {
                    audioPlayer.pause();
                }
                result.success(true);
                break;
            }
            case "resumeAudio": {
                if (audioPlayer != null && !audioPlayer.isPlaying()) {
                    applyPlaybackRate(audioPlayer, currentPlaybackRate, true);
                    if (!audioPlayer.isPlaying()) {
                        audioPlayer.start();
                    }
                }
                result.success(true);
                break;
            }
            case "stopAudio": {
                stopAndReleasePlayer();
                result.success(true);
                break;
            }
            case "seekAudio": {
                int positionMs = getIntArg(args, "positionMs", 0);
                if (audioPlayer != null) {
                    int duration = Math.max(0, audioPlayer.getDuration());
                    int target = Math.max(0, positionMs);
                    if (duration > 0) {
                        target = Math.min(target, duration);
                    }
                    audioPlayer.seekTo(target);
                }
                result.success(true);
                break;
            }
            case "setPlaybackRate": {
                float rate = getFloatArg(args, "rate", 1.0f);
                currentPlaybackRate = Math.max(0.5f, Math.min(2.0f, rate));
                if (audioPlayer != null) {
                    applyPlaybackRate(audioPlayer, currentPlaybackRate, audioPlayer.isPlaying());
                }
                result.success(true);
                break;
            }
            case "getPositionMs": {
                Map<String, Object> payload = new HashMap<>();
                if (audioPlayer != null) {
                    payload.put("positionMs", Math.max(0, audioPlayer.getCurrentPosition()));
                    payload.put("durationMs", Math.max(0, audioPlayer.getDuration()));
                    payload.put("isPlaying", audioPlayer.isPlaying());
                } else if (audioRecorder != null) {
                    payload.put("positionMs", (int) Math.max(0L, getActiveRecordingDurationMs()));
                    payload.put("durationMs", 0);
                    payload.put("isPlaying", false);
                } else {
                    payload.put("positionMs", 0);
                    payload.put("durationMs", 0);
                    payload.put("isPlaying", false);
                }
                result.success(payload);
                break;
            }
            case "transcribeAudio": {
                Map<String, Object> payload = new HashMap<>();
                payload.put("unsupported", true);
                payload.put("supported", false);
                payload.put("reason", "android_fallback_to_byok");
                result.success(payload);
                break;
            }
            default:
                result.notImplemented();
                break;
        }
    }

    @SuppressWarnings("deprecation")
    private void startMediaRecorder(@NonNull String path, @NonNull MethodChannel.Result result) {
        try {
            stopAndReleasePlayer();
            stopAndReleaseRecorder();

            MediaRecorder recorder = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
                    ? new MediaRecorder(this)
                    : new MediaRecorder();
            recorder.setAudioSource(MediaRecorder.AudioSource.MIC);
            recorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4);
            recorder.setAudioEncoder(MediaRecorder.AudioEncoder.AAC);
            recorder.setAudioSamplingRate(44100);
            recorder.setAudioEncodingBitRate(96000);
            recorder.setOutputFile(path);
            recorder.prepare();
            recorder.start();

            audioRecorder = recorder;
            currentRecordingPath = path;
            recordingAccumulatedMs = 0L;
            recordingStartElapsedMs = SystemClock.elapsedRealtime();
            recordingPaused = false;
            result.success(true);
        } catch (Exception e) {
            stopAndReleaseRecorder();
            result.error("RECORD_ERROR", e.getMessage(), null);
        }
    }

    private void playMediaFile(
            @NonNull String path,
            int positionMs,
            float rate,
            @NonNull MethodChannel.Result result
    ) {
        try {
            stopAndReleasePlayer();
            MediaPlayer player = new MediaPlayer();
            player.setAudioAttributes(
                    new AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build()
            );
            player.setDataSource(path);
            player.prepare();
            int duration = Math.max(0, player.getDuration());
            if (positionMs > 0) {
                int target = duration > 0 ? Math.min(positionMs, duration) : positionMs;
                player.seekTo(target);
            }
            currentPlaybackRate = Math.max(0.5f, Math.min(2.0f, rate));
            applyPlaybackRate(player, currentPlaybackRate, true);
            if (!player.isPlaying()) {
                player.start();
            }
            audioPlayer = player;

            Map<String, Object> payload = new HashMap<>();
            payload.put("durationMs", duration);
            result.success(payload);
        } catch (Exception e) {
            stopAndReleasePlayer();
            result.error("PLAYBACK_ERROR", e.getMessage(), null);
        }
    }

    private void applyPlaybackRate(
            @NonNull MediaPlayer player,
            float rate,
            boolean shouldPlayNow
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && shouldPlayNow) {
            try {
                PlaybackParams params = player.getPlaybackParams();
                if (params == null) {
                    params = new PlaybackParams();
                }
                params.setSpeed(rate);
                player.setPlaybackParams(params);
            } catch (Exception ignored) {
                // Fall back to default speed if device rejects PlaybackParams.
            }
        }
    }

    private long getActiveRecordingDurationMs() {
        if (audioRecorder == null) return 0L;
        if (recordingPaused) return recordingAccumulatedMs;
        return recordingAccumulatedMs
                + Math.max(0L, SystemClock.elapsedRealtime() - recordingStartElapsedMs);
    }

    private void stopAndReleaseRecorder() {
        if (audioRecorder != null) {
            try {
                audioRecorder.stop();
            } catch (Exception ignored) {
                // Ignore stop failure if recording was very short.
            }
            try {
                audioRecorder.reset();
                audioRecorder.release();
            } catch (Exception ignored) {
                // Ignore release failure.
            }
            audioRecorder = null;
        }
        currentRecordingPath = null;
        recordingAccumulatedMs = 0L;
        recordingStartElapsedMs = 0L;
        recordingPaused = false;
    }

    private void stopAndReleasePlayer() {
        if (audioPlayer != null) {
            try {
                if (audioPlayer.isPlaying()) {
                    audioPlayer.stop();
                }
            } catch (Exception ignored) {
                // Ignore stop failure.
            }
            try {
                audioPlayer.reset();
                audioPlayer.release();
            } catch (Exception ignored) {
                // Ignore release failure.
            }
            audioPlayer = null;
        }
    }

    private void releaseAudioResources() {
        stopAndReleaseRecorder();
        stopAndReleasePlayer();
    }

    private static int getIntArg(@Nullable Map<?, ?> args, @NonNull String key, int fallback) {
        if (args == null) return fallback;
        Object raw = args.get(key);
        if (raw instanceof Number) return ((Number) raw).intValue();
        return fallback;
    }

    private static float getFloatArg(
            @Nullable Map<?, ?> args,
            @NonNull String key,
            float fallback
    ) {
        if (args == null) return fallback;
        Object raw = args.get(key);
        if (raw instanceof Number) return ((Number) raw).floatValue();
        return fallback;
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        if (event != null) {
            int keyCode = event.getKeyCode();
            if (event.getAction() == KeyEvent.ACTION_DOWN
                    && keyCode != KeyEvent.KEYCODE_BACK
                    && keyCode != KeyEvent.KEYCODE_VOLUME_UP
                    && keyCode != KeyEvent.KEYCODE_VOLUME_DOWN) {
                Log.d(
                        STYLUS_LOG_TAG,
                        "keyDown keyCode=" + keyCode
                                + " repeat=" + event.getRepeatCount()
                                + " source=" + event.getSource()
                                + " scanCode=" + event.getScanCode()
                );
            }
            if (isStylusButtonKeyEvent(event)) {
                if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
                    notifyStylusButtonPressed("key", keyCode, event.getSource());
                }
                return true;
            }
        }
        return super.dispatchKeyEvent(event);
    }

    @Override
    public boolean dispatchGenericMotionEvent(MotionEvent event) {
        if (event != null) {
            int action = event.getActionMasked();
            int actionIndex = event.getActionIndex();
            int toolType = event.getPointerCount() > actionIndex
                    ? event.getToolType(actionIndex)
                    : MotionEvent.TOOL_TYPE_UNKNOWN;
            int buttonState = event.getButtonState();
            int stylusButtonMask =
                    MotionEvent.BUTTON_STYLUS_PRIMARY | MotionEvent.BUTTON_STYLUS_SECONDARY;

            if (action == MotionEvent.ACTION_BUTTON_PRESS
                    || (toolType == MotionEvent.TOOL_TYPE_STYLUS && buttonState != 0)) {
                Log.d(
                        STYLUS_LOG_TAG,
                        "genericMotion action=" + action
                                + " toolType=" + toolType
                                + " actionButton=" + event.getActionButton()
                                + " buttonState=" + buttonState
                                + " source=" + event.getSource()
                );
            }

            if (action == MotionEvent.ACTION_BUTTON_PRESS) {
                int actionButton = event.getActionButton();
                boolean isStylusBarrelButton =
                        actionButton == MotionEvent.BUTTON_STYLUS_PRIMARY
                                || actionButton == MotionEvent.BUTTON_STYLUS_SECONDARY;
                if (toolType == MotionEvent.TOOL_TYPE_STYLUS && isStylusBarrelButton) {
                    notifyStylusButtonPressed("motion", actionButton, event.getSource());
                }
            } else if (action == MotionEvent.ACTION_HOVER_MOVE) {
                if (toolType == MotionEvent.TOOL_TYPE_STYLUS) {
                    boolean stylusButtonDown = (buttonState & stylusButtonMask) != 0;
                    if (stylusButtonDown && !lastHoverStylusButtonDown) {
                        notifyStylusButtonPressed(
                                "hover_motion",
                                buttonState & stylusButtonMask,
                                event.getSource()
                        );
                    }
                    lastHoverStylusButtonDown = stylusButtonDown;
                }
            } else if (action == MotionEvent.ACTION_HOVER_EXIT) {
                lastHoverStylusButtonDown = false;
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
            case KEYCODE_HUAWEI_STYLUS_714:
            case KEYCODE_HUAWEI_STYLUS_715:
            case KEYCODE_HUAWEI_STYLUS_716:
            case KEYCODE_HUAWEI_STYLUS_717:
            case KEYCODE_HUAWEI_STYLUS_DOUBLE_TAP:
            case KEYCODE_HUAWEI_STYLUS_719:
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
