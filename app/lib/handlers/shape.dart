part of 'handler.dart';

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
  final center = rect.center;
  Offset toGlobal(Offset point) => rad == 0 ? point : point.rotate(center, rad);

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

class _ShapeVertexHandlesForegroundRenderer extends Renderer<ShapeElement> {
  _ShapeVertexHandlesForegroundRenderer(super.element);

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
    final scale = transform.size > 0 ? transform.size : 1.0;
    final radius = 7.0 / scale;
    final strokeWidth = 2.5 / scale;

    final fillPaint = Paint()
      ..color = NoteColors.light.surface
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final borderPaint = Paint()
      ..color = resolvedNoteColors.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..isAntiAlias = true;

    for (final vertex in shapeVertexPositions(element)) {
      canvas.drawCircle(vertex, radius, fillPaint);
      canvas.drawCircle(vertex, radius, borderPaint);
    }
  }
}

class ShapeHandler extends PastingHandler<ShapeTool> with ColoredHandler {
  static const double _vertexHitRadiusScreen = 24.0;
  static const double _shapeTapHitRadiusScreen = 14.0;

  ShapeElement? _selectedShape;
  ShapeElement? _dragStartShape;
  ShapeElement? _previewShape;
  int? _activeVertexIndex;

  ShapeHandler(super.data);

  @visibleForTesting
  ShapeElement? get selectedShape => _selectedShape;

  @visibleForTesting
  int? get activeVertexIndex => _activeVertexIndex;

