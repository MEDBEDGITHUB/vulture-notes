part of '../renderer.dart';

/// Parses custom 3-vertex triangle coordinates from `element.extra['vertices']`
/// (stored as a list of three `[x, y]` numeric pairs). Returns `null` when
/// absent or invalid so legacy `.bfly` triangles fall back to the default
/// isosceles triangle derived from `rect`.
List<Offset>? parseShapeTriangleVertices(ShapeElement element) {
  final raw = element.extra['vertices'];
  if (raw is! List || raw.length != 3) return null;
  final result = <Offset>[];
  for (final item in raw) {
    if (item is! List || item.length < 2) return null;
    final x = item[0];
    final y = item[1];
    if (x is! num || y is! num) return null;
    final dx = x.toDouble();
    final dy = y.toDouble();
    if (!dx.isFinite || !dy.isFinite) return null;
    result.add(Offset(dx, dy));
  }
  return result;
}

/// Resolves the three vertices of a [TriangleShape] element, honoring custom
/// vertices in `element.extra['vertices']` when present.
({Offset tip, Offset left, Offset right}) shapeTrianglePoints(
  Rect rect,
  ShapeElement element,
) {
  final custom = parseShapeTriangleVertices(element);
  if (custom != null) {
    return (tip: custom[0], left: custom[1], right: custom[2]);
  }
  final flippedVertically = element.secondPosition.y < element.firstPosition.y;
  return flippedVertically
      ? (tip: rect.bottomCenter, left: rect.topLeft, right: rect.topRight)
      : (tip: rect.topCenter, left: rect.bottomLeft, right: rect.bottomRight);
}

({Offset tip, Offset left, Offset right}) _trianglePoints(
  Rect rect,
  ShapeElement element,
) => shapeTrianglePoints(rect, element);

class ShapeRenderer extends Renderer<ShapeElement> {
  final _strokePaint = ElementPaintRenderer();
  final _fillPaint = ElementPaintRenderer();

  @override
  Rect get rect {
    final custom = element.property.shape is TriangleShape
        ? parseShapeTriangleVertices(element)
        : null;
    if (custom != null) {
      var minX = custom.first.dx;
      var maxX = custom.first.dx;
      var minY = custom.first.dy;
      var maxY = custom.first.dy;
      for (final point in custom.skip(1)) {
        if (point.dx < minX) minX = point.dx;
        if (point.dx > maxX) maxX = point.dx;
        if (point.dy < minY) minY = point.dy;
        if (point.dy > maxY) maxY = point.dy;
      }
      return Rect.fromLTRB(minX, minY, maxX, maxY);
    }
    return Rect.fromPoints(
      element.firstPosition.toOffset(),
      element.secondPosition.toOffset(),
    );
  }

  ShapeRenderer(super.element, [super.layer]);

  ElementPaint get _shapeFillPaint => switch (element.property.shape) {
    CircleShape(:final fillPaint) => fillPaint,
    RectangleShape(:final fillPaint) => fillPaint,
    TriangleShape(:final fillPaint) => fillPaint,
    _ => const ElementPaint.solid(color: .transparent),
  };

  @override
  Future<void> setup(
    TransformCubit transformCubit,
    NoteData document,
    AssetService assetService,
    DocumentPage page,
  ) async {
    await Future.wait([
      _strokePaint.setup(element.property.paint, document, assetService),
      _fillPaint.setup(_shapeFillPaint, document, assetService),
    ]);
    await super.setup(transformCubit, document, assetService, page);
  }

  @override
  void dispose() {
    _strokePaint.dispose();
    _fillPaint.dispose();
    super.dispose();
  }

  @override
  bool onAssetUpdate(
    NoteData document,
    AssetService assetService,
    DocumentPage page,
    String path,
  ) => _strokePaint.uses(path) || _fillPaint.uses(path);

  @override
  Rect get expandedRect {
    final rect = this.rect;
    final expanded = rect.isEmpty
        ? rect.inflate(max(element.property.strokeWidth / 2, 1))
        : rect;
    return Renderer._expandedAabbFor(expanded, rotation * pi / 180, shear);
  }

