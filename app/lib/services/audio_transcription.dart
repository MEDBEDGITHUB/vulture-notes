import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:butterfly/services/audio_service.dart';
import 'package:butterfly/services/llm_backend.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Backend that produced a lecture audio transcript.
enum TranscriptionSource { nativeIos, openaiWhisper, gemini }

/// Outcome of [AudioTranscriptionService.transcribe].
@immutable
class TranscriptionResult {
  final List<TranscriptSegment> segments;
  final TranscriptionSource? source;
  final String? errorMessage;

  const TranscriptionResult({
    this.segments = const [],
    this.source,
    this.errorMessage,
  });

  bool get isSuccess => segments.isNotEmpty && errorMessage == null;
}

/// Injectable hook for native on-device speech recognition.
typedef NativeTranscribeHook = Future<NativeTranscriptionResult> Function(
  String filePath, {
  String locale,
});

/// Hybrid audio transcription service:
/// 1. Tries native iOS `SFSpeechRecognizer` first via [AudioSessionController].
/// 2. Falls back to BYOK OpenAI-compatible Whisper (`/v1/audio/transcriptions`)
///    or Gemini (`generateContent` with inline `audio/mp4` base64) configured in
///    [LlmSettingsStore].
class AudioTranscriptionService {
  static final AudioTranscriptionService instance = AudioTranscriptionService();

  final NativeTranscribeHook? nativeTranscriber;
  final LlmConfig Function()? configProvider;
  final http.Client? httpClient;
  final Duration timeout;

  AudioTranscriptionService({
    this.nativeTranscriber,
    this.configProvider,
    this.httpClient,
    this.timeout = const Duration(seconds: 60),
  });

  /// Transcribes [audioBytes] (`.m4a`) into timestamped [TranscriptSegment]s.
  Future<TranscriptionResult> transcribe({
    required Uint8List audioBytes,
    String? existingFilePath,
    String fileName = 'lecture.m4a',
    String locale = 'ru-RU',
    int durationMs = 0,
  }) async {
    if (audioBytes.isEmpty) {
      return const TranscriptionResult(errorMessage: 'Аудиофайл пуст');
    }

    // 1. Try native iOS SFSpeechRecognizer first.
    final nativeResult = await _tryNativeTranscription(
      audioBytes: audioBytes,
      existingFilePath: existingFilePath,
      locale: locale,
    );
    if (nativeResult != null &&
        nativeResult.supported &&
        nativeResult.segments.isNotEmpty) {
      return TranscriptionResult(
        segments: nativeResult.segments,
        source: TranscriptionSource.nativeIos,
      );
    }

    // 2. Fall back to BYOK API using LlmSettingsStore.
    final LlmConfig config;
    if (configProvider != null) {
      config = configProvider!();
    } else {
      await LlmSettingsStore.instance.ensureLoaded();
      config = LlmSettingsStore.instance.current;
    }

    if (!config.isConfigured) {
      return const TranscriptionResult(
        errorMessage:
            'Настройте OpenAI или Gemini в параметрах ИИ для транскрибации',
      );
    }

    switch (config.provider) {
      case LlmProvider.openaiCompatible:
        return _transcribeWithWhisper(
          config: config,
          audioBytes: audioBytes,
          fileName: fileName,
          locale: locale,
          durationMs: durationMs,
        );
      case LlmProvider.gemini:
        return _transcribeWithGemini(
          config: config,
          audioBytes: audioBytes,
          locale: locale,
          durationMs: durationMs,
        );
      case LlmProvider.ollama:
        return const TranscriptionResult(
          errorMessage: 'Ollama не поддерживает аудио-транскрибацию. Выберите OpenAI или Gemini в параметрах ИИ.',
        );
      case LlmProvider.none:
        return const TranscriptionResult(
          errorMessage:
              'Настройте OpenAI или Gemini в параметрах ИИ для транскрибации',
        );
    }
  }

