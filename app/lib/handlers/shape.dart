part of 'handler.dart';

/// Generous screen-space hit radius (logical pixels) for grabbing shape and
/// polygon vertex handles with finger or stylus on high-DPI tablets.
const double kVertexHandleHitRadiusScreen = 26.0;

Offset snapLineEndPosition(Offset start, Offset end) {
  final delta = end - start;
  final length = delta.distance;
  if (length == 0) return end;

  final direction = (delta.direction / (pi / 4)).round() % 8;
  final diagonal = length / sqrt2;
  final snappedDelta = switch (direction) {
    0 => Offset(length, 0),
    1 => Offset(diagonal, diagonal),
    2 => Offset(0, length),
    3 => Offset(-diagonal, diagonal),
    4 => Offset(-length, 0),
    5 => Offset(-diagonal, -diagonal),
    6 => Offset(0, -length),
    7 => Offset(diagonal, -diagonal),
    _ => Offset(length, 0),
  };
  return start + snappedDelta;
}

Offset _transformElementPoint(
  Offset point,
  Offset center,
  double radians,
  double shear,
) {
  if (radians == 0 && shear == 0) return point;
  final local = point - center;
  final sheared = Offset(local.dx + local.dy * shear, local.dy);
  return center + sheared.rotate(Offset.zero, radians);
}

/// Returns `true` when [element] supports direct per-vertex handle editing.
/// Study Tape rectangles (`isTapeElement`) are explicitly excluded.
bool isVertexEditableElement(PadElement element) {
  if (element is ShapeElement) {
    return !isTapeElement(element);
  }
  if (element is PolygonElement) {
    return element.points.isNotEmpty;
  }
  return false;
}

/// Returns `true` when [points] form a closed polygon where the closing last
/// point coincides with the first point.
bool isClosedPolygonPoints(List<PolygonPoint> points) {
  if (points.length <= 2) return false;
  return (points.first.toPoint().toOffset() - points.last.toPoint().toOffset())
          .distance <
      1.0;
}

/// Returns the editable vertex positions of [element] in document coordinates:
/// - [LineShape]: 2 endpoints (`firstPosition`, `secondPosition`)
/// - [RectangleShape] / [CircleShape]: 4 bounding-box corners
/// - [TriangleShape]: 3 triangle vertices (custom `extra['vertices']` or default)
List<Offset> shapeVertexPositions(ShapeElement element) {
  final customTriangle = element.property.shape is TriangleShape
      ? parseShapeTriangleVertices(element)
      : null;
  final Rect rect;
  if (customTriangle != null) {
    var minX = customTriangle.first.dx;
    var maxX = customTriangle.first.dx;
    var minY = customTriangle.first.dy;
    var maxY = customTriangle.first.dy;
    for (final v in customTriangle.skip(1)) {
      if (v.dx < minX) minX = v.dx;
      if (v.dx > maxX) maxX = v.dx;
      if (v.dy < minY) minY = v.dy;
      if (v.dy > maxY) maxY = v.dy;
    }
    rect = Rect.fromLTRB(minX, minY, maxX, maxY);
  } else {
    rect = Rect.fromPoints(
      element.firstPosition.toOffset(),
      element.secondPosition.toOffset(),
    );
  }

  final rad = element.rotation * pi / 180;
  final shear = element.shear;
  final center = rect.center;
  Offset toGlobal(Offset point) =>
      _transformElementPoint(point, center, rad, shear);

  return switch (element.property.shape) {
    LineShape() => [
      toGlobal(element.firstPosition.toOffset()),
      toGlobal(element.secondPosition.toOffset()),
    ],
    RectangleShape() || CircleShape() => [
      toGlobal(rect.topLeft),
      toGlobal(rect.topRight),
      toGlobal(rect.bottomRight),
      toGlobal(rect.bottomLeft),
    ],
    TriangleShape() => () {
      final pts = shapeTrianglePoints(rect, element);
      return [toGlobal(pts.tip), toGlobal(pts.left), toGlobal(pts.right)];
    }(),
  };
}

/// Returns the center handle position for [CircleShape], or `null` for other
/// shapes.
Offset? shapeCenterHandlePosition(ShapeElement element) {
  if (element.property.shape is! CircleShape) return null;
  return Rect.fromPoints(
    element.firstPosition.toOffset(),
    element.secondPosition.toOffset(),
  ).center;
}

