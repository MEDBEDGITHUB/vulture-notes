import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/helpers/rect.dart';
import 'package:butterfly/models/paper_settings.dart';
import 'package:butterfly/models/viewport.dart';
import 'package:butterfly/renderers/renderer.dart';
import 'package:butterfly/renderers/textures/texture.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly/views/navigator/constants.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_leap/material_leap.dart';

import 'cubits/transform.dart';
import 'selections/selection.dart';

export 'package:butterfly/helpers/rect.dart';
export 'package:butterfly/models/paper_settings.dart';
export 'package:butterfly/theme_design.dart';
export 'package:butterfly_api/butterfly_api.dart'
    show Area, AreaPreset, AreasCreated;

/// Pull-up overscroll distance (in logical pixels) before showing the
/// "pull up to add page" hint pill in paged mode.
const double kPullUpAddPageHintThreshold = 24.0;

/// Pull-up overscroll distance (in logical pixels) past the bottom edge of the
/// last A4 page required to auto-append the next page on release.
const double kPullUpAddPageTriggerThreshold = 96.0;

/// Computes how many logical pixels the bottom edge of [lastPageRect] has been
/// pulled above the bottom edge of the viewport.
double computePagedBottomOverscroll({
  required Rect lastPageRect,
  required CameraTransform transform,
  required Size viewportSize,
}) {
  final bottomLocal = transform.globalToLocal(
    Offset(lastPageRect.center.dx, lastPageRect.bottom),
  );
  return viewportSize.height - bottomLocal.dy;
}

/// Computes effective pull-up overscroll relative to [startOverscroll] so
/// zoomed-out views still require a deliberate upward drag past threshold.
double computeEffectivePullUpOverscroll({
  required double rawOverscroll,
  required double startOverscroll,
}) {
  if (rawOverscroll <= 0) return 0;
  if (startOverscroll > 0) {
    return math.max(0.0, rawOverscroll - startOverscroll);
  }
  return rawOverscroll;
}

/// Returns the 1-based index of the page area closest to the vertical center
/// of the viewport.
int computeCurrentPagedIndex({
  required List<Area> pagedAreas,
  required CameraTransform transform,
  required Size viewportSize,
}) {
  if (pagedAreas.isEmpty) return 1;
  final centerGlobalY = transform
      .localToGlobal(viewportSize.center(Offset.zero))
      .dy;
  var bestIndex = 0;
  var bestDistance = double.infinity;
  for (var i = 0; i < pagedAreas.length; i++) {
    final rect = pagedAreas[i].rect;
    if (centerGlobalY >= rect.top && centerGlobalY <= rect.bottom) {
      return i + 1;
    }
    final distance = (rect.center.dy - centerGlobalY).abs();
    if (distance < bestDistance) {
      bestDistance = distance;
      bestIndex = i;
    }
  }
  return bestIndex + 1;
}

/// Computes the target camera position (preserving current zoom) to smoothly
/// display [targetArea] centered horizontally with a clean top margin.
Offset computePagedTargetCameraPosition({
  required Area targetArea,
  required CameraTransform transform,
  required Size viewportSize,
  double topMarginLogical = 72.0,
}) {
  final scale = transform.size > 0 ? transform.size : 1.0;
  final rect = targetArea.rect;
  final targetX = viewportSize.width > 0
      ? rect.center.dx - (viewportSize.width / 2) / scale
      : rect.left;
  final targetY = rect.top - (topMarginLogical / scale);
  return Offset(targetX, targetY);
}

void _paintRenderer(
  Canvas canvas,
  Size size,
  NoteData document,
  DocumentPage page,
  DocumentInfo info,
  CameraTransform transform,
  ColorScheme? colorScheme,
  Renderer renderer, {
  bool foreground = false,
  bool combined = false,
}) {
  final transformed = renderer.transformCanvas(canvas);
  if (combined && renderer is PenRenderer) {
    renderer.buildCombined(canvas);
  } else {
    renderer.build(
      canvas,
      size,
      document,
      page,
      info,
      transform,
      colorScheme,
      foreground,
    );
  }
  if (transformed) canvas.restore();
}