  Future<NativeTranscriptionResult?> _tryNativeTranscription({
    required Uint8List audioBytes,
    required String? existingFilePath,
    required String locale,
  }) async {
    final transcriber =
        nativeTranscriber ?? AudioSessionController.instance.transcribeNative;

    File? createdTempFile;
    var pathToUse = existingFilePath;
    try {
      if (pathToUse == null || pathToUse.trim().isEmpty) {
        if (nativeTranscriber != null) {
          pathToUse = 'mem://transcribe_input.m4a';
        } else if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
          createdTempFile = await AudioSessionController.instance
              .writeTempAudioFile(
                'stt_${DateTime.now().toUtc().millisecondsSinceEpoch}',
                audioBytes,
              );
          pathToUse = createdTempFile.path;
        } else {
          // Non-iOS native platforms do not support SFSpeechRecognizer.
          return const NativeTranscriptionResult.unsupported('non_ios');
        }
      }
      return await transcriber(pathToUse, locale: locale);
    } catch (_) {
      return const NativeTranscriptionResult.unsupported('native_exception');
    } finally {
      if (createdTempFile != null) {
        try {
          if (await createdTempFile.exists()) {
            await createdTempFile.delete();
          }
        } catch (_) {
          // Ignore temp cleanup failure.
        }
      }
    }
  }

  Future<TranscriptionResult> _transcribeWithWhisper({
    required LlmConfig config,
    required Uint8List audioBytes,
    required String fileName,
    required String locale,
    required int durationMs,
  }) async {
    final uri = buildWhisperEndpoint(config.effectiveBaseUrl);
    final apiKey = config.apiKey.trim();
    final languageCode = _extractLanguageCode(locale);
    final configuredModel = config.effectiveModel.toLowerCase();
    final whisperModel =
        (configuredModel.contains('whisper') ||
            configuredModel.contains('transcribe'))
        ? config.effectiveModel
        : 'whisper-1';

    final request = http.MultipartRequest('POST', uri);
    if (apiKey.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $apiKey';
    }
    request.fields['model'] = whisperModel;
    request.fields['response_format'] = 'verbose_json';
    request.fields['timestamp_granularities[]'] = 'segment';
    if (languageCode != null) {
      request.fields['language'] = languageCode;
    }
    request.files.add(
      http.MultipartFile.fromBytes(
        'file',
        audioBytes,
        filename: fileName.isNotEmpty ? fileName : 'lecture.m4a',
      ),
    );

    final ownClient = httpClient == null;
    final client = httpClient ?? http.Client();
    try {
      final streamed = await client.send(request).timeout(timeout);
      final response = await http.Response.fromStream(streamed)
          .timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return TranscriptionResult(
          errorMessage: 'Ошибка Whisper API (${response.statusCode})',
        );
      }
      final segments = parseWhisperResponse(
        utf8.decode(response.bodyBytes, allowMalformed: true),
        fallbackDurationMs: durationMs,
      );
      if (segments.isEmpty) {
        return const TranscriptionResult(
          errorMessage: 'Не удалось распознать речь в записи',
        );
      }
      return TranscriptionResult(
        segments: segments,
        source: TranscriptionSource.openaiWhisper,
      );
    } on TimeoutException {
      return const TranscriptionResult(
        errorMessage: 'Превышено время ожидания ответа Whisper API',
      );
    } catch (_) {
      return const TranscriptionResult(
        errorMessage: 'Ошибка сети при обращении к Whisper API',
      );
    } finally {
      if (ownClient) {
        client.close();
      }
    }
  }

  Future<TranscriptionResult> _transcribeWithGemini({
    required LlmConfig config,
    required Uint8List audioBytes,
    required String locale,
    required int durationMs,
  }) async {
    final uri = buildGeminiEndpoint(
      baseUrl: config.effectiveBaseUrl,
      model: config.effectiveModel,
      apiKey: config.apiKey.trim(),
    );

    final payload = <String, dynamic>{
      'contents': [
        {
          'role': 'user',
          'parts': [
            {
              'inline_data': {
                'mime_type': 'audio/mp4',
                'data': base64Encode(audioBytes),
              },
            },
            {
              'text':
                  'Transcribe this lecture audio accurately (preferred locale: $locale). '
                  'Return STRICT JSON only in the schema: '
                  '{"segments":[{"startMs":0,"endMs":5000,"text":"..."}]}. '
                  'Use accurate millisecond timestamps.',
            },
          ],
        },
      ],
      'generationConfig': {
        'temperature': 0.1,
        'responseMimeType': 'application/json',
      },
    };

    final ownClient = httpClient == null;
    final client = httpClient ?? http.Client();
    try {
      final response = await client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return TranscriptionResult(
          errorMessage: 'Ошибка Gemini API (${response.statusCode})',
        );
      }
      final segments = parseGeminiResponse(
        utf8.decode(response.bodyBytes, allowMalformed: true),
        fallbackDurationMs: durationMs,
      );
      if (segments.isEmpty) {
        return const TranscriptionResult(
          errorMessage: 'Не удалось распознать речь в записи',
        );
      }
      return TranscriptionResult(
        segments: segments,
        source: TranscriptionSource.gemini,
      );
    } on TimeoutException {
      return const TranscriptionResult(
        errorMessage: 'Превышено время ожидания ответа Gemini API',
      );
    } catch (_) {
      return const TranscriptionResult(
        errorMessage: 'Ошибка сети при обращении к Gemini API',
      );
    } finally {
      if (ownClient) {
        client.close();
      }
    }
  }

  /// Resolves the Whisper `/v1/audio/transcriptions` URI from any OpenAI-compatible
  /// base URL.
  @visibleForTesting
  static Uri buildWhisperEndpoint(String baseUrl) {
    final base = _trimTrailingSlashes(baseUrl);
    if (base.endsWith('/audio/transcriptions')) {
      return Uri.parse(base);
    }
    if (base.endsWith('/chat/completions')) {
      final prefix = base.substring(
        0,
        base.length - '/chat/completions'.length,
      );
      return Uri.parse('$prefix/audio/transcriptions');
    }
    if (base.endsWith('/v1')) {
      return Uri.parse('$base/audio/transcriptions');
    }
    return Uri.parse('$base/v1/audio/transcriptions');
  }

  /// Resolves the Gemini `generateContent` URI with API key query parameter.
  @visibleForTesting
  static Uri buildGeminiEndpoint({
    required String baseUrl,
    required String model,
    required String apiKey,
  }) {
    final base = _trimTrailingSlashes(baseUrl);
    final root = base.endsWith('/v1beta') ? base : '$base/v1beta';
    final endpoint =
        '$root/models/${Uri.encodeComponent(model)}:generateContent';
    final parsed = Uri.parse(endpoint);
    return parsed.replace(
      queryParameters: {...parsed.queryParameters, 'key': apiKey},
    );
  }

  /// Parses Whisper `verbose_json` or plain JSON `{text}` into segments.
  @visibleForTesting
  static List<TranscriptSegment> parseWhisperResponse(
    String rawBody, {
    int fallbackDurationMs = 0,
  }) {
    try {
      final decoded = jsonDecode(rawBody);
      if (decoded is! Map<String, dynamic>) return const [];

      final rawSegments = decoded['segments'];
      if (rawSegments is List && rawSegments.isNotEmpty) {
        final segments = <TranscriptSegment>[];
        for (final item in rawSegments) {
          if (item is! Map) continue;
          final map = Map<String, dynamic>.from(item);
          final text = (map['text'] as String? ?? '').trim();
          if (text.isEmpty) continue;
          final startSec = _toDouble(map['start']);
          final endSec = _toDouble(map['end']);
          final startMs = startSec != null
              ? (startSec * 1000).round()
              : _toInt(map['startMs'], 0);
          final endMs = endSec != null
              ? (endSec * 1000).round()
              : _toInt(map['endMs'], startMs);
          segments.add(
            TranscriptSegment(
              startMs: startMs < 0 ? 0 : startMs,
              endMs: endMs < startMs ? startMs : endMs,
              text: text,
            ),
          );
        }
        if (segments.isNotEmpty) {
          return List<TranscriptSegment>.unmodifiable(segments);
        }
      }

      final fullText = (decoded['text'] as String? ?? '').trim();
      if (fullText.isNotEmpty) {
        return List<TranscriptSegment>.unmodifiable([
          TranscriptSegment(
            startMs: 0,
            endMs: fallbackDurationMs > 0 ? fallbackDurationMs : 0,
            text: fullText,
          ),
        ]);
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }

  /// Parses Gemini `generateContent` JSON response containing timestamped
  /// transcript segments.
  @visibleForTesting
  static List<TranscriptSegment> parseGeminiResponse(
    String rawBody, {
    int fallbackDurationMs = 0,
  }) {
    try {
      final decoded = jsonDecode(rawBody);
      if (decoded is! Map<String, dynamic>) return const [];
      final candidates = decoded['candidates'];
      if (candidates is! List || candidates.isEmpty) return const [];
      final first = candidates.first;
      if (first is! Map<String, dynamic>) return const [];
      final content = first['content'];
      if (content is! Map<String, dynamic>) return const [];
      final parts = content['parts'];
      if (parts is! List) return const [];

      final buffer = StringBuffer();
      for (final part in parts) {
        if (part is Map && part['text'] is String) {
          buffer.write(part['text']);
        }
      }
      final rawText = _stripCodeFences(buffer.toString()).trim();
      if (rawText.isEmpty) return const [];

      final jsonSlice = _extractJsonSubstring(rawText);
      if (jsonSlice != null) {
        try {
          final parsed = jsonDecode(jsonSlice);
          final List<Object?> rawSegments;
          if (parsed is Map<String, dynamic> && parsed['segments'] is List) {
            rawSegments = parsed['segments'] as List<Object?>;
          } else if (parsed is List) {
            rawSegments = parsed;
          } else {
            rawSegments = const [];
          }
          final segments = <TranscriptSegment>[];
          for (final item in rawSegments) {
            if (item is Map) {
              final seg = TranscriptSegment.fromJson(
                Map<String, dynamic>.from(item),
              );
              if (seg.text.isNotEmpty) {
                segments.add(seg);
              }
            }
          }
          if (segments.isNotEmpty) {
            return List<TranscriptSegment>.unmodifiable(segments);
          }
        } catch (_) {
          // Fall through to plain text fallback.
        }
      }

      return List<TranscriptSegment>.unmodifiable([
        TranscriptSegment(
          startMs: 0,
          endMs: fallbackDurationMs > 0 ? fallbackDurationMs : 0,
          text: rawText,
        ),
      ]);
    } catch (_) {
      return const [];
    }
  }

  static String? _extractLanguageCode(String locale) {
    final trimmed = locale.trim();
    if (trimmed.isEmpty) return null;
    final parts = trimmed.split(RegExp(r'[-_]'));
    if (parts.isEmpty || parts.first.length < 2) return null;
    return parts.first.toLowerCase();
  }

  static String _trimTrailingSlashes(String url) {
    var out = url.trim();
    while (out.endsWith('/')) {
      out = out.substring(0, out.length - 1);
    }
    return out;
  }

  static String _stripCodeFences(String raw) {
    final trimmed = raw.trim();
    final match = RegExp(
      r'^```(?:json)?\s*([\s\S]*?)\s*```$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    return match != null ? match.group(1)!.trim() : trimmed;
  }

  static String? _extractJsonSubstring(String text) {
    final objStart = text.indexOf('{');
    final arrStart = text.indexOf('[');
    if (objStart == -1 && arrStart == -1) return null;
    final useObject = arrStart == -1 || (objStart != -1 && objStart < arrStart);
    final start = useObject ? objStart : arrStart;
    final end = useObject ? text.lastIndexOf('}') : text.lastIndexOf(']');
    if (end <= start) return null;
    return text.substring(start, end + 1);
  }

  static double? _toDouble(Object? raw) {
    if (raw is double) return raw;
    if (raw is int) return raw.toDouble();
    if (raw is num) return raw.toDouble();
    if (raw is String) return double.tryParse(raw.trim());
    return null;
  }

  static int _toInt(Object? raw, int fallback) {
    if (raw is int) return raw;
    if (raw is num) return raw.round();
    if (raw is String) return int.tryParse(raw.trim()) ?? fallback;
    return fallback;
  }
}