/// Returns the editable vertex positions of a [PolygonElement] in document
/// coordinates, omitting the duplicate closing point when the polygon is closed.
List<Offset> polygonVertexPositions(PolygonElement element) {
  final points = element.points;
  if (points.isEmpty) return const [];
  final rect = calculatePolygonRect(points);
  final rad = element.rotation * pi / 180;
  final shear = element.shear;
  final center = rect.center;
  final count = isClosedPolygonPoints(points)
      ? points.length - 1
      : points.length;
  return [
    for (var i = 0; i < count; i++)
      _transformElementPoint(
        Offset(points[i].x, points[i].y),
        center,
        rad,
        shear,
      ),
  ];
}

/// Returns all editable vertex positions for any supported [PadElement].
List<Offset> elementVertexPositions(PadElement element) {
  if (element is ShapeElement && !isTapeElement(element)) {
    return shapeVertexPositions(element);
  }
  if (element is PolygonElement) {
    return polygonVertexPositions(element);
  }
  return const [];
}

/// Finds the index of the closest vertex in [vertices] within a screen-space
/// radius of [hitRadiusScreen] logical pixels at camera zoom [scale].
int? hitTestVertexIndex(
  List<Offset> vertices,
  Offset globalPos,
  double scale, {
  double hitRadiusScreen = kVertexHandleHitRadiusScreen,
}) {
  if (vertices.isEmpty) return null;
  final effectiveScale = scale > 0 ? scale : 1.0;
  final hitRadius = hitRadiusScreen / effectiveScale;
  final hitRadiusSquared = hitRadius * hitRadius;
  int? closestIndex;
  var closestDistSq = double.infinity;
  for (var i = 0; i < vertices.length; i++) {
    final distSq = (vertices[i] - globalPos).distanceSquared;
    if (distSq <= hitRadiusSquared && distSq < closestDistSq) {
      closestDistSq = distSq;
      closestIndex = i;
    }
  }
  return closestIndex;
}

/// Bakes any non-zero `rotation` or `shear` of [element] into its point
/// coordinates (including Bezier handles) so direct vertex edits stay exact.
PolygonElement bakePolygonTransform(PolygonElement element) {
  if (element.rotation == 0 && element.shear == 0) return element;
  final points = element.points;
  if (points.isEmpty) {
    return element.copyWith(rotation: 0, shear: 0);
  }
  final rect = calculatePolygonRect(points);
  final rad = element.rotation * pi / 180;
  final shear = element.shear;
  final center = rect.center;
  Offset bake(Offset pt) => _transformElementPoint(pt, center, rad, shear);

  final bakedPoints = points.map((p) {
    final pos = bake(Offset(p.x, p.y));
    final hIn = p.handleIn != null
        ? bake(Offset(p.handleIn!.x, p.handleIn!.y))
        : null;
    final hOut = p.handleOut != null
        ? bake(Offset(p.handleOut!.x, p.handleOut!.y))
        : null;
    return p.copyWith(
      x: pos.dx,
      y: pos.dy,
      handleIn: hIn != null ? SimplePoint(hIn.dx, hIn.dy) : null,
      handleOut: hOut != null ? SimplePoint(hOut.dx, hOut.dy) : null,
    );
  }).toList();

  return element.copyWith(points: bakedPoints, rotation: 0, shear: 0);
}

/// Translates [startShape] by [delta] in document coordinates.
ShapeElement translateShapeElement(ShapeElement startShape, Offset delta) {
  final customVertices = startShape.property.shape is TriangleShape
      ? parseShapeTriangleVertices(startShape)
      : null;
  Map<String, dynamic>? updatedExtra;
  if (customVertices != null) {
    updatedExtra = Map<String, dynamic>.from(startShape.extra);
    updatedExtra['vertices'] = [
      for (final v in customVertices) [v.dx + delta.dx, v.dy + delta.dy],
    ];
  }
  return startShape.copyWith(
    firstPosition: (startShape.firstPosition.toOffset() + delta).toPoint(),
    secondPosition: (startShape.secondPosition.toOffset() + delta).toPoint(),
    extra: updatedExtra ?? startShape.extra,
  );
}

