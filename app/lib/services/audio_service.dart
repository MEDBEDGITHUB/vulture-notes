import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Timestamped text segment produced by native or BYOK audio transcription.
@immutable
class TranscriptSegment {
  final int startMs;
  final int endMs;
  final String text;

  const TranscriptSegment({
    required this.startMs,
    required this.endMs,
    required this.text,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
    'startMs': startMs,
    'endMs': endMs,
    'text': text,
  };

  factory TranscriptSegment.fromJson(Map<String, dynamic> json) {
    final start = _readInt(json['startMs'] ?? json['start_ms'], 0);
    final end = _readInt(json['endMs'] ?? json['end_ms'], start);
    return TranscriptSegment(
      startMs: start < 0 ? 0 : start,
      endMs: end < start ? start : end,
      text: (json['text'] as String? ?? '').trim(),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TranscriptSegment &&
        other.startMs == startMs &&
        other.endMs == endMs &&
        other.text == text;
  }

  @override
  int get hashCode => Object.hash(startMs, endMs, text);
}

/// Manual bookmark/marker placed at a specific timestamp in a recording.
@immutable
class AudioMarker {
  final String id;
  final int positionMs;
  final String label;

  const AudioMarker({
    required this.id,
    required this.positionMs,
    required this.label,
  });

  AudioMarker copyWith({String? id, int? positionMs, String? label}) {
    return AudioMarker(
      id: id ?? this.id,
      positionMs: positionMs ?? this.positionMs,
      label: label ?? this.label,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'positionMs': positionMs,
    'label': label,
  };

  factory AudioMarker.fromJson(Map<String, dynamic> json) {
    final pos = _readInt(json['positionMs'] ?? json['position_ms'], 0);
    return AudioMarker(
      id: (json['id'] as String? ?? '').trim().isNotEmpty
          ? (json['id'] as String).trim()
          : 'm_$pos',
      positionMs: pos < 0 ? 0 : pos,
      label: (json['label'] as String? ?? '').trim(),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AudioMarker &&
        other.id == id &&
        other.positionMs == positionMs &&
        other.label == label;
  }

  @override
  int get hashCode => Object.hash(id, positionMs, label);
}

/// Metadata for a single lecture audio recording stored inside `.bfly`.
@immutable
class AudioRecordingMeta {
  final String id;
  final String assetName;
  final String title;
  final DateTime createdAt;
  final int durationMs;
  final List<AudioMarker> markers;
  final List<TranscriptSegment> transcript;

  const AudioRecordingMeta({
    required this.id,
    required this.assetName,
    required this.title,
    required this.createdAt,
    required this.durationMs,
    this.markers = const [],
    this.transcript = const [],
  });

  String get fullTranscriptText => transcript
      .map((segment) => segment.text.trim())
      .where((text) => text.isNotEmpty)
      .join(' ');

  AudioRecordingMeta copyWith({
    String? id,
    String? assetName,
    String? title,
    DateTime? createdAt,
    int? durationMs,
    List<AudioMarker>? markers,
    List<TranscriptSegment>? transcript,
  }) {
    return AudioRecordingMeta(
      id: id ?? this.id,
      assetName: assetName ?? this.assetName,
      title: title ?? this.title,
      createdAt: createdAt ?? this.createdAt,
      durationMs: durationMs ?? this.durationMs,
      markers: markers ?? this.markers,
      transcript: transcript ?? this.transcript,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'assetName': assetName,
    'title': title,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'durationMs': durationMs,
    'markers': [for (final m in markers) m.toJson()],
    'transcript': [for (final s in transcript) s.toJson()],
  };

  factory AudioRecordingMeta.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String? ?? '').trim();
    final assetName = (json['assetName'] as String? ?? '').trim();
    final rawTitle = (json['title'] as String? ?? '').trim();
    final rawCreatedAt = json['createdAt'] as String?;
    final parsedCreatedAt = rawCreatedAt != null
        ? (DateTime.tryParse(rawCreatedAt) ??
              DateTime.fromMillisecondsSinceEpoch(0, isUtc: true))
        : DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final durationMs = _readInt(json['durationMs'], 0);

    final markers = <AudioMarker>[];
    final rawMarkers = json['markers'];
    if (rawMarkers is List) {
      for (final item in rawMarkers) {
        if (item is Map<String, dynamic>) {
          markers.add(AudioMarker.fromJson(item));
        } else if (item is Map) {
          markers.add(AudioMarker.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }

    final transcript = <TranscriptSegment>[];
    final rawTranscript = json['transcript'];
    if (rawTranscript is List) {
      for (final item in rawTranscript) {
        if (item is Map<String, dynamic>) {
          final seg = TranscriptSegment.fromJson(item);
          if (seg.text.isNotEmpty) transcript.add(seg);
        } else if (item is Map) {
          final seg = TranscriptSegment.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (seg.text.isNotEmpty) transcript.add(seg);
        }
      }
    }

    final resolvedId = id.isNotEmpty
        ? id
        : 'rec_${parsedCreatedAt.millisecondsSinceEpoch}';
    return AudioRecordingMeta(
      id: resolvedId,
      assetName: assetName.isNotEmpty
          ? assetName
          : NoteAudioStore.assetNameForId(resolvedId),
      title: rawTitle.isNotEmpty ? rawTitle : 'Лекция',
      createdAt: parsedCreatedAt,
      durationMs: durationMs < 0 ? 0 : durationMs,
      markers: NoteAudioStore.sortMarkers(markers),
      transcript: List<TranscriptSegment>.unmodifiable(transcript),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AudioRecordingMeta &&
        other.id == id &&
        other.assetName == assetName &&
        other.title == title &&
        other.createdAt == createdAt &&
        other.durationMs == durationMs &&
        listEquals(other.markers, markers) &&
        listEquals(other.transcript, transcript);
  }

  @override
  int get hashCode => Object.hash(
    id,
    assetName,
    title,
    createdAt,
    durationMs,
    Object.hashAll(markers),
    Object.hashAll(transcript),
  );
}

/// Reads and writes `vulture_audio.json` and `audio/rec_<id>.m4a` assets inside
/// a [NoteData] `.bfly` archive without modifying `butterfly_api`.
class NoteAudioStore {
  static const String manifestAssetName = 'vulture_audio.json';
  static const int schemaVersion = 1;

  const NoteAudioStore._();

  static String assetNameForId(String recordingId) =>
      'audio/rec_$recordingId.m4a';

  /// Reads all recording metadata from `vulture_audio.json` in [data].
  ///
  /// Returns an empty list if absent or malformed (never throws).
  static List<AudioRecordingMeta> readRecordings(NoteData data) {
    final rawBytes = data.getAsset(manifestAssetName);
    if (rawBytes == null || rawBytes.isEmpty) {
      return const [];
    }
    try {
      final decoded = jsonDecode(utf8.decode(rawBytes));
      final List<Object?> rawList;
      if (decoded is Map<String, dynamic> && decoded['recordings'] is List) {
        rawList = decoded['recordings'] as List<Object?>;
      } else if (decoded is List) {
        rawList = decoded;
      } else {
        return const [];
      }
      final result = <AudioRecordingMeta>[];
      for (final entry in rawList) {
        if (entry is Map<String, dynamic>) {
          result.add(AudioRecordingMeta.fromJson(entry));
        } else if (entry is Map) {
          result.add(
            AudioRecordingMeta.fromJson(Map<String, dynamic>.from(entry)),
          );
        }
      }
      return List<AudioRecordingMeta>.unmodifiable(result);
    } catch (_) {
      return const [];
    }
  }

  /// Writes [recordings] to `vulture_audio.json` inside [data].
  static NoteData writeRecordings(
    NoteData data,
    List<AudioRecordingMeta> recordings,
  ) {
    final payload = <String, dynamic>{
      'v': schemaVersion,
      'recordings': [for (final r in recordings) r.toJson()],
    };
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
    return data.setAsset(manifestAssetName, bytes);
  }

  /// Reads raw `.m4a` bytes for [assetName] from [data].
  static Uint8List? readAudioBytes(NoteData data, String assetName) {
    if (assetName.trim().isEmpty) return null;
    return data.getAsset(assetName);
  }

  /// Writes raw `.m4a` [bytes] to [assetName] inside [data].
  static NoteData writeAudioBytes(
    NoteData data,
    String assetName,
    Uint8List bytes,
  ) {
    return data.setAsset(assetName, bytes);
  }

  /// Inserts or updates [meta] in `vulture_audio.json` and optionally stores
  /// its [audioBytes] at [meta.assetName].
  static NoteData upsertRecording(
    NoteData data,
    AudioRecordingMeta meta, {
    Uint8List? audioBytes,
  }) {
    final normalizedMeta = meta.copyWith(markers: sortMarkers(meta.markers));
    final existing = List<AudioRecordingMeta>.from(readRecordings(data));
    final idx = existing.indexWhere((r) => r.id == normalizedMeta.id);
    if (idx >= 0) {
      existing[idx] = normalizedMeta;
    } else {
      existing.add(normalizedMeta);
    }
    var updated = writeRecordings(data, existing);
    if (audioBytes != null) {
      updated = writeAudioBytes(updated, normalizedMeta.assetName, audioBytes);
    }
    return updated;
  }

  /// Deduplicates [markers] by `id` (keeping the latest version) and returns an
  /// unmodifiable list sorted ascending by `positionMs`.
  static List<AudioMarker> sortMarkers(Iterable<AudioMarker> markers) {
    final byId = <String, ({int order, AudioMarker marker})>{};
    var order = 0;
    for (final marker in markers) {
      final existing = byId[marker.id];
      byId[marker.id] = (order: existing?.order ?? order++, marker: marker);
    }
    final entries = byId.values.toList()
      ..sort((a, b) {
        final posCmp = a.marker.positionMs.compareTo(b.marker.positionMs);
        if (posCmp != 0) return posCmp;
        return a.order.compareTo(b.order);
      });
    return List<AudioMarker>.unmodifiable(entries.map((e) => e.marker));
  }

  /// Generates the next clean default Russian marker label (`Метка 1`,
  /// `Метка 2`, ...) avoiding collisions with [existing] markers.
  static String nextDefaultMarkerLabel(Iterable<AudioMarker> existing) {
    final usedLabels = {for (final m in existing) m.label.trim()};
    var index = existing.length + 1;
    while (usedLabels.contains('Метка $index')) {
      index++;
    }
    return 'Метка $index';
  }

  /// Removes a recording and its `.m4a` asset from [data].
  static NoteData deleteRecording(NoteData data, String recordingId) {
    final existing = List<AudioRecordingMeta>.from(readRecordings(data));
    final idx = existing.indexWhere((r) => r.id == recordingId);
    if (idx < 0) return data;
    final removed = existing.removeAt(idx);
    var updated = writeRecordings(data, existing);
    updated = updated.removeAsset(removed.assetName);
    return updated;
  }

  /// Looks up a single recording by [recordingId].
  static AudioRecordingMeta? findRecording(NoteData data, String recordingId) {
    for (final rec in readRecordings(data)) {
      if (rec.id == recordingId) return rec;
    }
    return null;
  }

  /// Persists an audio recording update into a live [DocumentBloc], flushing
  /// the active page first so no in-memory strokes are lost.
  static Future<void> persistRecordingToBloc(
    DocumentBloc bloc,
    AudioRecordingMeta meta, {
    Uint8List? audioBytes,
  }) async {
    final state = bloc.state;
    if (state is! DocumentLoadSuccess) return;
    final flushed = await state.saveData();
    if (bloc.isClosed) return;
    final updated = upsertRecording(flushed, meta, audioBytes: audioBytes);
    bloc.add(DocumentRebuilt(updated.exportAsBytes()));
  }

  /// Deletes an audio recording from a live [DocumentBloc], flushing the active
  /// page first so no in-memory strokes are lost.
  static Future<void> deleteRecordingFromBloc(
    DocumentBloc bloc,
    String recordingId,
  ) async {
    final state = bloc.state;
    if (state is! DocumentLoadSuccess) return;
    final flushed = await state.saveData();
    if (bloc.isClosed) return;
    final updated = deleteRecording(flushed, recordingId);
    bloc.add(DocumentRebuilt(updated.exportAsBytes()));
  }

  /// Formats milliseconds as `MM:SS` (or `H:MM:SS` when >= 1 hour).
  static String formatTimestamp(int ms) {
    final safeMs = ms < 0 ? 0 : ms;
    final totalSeconds = safeMs ~/ 1000;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$mm:$ss';
    }
    return '$mm:$ss';
  }
}

/// Result returned by native speech recognition (`transcribeAudio`).
@immutable
class NativeTranscriptionResult {
  final bool supported;
  final List<TranscriptSegment> segments;
  final String? reason;

  const NativeTranscriptionResult({
    required this.supported,
    this.segments = const [],
    this.reason,
  });

  const NativeTranscriptionResult.unsupported([this.reason])
    : supported = false,
      segments = const [];
}

/// Test hook signature for intercepting `ru.tgrk.vulturenotes/audio` calls.
typedef AudioNativeCallHandler = Future<Object?> Function(
  String method,
  Map<String, Object?>? arguments,
);

/// Singleton session controller for lecture audio recording, playback,
/// stroke-to-audio tagging, and native transcription bridge.
class AudioSessionController extends ChangeNotifier {
  static final AudioSessionController instance = AudioSessionController._();

  static const String channelName = 'ru.tgrk.vulturenotes/audio';
  static const List<double> supportedRates = [1.0, 1.5, 2.0];
  static const MethodChannel _channel = MethodChannel(channelName);

  bool _isRecording = false;
  bool _isRecordingPaused = false;
  bool _isPlaying = false;
  bool _isPlaybackPaused = false;
  String? _activeRecordingId;
  String? _activeRecordingTitle;
  DateTime? _recordingStartedAt;
  int _positionMs = 0;
  int _durationMs = 0;
  double _playbackRate = 1.0;
  String? _lastError;
  String? _activeRecordingFilePath;
  String? _activePlaybackFilePath;
  int _markerCounter = 0;
  int _idCounter = 0;
  final List<AudioMarker> _liveMarkers = <AudioMarker>[];
  Timer? _ticker;
  DateTime? _recordSegmentAnchor;
  int _recordAccumulatedMs = 0;
  bool _disposed = false;

  @visibleForTesting
  AudioNativeCallHandler? debugMethodCallHandler;

  @visibleForTesting
  bool debugDisableTicker = false;

  AudioSessionController._();

  bool get isRecording => _isRecording;
  bool get isRecordingPaused => _isRecordingPaused;
  bool get isPlaying => _isPlaying;
  bool get isPlaybackPaused => _isPlaybackPaused;
  bool get isActive => _isRecording || _isPlaying || _isPlaybackPaused;
  String? get activeRecordingId => _activeRecordingId;
  int get positionMs => _positionMs;
  int get durationMs => _durationMs;
  double get playbackRate => _playbackRate;
  String? get lastError => _lastError;
  List<AudioMarker> get liveMarkers =>
      List<AudioMarker>.unmodifiable(_liveMarkers);

  /// Returns `{'recId': activeRecordingId, 'ms': positionMs}` while actively
  /// recording a lecture (for attaching to `PenElement.extra['audio']`), or
  /// `null` when not recording.
  Map<String, dynamic>? currentStrokeAudioTag() {
    if (!_isRecording || _activeRecordingId == null) return null;
    final liveMs = _currentLiveRecordingMs();
    return <String, dynamic>{'recId': _activeRecordingId!, 'ms': liveMs};
  }

  /// Seeks/starts playback at the exact recording & millisecond referenced by
  /// a stroke's `extra['audio']` [tag] (`{'recId': ..., 'ms': ...}`).
  ///
  /// Does not interrupt an active recording session.
  Future<void> jumpToAudioTag(
    Map<String, dynamic> tag, {
    required Future<Uint8List?> Function(String assetName) loadAsset,
  }) async {
    if (_isRecording) return;
    final recId = (tag['recId'] as String?)?.trim();
    if (recId == null || recId.isEmpty) return;
    final targetMs = _readInt(tag['ms'], 0);
    final safeMs = targetMs < 0 ? 0 : targetMs;

    if (_activeRecordingId == recId && (_isPlaying || _isPlaybackPaused)) {
      await seekTo(safeMs);
      if (_isPlaybackPaused) {
        await resumePlayback();
      }
      return;
    }

    final assetName = (tag['assetName'] as String?)?.trim().isNotEmpty == true
        ? (tag['assetName'] as String).trim()
        : NoteAudioStore.assetNameForId(recId);
    final bytes = await loadAsset(assetName);
    if (bytes == null || bytes.isEmpty) {
      _lastError = 'Аудиозапись не найдена';
      _safeNotify();
      return;
    }

    final knownDuration = _readInt(tag['durationMs'], 0);
    await playRecording(
      recordingId: recId,
      audioBytes: bytes,
      startPositionMs: safeMs,
      knownDurationMs: knownDuration > 0 ? knownDuration : null,
    );
  }

  /// Starts a new AAC `.m4a` lecture recording.
  ///
  /// Returns the generated recording ID on success, or `null` if native
  /// recording failed or permission was denied.
  Future<String?> startRecording({String? recordingId, String? title}) async {
    await stopPlayback();
    _lastError = null;

    final recId =
        recordingId ??
        '${DateTime.now().toUtc().millisecondsSinceEpoch}_${++_idCounter}';
    final tempPath = await _buildTempPath('vulture_rec_$recId.m4a');

    try {
      await _invokeNative('startRecording', <String, Object?>{
        'path': tempPath,
      });
    } on MissingPluginException {
      _lastError = 'Запись аудио недоступна на этой платформе';
      _safeNotify();
      return null;
    } on PlatformException catch (e) {
      _lastError = e.message ?? 'Нет доступа к микрофону';
      _safeNotify();
      return null;
    } catch (_) {
      _lastError = 'Не удалось начать запись';
      _safeNotify();
      return null;
    }

    _activeRecordingId = recId;
    _activeRecordingTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : 'Лекция';
    _recordingStartedAt = DateTime.now().toUtc();
    _activeRecordingFilePath = tempPath;
    _isRecording = true;
    _isRecordingPaused = false;
    _positionMs = 0;
    _durationMs = 0;
    _recordAccumulatedMs = 0;
    _recordSegmentAnchor = DateTime.now();
    _markerCounter = 0;
    _liveMarkers.clear();

    _startRecordingTicker();
    _safeNotify();
    return recId;
  }

  Future<void> pauseRecording() async {
    if (!_isRecording || _isRecordingPaused) return;
    _positionMs = _currentLiveRecordingMs();
    _recordAccumulatedMs = _positionMs;
    _recordSegmentAnchor = null;
    _stopTicker();
    try {
      await _invokeNative('pauseRecording');
    } catch (_) {
      // Keep local pause state consistent.
    }
    _isRecordingPaused = true;
    _safeNotify();
  }

  Future<void> resumeRecording() async {
    if (!_isRecording || !_isRecordingPaused) return;
    try {
      await _invokeNative('resumeRecording');
    } catch (_) {
      // Keep local resume state consistent.
    }
    _isRecordingPaused = false;
    _recordSegmentAnchor = DateTime.now();
    _startRecordingTicker();
    _safeNotify();
  }

  /// Stops active recording, reads the recorded `.m4a` bytes, and returns the
  /// finished [AudioRecordingMeta] and bytes ready to persist via [NoteAudioStore].
  Future<({AudioRecordingMeta meta, Uint8List? audioBytes})?> stopRecording({
    String? title,
  }) async {
    if (!_isRecording || _activeRecordingId == null) return null;

    _stopTicker();
    final recId = _activeRecordingId!;
    final fallbackDuration = _currentLiveRecordingMs();
    final createdAt = _recordingStartedAt ?? DateTime.now().toUtc();
    final resolvedTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : (_activeRecordingTitle ?? 'Лекция');
    final recordedMarkers = NoteAudioStore.sortMarkers(_liveMarkers);
    var filePath = _activeRecordingFilePath;
    var nativeDurationMs = fallbackDuration;

    Uint8List? audioBytes;
    try {
      final raw = await _invokeNative('stopRecording');
      if (raw is Map) {
        final map = Map<String, dynamic>.from(raw);
        final reportedDuration = _readInt(map['durationMs'], -1);
        if (reportedDuration > 0) {
          nativeDurationMs = reportedDuration;
        }
        final reportedPath = map['path'] as String?;
        if (reportedPath != null && reportedPath.trim().isNotEmpty) {
          filePath = reportedPath.trim();
        }
        final reportedBytes = map['bytes'];
        if (reportedBytes is Uint8List) {
          audioBytes = reportedBytes;
        } else if (reportedBytes is List) {
          audioBytes = Uint8List.fromList(reportedBytes.cast<int>());
        }
      }
    } catch (_) {
      // Proceed with fallback duration/path.
    }

    if (recordedMarkers.isNotEmpty &&
        recordedMarkers.last.positionMs > nativeDurationMs) {
      nativeDurationMs = recordedMarkers.last.positionMs;
    }

    if (audioBytes == null && filePath != null && filePath.isNotEmpty) {
      final file = File(filePath);
      try {
        if (await file.exists()) {
          audioBytes = await file.readAsBytes();
          await file.delete();
        }
      } catch (_) {
        // Ignore temp file read/delete errors.
      }
    }

    _isRecording = false;
    _isRecordingPaused = false;
    _activeRecordingFilePath = null;
    _recordSegmentAnchor = null;
    _recordAccumulatedMs = 0;
    _durationMs = nativeDurationMs;
    _positionMs = 0;
    _liveMarkers.clear();

    final meta = AudioRecordingMeta(
      id: recId,
      assetName: NoteAudioStore.assetNameForId(recId),
      title: resolvedTitle,
      createdAt: createdAt,
      durationMs: nativeDurationMs,
      markers: recordedMarkers,
    );

    _safeNotify();
    return (meta: meta, audioBytes: audioBytes);
  }

  /// Adds a manual timestamped marker at the current recording or playback
  /// position and returns it.
  AudioMarker? addMarker({String? label, int? positionMs}) {
    if (!_isRecording && !_isPlaying && !_isPlaybackPaused) {
      return null;
    }
    final rawMs =
        positionMs ?? (_isRecording ? _currentLiveRecordingMs() : _positionMs);
    final ms = rawMs < 0 ? 0 : rawMs;
    _markerCounter++;
    final markerLabel = (label != null && label.trim().isNotEmpty)
        ? label.trim()
        : (_isRecording
              ? NoteAudioStore.nextDefaultMarkerLabel(_liveMarkers)
              : 'Метка $_markerCounter');
    final marker = AudioMarker(
      id: 'mk_${DateTime.now().toUtc().millisecondsSinceEpoch}_$_markerCounter',
      positionMs: ms,
      label: markerLabel,
    );
    if (_isRecording) {
      final sorted = NoteAudioStore.sortMarkers([..._liveMarkers, marker]);
      _liveMarkers
        ..clear()
        ..addAll(sorted);
      _safeNotify();
    }
    return marker;
  }

  /// Renames an in-progress live marker during active recording without
  /// interrupting recording.
  AudioMarker? renameLiveMarker(String markerId, String newLabel) {
    final trimmed = newLabel.trim();
    if (trimmed.isEmpty) return null;
    final idx = _liveMarkers.indexWhere((m) => m.id == markerId);
    if (idx < 0) return null;
    final updated = _liveMarkers[idx].copyWith(label: trimmed);
    _liveMarkers[idx] = updated;
    _safeNotify();
    return updated;
  }

  /// Removes an in-progress live marker during active recording without
  /// interrupting recording.
  bool removeLiveMarker(String markerId) {
    final before = _liveMarkers.length;
    _liveMarkers.removeWhere((m) => m.id == markerId);
    if (_liveMarkers.length == before) return false;
    _safeNotify();
    return true;
  }

  /// Starts playback of [audioBytes] for [recordingId] starting at
  /// [startPositionMs] using the current [playbackRate].
  Future<bool> playRecording({
    required String recordingId,
    required Uint8List audioBytes,
    int startPositionMs = 0,
    int? knownDurationMs,
  }) async {
    if (_isRecording) return false;
    await stopPlayback(notify: false);
    _lastError = null;

    final safeStart = startPositionMs < 0 ? 0 : startPositionMs;
    String playbackPath;
    if (debugMethodCallHandler != null) {
      playbackPath = 'mem://rec_$recordingId.m4a';
    } else {
      final file = await writeTempAudioFile(recordingId, audioBytes);
      playbackPath = file.path;
      _activePlaybackFilePath = playbackPath;
    }

    var resolvedDuration = knownDurationMs ?? 0;
    try {
      final raw = await _invokeNative('playAudio', <String, Object?>{
        'path': playbackPath,
        'positionMs': safeStart,
        'rate': _playbackRate,
      });
      if (raw is Map) {
        final d = _readInt(raw['durationMs'], 0);
        if (d > 0) resolvedDuration = d;
      }
    } on MissingPluginException {
      _lastError = 'Воспроизведение аудио недоступно на этой платформе';
      _safeNotify();
      return false;
    } on PlatformException catch (e) {
      _lastError = e.message ?? 'Не удалось воспроизвести аудио';
      _safeNotify();
      return false;
    } catch (_) {
      _lastError = 'Не удалось воспроизвести аудио';
      _safeNotify();
      return false;
    }

    _activeRecordingId = recordingId;
    _isPlaying = true;
    _isPlaybackPaused = false;
    _positionMs = safeStart;
    _durationMs = resolvedDuration;
    _startPlaybackTicker();
    _safeNotify();
    return true;
  }

  Future<void> pausePlayback() async {
    if (!_isPlaying) return;
    _stopTicker();
    try {
      await _invokeNative('pauseAudio');
    } catch (_) {
      // Ignore native pause failure.
    }
    _isPlaying = false;
    _isPlaybackPaused = true;
    _safeNotify();
  }

  Future<void> resumePlayback() async {
    if (!_isPlaybackPaused) return;
    try {
      await _invokeNative('resumeAudio');
    } catch (_) {
      // Ignore native resume failure.
    }
    _isPlaying = true;
    _isPlaybackPaused = false;
    _startPlaybackTicker();
    _safeNotify();
  }

  Future<void> togglePlayPause() async {
    if (_isPlaying) {
      await pausePlayback();
    } else if (_isPlaybackPaused) {
      await resumePlayback();
    }
  }

  Future<void> stopPlayback({bool notify = true}) async {
    _stopTicker();
    final hadPlayback = _isPlaying || _isPlaybackPaused;
    if (hadPlayback) {
      try {
        await _invokeNative('stopAudio');
      } catch (_) {
        // Ignore stop errors.
      }
    }
    await _cleanupPlaybackTempFile();
    _isPlaying = false;
    _isPlaybackPaused = false;
    _positionMs = 0;
    if (notify) {
      _safeNotify();
    }
  }

  /// Seeks playback to [targetMs] (clamped to `[0, durationMs]` when known).
  Future<void> seekTo(int targetMs) async {
    if (_isRecording) return;
    var clamped = targetMs < 0 ? 0 : targetMs;
    if (_durationMs > 0 && clamped > _durationMs) {
      clamped = _durationMs;
    }
    _positionMs = clamped;
    if (_isPlaying || _isPlaybackPaused) {
      try {
        await _invokeNative('seekAudio', <String, Object?>{
          'positionMs': clamped,
        });
      } catch (_) {
        // Keep UI position updated.
      }
    }
    _safeNotify();
  }

  /// Seeks playback relative to the current [positionMs] (e.g., `-15000` / `+15000`).
  Future<void> seekBy(int deltaMs) => seekTo(_positionMs + deltaMs);

  /// Sets playback speed (`1.0`, `1.5`, or `2.0`).
  Future<void> setPlaybackRate(double rate) async {
    final normalized = supportedRates.contains(rate) ? rate : 1.0;
    _playbackRate = normalized;
    if (_isPlaying || _isPlaybackPaused) {
      try {
        await _invokeNative('setPlaybackRate', <String, Object?>{
          'rate': normalized,
        });
      } catch (_) {
        // Keep chosen rate for next play/resume.
      }
    }
    _safeNotify();
  }

  /// Cycles playback speed through `1.0 -> 1.5 -> 2.0 -> 1.0`.
  Future<void> cyclePlaybackRate() {
    final idx = supportedRates.indexOf(_playbackRate);
    final next = supportedRates[(idx + 1) % supportedRates.length];
    return setPlaybackRate(next);
  }

  /// Calls the native `transcribeAudio` channel (Apple `SFSpeechRecognizer` on
  /// iOS; returns unsupported on Android/desktop so caller falls back to BYOK).
  Future<NativeTranscriptionResult> transcribeNative(
    String filePath, {
    String locale = 'ru-RU',
  }) async {
    try {
      final raw = await _invokeNative('transcribeAudio', <String, Object?>{
        'path': filePath,
        'locale': locale,
      });
      if (raw is Map) {
        final map = Map<String, dynamic>.from(raw);
        if (map['unsupported'] == true || map['supported'] == false) {
          return NativeTranscriptionResult.unsupported(
            map['reason'] as String?,
          );
        }
        final rawSegments = map['segments'];
        if (rawSegments is List) {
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
            return NativeTranscriptionResult(
              supported: true,
              segments: List<TranscriptSegment>.unmodifiable(segments),
            );
          }
        }
        return NativeTranscriptionResult.unsupported(
          map['reason'] as String? ?? 'empty_transcript',
        );
      }
      return const NativeTranscriptionResult.unsupported('invalid_response');
    } on MissingPluginException {
      return const NativeTranscriptionResult.unsupported('missing_plugin');
    } on PlatformException catch (e) {
      return NativeTranscriptionResult.unsupported(e.code);
    } catch (_) {
      return const NativeTranscriptionResult.unsupported('native_error');
    }
  }

  /// Writes [bytes] into a temporary `.m4a` file for playback or transcription.
  Future<File> writeTempAudioFile(String recordingId, Uint8List bytes) async {
    final path = await _buildTempPath('vulture_play_$recordingId.m4a');
    final file = File(path);
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// Stops any active recording/playback and cancels all pending timers.
  Future<void> stopAll() async {
    _stopTicker();
    if (_isRecording) {
      await stopRecording();
    }
    await stopPlayback();
    _activeRecordingId = null;
    _safeNotify();
  }

  @visibleForTesting
  void setTestState({
    bool? isRecording,
    bool? isRecordingPaused,
    bool? isPlaying,
    bool? isPlaybackPaused,
    String? activeRecordingId,
    int? positionMs,
    int? durationMs,
    double? playbackRate,
    List<AudioMarker>? liveMarkers,
  }) {
    if (isRecording != null) _isRecording = isRecording;
    if (isRecordingPaused != null) _isRecordingPaused = isRecordingPaused;
    if (isPlaying != null) _isPlaying = isPlaying;
    if (isPlaybackPaused != null) _isPlaybackPaused = isPlaybackPaused;
    if (activeRecordingId != null) _activeRecordingId = activeRecordingId;
    if (positionMs != null) {
      _positionMs = positionMs;
      _recordAccumulatedMs = positionMs;
      _recordSegmentAnchor = null;
    }
    if (durationMs != null) _durationMs = durationMs;
    if (playbackRate != null) _playbackRate = playbackRate;
    if (liveMarkers != null) {
      _liveMarkers
        ..clear()
        ..addAll(NoteAudioStore.sortMarkers(liveMarkers));
    }
    _safeNotify();
  }

  @visibleForTesting
  void resetForTest() {
    _stopTicker();
    _isRecording = false;
    _isRecordingPaused = false;
    _isPlaying = false;
    _isPlaybackPaused = false;
    _activeRecordingId = null;
    _activeRecordingTitle = null;
    _recordingStartedAt = null;
    _positionMs = 0;
    _durationMs = 0;
    _playbackRate = 1.0;
    _lastError = null;
    _activeRecordingFilePath = null;
    _activePlaybackFilePath = null;
    _markerCounter = 0;
    _idCounter = 0;
    _liveMarkers.clear();
    _recordSegmentAnchor = null;
    _recordAccumulatedMs = 0;
    debugMethodCallHandler = null;
    debugDisableTicker = false;
    _safeNotify();
  }

  @override
  void dispose() {
    _stopTicker();
    _disposed = true;
    super.dispose();
  }

  Future<Object?> _invokeNative(
    String method, [
    Map<String, Object?>? arguments,
  ]) {
    final handler = debugMethodCallHandler;
    if (handler != null) {
      return handler(method, arguments);
    }
    return _channel.invokeMethod<Object?>(method, arguments);
  }

  int _currentLiveRecordingMs() {
    if (!_isRecording) return _positionMs;
    if (_isRecordingPaused || _recordSegmentAnchor == null) {
      return _recordAccumulatedMs;
    }
    final delta = DateTime.now()
        .difference(_recordSegmentAnchor!)
        .inMilliseconds;
    return _recordAccumulatedMs + (delta > 0 ? delta : 0);
  }

  void _startRecordingTicker() {
    _stopTicker();
    if (debugDisableTicker) return;
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!_isRecording || _isRecordingPaused || _disposed) {
        _stopTicker();
        return;
      }
      _positionMs = _currentLiveRecordingMs();
      _safeNotify();
    });
  }

  void _startPlaybackTicker() {
    _stopTicker();
    if (debugDisableTicker) return;
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) async {
      if (!_isPlaying || _disposed) {
        _stopTicker();
        return;
      }
      try {
        final raw = await _invokeNative('getPositionMs');
        if (!_isPlaying || _disposed) return;
        if (raw is Map) {
          final pos = _readInt(raw['positionMs'], _positionMs);
          final dur = _readInt(raw['durationMs'], _durationMs);
          final playing = raw['isPlaying'];
          _positionMs = pos;
          if (dur > 0) _durationMs = dur;
          if (playing == false) {
            _isPlaying = false;
            _isPlaybackPaused = false;
            _stopTicker();
          }
          _safeNotify();
        }
      } catch (_) {
        // Ignore poll glitches.
      }
    });
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  Future<String> _buildTempPath(String filename) async {
    if (debugMethodCallHandler != null) {
      return '${Directory.systemTemp.path}${Platform.pathSeparator}$filename';
    }
    try {
      final dir = await getTemporaryDirectory();
      return '${dir.path}${Platform.pathSeparator}$filename';
    } catch (_) {
      return '${Directory.systemTemp.path}${Platform.pathSeparator}$filename';
    }
  }

  Future<void> _cleanupPlaybackTempFile() async {
    final path = _activePlaybackFilePath;
    _activePlaybackFilePath = null;
    if (path == null || path.isEmpty) return;
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Ignore cleanup errors.
    }
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }
}

int _readInt(Object? value, int fallback) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) {
    final parsed = int.tryParse(value.trim());
    if (parsed != null) return parsed;
    final parsedDouble = double.tryParse(value.trim());
    if (parsedDouble != null) return parsedDouble.round();
  }
  return fallback;
}
