import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:butterfly/api/open.dart';
import 'package:butterfly/services/ocr_service.dart';
import 'package:butterfly/services/scan_session.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Opens the multi-page Document Scanner dialog (SCANNER.md §5).
///
/// Returns the processed [ScannedPageResult] list when the user confirms
/// `Insert`, or `null` if cancelled.
Future<List<ScannedPageResult>?> showScanDialog(
  BuildContext context, {
  List<ScannedPageDraft>? initialPages,
  bool forceCameraUnavailable = false,
  Future<List<({Uint8List bytes, String? name})>> Function()? pickImageFiles,
}) {
  return showDialog<List<ScannedPageResult>>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => ScanDialog(
      initialPages: initialPages,
      forceCameraUnavailable: forceCameraUnavailable,
      pickImageFiles: pickImageFiles,
    ),
  );
}

/// Platform-specific OS camera permission guidance line (SCANNER.md §5.4).
String cameraPermissionGuidanceLine() {
  if (kIsWeb) {
    return 'Camera unavailable — allow camera access in browser site settings, '
        'or import image files instead.';
  }
  if (Platform.isWindows) {
    return 'Camera unavailable — open Settings → Privacy & security → Camera, '
        'or import image files instead.';
  }
  if (Platform.isMacOS) {
    return 'Camera unavailable — open System Settings → Privacy & Security → Camera, '
        'or import image files instead.';
  }
  if (Platform.isIOS) {
    return 'Camera unavailable — open Settings → Vulture Notes → Camera, '
        'or import image files instead.';
  }
  if (Platform.isAndroid) {
    return 'Camera unavailable — open Settings → Apps → Vulture Notes → '
        'Permissions → Camera, or import image files instead.';
  }
  return 'Camera unavailable — check system camera permissions, '
      'or import image files instead.';
}

enum _ScanStage { capture, review, recrop }

class ScanDialog extends StatefulWidget {
  final List<ScannedPageDraft>? initialPages;
  final bool forceCameraUnavailable;
  final Future<List<({Uint8List bytes, String? name})>> Function()?
  pickImageFiles;

  const ScanDialog({
    super.key,
    this.initialPages,
    this.forceCameraUnavailable = false,
    this.pickImageFiles,
  });

  @override
  State<ScanDialog> createState() => _ScanDialogState();
}

class _ScanDialogState extends State<ScanDialog> {
  final List<ScannedPageDraft> _pages = [];
  _ScanStage _stage = _ScanStage.capture;
  int? _recropPageIndex;
  ScanQuad _activeQuad = ScanQuad.defaultMargin;
  int _maxLongSide = kDefaultScanLongSide;
  int _nextPageId = 1;