/// Returns a copy of [startElement] with vertex [vertexIndex] moved to
/// [globalPos] in document coordinates.
PadElement updateElementVertex(
  PadElement startElement,
  int vertexIndex,
  Offset globalPos, {
  bool constrainLine = false,
}) {
  if (startElement is PolygonElement) {
    final baked = bakePolygonTransform(startElement);
    final points = List<PolygonPoint>.from(baked.points);
    if (vertexIndex < 0 || vertexIndex >= points.length) return startElement;
    final closed = isClosedPolygonPoints(points);
    final oldPoint = points[vertexIndex];
    final diff = globalPos - Offset(oldPoint.x, oldPoint.y);

    PolygonPoint movePoint(PolygonPoint p) => p.copyWith(
      x: globalPos.dx,
      y: globalPos.dy,
      handleIn: p.handleIn != null
          ? SimplePoint(p.handleIn!.x + diff.dx, p.handleIn!.y + diff.dy)
          : null,
      handleOut: p.handleOut != null
          ? SimplePoint(p.handleOut!.x + diff.dx, p.handleOut!.y + diff.dy)
          : null,
    );

    points[vertexIndex] = movePoint(oldPoint);
    if (closed) {
      if (vertexIndex == 0) {
        points[points.length - 1] = movePoint(points.last);
      } else if (vertexIndex == points.length - 1) {
        points[0] = movePoint(points.first);
      }
    }
    return baked.copyWith(points: points);
  }

  if (startElement is! ShapeElement) return startElement;
  switch (startElement.property.shape) {
    case LineShape():
      final vertices = shapeVertexPositions(startElement);
      if (vertexIndex < 0 || vertexIndex >= vertices.length) {
        return startElement;
      }
      final otherIndex = vertexIndex == 0 ? 1 : 0;
      final other = vertices[otherIndex];
      final target = constrainLine
          ? snapLineEndPosition(other, globalPos)
          : globalPos;
      final first = vertexIndex == 0 ? target : other;
      final second = vertexIndex == 1 ? target : other;
      return startElement.copyWith(
        firstPosition: first.toPoint(),
        secondPosition: second.toPoint(),
        rotation: 0,
        shear: 0,
      );
    case RectangleShape() || CircleShape():
      final startRect = Rect.fromPoints(
        startElement.firstPosition.toOffset(),
        startElement.secondPosition.toOffset(),
      );
      final rad = startElement.rotation * pi / 180;
      final anchorLocal = switch (vertexIndex) {
        0 => startRect.bottomRight,
        1 => startRect.bottomLeft,
        2 => startRect.topLeft,
        _ => startRect.topRight,
      };
      if (rad == 0) {
        final normalized = Rect.fromPoints(globalPos, anchorLocal);
        return startElement.copyWith(
          firstPosition: normalized.topLeft.toPoint(),
          secondPosition: normalized.bottomRight.toPoint(),
        );
      }
      // Keep the opposite corner rock-solid in world coordinates even when
      // the rectangle/circle is rotated or flipped across its anchor.
      final anchorWorld = anchorLocal.rotate(startRect.center, rad);
      final draggedLocal =
          anchorLocal + (globalPos - anchorWorld).rotate(Offset.zero, -rad);
      final rawRect = Rect.fromPoints(draggedLocal, anchorLocal);
      final anchorAfterRotation = anchorLocal.rotate(rawRect.center, rad);
      final finalRect = rawRect.shift(anchorWorld - anchorAfterRotation);
      return startElement.copyWith(
        firstPosition: finalRect.topLeft.toPoint(),
        secondPosition: finalRect.bottomRight.toPoint(),
      );
    case TriangleShape():
      final vertices = List<Offset>.from(shapeVertexPositions(startElement));
      if (vertexIndex < 0 || vertexIndex >= vertices.length) {
        return startElement;
      }
      vertices[vertexIndex] = globalPos;
      var minX = vertices.first.dx;
      var maxX = vertices.first.dx;
      var minY = vertices.first.dy;
      var maxY = vertices.first.dy;
      for (final v in vertices.skip(1)) {
        if (v.dx < minX) minX = v.dx;
        if (v.dx > maxX) maxX = v.dx;
        if (v.dy < minY) minY = v.dy;
        if (v.dy > maxY) maxY = v.dy;
      }
      final nextExtra = Map<String, dynamic>.from(startElement.extra);
      nextExtra['vertices'] = [
        for (final v in vertices) [v.dx, v.dy],
      ];
      return startElement.copyWith(
        firstPosition: Point<double>(minX, minY),
        secondPosition: Point<double>(maxX, maxY),
        rotation: 0,
        shear: 0,
        extra: nextExtra,
      );
  }
}