Rect? _groupBounds(Iterable<PenRenderer> renderers) {
  Rect? bounds;
  for (final renderer in renderers) {
    final rect = renderer.expandedRect;
    final property = renderer.element.property;
    // Let the canvas determine the layer bounds when blur extends past them.
    if (rect.isEmpty ||
        property.paint.blur > 0 ||
        property.fillPaint.blur > 0) {
      return null;
    }
    bounds = bounds?.expandToInclude(rect) ?? rect;
  }
  return bounds;
}

void _paintRenderers(
  Canvas canvas,
  Size size,
  NoteData document,
  DocumentPage page,
  DocumentInfo info,
  CameraTransform transform,
  ColorScheme? colorScheme,
  Iterable<Renderer> renderers, {
  bool foreground = false,
}) {
  final rendererList = renderers is List<Renderer>
      ? renderers
      : renderers.toList();
  Map<String, List<PenRenderer>>? groups;
  for (final renderer in rendererList.whereType<PenRenderer>()) {
    final combineId = renderer.element.combineId;
    if (combineId != null) {
      (groups ??= {}).putIfAbsent(combineId, () => []).add(renderer);
    }
  }
  if (groups == null) {
    for (final renderer in rendererList) {
      _paintRenderer(
        canvas,
        size,
        document,
        page,
        info,
        transform,
        colorScheme,
        renderer,
        foreground: foreground,
      );
    }
    return;
  }
  final paintedGroups = <String>{};
  for (final renderer in rendererList) {
    final combineId = renderer is PenRenderer
        ? renderer.element.combineId
        : null;
    if (combineId == null) {
      _paintRenderer(
        canvas,
        size,
        document,
        page,
        info,
        transform,
        colorScheme,
        renderer,
        foreground: foreground,
      );
      continue;
    }
    if (!paintedGroups.add(combineId)) continue;
    final group = groups[combineId]!;
    if (group.length == 1 && !group.single.hasStrokeAndFill) {
      _paintRenderer(
        canvas,
        size,
        document,
        page,
        info,
        transform,
        colorScheme,
        group.first,
        foreground: foreground,
      );
      continue;
    }
    canvas.saveLayer(_groupBounds(group), Paint());
    for (final groupedRenderer in group) {
      _paintRenderer(
        canvas,
        size,
        document,
        page,
        info,
        transform,
        colorScheme,
        groupedRenderer,
        foreground: foreground,
        combined: true,
      );
    }
    canvas.restore();
  }
}

class ForegroundPainter extends CustomPainter {
  final ColorScheme colorScheme;
  final NoteData document;
  final DocumentPage page;
  final DocumentInfo info;
  final List<Renderer> renderers;
  final CameraTransform transform;
  final Selection? selection;
  final NavigatorPosition navigatorPosition;
  final NoteColors? noteColors;

  ForegroundPainter(
    this.renderers,
    this.document,
    this.page,
    this.info,
    this.colorScheme, [
    this.transform = const CameraTransform(),
    this.selection,
    this.navigatorPosition = .left,
    this.noteColors,
  ]);

  @override
  void paint(Canvas canvas, Size size) {
    final sel = selection;
    if (renderers.isEmpty && sel == null) return;
    transform.applyToCanvas(canvas);
    _paintRenderers(
      canvas,
      size,
      document,
      page,
      info,
      transform,
      colorScheme,
      renderers,
      foreground: true,
    );
    if (sel is ElementSelection) {
      _drawSelection(canvas, size, sel);
    }
  }

  void _drawSelection(Canvas canvas, Size size, ElementSelection selection) {
    final rect = selection.expandedRect;
    if (rect == null) return;
    // Don't allow drawing outside the bounds of the viewport.
    var viewport =
        Offset.zero & Size(size.width - kNavigationRailWidth, size.height);
    if (navigatorPosition == .left) {
      viewport = viewport.translate(kNavigationRailWidth, 0);
    }
    final bounds = transform.localToGlobalRect(viewport);
    final intersection = rect.intersect(bounds);
    if (intersection.isEmpty) return;
    final accent = noteColors?.accent ?? colorScheme.primary;
    final selectionRRect = RRect.fromRectAndRadius(
      intersection,
      Radius.circular(kRadiusCard / transform.size),
    );
    canvas.drawRRect(
      selectionRRect,
      Paint()
        ..style = PaintingStyle.fill
        ..color = accent.withValues(alpha: kSelectionTintOpacity),
    );
    canvas.drawRRect(
      selectionRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = accent
        ..strokeWidth = 2 / transform.size,
    );
  }

