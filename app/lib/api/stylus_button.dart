import 'dart:ui' show PointerDeviceKind;

import 'package:butterfly/cubits/settings.dart'
    show kFallbackSecondaryStylusButton;
import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter/gestures.dart'
    show PointerHoverEvent, kPrimaryStylusButton, kSecondaryStylusButton;
import 'package:flutter/services.dart' show MethodCall, MethodChannel;

/// Bitmask of stylus barrel buttons that trigger a Pen <-> Eraser toggle.
const int kStylusBarrelButtonMask =
    kPrimaryStylusButton |
    kSecondaryStylusButton |
    kFallbackSecondaryStylusButton;

/// MethodChannel used by Android `MainActivity` to forward hardware stylus
/// button keycodes and generic motion button presses.
const String kStylusButtonChannelName = 'linwood.dev/butterfly/stylus';

/// Method invoked on [kStylusButtonChannelName] when a stylus button is pressed.
const String kStylusButtonPressedMethod = 'stylusButtonPressed';

/// Default debounce window to prevent duplicate toggles when native Android
/// events and Flutter pointer hover events fire for the same physical press.
const Duration kStylusButtonDebounce = Duration(milliseconds: 180);

/// Listens for stylus button presses from both:
/// 1. Native Android MethodChannel (`linwood.dev/butterfly/stylus`) — covering
///    Android `KEYCODE_STYLUS_BUTTON_*`, Huawei M-Pencil double-tap, and
///    `MotionEvent.ACTION_BUTTON_PRESS`.
/// 2. Flutter stylus hover barrel button rising edges (`PointerHoverEvent`).
///
/// Both paths share a single debounce window ([debounceDuration]) so a single
/// physical press or double-tap never double-toggles.
class StylusButtonService {
  StylusButtonService({
    MethodChannel? channel,
    this.debounceDuration = kStylusButtonDebounce,
    DateTime Function()? clock,
  }) : _channel = channel ?? const MethodChannel(kStylusButtonChannelName),
       _clock = clock ?? DateTime.now;

  final MethodChannel _channel;
  final Duration debounceDuration;
  final DateTime Function() _clock;

  final List<VoidCallback> _listeners = [];
  bool _channelAttached = false;
  DateTime? _lastTriggerTime;
  int _lastHoverStylusButtons = 0;

  /// Shared singleton instance used by the active note editor.
  static final StylusButtonService instance = StylusButtonService();

  /// Registers [listener] to be notified when a debounced stylus button press
  /// occurs. Returns a cancel callback that removes the listener.
  VoidCallback addListener(VoidCallback listener) {
    _listeners.add(listener);
    if (!_channelAttached) {
      _channel.setMethodCallHandler(_handleMethodCall);
      _channelAttached = true;
    }
    return () => removeListener(listener);
  }

  /// Removes a previously registered [listener].
  void removeListener(VoidCallback listener) {
    _listeners.remove(listener);
    if (_listeners.isEmpty && _channelAttached) {
      _channel.setMethodCallHandler(null);
      _channelAttached = false;
    }
  }

  /// Processes a Flutter [PointerHoverEvent] and triggers listeners on a
  /// stylus barrel button rising edge (`0` -> non-zero masked button state).
  ///
  /// Holding the button across multiple hover frames does not re-trigger until
  /// the button is released (`buttons & kStylusBarrelButtonMask == 0`) and
  /// pressed again.
  ///
  /// Returns `true` if the hover event triggered a debounced toggle.
  bool handlePointerHover(PointerHoverEvent event) {
    if (event.kind != PointerDeviceKind.stylus) return false;
    final maskedButtons = event.buttons & kStylusBarrelButtonMask;
    final previousButtons = _lastHoverStylusButtons;
    _lastHoverStylusButtons = maskedButtons;
    if (previousButtons == 0 && maskedButtons != 0) {
      return _dispatchDebounced();
    }
    return false;
  }

  /// Resets hover button tracking (e.g. when the stylus exits the viewport).
  void resetHoverState() {
    _lastHoverStylusButtons = 0;
  }

  /// Clears debounce and hover state. Useful in tests or lifecycle resets.
  void reset() {
    _lastTriggerTime = null;
    _lastHoverStylusButtons = 0;
  }

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    if (call.method == kStylusButtonPressedMethod) {
      _dispatchDebounced();
    }
  }

  bool _dispatchDebounced() {
    final now = _clock();
    final last = _lastTriggerTime;
    if (last != null && now.difference(last) < debounceDuration) {
      return false;
    }
    _lastTriggerTime = now;
    for (final listener in List<VoidCallback>.of(_listeners)) {
      listener();
    }
    return true;
  }
}