/// Draws crisp, scale-invariant circular vertex handles in world coordinates
/// using the active theme's `ColorScheme.primary` + `ColorScheme.surface` ring.
class VertexHandlesForegroundRenderer extends Renderer<PadElement> {
  final int? activeVertexIndex;
  final bool showCenterHandle;
  final bool activeCenterHandle;

  VertexHandlesForegroundRenderer(
    super.element, {
    this.activeVertexIndex,
    this.showCenterHandle = false,
    this.activeCenterHandle = false,
  });

  // Vertex positions are already transformed into world coordinates, so
  // prevent ForegroundPainter from double-applying element rotation/shear.
  @override
  double get rotation => 0.0;

  @override
  double get shear => 0.0;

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
    final resolvedNoteColors = colorScheme?.brightness == Brightness.dark
        ? NoteColors.dark
        : NoteColors.light;
    final primary = colorScheme?.primary ?? resolvedNoteColors.accent;
    final surface = colorScheme?.surface ?? resolvedNoteColors.surface;
    final scale = transform.size > 0 ? transform.size : 1.0;

    final baseRadius = 8.0 / scale;
    final activeRadius = 10.0 / scale;
    final haloRadius = 16.0 / scale;
    final strokeWidth = 2.5 / scale;
    final outerHaloStroke = 1.5 / scale;

    final surfaceFill = Paint()
      ..color = surface
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final primaryFill = Paint()
      ..color = primary
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final primaryBorder = Paint()
      ..color = primary
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..isAntiAlias = true;
    final surfaceRing = Paint()
      ..color = surface
      ..style = PaintingStyle.stroke
      ..strokeWidth = outerHaloStroke
      ..isAntiAlias = true;
    final activeHalo = Paint()
      ..color = primary.withValues(alpha: 0.22)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final vertices = elementVertexPositions(element);
    for (var i = 0; i < vertices.length; i++) {
      final vertex = vertices[i];
      final isActive = activeVertexIndex == i;
      if (isActive) {
        canvas.drawCircle(vertex, haloRadius, activeHalo);
        canvas.drawCircle(vertex, activeRadius, primaryFill);
        canvas.drawCircle(vertex, activeRadius, surfaceRing);
      } else {
        canvas.drawCircle(
          vertex,
          baseRadius + outerHaloStroke * 0.75,
          surfaceRing,
        );
        canvas.drawCircle(vertex, baseRadius, surfaceFill);
        canvas.drawCircle(vertex, baseRadius, primaryBorder);
      }
    }

    if (showCenterHandle && element is ShapeElement) {
      final center = shapeCenterHandlePosition(element as ShapeElement);
      if (center != null) {
        final centerRadius = (activeCenterHandle ? 8.5 : 6.5) / scale;
        if (activeCenterHandle) {
          canvas.drawCircle(center, haloRadius, activeHalo);
        }
        canvas.drawCircle(center, centerRadius, surfaceFill);
        canvas.drawCircle(center, centerRadius, primaryBorder);
        canvas.drawCircle(center, centerRadius * 0.42, primaryFill);
      }
    }
  }
}

class ShapeHandler extends PastingHandler<ShapeTool> with ColoredHandler {
  static const double _vertexHitRadiusScreen = kVertexHandleHitRadiusScreen;
  static const double _shapeTapHitRadiusScreen = 22.0;

  PadElement? _selectedElement;
  PadElement? _dragStartElement;
  PadElement? _previewElement;
  int? _activeVertexIndex;
  bool _draggingCenter = false;
  Offset? _centerDragStartGlobal;
  String? _pendingCreatedId;

  ShapeHandler(super.data);

  @visibleForTesting
  ShapeElement? get selectedShape => _selectedElement is ShapeElement
      ? _selectedElement as ShapeElement
      : null;

  @visibleForTesting
  PadElement? get selectedElement => _selectedElement;

  @visibleForTesting
  int? get activeVertexIndex => _activeVertexIndex;

  @visibleForTesting
  bool get isDraggingCenter => _draggingCenter;