  /// Creates a dotted path from the source path based on stroke style
  Path _createDashedPath(Path source, StrokeStyle strokeStyle) {
    if (strokeStyle == .solid) return source;

    final property = element.property;
    final strokeWidth = property.strokeWidth;
    final baseDashLength = strokeWidth; // Dotted: 1x stroke width
    final baseGapLength = strokeWidth * 2;
    final dashLength = baseDashLength * property.dashMultiplier;
    final gapLength = baseGapLength * property.gapMultiplier;

    final dashedPath = Path();
    for (final metric in source.computeMetrics()) {
      double distance = 0;
      bool draw = true;
      while (distance < metric.length) {
        final length = draw ? dashLength : gapLength;
        final end = (distance + length).clamp(0.0, metric.length);
        if (draw) {
          dashedPath.addPath(metric.extractPath(distance, end), Offset.zero);
        }
        distance = end;
        draw = !draw;
      }
    }
    return dashedPath;
  }

  /// Draws a path with the appropriate stroke style (solid, dashed, or dotted)
  void _drawStyledPath(Canvas canvas, Path path, Paint paint) {
    final strokeStyle = element.property.strokeStyle;
    if (strokeStyle == .solid) {
      canvas.drawPath(path, paint);
    } else {
      final dashedPath = _createDashedPath(path, strokeStyle);
      canvas.drawPath(dashedPath, paint);
    }
  }

  bool _isTapeElement() {
    if (element.property.shape is! RectangleShape) return false;
    return element.extra['vulture_tape'] is Map;
  }

  bool _isTapeRevealed() {
    final meta = element.extra['vulture_tape'];
    return meta is Map && meta['revealed'] == true;
  }

  void _buildTape(Canvas canvas, Rect drawRect, ColorScheme? colorScheme) {
    final rawColor = element.property.paint.previewColor;
    final baseColor = rawColor.a > 0
        ? rawColor.toColor()
        : (colorScheme?.primary ?? Colors.blue);
    final cornerRadius = Radius.circular(
      min(8.0, max(2.0, drawRect.shortestSide * 0.22)),
    );
    final rrect = RRect.fromRectAndRadius(drawRect, cornerRadius);
    final borderWidth = max(element.property.strokeWidth, 1.5);

    if (_isTapeRevealed()) {
      // Revealed: faint translucent tint + dashed border so ink/formulas
      // underneath remain completely legible.
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.fill
          ..color = baseColor.withValues(alpha: 0.12)
          ..isAntiAlias = true,
      );
      final borderPath = Path()..addRRect(rrect);
      final dashedPath = Path();
      const dashLength = 6.0;
      const gapLength = 4.0;
      for (final metric in borderPath.computeMetrics()) {
        double distance = 0;
        var draw = true;
        while (distance < metric.length) {
          final len = draw ? dashLength : gapLength;
          final end = (distance + len).clamp(0.0, metric.length);
          if (draw) {
            dashedPath.addPath(metric.extractPath(distance, end), Offset.zero);
          }
          distance = end;
          draw = !draw;
        }
      }
      canvas.drawPath(
        dashedPath,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = baseColor.withValues(alpha: 0.72)
          ..strokeWidth = borderWidth
          ..strokeCap = StrokeCap.round
          ..isAntiAlias = true,
      );
      return;
    }

