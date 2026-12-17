import 'dart:async';

import 'package:butterfly/services/audio_service.dart';
import 'package:butterfly/services/audio_transcription.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Compact Notewise-style floating lecture audio bar.
///
/// Supports recording/pause/stop, playback/pause, `-15s`/`+15s` seek, speed
/// cycling (`1x / 1.5x / 2x`), interactive playback scrubber with visible
/// marker ticks, manual timestamped markers (`+ Метка`) during both recording
/// and playback with immediate strip feedback & rename/delete, expandable
/// recordings drawer with markers & transcript preview, and hybrid
/// transcription («Транскрибировать»).
class AudioBar extends StatefulWidget {
  final AudioSessionController? controller;
  final AudioTranscriptionService? transcriptionService;
  final List<AudioRecordingMeta> recordings;
  final Future<Uint8List?> Function(String assetName) loadAudioBytes;
  final Future<void> Function(AudioRecordingMeta meta, Uint8List? audioBytes)
  onSaveRecording;
  final Future<void> Function(String recordingId)? onDeleteRecording;
  final VoidCallback onClose;
  final String locale;
  final bool initiallyExpanded;

  const AudioBar({
    super.key,
    this.controller,
    this.transcriptionService,
    required this.recordings,
    required this.loadAudioBytes,
    required this.onSaveRecording,
    this.onDeleteRecording,
    required this.onClose,
    this.locale = 'ru-RU',
    this.initiallyExpanded = false,
  });

  @override
  State<AudioBar> createState() => _AudioBarState();
}

class _AudioBarState extends State<AudioBar> {
  static const List<String> _markerQuickPresets = <String>[
    'Определение',
    'Формула',
    'Важно',
    'К экзамену',
  ];

  late AudioSessionController _controller;
  late bool _expanded;
  String? _selectedRecordingId;
  bool _isTranscribing = false;
  String? _statusMessage;
  String? _lastAddedMarkerId;
  String? _markerFeedbackText;
  int? _dragPositionMs;
  int _localMarkerSeq = 0;