  @override
  Map<String, RendererState> get rendererStates {
    final id = _selectedElement?.id;
    if (_previewElement != null && id != null) {
      return {id: RendererState.hidden};
    }
    return const {};
  }

  @override
  List<Renderer> createForegrounds(
    EditorController editorController,
    NoteData document,
    DocumentPage page,
    DocumentInfo info, [
    Area? currentArea,
  ]) {
    final base = super.createForegrounds(
      editorController,
      document,
      page,
      info,
      currentArea,
    );
    final selected = _previewElement ?? _selectedElement;
    if (selected == null) return base;
    return [
      ...base,
      if (_previewElement != null) Renderer.fromInstance(_previewElement!),
      VertexHandlesForegroundRenderer(
        selected,
        activeVertexIndex: _activeVertexIndex,
        showCenterHandle:
            selected is ShapeElement && selected.property.shape is CircleShape,
        activeCenterHandle: _draggingCenter,
      ),
    ];
  }

  int? _hitVertexIndex(PadElement element, Offset globalPos, double scale) =>
      hitTestVertexIndex(
        elementVertexPositions(element),
        globalPos,
        scale,
        hitRadiusScreen: _vertexHitRadiusScreen,
      );

  bool _hitCircleCenter(PadElement element, Offset globalPos, double scale) {
    if (element is! ShapeElement) return false;
    final center = shapeCenterHandlePosition(element);
    if (center == null) return false;
    final effectiveScale = scale > 0 ? scale : 1.0;
    final hitRadius = _vertexHitRadiusScreen / effectiveScale;
    return (center - globalPos).distanceSquared <= hitRadius * hitRadius;
  }

  void _clearSelection() {
    _selectedElement = null;
    _dragStartElement = null;
    _previewElement = null;
    _activeVertexIndex = null;
    _draggingCenter = false;
    _centerDragStartGlobal = null;
  }

  @override
  bool canChange(PointerDownEvent event, EventContext context) {
    final selected = _selectedElement;
    if (selected == null) return true;
    final transform = context.getCameraTransform();
    final globalPos = transform.localToGlobal(event.localPosition);
    if (_hitVertexIndex(selected, globalPos, transform.size) != null ||
        _hitCircleCenter(selected, globalPos, transform.size)) {
      return false;
    }
    return true;
  }

  @override
  // ignore: must_call_super
  Future<void> onTapUp(TapUpDetails details, EventContext context) async {
    _pendingPointer = null;
    _pendingFirstLocalPos = null;
    _pendingCreatedId = null;
    _firstPos = null;
    _secondPos = null;
    _dragStartElement = null;
    _previewElement = null;
    _activeVertexIndex = null;
    _draggingCenter = false;
    _centerDragStartGlobal = null;

    final transform = context.getCameraTransform();
    final scale = transform.size > 0 ? transform.size : 1.0;
    final globalPos = transform.localToGlobal(details.localPosition);
    final locks = context.getViewState().locks;
    final ray = await context.getDocumentBloc().rayCast(
      globalPos,
      _shapeTapHitRadiusScreen / scale,
      useCollection: locks.lockCollection,
      useLayer: locks.lockLayer,
    );
    final hit = ray
        .map((r) => r.element)
        .where((e) => e.id != null && isVertexEditableElement(e))
        .lastOrNull;
    _selectedElement = hit;
    await context.refreshForegrounds();
  }