    // Hidden: opaque accented cover strip with subtle diagonal stripe hatch
    // and crisp rounded border so formulas underneath are cleanly obscured.
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.fill
        ..color = baseColor.withValues(alpha: 1.0)
        ..isAntiAlias = true,
    );

    canvas.save();
    canvas.clipRRect(rrect);
    final hatchColor = (colorScheme?.onPrimary ?? Colors.white).withValues(
      alpha: 0.16,
    );
    final hatchPaint = Paint()
      ..style = PaintingStyle.stroke
      ..color = hatchColor
      ..strokeWidth = 3.0
      ..isAntiAlias = true;
    const step = 12.0;
    final span = drawRect.height;
    for (
      double x = drawRect.left - span;
      x <= drawRect.right + span;
      x += step
    ) {
      canvas.drawLine(
        Offset(x, drawRect.bottom),
        Offset(x + span, drawRect.top),
        hatchPaint,
      );
    }
    canvas.restore();

    final borderColor =
        Color.lerp(baseColor, colorScheme?.onSurface ?? Colors.black, 0.22) ??
        baseColor;
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = borderColor
        ..strokeWidth = borderWidth
        ..isAntiAlias = true,
    );
  }

  @override
  void build(
    Canvas canvas,
    Size size,
    NoteData document,
    DocumentPage page,
    DocumentInfo info,
    CameraTransform transform, [
    ColorScheme? colorScheme,
    bool foreground = false,
  ]) {
    final shape = element.property.shape;
    final strokeWidth = element.property.strokeWidth;
    final drawRect = rect.inflate(-strokeWidth / 2);
    if (_isTapeElement()) {
      _buildTape(canvas, drawRect, colorScheme);
      return;
    }
    final paint = _buildPaint();
    if (shape is RectangleShape) {
      // Percentage-based radius
      final topLeftCornerRadius = Radius.circular(
        shape.topLeftCornerRadius / 100 * drawRect.shortestSide,
      );
      final topRightCornerRadius = Radius.circular(
        shape.topRightCornerRadius / 100 * drawRect.shortestSide,
      );
      final bottomLeftCornerRadius = Radius.circular(
        shape.bottomLeftCornerRadius / 100 * drawRect.shortestSide,
      );
      final bottomRightCornerRadius = Radius.circular(
        shape.bottomRightCornerRadius / 100 * drawRect.shortestSide,
      );
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          drawRect,
          topLeft: topLeftCornerRadius,
          topRight: topRightCornerRadius,
          bottomLeft: bottomLeftCornerRadius,
          bottomRight: bottomRightCornerRadius,
        ),
        _buildPaint(paint: shape.fillPaint, style: .fill),
      );
      if (strokeWidth > 0) {
        final rrect = RRect.fromRectAndCorners(
          drawRect,
          topLeft: topLeftCornerRadius,
          topRight: topRightCornerRadius,
          bottomLeft: bottomLeftCornerRadius,
          bottomRight: bottomRightCornerRadius,
        );
        final path = Path()..addRRect(rrect);
        _drawStyledPath(canvas, path, paint);
      }
    } else if (shape is CircleShape) {
      canvas.drawOval(
        drawRect,
        _buildPaint(paint: shape.fillPaint, style: .fill),
      );
      if (strokeWidth > 0) {
        final path = Path()..addOval(drawRect);
        _drawStyledPath(canvas, path, paint);
      }
    } else if (shape is LineShape) {
      final path = Path()
        ..moveTo(element.firstPosition.x, element.firstPosition.y)
        ..lineTo(element.secondPosition.x, element.secondPosition.y);
      _drawStyledPath(canvas, path, paint);
    } else if (shape is TriangleShape) {
      final points = _trianglePoints(drawRect, element);
      final path = Path()
        ..moveTo(points.tip.dx, points.tip.dy)
        ..lineTo(points.right.dx, points.right.dy)
        ..lineTo(points.left.dx, points.left.dy)
        ..close();
      canvas.drawPath(path, _buildPaint(paint: shape.fillPaint, style: .fill));
      if (strokeWidth > 0) {
        _drawStyledPath(canvas, path, paint);
      }
    }
  }

  Paint _buildPaint({ElementPaint? paint, PaintingStyle? style}) {
    final renderer = paint == null ? _strokePaint : _fillPaint;
    final effectiveStyle = style ?? PaintingStyle.stroke;
    final bounds = effectiveStyle == .stroke ? expandedRect : rect;
    final result = renderer.build(
      paint ?? element.property.paint,
      bounds,
      style: effectiveStyle,
    );
    return result
      ..strokeWidth = element.property.strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
  }

  /// Returns SVG stroke-dasharray attribute value based on stroke style
  String? _getSvgDashArray() {
    final property = element.property;
    final strokeWidth = property.strokeWidth;
    final dashMultiplier = property.dashMultiplier;
    final gapMultiplier = property.gapMultiplier;
    return switch (property.strokeStyle) {
      .solid => null,
      .dotted =>
        '${strokeWidth * dashMultiplier},${strokeWidth * 2 * gapMultiplier}',
    };
  }

  @override
  void buildSvg(
    XmlDocument xml,
    NoteData document,
    DocumentPage page,
    Rect viewportRect,
  ) {
    if (!rect.overlaps(viewportRect)) return;
    final svg = xml.getElement('svg');
    if (svg == null) return;

    final shape = element.property.shape;
    final strokeWidth = element.property.strokeWidth;
    final drawRect = rect.inflate(-strokeWidth);
    final paintAttributes = {
      if (shape is LineShape)
        'fill': 'none'
      else
        ..._svgPaintAttributes(svg, 'fill', _shapeFillPaint, rect),
      ..._svgPaintAttributes(
        svg,
        'stroke',
        element.property.paint,
        expandedRect,
      ),
      'stroke-width': '${strokeWidth}px',
      'stroke-dasharray': ?_getSvgDashArray(),
    };

    if (shape is RectangleShape) {
      final topLeftRadius =
          shape.topLeftCornerRadius / 100 * drawRect.shortestSide;
      final topRightRadius =
          shape.topRightCornerRadius / 100 * drawRect.shortestSide;
      final bottomLeftRadius =
          shape.bottomLeftCornerRadius / 100 * drawRect.shortestSide;
      final bottomRightRadius =
          shape.bottomRightCornerRadius / 100 * drawRect.shortestSide;
      // Build d path with radius
      var d = 'M${drawRect.left + topLeftRadius} ${drawRect.top} ';
      // Top right corner
      d += 'L${drawRect.right - topRightRadius} ${drawRect.top} ';
      d += 'A$topRightRadius $topRightRadius 0 0 1 ';
      d += '${drawRect.right} ${drawRect.top + topRightRadius} ';
      // Bottom right corner
      d += 'L${drawRect.right} ${drawRect.bottom - bottomRightRadius} ';
      d += 'A$bottomRightRadius $bottomRightRadius 0 0 1 ';
      d += '${drawRect.right - bottomRightRadius} ${drawRect.bottom} ';
      // Bottom left corner
      d += 'L${drawRect.left + bottomLeftRadius} ${drawRect.bottom} ';
      d += 'A$bottomLeftRadius $bottomLeftRadius 0 0 1 ';
      d += '${drawRect.left} ${drawRect.bottom - bottomLeftRadius} ';
      // Top left corner
      d += 'L${drawRect.left} ${drawRect.top + topLeftRadius} ';
      d += 'A$topLeftRadius $topLeftRadius 0 0 1 ';
      d += '${drawRect.left + topLeftRadius} ${drawRect.top} ';
      d += 'Z';
      svg.createElement('path', attributes: {'d': d, ...paintAttributes});
    } else if (shape is CircleShape) {
      svg.createElement(
        'ellipse',
        attributes: {
          'cx': '${drawRect.center.dx}',
          'cy': '${drawRect.center.dy}',
          'rx': '${(drawRect.width / 2).abs()}',
          'ry': '${(drawRect.height / 2).abs()}',
          ...paintAttributes,
        },
      );
    } else if (shape is LineShape) {
      svg.createElement(
        'line',
        attributes: {
          'x1': '${element.firstPosition.x}px',
          'y1': '${element.firstPosition.y}px',
          'x2': '${element.secondPosition.x}px',
          'y2': '${element.secondPosition.y}px',
          ...paintAttributes,
        },
      );
    } else if (shape is TriangleShape) {
      final points = _trianglePoints(drawRect, element);
      final d =
          'M${points.tip.dx} ${points.tip.dy} '
          'L${points.right.dx} ${points.right.dy} '
          'L${points.left.dx} ${points.left.dy} Z';
      svg.createElement('path', attributes: {'d': d, ...paintAttributes});
    }
  }

  @override
  ShapeRenderer _transform({
    required Offset position,
    required double rotation,
    required double shear,
    double scaleX = 1,
    double scaleY = 1,
    double strokeWidthFactor = 1,
  }) {
    final rect = this.rect;
    final previous = rect.topLeft;
    final localFirst = element.firstPosition.toOffset() - previous;
    final localSecond = element.secondPosition.toOffset() - previous;

    final customVertices = element.property.shape is TriangleShape
        ? parseShapeTriangleVertices(element)
        : null;
    Map<String, dynamic>? updatedExtra;
    if (customVertices != null) {
      updatedExtra = Map<String, dynamic>.from(element.extra);
      updatedExtra['vertices'] = [
        for (final v in customVertices)
          [
            (v.dx - previous.dx) * scaleX + position.dx,
            (v.dy - previous.dy) * scaleY + position.dy,
          ],
      ];
    }

    return ShapeRenderer(
      element.copyWith(
        shear: shear,
        firstPosition: (localFirst.scale(scaleX, scaleY) + position).toPoint(),
        secondPosition: (localSecond.scale(scaleX, scaleY) + position)
            .toPoint(),
        rotation: rotation,
        property: element.property.copyWith(
          strokeWidth: element.property.strokeWidth * strokeWidthFactor,
        ),
        extra: updatedExtra ?? element.extra,
      ),
      layer,
    );
  }

  @override
  HitCalculator createHitCalculator() {
    return ShapeHitCalculator(element, rect, 0);
  }
}