  /// Optimistic overrides for recordings whose marker edits were just saved
  /// via [widget.onSaveRecording], cleared once parent passes updated
  /// [widget.recordings].
  final Map<String, AudioRecordingMeta> _pendingRecordingOverrides =
      <String, AudioRecordingMeta>{};

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? AudioSessionController.instance;
    _expanded = widget.initiallyExpanded;
    _selectedRecordingId =
        _controller.activeRecordingId ??
        (widget.recordings.isNotEmpty ? widget.recordings.last.id : null);
    _controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant AudioBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _controller.removeListener(_onControllerChanged);
      _controller = widget.controller ?? AudioSessionController.instance;
      _controller.addListener(_onControllerChanged);
    }
    if (!listEquals(oldWidget.recordings, widget.recordings)) {
      _pendingRecordingOverrides.clear();
    }
    final effective = _effectiveRecordings;
    if (_selectedRecordingId == null ||
        !effective.any((r) => r.id == _selectedRecordingId)) {
      _selectedRecordingId =
          _controller.activeRecordingId ??
          (effective.isNotEmpty ? effective.last.id : null);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  List<AudioRecordingMeta> get _effectiveRecordings {
    if (_pendingRecordingOverrides.isEmpty) return widget.recordings;
    return [
      for (final rec in widget.recordings)
        _pendingRecordingOverrides[rec.id] ?? rec,
    ];
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final activeId = _controller.activeRecordingId;
    if (activeId != null &&
        _effectiveRecordings.any((r) => r.id == activeId) &&
        _selectedRecordingId != activeId) {
      _selectedRecordingId = activeId;
    }
    setState(() {});
  }

  AudioRecordingMeta? get _selectedRecording {
    final recordings = _effectiveRecordings;
    if (recordings.isEmpty) return null;
    if (_selectedRecordingId != null) {
      for (final rec in recordings) {
        if (rec.id == _selectedRecordingId) return rec;
      }
    }
    return recordings.last;
  }

  AudioRecordingMeta? get _activeOrSelectedRecording {
    final recordings = _effectiveRecordings;
    final activeId = _controller.activeRecordingId;
    if (activeId != null &&
        (_controller.isPlaying || _controller.isPlaybackPaused)) {
      for (final rec in recordings) {
        if (rec.id == activeId) return rec;
      }
    }
    return _selectedRecording;
  }

  Future<void> _handleStartRecording() async {
    setState(() {
      _statusMessage = null;
      _markerFeedbackText = null;
      _lastAddedMarkerId = null;
      _dragPositionMs = null;
    });
    final nextIndex = _effectiveRecordings.length + 1;
    final id = await _controller.startRecording(title: 'Лекция $nextIndex');
    if (!mounted) return;
    if (id == null && _controller.lastError != null) {
      setState(() => _statusMessage = _controller.lastError);
    }
  }

  Future<void> _handlePauseResumeRecording() async {
    if (_controller.isRecordingPaused) {
      await _controller.resumeRecording();
    } else {
      await _controller.pauseRecording();
    }
  }

  Future<void> _handleStopRecording() async {
    final result = await _controller.stopRecording();
    if (result == null) return;
    await widget.onSaveRecording(result.meta, result.audioBytes);
    if (!mounted) return;
    setState(() {
      _selectedRecordingId = result.meta.id;
      _statusMessage = null;
      _markerFeedbackText = result.meta.markers.isNotEmpty
          ? 'Сохранено меток: ${result.meta.markers.length} · нажмите на метку для перехода'
          : null;
    });
  }

  Future<void> _handlePlayPause() async {
    if (_controller.isRecording) return;
    if (_controller.isPlaying) {
      await _controller.pausePlayback();
      return;
    }
    if (_controller.isPlaybackPaused &&
        _controller.activeRecordingId == _selectedRecording?.id) {
      await _controller.resumePlayback();
      return;
    }
    final rec = _selectedRecording;
    if (rec == null) return;
    final resumePos =
        _controller.activeRecordingId == rec.id &&
            _controller.positionMs > 0 &&
            (rec.durationMs <= 0 || _controller.positionMs < rec.durationMs)
        ? _controller.positionMs
        : 0;
    await _playSpecificRecording(rec, startPositionMs: resumePos);
  }

  Future<void> _playSpecificRecording(
    AudioRecordingMeta rec, {
    int startPositionMs = 0,
  }) async {
    if (_controller.isRecording) return;
    final safeStart = startPositionMs < 0 ? 0 : startPositionMs;
    setState(() {
      _selectedRecordingId = rec.id;
      _statusMessage = null;
      _dragPositionMs = null;
    });

    if (_controller.activeRecordingId == rec.id &&
        (_controller.isPlaying || _controller.isPlaybackPaused)) {
      await _controller.seekTo(safeStart);
      if (_controller.isPlaybackPaused) {
        await _controller.resumePlayback();
      }
      return;
    }

    final bytes = await widget.loadAudioBytes(rec.assetName);
    if (!mounted) return;
    if (bytes == null || bytes.isEmpty) {
      setState(() => _statusMessage = 'Аудиофайл не найден');
      return;
    }
    final ok = await _controller.playRecording(
      recordingId: rec.id,
      audioBytes: bytes,
      startPositionMs: safeStart,
      knownDurationMs: rec.durationMs,
    );
    if (!mounted) return;
    if (!ok && _controller.lastError != null) {
      setState(() => _statusMessage = _controller.lastError);
    }
  }

  Future<void> _handleScrubSeek(AudioRecordingMeta rec, int targetMs) async {
    if (_controller.isRecording) return;
    final clamped = rec.durationMs > 0
        ? targetMs.clamp(0, rec.durationMs)
        : (targetMs < 0 ? 0 : targetMs);
    setState(() => _dragPositionMs = null);

    if (_controller.activeRecordingId == rec.id &&
        (_controller.isPlaying || _controller.isPlaybackPaused)) {
      await _controller.seekTo(clamped);
      return;
    }
    await _playSpecificRecording(rec, startPositionMs: clamped);
  }

  Future<void> _handleAddMarker() async {
    if (_controller.isRecording) {
      final marker = _controller.addMarker();
      if (marker == null || !mounted) return;
      final ts = NoteAudioStore.formatTimestamp(marker.positionMs);
      setState(() {
        _lastAddedMarkerId = marker.id;
        _markerFeedbackText = 'Метка $ts добавлена · нажмите, чтобы подписать';
      });
      return;
    }

    final rec = _activeOrSelectedRecording;
    if (rec == null) return;
    final posMs = _controller.activeRecordingId == rec.id
        ? _controller.positionMs
        : 0;
    final safePos = posMs < 0 ? 0 : posMs;
    _localMarkerSeq++;
    final marker = AudioMarker(
      id: 'mk_${DateTime.now().toUtc().millisecondsSinceEpoch}_$_localMarkerSeq',
      positionMs: safePos,
      label: NoteAudioStore.nextDefaultMarkerLabel(rec.markers),
    );
    final sortedMarkers = NoteAudioStore.sortMarkers([...rec.markers, marker]);
    final updated = rec.copyWith(markers: sortedMarkers);
    final ts = NoteAudioStore.formatTimestamp(safePos);

    setState(() {
      _selectedRecordingId = rec.id;
      _pendingRecordingOverrides[rec.id] = updated;
      _lastAddedMarkerId = marker.id;
      _markerFeedbackText = 'Метка $ts добавлена · нажмите для перехода';
    });
    await widget.onSaveRecording(updated, null);
  }

  Future<void> _handleRenameMarker({
    required AudioMarker marker,
    required String newLabel,
    required bool isLive,
    AudioRecordingMeta? recording,
  }) async {
    final trimmed = newLabel.trim();
    if (trimmed.isEmpty) return;

    if (isLive) {
      final renamed = _controller.renameLiveMarker(marker.id, trimmed);
      if (renamed != null && mounted) {
        setState(() {
          _lastAddedMarkerId = renamed.id;
          _markerFeedbackText =
              'Метка ${NoteAudioStore.formatTimestamp(renamed.positionMs)}: «${renamed.label}»';
        });
      }
      return;
    }

    final rec = recording ?? _selectedRecording;
    if (rec == null) return;
    final updatedMarkers = NoteAudioStore.sortMarkers([
      for (final m in rec.markers)
        if (m.id == marker.id) m.copyWith(label: trimmed) else m,
    ]);
    final updated = rec.copyWith(markers: updatedMarkers);
    setState(() {
      _pendingRecordingOverrides[rec.id] = updated;
      _lastAddedMarkerId = marker.id;
      _markerFeedbackText =
          'Метка ${NoteAudioStore.formatTimestamp(marker.positionMs)}: «$trimmed»';
    });
    await widget.onSaveRecording(updated, null);
  }

  Future<void> _handleDeleteMarker({
    required AudioMarker marker,
    required bool isLive,
    AudioRecordingMeta? recording,
  }) async {
    if (isLive) {
      final removed = _controller.removeLiveMarker(marker.id);
      if (removed && mounted) {
        setState(() {
          if (_lastAddedMarkerId == marker.id) _lastAddedMarkerId = null;
          _markerFeedbackText = null;
        });
      }
      return;
    }

    final rec = recording ?? _selectedRecording;
    if (rec == null) return;
    final updatedMarkers = NoteAudioStore.sortMarkers(
      rec.markers.where((m) => m.id != marker.id),
    );
    final updated = rec.copyWith(markers: updatedMarkers);
    setState(() {
      _pendingRecordingOverrides[rec.id] = updated;
      if (_lastAddedMarkerId == marker.id) _lastAddedMarkerId = null;
      _markerFeedbackText = null;
    });
    await widget.onSaveRecording(updated, null);
  }

  Future<void> _showEditMarkerDialog({
    required AudioMarker marker,
    required bool isLive,
    AudioRecordingMeta? recording,
  }) async {
    final action = await showDialog<_MarkerEditResult>(
      context: context,
      builder: (_) =>
          _MarkerEditDialog(marker: marker, presets: _markerQuickPresets),
    );

    if (!mounted || action == null) return;

    if (action.isDelete) {
      await _handleDeleteMarker(
        marker: marker,
        isLive: isLive,
        recording: recording,
      );
    } else if (action.newLabel != null && action.newLabel!.trim().isNotEmpty) {
      await _handleRenameMarker(
        marker: marker,
        newLabel: action.newLabel!,
        isLive: isLive,
        recording: recording,
      );
    }
  }

  Future<void> _handleTranscribe() async {
    if (_isTranscribing || _controller.isRecording) return;
    final rec = _selectedRecording;
    if (rec == null) return;

    setState(() {
      _isTranscribing = true;
      _statusMessage = null;
    });

    try {
      final bytes = await widget.loadAudioBytes(rec.assetName);
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty) {
        setState(() {
          _isTranscribing = false;
          _statusMessage = 'Аудиофайл не найден для транскрибации';
        });
        return;
      }

      final service =
          widget.transcriptionService ?? AudioTranscriptionService.instance;
      final result = await service.transcribe(
        audioBytes: bytes,
        fileName: '${rec.id}.m4a',
        locale: widget.locale,
        durationMs: rec.durationMs,
      );
      if (!mounted) return;

      if (result.isSuccess) {
        final updated = rec.copyWith(transcript: result.segments);
        await widget.onSaveRecording(updated, null);
        if (!mounted) return;
        setState(() {
          _isTranscribing = false;
          _expanded = true;
          _statusMessage = null;
        });
      } else {
        setState(() {
          _isTranscribing = false;
          _statusMessage =
              result.errorMessage ?? 'Не удалось транскрибировать запись';
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isTranscribing = false;
        _statusMessage = 'Ошибка транскрибации';
      });
    }
  }

  String _formatSpeedLabel(double rate) {
    if (rate == 1.0) return '1x';
    if (rate == 1.5) return '1.5x';
    if (rate == 2.0) return '2x';
    return '${rate}x';
  }

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final recordings = _effectiveRecordings;
    final selected = _selectedRecording;
    final isRecording = _controller.isRecording;
    final isPlaying = _controller.isPlaying;
    final hasRecordings = recordings.isNotEmpty;

    final liveMarkers = _controller.liveMarkers;
    final activeMarkers = isRecording
        ? liveMarkers
        : (selected != null
              ? NoteAudioStore.sortMarkers(selected.markers)
              : const <AudioMarker>[]);

    final currentPosMs = isRecording
        ? _controller.positionMs
        : (_dragPositionMs ??
              (_controller.activeRecordingId == selected?.id
                  ? _controller.positionMs
                  : 0));
    final totalDurationMs = isRecording
        ? 0
        : (_controller.activeRecordingId == selected?.id &&
                  _controller.durationMs > 0
              ? _controller.durationMs
              : (selected?.durationMs ?? 0));

    final elapsedText = NoteAudioStore.formatTimestamp(currentPosMs);
    final timerText = totalDurationMs > 0 && !isRecording
        ? '$elapsedText / ${NoteAudioStore.formatTimestamp(totalDurationMs)}'
        : elapsedText;

    final showScrubber =
        !isRecording && selected != null && totalDurationMs > 0;
    final showCompactStrip = !_expanded && activeMarkers.isNotEmpty;
    final showFeedback =
        _markerFeedbackText != null && _markerFeedbackText!.isNotEmpty;
    final showSubpanel = showScrubber || showCompactStrip || showFeedback;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            key: const Key('audio-bar-root'),
            decoration: notewisePillDecoration(noteColors),
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace3,
              vertical: kSpace1 + 2,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!isRecording)
                          _AudioIconButton(
                            key: const Key('audio-bar-record'),
                            icon: PhosphorIconsFill.microphone,
                            color: colorScheme.error,
                            tooltip: 'Записать лекцию',
                            onTap: _handleStartRecording,
                          )
                        else ...[
                          Container(
                            key: const Key('audio-bar-recording-dot'),
                            width: 8,
                            height: 8,
                            margin: const EdgeInsets.only(right: kSpace1),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _controller.isRecordingPaused
                                  ? noteColors.textTertiary
                                  : colorScheme.error,
                            ),
                          ),
                          _AudioIconButton(
                            key: const Key('audio-bar-pause-record'),
                            icon: _controller.isRecordingPaused
                                ? PhosphorIconsFill.play
                                : PhosphorIconsFill.pause,
                            color: noteColors.textPrimary,
                            tooltip: _controller.isRecordingPaused
                                ? 'Продолжить запись'
                                : 'Пауза записи',
                            onTap: _handlePauseResumeRecording,
                          ),
                          _AudioIconButton(
                            key: const Key('audio-bar-stop-record'),
                            icon: PhosphorIconsFill.stop,
                            color: colorScheme.error,
                            tooltip: 'Остановить запись',
                            onTap: _handleStopRecording,
                          ),
                        ],
                        const SizedBox(width: kSpace1 + 2),
                        Text(
                          timerText,
                          key: const Key('audio-bar-timer'),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: isRecording
                                ? colorScheme.error
                                : noteColors.textPrimary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: kSpace1 + 2),
                        _BarDivider(color: noteColors.border),
                        const SizedBox(width: kSpace1),
                        _AudioChipButton(
                          key: const Key('audio-bar-seek-back'),
                          label: '-15s',
                          enabled: !isRecording && hasRecordings,
                          noteColors: noteColors,
                          onTap: () => unawaited(_controller.seekBy(-15000)),
                        ),
                        _AudioIconButton(
                          key: const Key('audio-bar-play-pause'),
                          icon: isPlaying
                              ? PhosphorIconsFill.pause
                              : PhosphorIconsFill.play,
                          color: (!isRecording && hasRecordings)
                              ? noteColors.accent
                              : noteColors.textTertiary,
                          tooltip: isPlaying ? 'Пауза' : 'Воспроизвести',
                          onTap: (!isRecording && hasRecordings)
                              ? _handlePlayPause
                              : null,
                        ),
                        _AudioChipButton(
                          key: const Key('audio-bar-seek-forward'),
                          label: '+15s',
                          enabled: !isRecording && hasRecordings,
                          noteColors: noteColors,
                          onTap: () => unawaited(_controller.seekBy(15000)),
                        ),
                        const SizedBox(width: kSpace1),
                        _AudioChipButton(
                          key: const Key('audio-bar-speed'),
                          label: _formatSpeedLabel(_controller.playbackRate),
                          highlighted: _controller.playbackRate != 1.0,
                          enabled: !isRecording,
                          noteColors: noteColors,
                          onTap: () =>
                              unawaited(_controller.cyclePlaybackRate()),
                        ),
                        const SizedBox(width: kSpace1),
                        _AddMarkerChipButton(
                          key: const Key('audio-bar-add-marker'),
                          enabled: isRecording || hasRecordings,
                          markerCount: activeMarkers.length,
                          noteColors: noteColors,
                          onTap: () => unawaited(_handleAddMarker()),
                        ),
                        const SizedBox(width: kSpace1),
                        _AudioChipButton(
                          key: const Key('audio-bar-recordings-toggle'),
                          label: 'Записи (${recordings.length})',
                          highlighted: _expanded,
                          enabled: true,
                          noteColors: noteColors,
                          onTap: () => setState(() => _expanded = !_expanded),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: kSpace1),
                _AudioIconButton(
                  key: const Key('audio-bar-close'),
                  icon: PhosphorIconsLight.x,
                  color: noteColors.textSecondary,
                  tooltip: 'Закрыть панель аудио',
                  onTap: widget.onClose,
                ),
              ],
            ),
          ),
          if (showSubpanel) ...[
            const SizedBox(height: kSpace1),
            Container(
              key: const Key('audio-bar-subpanel'),
              width: double.infinity,
              decoration: notePanelDecoration(noteColors),
              padding: const EdgeInsets.symmetric(
                horizontal: kSpace3,
                vertical: kSpace2,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showScrubber)
                    _AudioPlaybackScrubber(
                      key: const Key('audio-bar-scrubber'),
                      positionMs: currentPosMs,
                      durationMs: totalDurationMs,
                      markers: activeMarkers,
                      highlightedMarkerId: _lastAddedMarkerId,
                      noteColors: noteColors,
                      colorScheme: colorScheme,
                      onScrubUpdate: (ms) {
                        setState(() => _dragPositionMs = ms);
                      },
                      onScrubEnd: (ms) => unawaited(
                        _handleScrubSeek(selected, _dragPositionMs ?? ms),
                      ),
                    ),
                  if (showScrubber && showCompactStrip)
                    const SizedBox(height: kSpace2),
                  if (showCompactStrip)
                    Row(
                      key: const Key('audio-bar-marker-strip'),
                      children: [
                        PhosphorIcon(
                          PhosphorIconsFill.bookmarkSimple,
                          size: 12,
                          color: noteColors.accent,
                        ),
                        const SizedBox(width: kSpace1),
                        Text(
                          'Метки (${activeMarkers.length})',
                          key: const Key('audio-bar-strip-header'),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: noteColors.textSecondary,
                          ),
                        ),
                        const SizedBox(width: kSpace2),
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (var i = 0; i < activeMarkers.length; i++)
                                  Padding(
                                    padding: EdgeInsets.only(
                                      right: i == activeMarkers.length - 1
                                          ? 0
                                          : kSpace1,
                                    ),
                                    child: _MarkerPill(
                                      key: Key(
                                        'audio-strip-marker-${activeMarkers[i].id}',
                                      ),
                                      editKey: Key(
                                        'audio-strip-marker-edit-${activeMarkers[i].id}',
                                      ),
                                      marker: activeMarkers[i],
                                      highlighted:
                                          activeMarkers[i].id ==
                                              _lastAddedMarkerId ||
                                          (!isRecording &&
                                              isPlaying &&
                                              (currentPosMs -
                                                          activeMarkers[i]
                                                              .positionMs)
                                                      .abs() <=
                                                  1500),
                                      noteColors: noteColors,
                                      onTap: isRecording
                                          ? () => unawaited(
                                              _showEditMarkerDialog(
                                                marker: activeMarkers[i],
                                                isLive: true,
                                              ),
                                            )
                                          : () => unawaited(
                                              _playSpecificRecording(
                                                selected!,
                                                startPositionMs:
                                                    activeMarkers[i].positionMs,
                                              ),
                                            ),
                                      onEdit: () => unawaited(
                                        _showEditMarkerDialog(
                                          marker: activeMarkers[i],
                                          isLive: isRecording,
                                          recording: selected,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (showFeedback) ...[
                    if (showScrubber || showCompactStrip)
                      const SizedBox(height: kSpace1 + 2),
                    Row(
                      key: const Key('audio-bar-marker-feedback'),
                      children: [
                        PhosphorIcon(
                          PhosphorIconsLight.check,
                          size: 12,
                          color: noteColors.accent,
                        ),
                        const SizedBox(width: kSpace1),
                        Expanded(
                          child: Text(
                            _markerFeedbackText!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: noteColors.accent,
                            ),
                          ),
                        ),
                        InkWell(
                          key: const Key('audio-bar-marker-feedback-dismiss'),
                          borderRadius: BorderRadius.circular(kRadiusChip),
                          onTap: () => setState(() {
                            _markerFeedbackText = null;
                          }),
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: PhosphorIcon(
                              PhosphorIconsLight.x,
                              size: 12,
                              color: noteColors.textTertiary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (_statusMessage != null && _statusMessage!.isNotEmpty) ...[
            const SizedBox(height: kSpace1),
            Container(
              key: const Key('audio-bar-status'),
              padding: const EdgeInsets.symmetric(
                horizontal: kSpace3,
                vertical: kSpace1,
              ),
              decoration: notePanelDecoration(noteColors),
              child: Text(
                _statusMessage!,
                style: TextStyle(fontSize: 12, color: colorScheme.error),
              ),
            ),
          ],
          if (_expanded) ...[
            const SizedBox(height: kSpace2),
            _AudioDetailsDrawer(
              noteColors: noteColors,
              colorScheme: colorScheme,
              recordings: recordings,
              selected: selected,
              activeRecordingId: _controller.activeRecordingId,
              isPlaying: isPlaying,
              isRecording: isRecording,
              liveMarkers: liveMarkers,
              highlightedMarkerId: _lastAddedMarkerId,
              isTranscribing: _isTranscribing,
              onSelectRecording: (rec) {
                setState(() {
                  _selectedRecordingId = rec.id;
                  _markerFeedbackText = null;
                });
              },
              onPlayRecording: (rec) => unawaited(_playSpecificRecording(rec)),
              onDeleteRecording: widget.onDeleteRecording == null
                  ? null
                  : (id) async {
                      if (_controller.activeRecordingId == id) {
                        await _controller.stopPlayback();
                      }
                      _pendingRecordingOverrides.remove(id);
                      await widget.onDeleteRecording!(id);
                    },
              onSeekTimestamp: (rec, ms) =>
                  unawaited(_playSpecificRecording(rec, startPositionMs: ms)),
              onEditLiveMarker: (marker) => unawaited(
                _showEditMarkerDialog(marker: marker, isLive: true),
              ),
              onEditSavedMarker: (rec, marker) => unawaited(
                _showEditMarkerDialog(
                  marker: marker,
                  isLive: false,
                  recording: rec,
                ),
              ),
              onTranscribe: _handleTranscribe,
            ),
          ],
        ],
      ),
    );
  }
}

class _MarkerEditResult {
  final bool isDelete;
  final String? newLabel;

  const _MarkerEditResult.delete() : isDelete = true, newLabel = null;

  const _MarkerEditResult.save(this.newLabel) : isDelete = false;
}

class _MarkerEditDialog extends StatefulWidget {
  final AudioMarker marker;
  final List<String> presets;

  const _MarkerEditDialog({required this.marker, required this.presets});

  @override
  State<_MarkerEditDialog> createState() => _MarkerEditDialogState();
}

class _MarkerEditDialogState extends State<_MarkerEditDialog> {
  late final TextEditingController _textController;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(text: widget.marker.label);
    _textController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.marker.label.length,
    );
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    return AlertDialog(
      key: const Key('audio-marker-edit-dialog'),
      backgroundColor: noteColors.surface,
      titlePadding: const EdgeInsets.fromLTRB(
        kSpace4,
        kSpace4,
        kSpace4,
        kSpace2,
      ),
      contentPadding: const EdgeInsets.fromLTRB(kSpace4, 0, kSpace4, kSpace2),
      actionsPadding: const EdgeInsets.fromLTRB(kSpace3, 0, kSpace3, kSpace2),
      title: Row(
        children: [
          PhosphorIcon(
            PhosphorIconsFill.bookmarkSimple,
            size: 16,
            color: noteColors.accent,
          ),
          const SizedBox(width: kSpace2),
          Expanded(
            child: Text(
              'Метка · ${NoteAudioStore.formatTimestamp(widget.marker.positionMs)}',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: noteColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('audio-marker-rename-input'),
              controller: _textController,
              autofocus: true,
              maxLength: 60,
              textInputAction: TextInputAction.done,
              style: TextStyle(fontSize: 14, color: noteColors.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                hintText: 'Название метки (напр., Формула)',
                hintStyle: TextStyle(
                  fontSize: 13,
                  color: noteColors.textTertiary,
                ),
                filled: true,
                fillColor: noteColors.surfaceSunken,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(kRadiusCard),
                  borderSide: BorderSide(color: noteColors.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(kRadiusCard),
                  borderSide: BorderSide(color: noteColors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(kRadiusCard),
                  borderSide: BorderSide(color: noteColors.accent),
                ),
              ),
              onSubmitted: (value) {
                Navigator.of(context).pop(_MarkerEditResult.save(value));
              },
            ),
            const SizedBox(height: kSpace2),
            Wrap(
              spacing: kSpace1,
              runSpacing: kSpace1,
              children: [
                for (final preset in widget.presets)
                  InkWell(
                    key: Key('audio-marker-preset-$preset'),
                    borderRadius: BorderRadius.circular(kRadiusChip),
                    onTap: () {
                      _textController.text = preset;
                      _textController.selection = TextSelection.collapsed(
                        offset: preset.length,
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: kSpace2,
                        vertical: kSpace1,
                      ),
                      decoration: BoxDecoration(
                        color: noteColors.surfaceSunken,
                        borderRadius: BorderRadius.circular(kRadiusChip),
                        border: Border.all(color: noteColors.border),
                      ),
                      child: Text(
                        preset,
                        style: TextStyle(
                          fontSize: 11,
                          color: noteColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('audio-marker-delete-btn'),
          onPressed: () =>
              Navigator.of(context).pop(const _MarkerEditResult.delete()),
          style: TextButton.styleFrom(foregroundColor: colorScheme.error),
          child: const Text('Удалить'),
        ),
        TextButton(
          key: const Key('audio-marker-cancel-btn'),
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(
            foregroundColor: noteColors.textSecondary,
          ),
          child: const Text('Отмена'),
        ),
        TextButton(
          key: const Key('audio-marker-save-btn'),
          onPressed: () =>
              Navigator.of(context)
                  .pop(_MarkerEditResult.save(_textController.text)),
          style: TextButton.styleFrom(foregroundColor: noteColors.accent),
          child: const Text('Сохранить'),
        ),
      ],
    );
  }
}

class _AudioPlaybackScrubber extends StatelessWidget {
  final int positionMs;
  final int durationMs;
  final List<AudioMarker> markers;
  final String? highlightedMarkerId;
  final NoteColors noteColors;
  final ColorScheme colorScheme;
  final ValueChanged<int> onScrubUpdate;
  final ValueChanged<int> onScrubEnd;

  const _AudioPlaybackScrubber({
    super.key,
    required this.positionMs,
    required this.durationMs,
    required this.markers,
    required this.highlightedMarkerId,
    required this.noteColors,
    required this.colorScheme,
    required this.onScrubUpdate,
    required this.onScrubEnd,
  });

  int _msForOffset(double dx, double width) {
    if (width <= 0 || durationMs <= 0) return 0;
    final fraction = (dx / width).clamp(0.0, 1.0);
    return (fraction * durationMs).round();
  }

  @override
  Widget build(BuildContext context) {
    final safeDuration = durationMs > 0 ? durationMs : 1;
    final progress = (positionMs / safeDuration).clamp(0.0, 1.0);

    return Row(
      children: [
        Text(
          NoteAudioStore.formatTimestamp(positionMs),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: noteColors.textSecondary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(width: kSpace2),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final trackWidth = constraints.maxWidth;
              final usableWidth = trackWidth > 12
                  ? trackWidth - 12
                  : trackWidth;
              final thumbLeft = usableWidth * progress;

              return GestureDetector(
                key: const Key('audio-bar-scrubber-gesture'),
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) {
                  onScrubEnd(
                    _msForOffset(details.localPosition.dx, trackWidth),
                  );
                },
                onHorizontalDragStart: (details) {
                  onScrubUpdate(
                    _msForOffset(details.localPosition.dx, trackWidth),
                  );
                },
                onHorizontalDragUpdate: (details) {
                  onScrubUpdate(
                    _msForOffset(details.localPosition.dx, trackWidth),
                  );
                },
                onHorizontalDragEnd: (_) {
                  onScrubEnd(positionMs);
                },
                child: SizedBox(
                  height: 22,
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    clipBehavior: Clip.none,
                    children: [
                      // Background track
                      Positioned(
                        left: 6,
                        right: 6,
                        child: Container(
                          height: 4,
                          decoration: BoxDecoration(
                            color: noteColors.border,
                            borderRadius: BorderRadius.circular(kRadiusChip),
                          ),
                        ),
                      ),
                      // Filled progress bar
                      Positioned(
                        left: 6,
                        width: (usableWidth * progress).clamp(0.0, usableWidth),
                        child: Container(
                          height: 4,
                          decoration: BoxDecoration(
                            color: noteColors.accent,
                            borderRadius: BorderRadius.circular(kRadiusChip),
                          ),
                        ),
                      ),
                      // Marker tick dots along the timeline
                      for (final marker in markers)
                        Builder(
                          builder: (_) {
                            final dotSize = marker.id == highlightedMarkerId
                                ? 10.0
                                : 8.0;
                            return Positioned(
                              left:
                                  6 +
                                  usableWidth *
                                      (marker.positionMs / safeDuration).clamp(
                                        0.0,
                                        1.0,
                                      ) -
                                  dotSize / 2,
                              child: Tooltip(
                                message:
                                    '${NoteAudioStore.formatTimestamp(marker.positionMs)} · ${marker.label}',
                                child: Container(
                                  key: Key('audio-scrubber-tick-${marker.id}'),
                                  width: dotSize,
                                  height: dotSize,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: marker.id == highlightedMarkerId
                                        ? colorScheme.error
                                        : colorScheme.tertiary,
                                    border: Border.all(
                                      color: noteColors.surface,
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      // Playhead thumb
                      Positioned(
                        left: thumbLeft,
                        child: Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: noteColors.accent,
                            border: Border.all(
                              color: noteColors.surface,
                              width: 2,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(width: kSpace2),
        Text(
          NoteAudioStore.formatTimestamp(durationMs),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: noteColors.textTertiary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _AudioDetailsDrawer extends StatelessWidget {
  final NoteColors noteColors;
  final ColorScheme colorScheme;
  final List<AudioRecordingMeta> recordings;
  final AudioRecordingMeta? selected;
  final String? activeRecordingId;
  final bool isPlaying;
  final bool isRecording;
  final List<AudioMarker> liveMarkers;
  final String? highlightedMarkerId;
  final bool isTranscribing;
  final ValueChanged<AudioRecordingMeta> onSelectRecording;
  final ValueChanged<AudioRecordingMeta> onPlayRecording;
  final Future<void> Function(String id)? onDeleteRecording;
  final void Function(AudioRecordingMeta rec, int ms) onSeekTimestamp;
  final ValueChanged<AudioMarker> onEditLiveMarker;
  final void Function(AudioRecordingMeta rec, AudioMarker marker)
  onEditSavedMarker;
  final VoidCallback onTranscribe;

  const _AudioDetailsDrawer({
    required this.noteColors,
    required this.colorScheme,
    required this.recordings,
    required this.selected,
    required this.activeRecordingId,
    required this.isPlaying,
    required this.isRecording,
    required this.liveMarkers,
    required this.highlightedMarkerId,
    required this.isTranscribing,
    required this.onSelectRecording,
    required this.onPlayRecording,
    required this.onDeleteRecording,
    required this.onSeekTimestamp,
    required this.onEditLiveMarker,
    required this.onEditSavedMarker,
    required this.onTranscribe,
  });

  @override
  Widget build(BuildContext context) {
    final sortedSelectedMarkers = selected != null
        ? NoteAudioStore.sortMarkers(selected!.markers)
        : const <AudioMarker>[];

    return Container(
      key: const Key('audio-bar-drawer'),
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 280),
      decoration: notePanelDecoration(noteColors),
      padding: const EdgeInsets.all(kSpace3),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Аудиозаписи лекции',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: noteColors.textPrimary,
                    ),
                  ),
                ),
                if (selected != null)
                  TextButton.icon(
                    key: const Key('audio-bar-transcribe'),
                    onPressed: (isTranscribing || isRecording)
                        ? null
                        : onTranscribe,
                    style: TextButton.styleFrom(
                      foregroundColor: noteColors.accent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: kSpace2,
                        vertical: kSpace1,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: isTranscribing
                        ? SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: noteColors.accent,
                            ),
                          )
                        : PhosphorIcon(
                            PhosphorIconsLight.sparkle,
                            size: 14,
                            color: noteColors.accent,
                          ),
                    label: Text(
                      isTranscribing ? 'Распознавание…' : 'Транскрибировать',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
              ],
            ),
            if (isRecording && liveMarkers.isNotEmpty) ...[
              const SizedBox(height: kSpace2),
              Text(
                'Метки текущей записи (${liveMarkers.length})',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: noteColors.textSecondary,
                ),
              ),
              const SizedBox(height: kSpace1),
              Wrap(
                spacing: kSpace1,
                runSpacing: kSpace1,
                children: [
                  for (final marker in liveMarkers)
                    _MarkerPill(
                      key: Key('audio-live-marker-${marker.id}'),
                      editKey: Key('audio-live-marker-edit-${marker.id}'),
                      marker: marker,
                      highlighted: marker.id == highlightedMarkerId,
                      noteColors: noteColors,
                      onTap: () => onEditLiveMarker(marker),
                      onEdit: () => onEditLiveMarker(marker),
                    ),
                ],
              ),
            ],
            const SizedBox(height: kSpace2),
            if (recordings.isEmpty)
              Text(
                'Пока нет записей. Нажмите микрофон, чтобы записать лекцию.',
                key: const Key('audio-bar-empty'),
                style: TextStyle(fontSize: 12, color: noteColors.textSecondary),
              )
            else ...[
              for (final rec in recordings)
                Padding(
                  padding: const EdgeInsets.only(bottom: kSpace1),
                  child: InkWell(
                    key: Key('audio-recording-row-${rec.id}'),
                    borderRadius: BorderRadius.circular(kRadiusCard),
                    onTap: () => onSelectRecording(rec),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: kSpace2,
                        vertical: kSpace1 + 2,
                      ),
                      decoration: BoxDecoration(
                        color: selected?.id == rec.id
                            ? noteColors.accentSoft
                            : noteColors.surfaceSunken,
                        borderRadius: BorderRadius.circular(kRadiusCard),
                        border: Border.all(
                          color: selected?.id == rec.id
                              ? noteColors.accent
                              : noteColors.border,
                        ),
                      ),
                      child: Row(
                        children: [
                          InkWell(
                            borderRadius: BorderRadius.circular(kRadiusChip),
                            onTap: isRecording
                                ? null
                                : () => onPlayRecording(rec),
                            child: Padding(
                              padding: const EdgeInsets.all(kSpace1),
                              child: PhosphorIcon(
                                activeRecordingId == rec.id && isPlaying
                                    ? PhosphorIconsFill.pause
                                    : PhosphorIconsFill.play,
                                size: 14,
                                color: noteColors.accent,
                              ),
                            ),
                          ),
                          const SizedBox(width: kSpace1),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  rec.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: noteColors.textPrimary,
                                  ),
                                ),
                                Text(
                                  '${NoteAudioStore.formatTimestamp(rec.durationMs)} · '
                                  'Меток: ${rec.markers.length}'
                                  '${rec.transcript.isNotEmpty ? ' · Текст' : ''}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: noteColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (onDeleteRecording != null && !isRecording)
                            InkWell(
                              key: Key('audio-recording-delete-${rec.id}'),
                              borderRadius: BorderRadius.circular(kRadiusChip),
                              onTap: () =>
                                  unawaited(onDeleteRecording!(rec.id)),
                              child: Padding(
                                padding: const EdgeInsets.all(kSpace1),
                                child: PhosphorIcon(
                                  PhosphorIconsLight.trash,
                                  size: 14,
                                  color: noteColors.textTertiary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (selected != null) ...[
                const SizedBox(height: kSpace2),
                Text(
                  'Метки (${sortedSelectedMarkers.length})',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: noteColors.textSecondary,
                  ),
                ),
                const SizedBox(height: kSpace1),
                if (sortedSelectedMarkers.isEmpty)
                  Text(
                    'Меток пока нет — нажмите «+ Метка», чтобы отметить важный момент.',
                    style: TextStyle(
                      fontSize: 11,
                      color: noteColors.textTertiary,
                    ),
                  )
                else
                  Wrap(
                    spacing: kSpace1,
                    runSpacing: kSpace1,
                    children: [
                      for (final marker in sortedSelectedMarkers)
                        _MarkerPill(
                          key: Key('audio-marker-${marker.id}'),
                          editKey: Key('audio-drawer-marker-edit-${marker.id}'),
                          marker: marker,
                          highlighted: marker.id == highlightedMarkerId,
                          noteColors: noteColors,
                          onTap: isRecording
                              ? null
                              : () => onSeekTimestamp(
                                  selected!,
                                  marker.positionMs,
                                ),
                          onEdit: () => onEditSavedMarker(selected!, marker),
                        ),
                    ],
                  ),
              ],
              if (selected != null && selected!.transcript.isNotEmpty) ...[
                const SizedBox(height: kSpace2),
                Text(
                  'Транскрипция',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: noteColors.textSecondary,
                  ),
                ),
                const SizedBox(height: kSpace1),
                for (var i = 0; i < selected!.transcript.length; i++)
                  InkWell(
                    key: Key('audio-transcript-seg-$i'),
                    borderRadius: BorderRadius.circular(kRadiusCard),
                    onTap: isRecording
                        ? null
                        : () => onSeekTimestamp(
                            selected!,
                            selected!.transcript[i].startMs,
                          ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: kSpace1,
                        horizontal: kSpace1,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            NoteAudioStore.formatTimestamp(
                              selected!.transcript[i].startMs,
                            ),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: noteColors.accent,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          const SizedBox(width: kSpace2),
                          Expanded(
                            child: Text(
                              selected!.transcript[i].text,
                              style: TextStyle(
                                fontSize: 12,
                                height: kReadingUiLineHeight,
                                color: noteColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _AudioIconButton extends StatelessWidget {
  final PhosphorIconData icon;
  final Color color;
  final String tooltip;
  final VoidCallback? onTap;

  const _AudioIconButton({
    super.key,
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadiusChip),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(kSpace1 + 2),
          child: PhosphorIcon(icon, size: 16, color: color),
        ),
      ),
    );
  }
}

class _AddMarkerChipButton extends StatelessWidget {
  final bool enabled;
  final int markerCount;
  final NoteColors noteColors;
  final VoidCallback? onTap;

  const _AddMarkerChipButton({
    super.key,
    required this.enabled,
    required this.markerCount,
    required this.noteColors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final highlighted = enabled && markerCount > 0;
    return Tooltip(
      message: 'Поставить временную метку на текущем моменте',
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadiusChip),
        onTap: enabled ? onTap : null,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: kSpace2,
            vertical: kSpace1,
          ),
          decoration: BoxDecoration(
            color: highlighted
                ? noteColors.accentSoft
                : noteColors.surfaceSunken,
            borderRadius: BorderRadius.circular(kRadiusChip),
            border: Border.all(
              color: highlighted ? noteColors.accent : noteColors.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PhosphorIcon(
                PhosphorIconsFill.bookmarkSimple,
                size: 12,
                color: !enabled
                    ? noteColors.textTertiary
                    : (highlighted
                          ? noteColors.accent
                          : noteColors.textPrimary),
              ),
              const SizedBox(width: kSpace1),
              Text(
                '+ Метка',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: !enabled
                      ? noteColors.textTertiary
                      : (highlighted
                            ? noteColors.accent
                            : noteColors.textPrimary),
                ),
              ),
              if (markerCount > 0) ...[
                const SizedBox(width: kSpace1),
                Container(
                  key: const Key('audio-bar-marker-count'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: noteColors.accent,
                    borderRadius: BorderRadius.circular(kRadiusChip),
                  ),
                  child: Text(
                    '$markerCount',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: noteColors.surface,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AudioChipButton extends StatelessWidget {
  final String label;
  final bool enabled;
  final bool highlighted;
  final NoteColors noteColors;
  final VoidCallback? onTap;

  const _AudioChipButton({
    super.key,
    required this.label,
    required this.enabled,
    this.highlighted = false,
    required this.noteColors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(kRadiusChip),
      onTap: enabled ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: kSpace2,
          vertical: kSpace1,
        ),
        decoration: BoxDecoration(
          color: highlighted ? noteColors.accentSoft : noteColors.surfaceSunken,
          borderRadius: BorderRadius.circular(kRadiusChip),
          border: Border.all(
            color: highlighted ? noteColors.accent : noteColors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: !enabled
                ? noteColors.textTertiary
                : (highlighted ? noteColors.accent : noteColors.textPrimary),
          ),
        ),
      ),
    );
  }
}

class _MarkerPill extends StatelessWidget {
  final AudioMarker marker;
  final Key? editKey;
  final bool highlighted;
  final NoteColors noteColors;
  final VoidCallback? onTap;
  final VoidCallback? onEdit;

  const _MarkerPill({
    super.key,
    required this.marker,
    this.editKey,
    this.highlighted = false,
    required this.noteColors,
    required this.onTap,
    this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final ts = NoteAudioStore.formatTimestamp(marker.positionMs);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 220),
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadiusChip),
        onTap: onTap,
        onLongPress: onEdit,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: kSpace2,
            vertical: kSpace1,
          ),
          decoration: BoxDecoration(
            color: highlighted
                ? noteColors.accentSoft
                : noteColors.surfaceSunken,
            borderRadius: BorderRadius.circular(kRadiusChip),
            border: Border.all(
              color: highlighted ? noteColors.accent : noteColors.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PhosphorIcon(
                PhosphorIconsFill.bookmarkSimple,
                size: 11,
                color: noteColors.accent,
              ),
              const SizedBox(width: kSpace1),
              Text(
                ts,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: noteColors.accent,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (marker.label.trim().isNotEmpty) ...[
                const SizedBox(width: kSpace1),
                Flexible(
                  child: Text(
                    marker.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: highlighted
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: noteColors.textPrimary,
                    ),
                  ),
                ),
              ],
              if (onEdit != null) ...[
                const SizedBox(width: kSpace1),
                InkWell(
                  key: editKey,
                  borderRadius: BorderRadius.circular(kRadiusChip),
                  onTap: onEdit,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: PhosphorIcon(
                      PhosphorIconsLight.pencilSimple,
                      size: 11,
                      color: noteColors.textTertiary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _BarDivider extends StatelessWidget {
  final Color color;

  const _BarDivider({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(width: 1, height: 18, color: color);
  }
}