  @override
  Map<String, RendererState> get rendererStates {
    final id = _selectedShape?.id;
    if (_previewShape != null && id != null) {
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
    final selected = _previewShape ?? _selectedShape;
    if (selected == null) return base;
    return [
      ...base,
      if (_previewShape != null) Renderer.fromInstance(_previewShape!),
      _ShapeVertexHandlesForegroundRenderer(selected),
    ];
  }

  int? _hitVertexIndex(ShapeElement shape, Offset globalPos, double scale) {
    final vertices = shapeVertexPositions(shape);
    final hitRadius = _vertexHitRadiusScreen / (scale > 0 ? scale : 1.0);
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

  ShapeElement _updateShapeVertex(
    ShapeElement startShape,
    int vertexIndex,
    Offset globalPos, {
    bool constrain = false,
  }) {
    switch (startShape.property.shape) {
      case LineShape():
        final vertices = shapeVertexPositions(startShape);
        final otherIndex = vertexIndex == 0 ? 1 : 0;
        final other = vertices[otherIndex];
        final target = _shouldConstrain(constrain)
            ? snapLineEndPosition(other, globalPos)
            : globalPos;
        final first = vertexIndex == 0 ? target : other;
        final second = vertexIndex == 1 ? target : other;
        return startShape.copyWith(
          firstPosition: first.toPoint(),
          secondPosition: second.toPoint(),
          rotation: 0,
        );
      case RectangleShape() || CircleShape():
        final startRect = Rect.fromPoints(
          startShape.firstPosition.toOffset(),
          startShape.secondPosition.toOffset(),
        );
        final rad = startShape.rotation * pi / 180;
        final localPos = rad == 0
            ? globalPos
            : globalPos.rotate(startRect.center, -rad);
        final (Offset first, Offset second) = switch (vertexIndex) {
          0 => (localPos, startRect.bottomRight),
          1 => (
            Offset(startRect.left, localPos.dy),
            Offset(localPos.dx, startRect.bottom),
          ),
          2 => (startRect.topLeft, localPos),
          _ => (
            Offset(localPos.dx, startRect.top),
            Offset(startRect.right, localPos.dy),
          ),
        };
        return startShape.copyWith(
          firstPosition: first.toPoint(),
          secondPosition: second.toPoint(),
        );
      case TriangleShape():
        final vertices = List<Offset>.from(shapeVertexPositions(startShape));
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
        final nextExtra = Map<String, dynamic>.from(startShape.extra);
        nextExtra['vertices'] = [
          for (final v in vertices) [v.dx, v.dy],
        ];
        return startShape.copyWith(
          firstPosition: Point<double>(minX, minY),
          secondPosition: Point<double>(maxX, maxY),
          rotation: 0,
          extra: nextExtra,
        );
    }
  }

  void _clearSelection() {
    _selectedShape = null;
    _dragStartShape = null;
    _previewShape = null;
    _activeVertexIndex = null;
  }

  @override
  // ignore: must_call_super
  Future<void> onTapUp(TapUpDetails details, EventContext context) async {
    _pendingPointer = null;
    _pendingFirstLocalPos = null;
    _firstPos = null;
    _secondPos = null;
    _dragStartShape = null;
    _previewShape = null;
    _activeVertexIndex = null;

    final transform = context.getCameraTransform();
    final scale = transform.size > 0 ? transform.size : 1.0;
    final globalPos = _getGlobalPosition(details.localPosition, context);
    final locks = context.getViewState().locks;
    final ray = await context.getDocumentBloc().rayCast(
      globalPos,
      _shapeTapHitRadiusScreen / scale,
      useCollection: locks.lockCollection,
      useLayer: locks.lockLayer,
    );
    final hit = ray
        .map((r) => r.element)
        .whereType<ShapeElement>()
        .where((e) => e.id != null)
        .lastOrNull;
    _selectedShape = hit;
    await context.refreshForegrounds();
  }

  @override
  bool onScaleStart(ScaleStartDetails details, EventContext context) {
    final selected = _selectedShape;
    if (selected != null) {
      final startLocal = _pendingFirstLocalPos ?? details.localFocalPoint;
      final transform = context.getCameraTransform();
      final globalStart = _getGlobalPosition(startLocal, context);
      final hitIndex = _hitVertexIndex(selected, globalStart, transform.size);
      if (hitIndex != null) {
        _pendingPointer = null;
        _pendingFirstLocalPos = null;
        _activeVertexIndex = hitIndex;
        _dragStartShape = selected;
        _previewShape = selected;
        if (details.localFocalPoint != startLocal) {
          final currentGlobal = _getGlobalPosition(
            details.localFocalPoint,
            context,
          );
          _previewShape = _updateShapeVertex(
            selected,
            hitIndex,
            currentGlobal,
            constrain: context.isShiftPressed,
          );
        }
        context.refreshForegrounds();
        return true;
      }
      _clearSelection();
    }
    return super.onScaleStart(details, context);
  }

  @override
  void onScaleUpdate(ScaleUpdateDetails details, EventContext context) {
    final vertexIndex = _activeVertexIndex;
    final dragStart = _dragStartShape;
    if (vertexIndex != null && dragStart != null) {
      final globalPos = _getGlobalPosition(details.localFocalPoint, context);
      _previewShape = _updateShapeVertex(
        dragStart,
        vertexIndex,
        globalPos,
        constrain: context.isShiftPressed,
      );
      context.refreshForegrounds();
      return;
    }
    super.onScaleUpdate(details, context);
  }

  @override
  void onScaleEnd(ScaleEndDetails details, EventContext context) {
    final vertexIndex = _activeVertexIndex;
    final selected = _selectedShape;
    if (vertexIndex != null && selected != null) {
      final id = selected.id;
      final updated = _previewShape;
      _activeVertexIndex = null;
      _dragStartShape = null;
      _previewShape = null;
      if (id != null && updated != null && updated != selected) {
        _selectedShape = updated;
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
    super.onScaleEnd(details, context);
  }

  @override
  void onScaleStartAbort(ScaleStartDetails details, EventContext context) {
    if (_activeVertexIndex != null) {
      _activeVertexIndex = null;
      _dragStartShape = null;
      _previewShape = null;
      context.refreshForegrounds();
      return;
    }
    super.onScaleStartAbort(details, context);
  }

  @override
  void resetInput(DocumentBloc bloc) {
    _clearSelection();
    super.resetInput(bloc);
  }

  @override
  void onDocumentUpdated(
    DocumentLoadSuccess state,
    DocumentLoadSuccess? oldState,
  ) {
    final selected = _selectedShape;
    if (selected == null || _activeVertexIndex != null) return;
    final id = selected.id;
    if (id == null) {
      _clearSelection();
      return;
    }
    final latest = state.page.content
        .whereType<ShapeElement>()
        .firstWhereOrNull((e) => e.id == id);
    _selectedShape = latest;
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