  CameraController? _cameraController;
  List<CameraDescription> _cameras = const [];
  int _cameraIndex = 0;
  bool _cameraInitializing = false;
  bool _cameraUnavailable = false;
  bool _capturing = false;
  bool _ocrEnabled = true;
  bool _inserting = false;
  img.Image? _recropDecoded;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialPages;
    if (initial != null && initial.isNotEmpty) {
      _pages.addAll(initial);
      _nextPageId = initial.length + 1;
      _stage = _ScanStage.review;
      for (final page in _pages) {
        try {
          page.ensureProcessed();
        } catch (_) {}
      }
    }
    if (widget.forceCameraUnavailable) {
      _cameraUnavailable = true;
    } else if (_stage == _ScanStage.capture) {
      unawaited(_initCamera());
    }
  }

  @override
  void dispose() {
    _cameraController?.dispose();
    super.dispose();
  }

  Future<void> _initCamera() async {
    if (_cameraInitializing || _cameraController != null) return;
    setState(() {
      _cameraInitializing = true;
      _cameraUnavailable = false;
    });
    try {
      final cameras = await availableCameras();
      if (!mounted) return;
      if (cameras.isEmpty) {
        setState(() {
          _cameraInitializing = false;
          _cameraUnavailable = true;
        });
        return;
      }
      _cameras = cameras;
      // Prefer back camera on mobile/tablets.
      final backIdx = cameras.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
      );
      _cameraIndex = backIdx >= 0 ? backIdx : 0;
      await _activateCamera(cameras[_cameraIndex]);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _cameraInitializing = false;
        _cameraUnavailable = true;
      });
    }
  }

  Future<void> _activateCamera(CameraDescription description) async {
    final prev = _cameraController;
    _cameraController = null;
    await prev?.dispose();

    final controller = CameraController(
      description,
      ResolutionPreset.high,
      enableAudio: false,
    );
    try {
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _cameraController = controller;
        _cameraInitializing = false;
        _cameraUnavailable = false;
      });
    } catch (_) {
      await controller.dispose();
      if (!mounted) return;
      setState(() {
        _cameraController = null;
        _cameraInitializing = false;
        _cameraUnavailable = true;
      });
    }
  }

  Future<void> _captureFromCamera() async {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized || _capturing) {
      return;
    }
    setState(() => _capturing = true);
    try {
      final file = await controller.takePicture();
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      _addRawPage(bytes, quad: snapQuadAxes(_activeQuad));
    } catch (_) {
      // Ignore single capture failure; keep session intact.
    } finally {
      if (mounted) {
        setState(() => _capturing = false);
      }
    }
  }

  Future<void> _importFilesIntoSession() async {
    List<({Uint8List bytes, String? name})> files;
    if (widget.pickImageFiles != null) {
      files = await widget.pickImageFiles!();
    } else {
      final picked = await importFiles(
        context,
        types: [AssetFileType.image],
        multiple: true,
      );
      if (picked.isEmpty) return;
      files = [
        for (final item in picked)
          if (item.$1.isNotEmpty) (bytes: item.$1, name: item.$3),
      ];
    }

    if (!mounted || files.isEmpty) return;
    for (final file in files) {
      _addRawPage(
        file.bytes,
        sourceName: file.name,
        quad: ScanQuad.full,
        mode: ScanCleanMode.paper,
      );
    }
    setState(() {
      _stage = _ScanStage.review;
    });
  }

  void _addRawPage(
    Uint8List rawBytes, {
    String? sourceName,
    ScanQuad quad = ScanQuad.defaultMargin,
    ScanCleanMode mode = ScanCleanMode.paper,
  }) {
    final draft = ScannedPageDraft(
      id: 'scan-${_nextPageId++}',
      rawBytes: Uint8List.fromList(rawBytes),
      sourceName: sourceName,
      quad: quad,
      mode: mode,
      maxLongSide: _maxLongSide,
    );
    try {
      draft.ensureProcessed();
    } catch (_) {
      return;
    }
    setState(() {
      _pages.add(draft);
    });
  }

  void _deletePage(int index) {
    if (index < 0 || index >= _pages.length) return;
    setState(() {
      _pages.removeAt(index);
      if (_pages.isEmpty && _stage == _ScanStage.review) {
        _stage = _ScanStage.capture;
        if (!widget.forceCameraUnavailable && _cameraController == null) {
          unawaited(_initCamera());
        }
      }
    });
  }

  void _setPageMode(int index, ScanCleanMode mode) {
    final page = _pages[index];
    if (page.mode == mode) return;
    setState(() {
      page.mode = mode;
      page.invalidate();
      page.ensureProcessed();
    });
  }

  void _rotatePage90(int index) {
    final page = _pages[index];
    setState(() {
      page.quarterTurns = (page.quarterTurns + 1) % 4;
      page.quad = page.quad.rotated90Cw();
      page.invalidate();
      page.ensureProcessed();
    });
  }

  void _setResolutionCap(int longSide) {
    if (_maxLongSide == longSide) return;
    setState(() {
      _maxLongSide = longSide;
      for (final page in _pages) {
        page.maxLongSide = longSide;
        page.invalidate();
        page.ensureProcessed();
      }
    });
  }

  void _openRecrop(int index) {
    final page = _pages[index];
    final decoded = img.decodeImage(page.rawBytes);
    setState(() {
      _recropPageIndex = index;
      _activeQuad = page.quad;
      _recropDecoded = decoded == null ? null : img.bakeOrientation(decoded);
      _stage = _ScanStage.recrop;
    });
  }

  void _applyRecrop() {
    final idx = _recropPageIndex;
    if (idx != null && idx >= 0 && idx < _pages.length) {
      final page = _pages[idx];
      page.quad = snapQuadAxes(_activeQuad);
      page.invalidate();
      page.ensureProcessed();
    }
    setState(() {
      _recropPageIndex = null;
      _recropDecoded = null;
      _stage = _ScanStage.review;
    });
  }

  int get _totalBytes =>
      _pages.fold<int>(0, (sum, p) => sum + (p.cachedResult?.byteSize ?? 0));

  Future<void> _submitInsert() async {
    if (_inserting || _pages.isEmpty) return;
    setState(() => _inserting = true);
    try {
      final results = <ScannedPageResult>[];
      for (final page in _pages) {
        var processed = page.ensureProcessed();
        if (_ocrEnabled) {
          final recognized = await OcrService.instance.recognizeText(
            processed.encodedBytes,
            timeout: const Duration(seconds: 4),
          );
          if (recognized != null && recognized.isNotEmpty) {
            processed = processed.copyWithOcr(recognized);
          }
        }
        results.add(processed);
      }
      if (!mounted) return;
      Navigator.of(context).pop(results);
    } finally {
      if (mounted) {
        setState(() => _inserting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = NoteColors.of(context);
    final size = MediaQuery.sizeOf(context);
    final maxW = math.min(820.0, size.width - 24);
    final maxH = math.min(720.0, size.height - 24);

    return Dialog(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.border),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxW, maxHeight: maxH),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(colors),
            Divider(height: 1, thickness: 1, color: colors.border),
            Expanded(
              child: switch (_stage) {
                _ScanStage.capture => _buildCaptureStage(colors),
                _ScanStage.review => _buildReviewStage(colors),
                _ScanStage.recrop => _buildRecropStage(colors),
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(NoteColors colors) {
    final title = switch (_stage) {
      _ScanStage.capture => 'Scan document',
      _ScanStage.review =>
        'Review (${_pages.length} ${_pages.length == 1 ? 'page' : 'pages'})',
      _ScanStage.recrop => 'Adjust corners',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      child: Row(
        children: [
          PhosphorIcon(
            PhosphorIconsLight.scan,
            size: 18,
            color: colors.textSecondary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
          ),
          if (_stage == _ScanStage.review)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                formatScanBytes(_totalBytes),
                key: const Key('scan-total-size'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: colors.textSecondary,
                ),
              ),
            ),
          if (_stage == _ScanStage.capture && _cameras.length > 1)
            IconButton(
              tooltip: 'Switch camera',
              onPressed: () {
                _cameraIndex = (_cameraIndex + 1) % _cameras.length;
                unawaited(_activateCamera(_cameras[_cameraIndex]));
              },
              icon: PhosphorIcon(
                PhosphorIconsLight.cameraRotate,
                size: 18,
                color: colors.textSecondary,
              ),
            ),
          IconButton(
            key: const Key('scan-dialog-close'),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: () => Navigator.of(context).pop(),
            icon: PhosphorIcon(
              PhosphorIconsLight.x,
              size: 18,
              color: colors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCaptureStage(NoteColors colors) {
    final controller = _cameraController;
    final cameraReady = controller != null && controller.value.isInitialized;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _cameraUnavailable
              ? _buildCameraFallback(colors)
              : !cameraReady
              ? Center(
                  child: Text(
                    _cameraInitializing ? 'Opening camera…' : 'Camera ready',
                    style: TextStyle(fontSize: 13, color: colors.textSecondary),
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.all(12),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: _QuadOverlayEditor(
                      quad: _activeQuad,
                      accentColor: colors.accent,
                      onChanged: (q) => setState(() => _activeQuad = q),
                      onCornerReleased: (_) => setState(
                        () => _activeQuad = snapQuadAxes(_activeQuad),
                      ),
                      child: CameraPreview(controller),
                    ),
                  ),
                ),
        ),
        if (_pages.isNotEmpty) _buildThumbnailStrip(colors),
        Divider(height: 1, thickness: 1, color: colors.border),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              OutlinedButton.icon(
                key: const Key('scan-import-files-button'),
                onPressed: _importFilesIntoSession,
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textPrimary,
                  side: BorderSide(color: colors.border),
                ),
                icon: const PhosphorIcon(PhosphorIconsLight.image, size: 16),
                label: const Text('Import files'),
              ),
              const Spacer(),
              if (cameraReady)
                FilledButton.icon(
                  key: const Key('scan-shutter-button'),
                  onPressed: _capturing ? null : _captureFromCamera,
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.accent,
                    foregroundColor: colors.surface,
                    elevation: 0,
                  ),
                  icon: const PhosphorIcon(PhosphorIconsLight.camera, size: 18),
                  label: Text(_capturing ? 'Capturing…' : 'Capture'),
                ),
              if (_pages.isNotEmpty) ...[
                const SizedBox(width: 8),
                OutlinedButton(
                  key: const Key('scan-go-review-button'),
                  onPressed: () => setState(() => _stage = _ScanStage.review),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.textPrimary,
                    side: BorderSide(color: colors.border),
                  ),
                  child: Text('Done (${_pages.length})'),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCameraFallback(NoteColors colors) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PhosphorIcon(
              PhosphorIconsLight.cameraSlash,
              size: 36,
              color: colors.textSecondary,
            ),
            const SizedBox(height: 12),
            Text(
              cameraPermissionGuidanceLine(),
              key: const Key('scan-camera-fallback-text'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                height: 1.5,
                color: colors.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('scan-fallback-import-button'),
              onPressed: _importFilesIntoSession,
              style: FilledButton.styleFrom(
                backgroundColor: colors.accent,
                foregroundColor: colors.surface,
                elevation: 0,
              ),
              icon: const PhosphorIcon(
                PhosphorIconsLight.uploadSimple,
                size: 16,
              ),
              label: const Text('Import image files'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThumbnailStrip(NoteColors colors) {
    return Container(
      height: 76,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.surfaceSunken,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _pages.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final page = _pages[index];
          final bytes = page.cachedResult?.encodedBytes ?? page.rawBytes;
          return Stack(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  width: 52,
                  height: 60,
                  decoration: BoxDecoration(
                    border: Border.all(color: colors.border),
                  ),
                  child: Image.memory(bytes, fit: BoxFit.cover),
                ),
              ),
              Positioned(
                top: 2,
                right: 2,
                child: GestureDetector(
                  key: Key('scan-strip-delete-$index'),
                  onTap: () => _deletePage(index),
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      shape: BoxShape.circle,
                      border: Border.all(color: colors.border),
                    ),
                    child: PhosphorIcon(
                      PhosphorIconsLight.x,
                      size: 11,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildRecropStage(NoteColors colors) {
    final idx = _recropPageIndex;
    if (idx == null || idx < 0 || idx >= _pages.length) {
      return const SizedBox.shrink();
    }
    final page = _pages[idx];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: _QuadOverlayEditor(
                quad: _activeQuad,
                accentColor: colors.accent,
                onChanged: (q) => setState(() => _activeQuad = q),
                onCornerReleased: (cornerIndex) {
                  var updated = _activeQuad;
                  final decoded = _recropDecoded;
                  if (decoded != null) {
                    final snapped = snapCornerToGradient(
                      decoded,
                      updated.corners[cornerIndex],
                    );
                    updated = updated.withCorner(cornerIndex, snapped);
                  }
                  setState(() => _activeQuad = snapQuadAxes(updated));
                },
                child: Image.memory(page.rawBytes, fit: BoxFit.contain),
              ),
            ),
          ),
        ),
        Divider(height: 1, thickness: 1, color: colors.border),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              OutlinedButton(
                onPressed: () => setState(() {
                  _recropPageIndex = null;
                  _recropDecoded = null;
                  _stage = _ScanStage.review;
                }),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.border),
                ),
                child: const Text('Cancel'),
              ),
              const Spacer(),
              FilledButton(
                key: const Key('scan-recrop-apply'),
                onPressed: _applyRecrop,
                style: FilledButton.styleFrom(
                  backgroundColor: colors.accent,
                  foregroundColor: colors.surface,
                  elevation: 0,
                ),
                child: const Text('Apply crop'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildReviewStage(NoteColors colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _pages.isEmpty
              ? Center(
                  child: Text(
                    'No pages scanned yet.',
                    style: TextStyle(color: colors.textSecondary),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(14),
                  itemCount: _pages.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final page = _pages[index];
                    final result = page.ensureProcessed();
                    return Container(
                      key: Key('scan-review-row-$index'),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: colors.surfaceSunken,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: colors.border),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              width: 68,
                              height: 88,
                              decoration: BoxDecoration(
                                color: colors.surface,
                                border: Border.all(color: colors.border),
                              ),
                              child: Image.memory(
                                result.encodedBytes,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Page ${index + 1} · ${result.width}×${result.height} · ${formatScanBytes(result.byteSize)}',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: colors.textPrimary,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      key: Key('scan-delete-$index'),
                                      tooltip: 'Delete page',
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 28,
                                            height: 28,
                                          ),
                                      padding: EdgeInsets.zero,
                                      onPressed: () => _deletePage(index),
                                      icon: PhosphorIcon(
                                        PhosphorIconsLight.trash,
                                        size: 16,
                                        color: colors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    for (final mode in ScanCleanMode.values)
                                      _ModeChip(
                                        key: Key(
                                          'scan-mode-$index-${mode.wireName}',
                                        ),
                                        label: mode.wireName,
                                        selected: page.mode == mode,
                                        colors: colors,
                                        onTap: () => _setPageMode(index, mode),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: [
                                    OutlinedButton.icon(
                                      key: Key('scan-recrop-$index'),
                                      onPressed: () => _openRecrop(index),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: colors.textPrimary,
                                        side: BorderSide(color: colors.border),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 6,
                                        ),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      icon: const PhosphorIcon(
                                        PhosphorIconsLight.crop,
                                        size: 14,
                                      ),
                                      label: const Text(
                                        'Re-crop',
                                        style: TextStyle(fontSize: 12),
                                      ),
                                    ),
                                    OutlinedButton.icon(
                                      key: Key('scan-rotate-$index'),
                                      onPressed: () => _rotatePage90(index),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: colors.textPrimary,
                                        side: BorderSide(color: colors.border),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 6,
                                        ),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      icon: const PhosphorIcon(
                                        PhosphorIconsLight.arrowClockwise,
                                        size: 14,
                                      ),
                                      label: const Text(
                                        'Rotate 90°',
                                        style: TextStyle(fontSize: 12),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        Divider(height: 1, thickness: 1, color: colors.border),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton.icon(
                    key: const Key('scan-add-more-button'),
                    onPressed: () {
                      setState(() => _stage = _ScanStage.capture);
                      if (!widget.forceCameraUnavailable &&
                          _cameraController == null) {
                        unawaited(_initCamera());
                      }
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.textPrimary,
                      side: BorderSide(color: colors.border),
                    ),
                    icon: const PhosphorIcon(PhosphorIconsLight.plus, size: 15),
                    label: const Text('Add page'),
                  ),
                  const SizedBox(width: 8),
                  DropdownButton<int>(
                    key: const Key('scan-resolution-dropdown'),
                    value: _maxLongSide,
                    underline: const SizedBox.shrink(),
                    style: TextStyle(fontSize: 12, color: colors.textSecondary),
                    items: kScanLongSideOptions
                        .map(
                          (cap) => DropdownMenuItem<int>(
                            value: cap,
                            child: Text('${cap}px'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) _setResolutionCap(v);
                    },
                  ),
                  const SizedBox(width: 8),
                  _OcrToggleChip(
                    key: const Key('scan-ocr-toggle'),
                    enabled: _ocrEnabled,
                    colors: colors,
                    onTap: _inserting
                        ? null
                        : () => setState(() => _ocrEnabled = !_ocrEnabled),
                  ),
                ],
              ),
              FilledButton(
                key: const Key('scan-insert-button'),
                onPressed: (_pages.isEmpty || _inserting)
                    ? null
                    : _submitInsert,
                style: FilledButton.styleFrom(
                  backgroundColor: colors.accent,
                  foregroundColor: colors.surface,
                  elevation: 0,
                ),
                child: Text(_inserting ? 'Inserting…' : 'Insert'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _OcrToggleChip extends StatelessWidget {
  final bool enabled;
  final NoteColors colors;
  final VoidCallback? onTap;

  const _OcrToggleChip({
    super.key,
    required this.enabled,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(kRadiusChip),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: enabled ? colors.accentSoft : colors.surface,
          borderRadius: BorderRadius.circular(kRadiusChip),
          border: Border.all(color: enabled ? colors.accent : colors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PhosphorIcon(
              PhosphorIconsLight.textT,
              size: 14,
              color: enabled ? colors.accent : colors.textSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              enabled ? 'OCR: On' : 'OCR: Off',
              style: TextStyle(
                fontSize: 12,
                fontWeight: enabled ? FontWeight.w600 : FontWeight.w500,
                color: enabled ? colors.accent : colors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  final String label;
  final bool selected;
  final NoteColors colors;
  final VoidCallback onTap;

  const _ModeChip({
    super.key,
    required this.label,
    required this.selected,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(kRadiusChip),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? colors.accentSoft : colors.surface,
          borderRadius: BorderRadius.circular(kRadiusChip),
          border: Border.all(color: selected ? colors.accent : colors.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? colors.accent : colors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _QuadOverlayEditor extends StatelessWidget {
  final ScanQuad quad;
  final Color accentColor;
  final ValueChanged<ScanQuad> onChanged;
  final ValueChanged<int>? onCornerReleased;
  final Widget child;

  const _QuadOverlayEditor({
    required this.quad,
    required this.accentColor,
    required this.onChanged,
    this.onCornerReleased,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth.isFinite ? constraints.maxWidth : 320.0;
        final h = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : 420.0;
        final corners = quad.corners;

        return Stack(
          fit: StackFit.passthrough,
          children: [
            child,
            Positioned.fill(
              child: CustomPaint(
                painter: _QuadPainter(quad: quad, color: accentColor),
              ),
            ),
            for (var i = 0; i < corners.length; i++)
              Positioned(
                left: (corners[i].dx * w - 16).clamp(
                  0.0,
                  math.max(0.0, w - 32),
                ),
                top: (corners[i].dy * h - 16).clamp(0.0, math.max(0.0, h - 32)),
                child: GestureDetector(
                  key: Key('scan-quad-handle-$i'),
                  onPanUpdate: (details) {
                    if (w <= 0 || h <= 0) return;
                    final cur = corners[i];
                    final next = Offset(
                      (cur.dx + details.delta.dx / w).clamp(0.0, 1.0),
                      (cur.dy + details.delta.dy / h).clamp(0.0, 1.0),
                    );
                    onChanged(quad.withCorner(i, next));
                  },
                  onPanEnd: (_) => onCornerReleased?.call(i),
                  child: Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    child: Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: accentColor,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: NoteColors.of(context).surface,
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _QuadPainter extends CustomPainter {
  final ScanQuad quad;
  final Color color;

  const _QuadPainter({required this.quad, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final pts = quad.corners
        .map((p) => Offset(p.dx * size.width, p.dy * size.height))
        .toList();
    final path = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    canvas.drawPath(path, stroke);
  }

  @override
  bool shouldRepaint(covariant _QuadPainter oldDelegate) =>
      oldDelegate.quad != quad || oldDelegate.color != color;
}
