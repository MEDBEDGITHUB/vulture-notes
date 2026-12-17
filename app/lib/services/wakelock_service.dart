import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Platform override signature used in tests to intercept wakelock calls.
typedef WakelockPlatformHandler = Future<void> Function(bool enabled);

/// Keeps the device screen awake while a note is open (and NEVER in library).
///
/// Uses [MethodChannel] `'ru.tgrk.vulturenotes/wakelock'` (`setEnabled`) and
/// persists the user preference in [SharedPreferences] under
/// `'vulture_keep_screen_awake'` (defaulting to `true`).
class WakelockService extends ChangeNotifier {
  static final WakelockService instance = WakelockService._();

  static const String channelName = 'ru.tgrk.vulturenotes/wakelock';
  static const String prefsKey = 'vulture_keep_screen_awake';
  static const MethodChannel _channel = MethodChannel(channelName);

  bool _loaded = false;
  bool _preferenceEnabled = true;
  bool _isScreenAwake = false;
  bool _noteActive = false;

  @visibleForTesting
  WakelockPlatformHandler? debugPlatformHandler;

  WakelockService._();

  /// Cached synchronous preference value (defaults to `true`).
  bool get preferenceEnabled => _preferenceEnabled;

  /// Whether the screen wakelock is currently engaged.
  bool get isScreenAwake => _isScreenAwake;

  /// Whether an active note editor currently owns the wakelock lifecycle.
  bool get isNoteActive => _noteActive;

  /// Reads the persisted user preference (`true` by default) from
  /// [SharedPreferences] with safe fallback if the plugin is unavailable.
  Future<bool> isPreferenceEnabled() async {
    if (_loaded) return _preferenceEnabled;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getBool(prefsKey);
      if (stored != null) {
        _preferenceEnabled = stored;
      }
    } catch (_) {
      // Safe fallback when SharedPreferences is unavailable (e.g. headless tests).
    }
    return _preferenceEnabled;
  }

  /// Persists whether the user wants the screen kept awake while editing notes.
  ///
  /// If a note editor is currently active, the native wakelock state is updated
  /// immediately. When called from the library (no active note), the screen
  /// remains free to sleep.
  Future<void> setPreferenceEnabled(bool enabled) async {
    _loaded = true;
    final changed = _preferenceEnabled != enabled;
    _preferenceEnabled = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefsKey, enabled);
    } catch (_) {
      // Keep in-memory state if SharedPreferences is unavailable.
    }
    if (_noteActive) {
      await _applyPlatformWakelock(enabled);
    }
    if (changed) {
      notifyListeners();
    }
  }

  /// Called by the note editor on open (`initState`).
  ///
  /// Enables wakelock iff the user preference is `true` (default `true`).
  Future<void> applyForActiveNote() async {
    _noteActive = true;
    final pref = await isPreferenceEnabled();
    await _applyPlatformWakelock(pref);
  }

  /// Explicitly enables or disables the platform wakelock.
  ///
  /// Called with `false` from editor `dispose()` so the library never stays awake.
  Future<void> setScreenAwake(bool enabled) async {
    _noteActive = enabled;
    await _applyPlatformWakelock(enabled);
  }

  Future<void> _applyPlatformWakelock(bool enabled) async {
    final prevAwake = _isScreenAwake;
    _isScreenAwake = enabled;

    final handler = debugPlatformHandler;
    if (handler != null) {
      try {
        await handler(enabled);
      } catch (_) {
        // Swallow test handler errors cleanly.
      }
      if (prevAwake != _isScreenAwake) {
        notifyListeners();
      }
      return;
    }

    if (kIsWeb) {
      if (prevAwake != _isScreenAwake) {
        notifyListeners();
      }
      return;
    }

    try {
      await _channel.invokeMethod<Object?>('setEnabled', <String, Object?>{
        'enabled': enabled,
      });
    } on MissingPluginException {
      // Desktop / test environment without native channel registration.
    } on PlatformException {
      // Platform failure must not crash note lifecycle.
    } catch (_) {
      // Safe fallback for any unexpected platform error.
    }

    if (prevAwake != _isScreenAwake) {
      notifyListeners();
    }
  }

  @visibleForTesting
  void resetForTest() {
    _loaded = false;
    _preferenceEnabled = true;
    _isScreenAwake = false;
    _noteActive = false;
    debugPlatformHandler = null;
  }
}