  @override
  bool onScaleStart(ScaleStartDetails details, EventContext context) {
    final selected = _selectedElement;
    if (selected != null) {
      final startLocal = _pendingFirstLocalPos ?? details.localFocalPoint;
      final transform = context.getCameraTransform();
      final globalStart = transform.localToGlobal(startLocal);
      final hitIndex = _hitVertexIndex(selected, globalStart, transform.size);
      if (hitIndex != null) {
        _pendingPointer = null;
        _pendingFirstLocalPos = null;
        _pendingCreatedId = null;
        _activeVertexIndex = hitIndex;
        _draggingCenter = false;
        _centerDragStartGlobal = null;
        _dragStartElement = selected;
        _previewElement = selected;
        if (details.localFocalPoint != startLocal) {
          final currentGlobal = _getGlobalPosition(
            details.localFocalPoint,
            context,
          );
          _previewElement = updateElementVertex(
            selected,
            hitIndex,
            currentGlobal,
            constrainLine: _shouldConstrain(context.isShiftPressed),
          );
        }
        context.refreshForegrounds();
        return true;
      }
      if (_hitCircleCenter(selected, globalStart, transform.size) &&
          selected is ShapeElement) {
        _pendingPointer = null;
        _pendingFirstLocalPos = null;
        _pendingCreatedId = null;
        _activeVertexIndex = null;
        _draggingCenter = true;
        _centerDragStartGlobal = globalStart;
        _dragStartElement = selected;
        _previewElement = selected;
        if (details.localFocalPoint != startLocal) {
          final currentGlobal = _getGlobalPosition(
            details.localFocalPoint,
            context,
          );
          _previewElement = translateShapeElement(
            selected,
            currentGlobal - globalStart,
          );
        }
        context.refreshForegrounds();
        return true;
      }
      _clearSelection();
    }
    _pendingCreatedId = createUniqueId();
    return super.onScaleStart(details, context);
  }

  @override
  void onScaleUpdate(ScaleUpdateDetails details, EventContext context) {
    final vertexIndex = _activeVertexIndex;
    final dragStart = _dragStartElement;
    if (vertexIndex != null && dragStart != null) {
      final globalPos = _getGlobalPosition(details.localFocalPoint, context);
      _previewElement = updateElementVertex(
        dragStart,
        vertexIndex,
        globalPos,
        constrainLine: _shouldConstrain(context.isShiftPressed),
      );
      context.refreshForegrounds();
      return;
    }
    if (_draggingCenter &&
        dragStart is ShapeElement &&
        _centerDragStartGlobal != null) {
      final globalPos = _getGlobalPosition(details.localFocalPoint, context);
      _previewElement = translateShapeElement(
        dragStart,
        globalPos - _centerDragStartGlobal!,
      );
      context.refreshForegrounds();
      return;
    }
    super.onScaleUpdate(details, context);
  }

  @override
  void onScaleEnd(ScaleEndDetails details, EventContext context) {
    final vertexIndex = _activeVertexIndex;
    final draggingCenter = _draggingCenter;
    final selected = _selectedElement;
    if ((vertexIndex != null || draggingCenter) && selected != null) {
      final id = selected.id;
      final updated = _previewElement;
      _activeVertexIndex = null;
      _draggingCenter = false;
      _centerDragStartGlobal = null;
      _dragStartElement = null;
      _previewElement = null;
      if (id != null && updated != null && updated != selected) {
        _selectedElement = updated;
        context.getDocumentBloc().add(
          ElementsChanged({
            id: [updated],
          }, pageName: context.getState()?.pageName),
        );
        context.refresh();
      } else {
        context.refreshForegrounds();
      }
      return;
    }

    // Keep the newly drawn shape selected with its vertex handles visible so
    // the user can immediately fine-tune any corner or endpoint.
    _pendingCreatedId ??= createUniqueId();
    final created = getTransformed(context.getDocumentBloc().editorController)
        .whereType<ShapeElement>()
        .firstOrNull;
    super.onScaleEnd(details, context);
    if (created != null && isVertexEditableElement(created)) {
      _selectedElement = created;
      context.refreshForegrounds();
    } else {
      _pendingCreatedId = null;
    }
  }

  @override
  void onScaleStartAbort(ScaleStartDetails details, EventContext context) {
    _pendingCreatedId = null;
    if (_activeVertexIndex != null || _draggingCenter) {
      _activeVertexIndex = null;
      _draggingCenter = false;
      _centerDragStartGlobal = null;
      _dragStartElement = null;
      _previewElement = null;
      context.refreshForegrounds();
      return;
    }
    super.onScaleStartAbort(details, context);
  }

  @override
  void resetInput(DocumentBloc bloc) {
    _pendingCreatedId = null;
    _clearSelection();
    super.resetInput(bloc);
  }

  @override
  bool onRenderersCreated(DocumentPage page, List<Renderer> renderers) {
    final pendingId = _pendingCreatedId;
    if (pendingId == null) return false;
    final created = renderers
        .map((r) => r.element)
        .whereType<ShapeElement>()
        .firstWhereOrNull((e) => e.id == pendingId);
    if (created != null && isVertexEditableElement(created)) {
      _pendingCreatedId = null;
      _selectedElement = created;
      return true;
    }
    return false;
  }

