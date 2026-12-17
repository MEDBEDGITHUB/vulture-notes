import 'dart:async';
import 'dart:typed_data';

import 'package:butterfly/services/audio_service.dart';
import 'package:butterfly/services/audio_transcription.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Compact Notewise-style floating lecture audio bar.
///
/// Supports recording/pause/stop, playback/pause, `-15s`/`+15s` seek, speed
/// cycling (`1x / 1.5x / 2x`), manual timestamped markers (`+ Метка`),
/// expandable recordings picker with markers & transcript preview, and hybrid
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
  late AudioSessionController _controller;
  late bool _expanded;
  String? _selectedRecordingId;
  bool _isTranscribing = false;
  String? _statusMessage;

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
    if (_selectedRecordingId == null ||
        !widget.recordings.any((r) => r.id == _selectedRecordingId)) {
      _selectedRecordingId =
          _controller.activeRecordingId ??
          (widget.recordings.isNotEmpty ? widget.recordings.last.id : null);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final activeId = _controller.activeRecordingId;
    if (activeId != null &&
        widget.recordings.any((r) => r.id == activeId) &&
        _selectedRecordingId != activeId) {
      _selectedRecordingId = activeId;
    }
    setState(() {});
  }

  AudioRecordingMeta? get _selectedRecording {
    if (widget.recordings.isEmpty) return null;
    if (_selectedRecordingId != null) {
      for (final rec in widget.recordings) {
        if (rec.id == _selectedRecordingId) return rec;
      }
    }
    return widget.recordings.last;
  }

  Future<void> _handleStartRecording() async {
    setState(() => _statusMessage = null);
    final nextIndex = widget.recordings.length + 1;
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
    await _playSpecificRecording(rec, startPositionMs: 0);
  }

  Future<void> _playSpecificRecording(
    AudioRecordingMeta rec, {
    int startPositionMs = 0,
  }) async {
    if (_controller.isRecording) return;
    setState(() {
      _selectedRecordingId = rec.id;
      _statusMessage = null;
    });

    if (_controller.activeRecordingId == rec.id &&
        (_controller.isPlaying || _controller.isPlaybackPaused)) {
      await _controller.seekTo(startPositionMs);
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
      startPositionMs: startPositionMs,
      knownDurationMs: rec.durationMs,
    );
    if (!mounted) return;
    if (!ok && _controller.lastError != null) {
      setState(() => _statusMessage = _controller.lastError);
    }
  }

  Future<void> _handleAddMarker() async {
    if (_controller.isRecording) {
      _controller.addMarker();
      return;
    }
    final rec = _selectedRecording;
    if (rec == null) return;
    final posMs = _controller.activeRecordingId == rec.id
        ? _controller.positionMs
        : 0;
    final marker = AudioMarker(
      id: 'mk_${DateTime.now().toUtc().millisecondsSinceEpoch}_${rec.markers.length + 1}',
      positionMs: posMs,
      label: 'Метка ${NoteAudioStore.formatTimestamp(posMs)}',
    );
    final updated = rec.copyWith(
      markers: List<AudioMarker>.unmodifiable([...rec.markers, marker]),
    );
    await widget.onSaveRecording(updated, null);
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
    final selected = _selectedRecording;
    final isRecording = _controller.isRecording;
    final isPlaying = _controller.isPlaying;
    final hasRecordings = widget.recordings.isNotEmpty;

    final elapsedText = NoteAudioStore.formatTimestamp(_controller.positionMs);
    final totalDurationMs = isRecording
        ? 0
        : (_controller.durationMs > 0
              ? _controller.durationMs
              : (selected?.durationMs ?? 0));
    final timerText = totalDurationMs > 0 && !isRecording
        ? '$elapsedText / ${NoteAudioStore.formatTimestamp(totalDurationMs)}'
        : elapsedText;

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
                        _AudioChipButton(
                          key: const Key('audio-bar-add-marker'),
                          label: '+ Метка',
                          enabled: isRecording || hasRecordings,
                          noteColors: noteColors,
                          onTap: () => unawaited(_handleAddMarker()),
                        ),
                        const SizedBox(width: kSpace1),
                        _AudioChipButton(
                          key: const Key('audio-bar-recordings-toggle'),
                          label: 'Записи (${widget.recordings.length})',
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
              recordings: widget.recordings,
              selected: selected,
              activeRecordingId: _controller.activeRecordingId,
              isPlaying: isPlaying,
              isRecording: isRecording,
              liveMarkers: _controller.liveMarkers,
              isTranscribing: _isTranscribing,
              onSelectRecording: (rec) {
                setState(() => _selectedRecordingId = rec.id);
              },
              onPlayRecording: (rec) => unawaited(_playSpecificRecording(rec)),
              onDeleteRecording: widget.onDeleteRecording == null
                  ? null
                  : (id) async {
                      if (_controller.activeRecordingId == id) {
                        await _controller.stopPlayback();
                      }
                      await widget.onDeleteRecording!(id);
                    },
              onSeekTimestamp: (rec, ms) =>
                  unawaited(_playSpecificRecording(rec, startPositionMs: ms)),
              onTranscribe: _handleTranscribe,
            ),
          ],
        ],
      ),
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
  final bool isTranscribing;
  final ValueChanged<AudioRecordingMeta> onSelectRecording;
  final ValueChanged<AudioRecordingMeta> onPlayRecording;
  final Future<void> Function(String id)? onDeleteRecording;
  final void Function(AudioRecordingMeta rec, int ms) onSeekTimestamp;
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
    required this.isTranscribing,
    required this.onSelectRecording,
    required this.onPlayRecording,
    required this.onDeleteRecording,
    required this.onSeekTimestamp,
    required this.onTranscribe,
  });

  @override
  Widget build(BuildContext context) {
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
              Wrap(
                spacing: kSpace1,
                runSpacing: kSpace1,
                children: [
                  for (final marker in liveMarkers)
                    _MarkerPill(
                      label:
                          '${NoteAudioStore.formatTimestamp(marker.positionMs)} · ${marker.label}',
                      noteColors: noteColors,
                      onTap: null,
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
              if (selected != null && selected!.markers.isNotEmpty) ...[
                const SizedBox(height: kSpace2),
                Text(
                  'Метки',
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
                    for (final marker in selected!.markers)
                      _MarkerPill(
                        key: Key('audio-marker-${marker.id}'),
                        label:
                            '${NoteAudioStore.formatTimestamp(marker.positionMs)} · ${marker.label}',
                        noteColors: noteColors,
                        onTap: isRecording
                            ? null
                            : () =>
                                  onSeekTimestamp(selected!, marker.positionMs),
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
  final String label;
  final NoteColors noteColors;
  final VoidCallback? onTap;

  const _MarkerPill({
    super.key,
    required this.label,
    required this.noteColors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(kRadiusChip),
      onTap: onTap,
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
          label,
          style: TextStyle(fontSize: 11, color: noteColors.textPrimary),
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