  @override
  bool shouldRepaint(ForegroundPainter oldDelegate) =>
      oldDelegate.renderers != renderers ||
      oldDelegate.transform != transform ||
      oldDelegate.selection != selection ||
      oldDelegate.colorScheme != colorScheme ||
      oldDelegate.noteColors != noteColors;
}

class ViewPainter extends CustomPainter {
  final NoteData document;
  final DocumentPage page;
  final DocumentInfo info;
  final Area? currentArea;
  final bool renderBackground, renderBaked, renderBakedLayers;
  final CameraViewport cameraViewport;
  final CameraTransform transform;
  final ColorScheme? colorScheme;
  final NoteColors? noteColors;
  final Set<String>? invisibleLayers;

  const ViewPainter(
    this.document,
    this.page,
    this.info, {
    super.repaint,
    this.currentArea,
    this.invisibleLayers,
    this.renderBackground = true,
    this.renderBaked = true,
    this.renderBakedLayers = true,
    required this.cameraViewport,
    this.colorScheme,
    this.noteColors,
    this.transform = const CameraTransform(),
  });

  void _drawCanvasDotGrid(Canvas canvas, Size size, NoteColors colors) {
    if (size.isEmpty) return;
    const spacing = kCanvasDotGridSpacing;
    final offsetX =
        ((-transform.position.dx * transform.size) % spacing + spacing) %
        spacing;
    final offsetY =
        ((-transform.position.dy * transform.size) % spacing + spacing) %
        spacing;
    final startX = offsetX == 0 ? spacing / 2 : offsetX;
    final startY = offsetY == 0 ? spacing / 2 : offsetY;
    final points = <Offset>[];
    for (double x = startX; x < size.width; x += spacing) {
      for (double y = startY; y < size.height; y += spacing) {
        points.add(Offset(x, y));
      }
    }
    if (points.isEmpty) return;
    final paint = Paint()
      ..color = colors.border.withValues(alpha: kCanvasDotGridOpacity)
      ..strokeWidth = kCanvasDotRadius * 2
      ..strokeCap = StrokeCap.round;
    canvas.drawPoints(ui.PointMode.points, points, paint);
  }