  @override
  void onDocumentUpdated(
    DocumentLoadSuccess state,
    DocumentLoadSuccess? oldState,
  ) {
    _syncSelectedFromState(state);
  }

  @override
  void onDocumentRestored(DocumentBloc bloc) {
    final state = bloc.state;
    if (state is! DocumentLoadSuccess) return;
    final previous = _selectedElement;
    _syncSelectedFromState(state);
    if (_selectedElement != previous) {
      unawaited(bloc.refreshForegrounds());
    }
  }

  void _syncSelectedFromState(DocumentLoadSuccess state) {
    final selected = _selectedElement;
    if (selected == null || _activeVertexIndex != null || _draggingCenter) {
      return;
    }
    final id = selected.id;
    if (id == null) {
      _clearSelection();
      return;
    }
    final latest = state.page.content.firstWhereOrNull(
      (e) => e.id == id && isVertexEditableElement(e),
    );
    _selectedElement = latest;
  }

  @override
  void _updateElement(
    Offset localPosition,
    EventContext context, [
    bool first = false,
  ]) {
    changeStartedDrawing(context);
    super._updateElement(localPosition, context, first);
  }

  @override
  List<PadElement> transformElements(
    Rect rect,
    String collection,
    EditorController cubit,
  ) {
    if (rect.topLeft == rect.bottomRight) return [];

    return [
      ShapeElement(
        id: _pendingCreatedId,
        firstPosition: rect.topLeft.toPoint(),
        secondPosition: rect.bottomRight.toPoint(),
        property: data.property.copyWith(
          strokeWidth:
              data.property.strokeWidth /
              (data.zoomDependent
                  ? cubit.rendererCubit.state.cameraViewport.scale
                  : 1),
        ),
        collection: collection,
      ),
    ];
  }

  @override
  bool get shouldNormalize => false;

  bool get _isLine => data.property.shape is LineShape;

  bool _shouldConstrain(bool modifierActive) =>
      data.constrain != modifierActive;

  @override
  Offset constrainPosition(Offset first, Offset second, bool modifierActive) {
    if (!_isLine || !_shouldConstrain(modifierActive)) return second;
    return snapLineEndPosition(first, second);
  }

  @override
  double getAspectRatio(bool modifierActive) {
    final constrained = _shouldConstrain(modifierActive);
    if (_isLine) return constrained ? 0 : super.getAspectRatio(false);
    return super.getAspectRatio(constrained);
  }

  @override
  List<Widget> getToolbarActions(DocumentBloc bloc) => [
    Builder(
      builder: (context) => IconButton(
        tooltip: AppLocalizations.of(context).center,
        icon: const PhosphorIcon(PhosphorIconsLight.target),
        selectedIcon: const PhosphorIcon(PhosphorIconsFill.target),
        isSelected: data.drawFromCenter,
        onPressed: () => changeTool(
          bloc,
          data.copyWith(drawFromCenter: !data.drawFromCenter),
        ),
      ),
    ),
    Builder(
      builder: (context) => IconButton(
        tooltip: AppLocalizations.of(context).constraint,
        icon: const PhosphorIcon(PhosphorIconsLight.angle),
        selectedIcon: const PhosphorIcon(PhosphorIconsFill.angle),
        isSelected: data.constrain,
        onPressed: () =>
            changeTool(bloc, data.copyWith(constrain: !data.constrain)),
      ),
    ),
  ];

  @override
  double get constraintedAspectRatio => data.constrainedAspectRatio;
  @override
  double get constraintedHeight => data.constrainedHeight;
  @override
  double get constraintedWidth => data.constrainedWidth;
  @override
  bool get drawFromCenter => data.drawFromCenter;

  @override
  SRGBColor getColor() => data.property.paint.previewColor;

  @override
  ShapeTool setColor(SRGBColor color) => data.copyWith(
    property: data.property.copyWith(
      paint: ElementPaint.solid(
        color: color.withValues(a: getColor().a),
        blur: data.property.paint.blur,
      ),
    ),
  );

  @override
  double getStrokeWidth() => data.property.strokeWidth;

  @override
  ShapeTool setStrokeWidth(double width) =>
      data.copyWith(property: data.property.copyWith(strokeWidth: width));
}
