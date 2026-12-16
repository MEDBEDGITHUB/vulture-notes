import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Callback signature used in tests to override on-device OCR recognition.
typedef OcrRecognizerOverride = Future<String?> Function(Uint8List imageBytes);

/// On-device OCR service backed by Apple Vision on iOS via [MethodChannel].
///
/// Gracefully returns `null` on unsupported platforms, missing plugin bindings,
/// errors, or timeouts so callers never crash or hang.
class OcrService {
  static final OcrService instance = OcrService._();

  static const String channelName = 'ru.tgrk.vulturenotes/ocr';
  static const MethodChannel _channel = MethodChannel(channelName);

  @visibleForTesting
  OcrRecognizerOverride? debugRecognizerOverride;

  OcrService._();

  /// Whether native Apple Vision OCR is available on the current platform.
  bool get isNativeChannelSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Recognizes text from encoded [imageBytes] (PNG/JPEG).
  ///
  /// Returns trimmed recognized text, or `null` when OCR is unavailable,
  /// finds no text, times out, or fails.
  Future<String?> recognizeText(
    Uint8List imageBytes, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    if (imageBytes.isEmpty) return null;

    final override = debugRecognizerOverride;
    if (override != null) {
      try {
        final raw = await override(imageBytes).timeout(timeout);
        return _normalizeResult(raw);
      } catch (_) {
        return null;
      }
    }

    if (!isNativeChannelSupported) return null;

    try {
      final raw = await _channel
          .invokeMethod<String>('recognizeText', imageBytes)
          .timeout(timeout);
      return _normalizeResult(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on TimeoutException {
      return null;
    } catch (_) {
      return null;
    }
  }

  static String? _normalizeResult(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }

  @visibleForTesting
  void resetForTest() {
    debugRecognizerOverride = null;
  }
}