class ShapeHitCalculator extends HitCalculator {
  final ShapeElement element;
  final Rect rect;
  final double rotation;

  ShapeHitCalculator(this.element, this.rect, this.rotation);

  bool get _isPointShape => rect.width == 0 && rect.height == 0;

  bool _hitEllipse(List<Offset> polygon, HitElementMode mode) {
    if (polygon.isEmpty || !isFinitePolygon(polygon)) return false;
    final rx = rect.width / 2, ry = rect.height / 2;
    if (rx == 0 || ry == 0) {
      final ends = [
        rect.topLeft,
        rect.bottomRight,
      ].map((point) => point.rotate(rect.center, rotation)).toList();
      return mode == .full
          ? ends.every((point) => isPointInPolygon(polygon, point))
          : isPolygonInPolygon(polygon, ends);
    }
    // Transform the query into unit-circle space. Segment distances give exact
    // ellipse intersections, including point clicks between tessellation steps.
    final points = polygon.map((point) {
      final local = point.rotate(rect.center, -rotation) - rect.center;
      return Offset(local.dx / rx, local.dy / ry);
    }).toList();
    var nearest = points.first.distanceSquared;
    for (var i = 0; i < points.length; i++) {
      final start = points[i], end = points[(i + 1) % points.length];
      final delta = end - start;
      final t = delta.distanceSquared == 0
          ? 0.0
          : (-(start.dx * delta.dx + start.dy * delta.dy) /
                    delta.distanceSquared)
                .clamp(0.0, 1.0);
      nearest = min(nearest, (start + delta * t).distanceSquared);
    }
    final containsCenter = isPointInPolygon(points, Offset.zero);
    final overlaps = containsCenter || nearest <= 1 + 1e-10;
    return switch (mode) {
      .full => containsCenter && nearest >= 1 - 1e-10,
      .touchEdges =>
        overlaps && !points.every((point) => point.distanceSquared < 1 - 1e-10),
      .touchAnywhere => overlaps,
      .none => false,
    };
  }