  void _drawPageSheet(
    Canvas canvas,
    Rect rect,
    NoteColors colors, {
    Color? borderOverride,
  }) {
    final scale = transform.size > 0 ? transform.size : 1.0;
    final radius = Radius.circular(kRadiusCard / scale);
    final rrect = RRect.fromRectAndRadius(rect, radius);
    // Single subtle shadow: 0 1px 2px rgba(38,34,30,.06) in light mode.
    final shadowPaint = Paint()
      ..color = colors.textPrimary.withValues(alpha: 0.06)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 1.0 / scale);
    canvas.drawRRect(rrect.shift(Offset(0, 1.0 / scale)), shadowPaint);
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.fill
        ..color = colors.surface,
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = borderOverride ?? colors.border
        ..strokeWidth = 1.0 / scale,
    );
  }

  void _drawPagedSheet(
    Canvas canvas,
    Size size,
    Rect rect, {
    required int pageNumber,
    required int totalPages,
    required PaperSettings paperSettings,
    Color? borderOverride,
  }) {
    final scale = transform.size > 0 ? transform.size : 1.0;
    final radius = Radius.circular(kRadiusCard / scale);
    final rrect = RRect.fromRectAndRadius(rect, radius);

    // Subtle soft shadow around each discrete A4 sheet.
    final shadows = noteColors != null
        ? notewisePillShadow(noteColors!)
        : [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.08),
              offset: const Offset(0, 4),
              blurRadius: 16,
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              offset: const Offset(0, 1),
              blurRadius: 3,
            ),
          ];
    for (final shadow in shadows) {
      final shadowPaint = Paint()
        ..color = shadow.color
        ..maskFilter = MaskFilter.blur(
          BlurStyle.normal,
          shadow.blurSigma / scale,
        );
      canvas.drawRRect(rrect.shift(shadow.offset / scale), shadowPaint);
    }

    // Base paper fill.
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.fill
        ..color = paperSettings.paperColor,
    );

    // Clip backgrounds (paperColor + PatternTexture grid/dots/ruled) cleanly
    // inside the rounded page sheet.
    canvas.save();
    canvas.clipRRect(rrect);
    if (cameraViewport.backgrounds.isNotEmpty) {
      for (final bg in cameraViewport.backgrounds) {
        bg.build(canvas, size, document, page, info, transform, colorScheme);
      }
    } else if (page.backgrounds.isNotEmpty) {
      for (final bg in page.backgrounds) {
        if (bg is TextureBackground) {
          drawSurfaceTextureOnCanvas(
            bg.texture,
            canvas,
            1,
            rect.topLeft,
            rect.size,
            rect.topLeft,
            true,
          );
        }
      }
    }
    canvas.restore();

    // 1 px hairline border around the page sheet.
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..color =
            borderOverride ??
            noteColors?.border ??
            colorScheme?.outlineVariant ??
            Colors.grey
        ..strokeWidth = 1.0 / scale,
    );

    // Subtle page index label (1 / N) just below the bottom-right margin.
    final labelColor =
        noteColors?.textTertiary ??
        noteColors?.textSecondary ??
        colorScheme?.onSurfaceVariant ??
        Colors.grey;
    final textPainter = TextPainter(
      text: TextSpan(
        text: '$pageNumber / $totalPages',
        style: TextStyle(
          color: labelColor,
          fontSize: 12.0 / scale,
          fontWeight: FontWeight.w500,
          height: 1.2,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final labelOffset = Offset(
      rect.right - textPainter.width - (kSpace1 / scale),
      rect.bottom + (kSpace2 / scale),
    );
    textPainter.paint(canvas, labelOffset);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final pagedAreas = PaperSettings.isPagedMode(page)
        ? PaperSettings.pagedAreasOf(page)
        : const <Area>[];
    final isPagedMode = pagedAreas.isNotEmpty;

    if (renderBackground) {
      canvas.drawColor(noteColors?.canvasBg ?? Colors.white, BlendMode.src);
      if (!isPagedMode && noteColors != null) {
        _drawCanvasDotGrid(canvas, size, noteColors!);
      }
    }
    canvas.save();
    transform.applyToCanvas(canvas);
    if (renderBackground) {
      if (isPagedMode) {
        final scale = transform.size > 0 ? transform.size : 1.0;
        final cullRect = transform
            .localToGlobalRect(Offset.zero & size)
            .inflate(64.0 / scale);
        final paperSettings = PaperSettings.fromPage(page);
        for (var i = 0; i < pagedAreas.length; i++) {
          final area = pagedAreas[i];
          final rect = area.rect;
          if (!rect.overlaps(cullRect)) continue;
          _drawPagedSheet(
            canvas,
            size,
            rect,
            pageNumber: i + 1,
            totalPages: pagedAreas.length,
            paperSettings: paperSettings,
            borderOverride: area.color?.toColor(),
          );
        }
      } else {
        for (final e in cameraViewport.backgrounds) {
          e.build(canvas, size, document, page, info, transform, colorScheme);
        }
      }
    }
    final belowLayerImage = cameraViewport.belowLayerImage;
    final bakedRect = cameraViewport.toRect();
    // Cached rasters need interpolation when rotated or rescaled on screen.
    final imagePaint = Paint()..filterQuality = FilterQuality.medium;
    if (renderBakedLayers && belowLayerImage != null) {
      canvas.drawImageRect(
        belowLayerImage,
        cameraViewport.toImageSourceRect(
          Size(
            belowLayerImage.width.toDouble(),
            belowLayerImage.height.toDouble(),
          ),
        ),
        bakedRect,
        imagePaint,
      );
    }
    final areaRect = isPagedMode ? null : currentArea?.rect;
    final areaSelectionWidth = 5 / transform.size;
    if (areaRect != null) {
      final visibleRect = transform.localToGlobalRect(Offset.zero & size);
      final currentAreaColor = currentArea?.color?.toColor();
      if (noteColors != null) {
        _drawPageSheet(
          canvas,
          areaRect,
          noteColors!,
          borderOverride: currentAreaColor,
        );
      } else {
        final paint = Paint()
          ..style = PaintingStyle.stroke
          ..color = currentAreaColor ?? colorScheme?.primary ?? Colors.green
          ..strokeWidth = areaSelectionWidth;
        canvas.drawRect(areaRect.inflate(areaSelectionWidth / 2), paint);
      }
      for (final area in page.areas) {
        if (area == currentArea || !area.rect.overlaps(visibleRect)) continue;
        if (areaRect.overlaps(area.rect)) continue;
        if (noteColors != null) {
          _drawPageSheet(
            canvas,
            area.rect,
            noteColors!,
            borderOverride: area.color?.toColor(),
          );
        } else {
          final areaPaint = Paint()
            ..style = PaintingStyle.stroke
            ..color =
                area.color?.toColor() ?? colorScheme?.secondary ?? Colors.grey
            ..strokeWidth = areaSelectionWidth;
          canvas.drawRect(area.rect.inflate(areaSelectionWidth / 2), areaPaint);
        }
      }
      if (noteColors != null) {
        final scale = transform.size > 0 ? transform.size : 1.0;
        canvas.clipRRect(
          RRect.fromRectAndRadius(
            areaRect,
            Radius.circular(kRadiusCard / scale),
          ),
        );
      } else {
        canvas.clipRect(areaRect);
      }
    }
    final image = cameraViewport.image;
    if (image != null &&
        renderBaked &&
        (cameraViewport.bakedElements.isNotEmpty ||
            cameraViewport.visibleUnbakedElements.isNotEmpty)) {
      // Draw our baked image, scaling it down with drawImageRect.
      try {
        canvas.drawImageRect(
          image,
          cameraViewport.toImageSourceRect(
            Size(image.width.toDouble(), image.height.toDouble()),
          ),
          bakedRect,
          imagePaint,
        );
      } catch (_) {}
    }
    final renderers = cameraViewport.visibleUnbakedElements.where((renderer) {
      final state = cameraViewport.rendererStates[renderer.id];
      return !(invisibleLayers?.contains(renderer.layer) ?? false) &&
          state != .hidden;
    });
    _paintRenderers(
      canvas,
      size,
      document,
      page,
      info,
      transform,
      colorScheme,
      renderers,
    );
    final aboveLayerImage = cameraViewport.aboveLayerImage;
    if (renderBakedLayers && aboveLayerImage != null) {
      canvas.drawImageRect(
        aboveLayerImage,
        cameraViewport.toImageSourceRect(
          Size(
            aboveLayerImage.width.toDouble(),
            aboveLayerImage.height.toDouble(),
          ),
        ),
        bakedRect,
        imagePaint,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(ViewPainter oldDelegate) {
    final shouldRepaint =
        !identical(document, oldDelegate.document) ||
        !identical(page, oldDelegate.page) ||
        !identical(info, oldDelegate.info) ||
        renderBackground != oldDelegate.renderBackground ||
        renderBaked != oldDelegate.renderBaked ||
        renderBakedLayers != oldDelegate.renderBakedLayers ||
        transform != oldDelegate.transform ||
        !identical(cameraViewport, oldDelegate.cameraViewport) ||
        (!identical(invisibleLayers, oldDelegate.invisibleLayers) &&
            !setEquals(invisibleLayers, oldDelegate.invisibleLayers)) ||
        !identical(currentArea, oldDelegate.currentArea) ||
        colorScheme != oldDelegate.colorScheme ||
        noteColors != oldDelegate.noteColors;
    return shouldRepaint;
  }
}