  @override
  bool hitPolygon(
    List<ui.Offset> polygon, {
    HitElementMode hitElementMode = .touchAnywhere,
  }) {
    if (hitElementMode == .none) return false;
    final center = rect.center;
    if (_isPointShape) return isPointInPolygon(polygon, center);
    switch (element.property.shape) {
      case LineShape():
        final firstPosition = element.firstPosition.toOffset().rotate(
          center,
          rotation,
        );
        final secondPosition = element.secondPosition.toOffset().rotate(
          center,
          rotation,
        );
        final linePoints = [firstPosition, secondPosition];
        final inside = isPolygonInPolygon(polygon, linePoints);
        return switch (hitElementMode) {
          .full =>
            inside &&
                isPointInPolygon(polygon, firstPosition) &&
                isPointInPolygon(polygon, secondPosition),
          .touchEdges || HitElementMode.touchAnywhere => inside,
          _ => false, // this shouldn't happen
        };
      case CircleShape():
        return _hitEllipse(polygon, hitElementMode);
      case RectangleShape():
        final topLeft = rect.topLeft.rotate(center, rotation);
        final topRight = rect.topRight.rotate(center, rotation);
        final bottomLeft = rect.bottomLeft.rotate(center, rotation);
        final bottomRight = rect.bottomRight.rotate(center, rotation);
        final rectPoints = [topLeft, topRight, bottomRight, bottomLeft];
        return hitShape(polygon, rectPoints, hitElementMode);
      case TriangleShape():
        final points = _trianglePoints(rect, element);
        final topCenter = points.tip.rotate(center, rotation);
        final bottomLeft = points.left.rotate(center, rotation);
        final bottomRight = points.right.rotate(center, rotation);
        final triPoints = [topCenter, bottomLeft, bottomRight];
        return hitShape(polygon, triPoints, hitElementMode);
    }
  }
}
