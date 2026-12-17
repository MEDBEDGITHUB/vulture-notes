part of 'handler.dart';

enum _PolygonDragTarget { point, handleIn, handleOut, newHandle }

class PolygonSelectionRenderer extends Renderer<PolygonElement> {
  @override
  final Rect rect;
  final int? selectedPointIndex;

  PolygonSelectionRenderer(super.element, this.rect, this.selectedPointIndex);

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
    if (element.points.isEmpty) return;
    final resolvedNoteColors = colorScheme?.brightness == Brightness.dark
        ? NoteColors.dark
        : NoteColors.light;
    final primary = colorScheme?.primary ?? resolvedNoteColors.accent;
    final surface = colorScheme?.surface ?? resolvedNoteColors.surface;
    final secondary = colorScheme?.secondary ?? primary;
    final onSurface = colorScheme?.onSurface ?? resolvedNoteColors.ink;
    final scale = transform.size > 0 ? transform.size : 1.0;

    final baseRadius = 8.0 / scale;
    final selectedRadius = 10.0 / scale;
    final haloRadius = 16.0 / scale;
    final strokeWidth = 2.5 / scale;
    final outerRingWidth = 1.5 / scale;
    final handleRadius = 5.5 / scale;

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
      ..strokeWidth = outerRingWidth
      ..isAntiAlias = true;
    final selectedHalo = Paint()
      ..color = primary.withValues(alpha: 0.22)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final handlePaint = Paint()
      ..color = secondary
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final linePaint = Paint()
      ..color = onSurface.withValues(alpha: 0.6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 / scale
      ..isAntiAlias = true;

    final closed = isClosedPolygonPoints(element.points);
    final visibleCount = closed
        ? element.points.length - 1
        : element.points.length;

    for (var i = 0; i < visibleCount; i++) {
      final point = element.points[i];
      final isSelected =
          selectedPointIndex == i ||
          (closed && i == 0 && selectedPointIndex == element.points.length - 1);
      final handleIn = point.handleIn?.toPoint().toOffset();
      final handleOut = point.handleOut?.toPoint().toOffset();

      if (isSelected) {
        if (handleIn != null && handleOut != null) {
          canvas.drawLine(handleIn, handleOut, linePaint);
        }
        if (handleIn != null) {
          canvas.drawCircle(handleIn, handleRadius, surfaceFill);
          canvas.drawCircle(handleIn, handleRadius * 0.72, handlePaint);
        }
        if (handleOut != null) {
          canvas.drawCircle(handleOut, handleRadius, surfaceFill);
          canvas.drawCircle(handleOut, handleRadius * 0.72, handlePaint);
        }
      }

      final position = point.toPoint().toOffset();
      if (isSelected) {
        canvas.drawCircle(position, haloRadius, selectedHalo);
        canvas.drawCircle(position, selectedRadius, primaryFill);
        canvas.drawCircle(position, selectedRadius, surfaceRing);
      } else {
        canvas.drawCircle(
          position,
          baseRadius + outerRingWidth * 0.75,
          surfaceRing,
        );
        canvas.drawCircle(position, baseRadius, surfaceFill);
        canvas.drawCircle(position, baseRadius, primaryBorder);
      }
    }
  }
}

class PolygonHandler extends Handler<PolygonTool> with ColoredHandler {
  static const double _polygonTapHitRadiusScreen = 22.0;

  PolygonElement? _element;
  String? _elementId;
  int? _selectedPointIndex;
  _PolygonDragTarget _dragTarget = _PolygonDragTarget.newHandle;
  int? _pendingPointer;
  Offset? _pendingFirstLocalPos;
  PolygonElement? _dragStartElement;
  bool _dragClosedSeam = false;

  PolygonHandler(super.data);

  @visibleForTesting
  PolygonElement? get editingElement => _element;

  @visibleForTesting
  int? get selectedPointIndex => _selectedPointIndex;

  @override
  List<Renderer> createForegrounds(
    EditorController editorController,
    NoteData document,
    DocumentPage page,
    DocumentInfo info, [
    Area? currentArea,
  ]) => [
    if (_element != null) ...[
      PolygonRenderer(_element!),
      if (_element!.points.isNotEmpty)
        PolygonSelectionRenderer(
          _element!,
          getSelectionRect(),
          _selectedPointIndex,
        ),
    ],
  ];

  Rect getSelectionRect() {
    return _element?.points.isEmpty ?? true
        ? Rect.zero
        : calculatePolygonRect(_element!.points);
  }

  @override
  SRGBColor getColor() => data.property.paint.previewColor;

  @override
  PolygonTool setColor(SRGBColor color) => data.copyWith(
    property: data.property.copyWith(
      paint: ElementPaint.solid(color: color, blur: data.property.paint.blur),
    ),
  );

  @override
  double getStrokeWidth() => data.property.strokeWidth;

  @override
  PolygonTool setStrokeWidth(double width) =>
      data.copyWith(property: data.property.copyWith(strokeWidth: width));

  void _changeTool(DocumentBloc bloc, PolygonTool tool) {
    final element = _element;
    if (element != null) {
      _element = element.copyWith(property: tool.property);
      unawaited(
        bloc.editorController.toolCubit.updateHandler(
          bloc,
          bloc.editorController.rendererCubit,
          this,
        ),
      );
      unawaited(bloc.refreshForegrounds());
      return;
    }
    changeTool(bloc, tool);
  }

  void _resetTool() {
    _elementId = null;
    _element = null;
    _selectedPointIndex = null;
    _pendingPointer = null;
    _pendingFirstLocalPos = null;
    _dragStartElement = null;
    _dragClosedSeam = false;
  }

  double _touchSlop(double scale) {
    final effectiveScale = scale > 0 ? scale : 1.0;
    final zoomedStrokeWidth = data.property.strokeWidth / effectiveScale;
    return max(
      kVertexHandleHitRadiusScreen / effectiveScale,
      zoomedStrokeWidth * 2,
    );
  }

  int? _findClosestVertexIndex(
    PolygonElement element,
    Offset globalPos,
    double scale,
  ) {
    final points = element.points;
    if (points.isEmpty) return null;
    final closed = isClosedPolygonPoints(points);
    final count = closed ? points.length - 1 : points.length;
    final slop = _touchSlop(scale);
    final slopSq = slop * slop;
    int? bestIndex;
    var bestDistSq = double.infinity;
    for (var i = 0; i < count; i++) {
      final offset = points[i].toPoint().toOffset();
      final distSq = (offset - globalPos).distanceSquared;
      if (distSq <= slopSq && distSq < bestDistSq) {
        bestDistSq = distSq;
        bestIndex = i;
      }
    }
    return bestIndex;
  }

  void addPoint(EventContext context, Offset localPos) {
    final globalPos = context.getCameraTransform().localToGlobal(localPos);
    var element =
        _element ??
        PolygonElement(
          points: [],
          property: data.property,
          id: createUniqueId(),
        );

    element = element.copyWith(
      points: [...element.points, PolygonPoint(globalPos.dx, globalPos.dy)],
    );
    _element = element;
    _selectedPointIndex = element.points.length - 1;
    context.refreshForegrounds();
    context.getDocumentBloc().refreshToolbar();
  }

  @override
  void onPointerDown(PointerDownEvent event, EventContext context) {
    if (_pendingPointer == null) {
      _pendingPointer = event.pointer;
      _pendingFirstLocalPos = event.localPosition;
    } else if (_pendingPointer != event.pointer) {
      _pendingFirstLocalPos = null;
    }
  }

  @override
  void onPointerUp(PointerUpEvent event, EventContext context) {
    if (_pendingPointer == event.pointer) {
      _pendingPointer = null;
      _pendingFirstLocalPos = null;
    }
  }

  @override
  void resetInput(DocumentBloc bloc) {
    _pendingPointer = null;
    _pendingFirstLocalPos = null;
    _dragStartElement = null;
    _dragClosedSeam = false;
  }

  @override
  void onTapUp(TapUpDetails details, EventContext context) async {
    _pendingPointer = null;
    _pendingFirstLocalPos = null;
    changeStartedDrawing(context);
    final localPos = details.localPosition;
    final transform = context.getCameraTransform();
    final scale = transform.size > 0 ? transform.size : 1.0;
    final globalPos = transform.localToGlobal(localPos);

    if (_element == null) {
      final locks = context.getViewState().locks;
      final hit = await context.getDocumentBloc().rayCast(
        globalPos,
        max(
          _polygonTapHitRadiusScreen / scale,
          data.property.strokeWidth / scale * 2,
        ),
        useCollection: locks.lockCollection,
        useLayer: locks.lockLayer,
      );
      final polygonRenderer = hit.whereType<PolygonRenderer>().lastOrNull;
      if (polygonRenderer != null) {
        editElement(polygonRenderer.element);
        final nearest = _findClosestVertexIndex(_element!, globalPos, scale);
        if (nearest != null) {
          _selectedPointIndex = nearest;
        }
        await context.refreshForegrounds();
        await context.getDocumentBloc().refreshToolbar();
        return;
      }
    }

    if (!_editPoint(globalPos, context)) {
      addPoint(context, localPos);
    }
  }

  @override
  bool canChange(PointerDownEvent event, EventContext context) {
    return false;
  }

  @override
  void onSecondaryTapUp(TapUpDetails details, EventContext context) async {
    changeStartedDrawing(context);
    final localPos = details.localPosition;
    final transform = context.getCameraTransform();
    final globalPos = transform.localToGlobal(localPos);
    if (!getSelectionRect()
        .inflate(2 * data.property.strokeWidth)
        .contains(globalPos)) {
      _submitElement(context.getDocumentBloc());
      return;
    }
    if (!_editPoint(globalPos, context)) {
      addPoint(context, localPos);
    }
  }

  bool _editPoint(Offset globalPos, EventContext context) {
    final element = _element;
    if (element == null || element.points.isEmpty) return false;
    final closestIndex = _findClosestVertexIndex(
      element,
      globalPos,
      context.getCameraTransform().size,
    );
    if (closestIndex == null) return false;
    _selectedPointIndex = closestIndex;
    context.refreshForegrounds();
    return true;
  }

  void _applyPointDrag(Offset globalPos) {
    final selectedIndex = _selectedPointIndex;
    final element = _element;
    if (selectedIndex == null ||
        element == null ||
        selectedIndex < 0 ||
        selectedIndex >= element.points.length) {
      return;
    }

    final point = element.points[selectedIndex];
    final offset = point.toPoint().toOffset();

    PolygonPoint movePoint(PolygonPoint p, Offset diff) => p.copyWith(
      x: globalPos.dx,
      y: globalPos.dy,
      handleIn: p.handleIn != null
          ? SimplePoint(p.handleIn!.x + diff.dx, p.handleIn!.y + diff.dy)
          : null,
      handleOut: p.handleOut != null
          ? SimplePoint(p.handleOut!.x + diff.dx, p.handleOut!.y + diff.dy)
          : null,
    );

    final updatedPoints = List<PolygonPoint>.from(element.points);
    if (_dragTarget == _PolygonDragTarget.point) {
      final diff = globalPos - offset;
      updatedPoints[selectedIndex] = movePoint(point, diff);
      if (_dragClosedSeam && updatedPoints.length > 2) {
        if (selectedIndex == 0) {
          updatedPoints[updatedPoints.length - 1] = movePoint(
            updatedPoints.last,
            diff,
          );
        } else if (selectedIndex == updatedPoints.length - 1) {
          updatedPoints[0] = movePoint(updatedPoints.first, diff);
        }
      }
    } else if (_dragTarget == _PolygonDragTarget.handleIn) {
      final opposite = offset - (globalPos - offset);
      updatedPoints[selectedIndex] = point.copyWith(
        handleIn: SimplePoint(globalPos.dx, globalPos.dy),
        handleOut: SimplePoint(opposite.dx, opposite.dy),
      );
    } else if (_dragTarget == _PolygonDragTarget.handleOut) {
      final opposite = offset - (globalPos - offset);
      updatedPoints[selectedIndex] = point.copyWith(
        handleOut: SimplePoint(globalPos.dx, globalPos.dy),
        handleIn: SimplePoint(opposite.dx, opposite.dy),
      );
    } else {
      final opposite = offset - (globalPos - offset);
      updatedPoints[selectedIndex] = point.copyWith(
        handleIn: SimplePoint(globalPos.dx, globalPos.dy),
        handleOut: SimplePoint(opposite.dx, opposite.dy),
      );
    }

    _element = element.copyWith(points: updatedPoints);
  }

  @override
  bool onScaleStart(ScaleStartDetails details, EventContext context) {
    final startLocal = _pendingFirstLocalPos ?? details.localFocalPoint;
    _pendingPointer = null;
    _pendingFirstLocalPos = null;
    final element = _element;
    if (element == null || element.points.isEmpty) return true;

    final transform = context.getCameraTransform();
    final scale = transform.size > 0 ? transform.size : 1.0;
    final globalStart = transform.localToGlobal(startLocal);
    final touchSlop = _touchSlop(scale);

    _dragStartElement = element;
    _dragClosedSeam = false;

    final currentIndex = _selectedPointIndex;
    if (currentIndex != null &&
        currentIndex >= 0 &&
        currentIndex < element.points.length) {
      final point = element.points[currentIndex];
      if (point.handleIn != null) {
        final hInOffset = point.handleIn!.toPoint().toOffset();
        if ((hInOffset - globalStart).distance <= touchSlop) {
          _dragTarget = _PolygonDragTarget.handleIn;
          if (details.localFocalPoint != startLocal) {
            _applyPointDrag(transform.localToGlobal(details.localFocalPoint));
            context.refreshForegrounds();
          }
          return true;
        }
      }
      if (point.handleOut != null) {
        final hOutOffset = point.handleOut!.toPoint().toOffset();
        if ((hOutOffset - globalStart).distance <= touchSlop) {
          _dragTarget = _PolygonDragTarget.handleOut;
          if (details.localFocalPoint != startLocal) {
            _applyPointDrag(transform.localToGlobal(details.localFocalPoint));
            context.refreshForegrounds();
          }
          return true;
        }
      }
    }

    // Allow grabbing ANY vertex directly without needing to tap it first.
    final hitVertex = _findClosestVertexIndex(element, globalStart, scale);
    if (hitVertex != null) {
      _selectedPointIndex = hitVertex;
      _dragTarget = _PolygonDragTarget.point;
      _dragClosedSeam =
          isClosedPolygonPoints(element.points) &&
          (hitVertex == 0 || hitVertex == element.points.length - 1);
      if (details.localFocalPoint != startLocal) {
        _applyPointDrag(transform.localToGlobal(details.localFocalPoint));
      }
      context.refreshForegrounds();
      return true;
    }

    if (_selectedPointIndex == null) return true;
    _dragTarget = _PolygonDragTarget.newHandle;
    return true;
  }

  @override
  void onScaleUpdate(ScaleUpdateDetails details, EventContext context) {
    super.onScaleUpdate(details, context);
    changeStartedDrawing(context);
    if (_selectedPointIndex == null || _element == null) return;
    final globalPos = context.getCameraTransform().localToGlobal(
      details.localFocalPoint,
    );
    _applyPointDrag(globalPos);
    context.refreshForegrounds();
  }

  @override
  void onScaleEnd(ScaleEndDetails details, EventContext context) {
    _pendingPointer = null;
    _pendingFirstLocalPos = null;
    final dragStart = _dragStartElement;
    final updated = _element;
    final id = _elementId;
    _dragStartElement = null;
    _dragClosedSeam = false;
    if (id != null &&
        updated != null &&
        dragStart != null &&
        updated != dragStart) {
      final bloc = context.getDocumentBloc();
      final pageName =
          context.getState()?.pageName ??
          (bloc.state is DocumentLoadSuccess ? bloc.state.pageName : null);
      bloc.add(
        ElementsChanged({
          id: [updated],
        }, pageName: pageName),
      );
      context.refreshForegrounds();
    }
  }

  @override
  void onScaleStartAbort(ScaleStartDetails details, EventContext context) {
    _pendingPointer = null;
    _pendingFirstLocalPos = null;
    if (_dragStartElement != null) {
      _element = _dragStartElement;
      _dragStartElement = null;
      _dragClosedSeam = false;
      context.refreshForegrounds();
    }
  }

  @override
  void onDocumentUpdated(
    DocumentLoadSuccess state,
    DocumentLoadSuccess? oldState,
  ) {
    _syncEditingFromState(state);
  }

  @override
  void onDocumentRestored(DocumentBloc bloc) {
    final state = bloc.state;
    if (state is! DocumentLoadSuccess) return;
    final previous = _element;
    _syncEditingFromState(state);
    if (_element != previous) {
      unawaited(bloc.refreshForegrounds());
    }
  }

  void _syncEditingFromState(DocumentLoadSuccess state) {
    final id = _elementId;
    if (id == null || _dragStartElement != null) return;
    final latest = state.page.content
        .whereType<PolygonElement>()
        .firstWhereOrNull((e) => e.id == id);
    if (latest == null) {
      _resetTool();
      return;
    }
    _element = bakePolygonTransform(latest);
    if (_selectedPointIndex != null &&
        _selectedPointIndex! >= _element!.points.length) {
      _selectedPointIndex = _element!.points.isEmpty
          ? null
          : _element!.points.length - 1;
    }
  }

  @override
  void onLongPressEnd(LongPressEndDetails details, EventContext context) async {
    changeStartedDrawing(context);
    final localPos = details.localPosition;
    final transform = context.getCameraTransform();
    final scale = transform.size > 0 ? transform.size : 1.0;
    final globalPos = transform.localToGlobal(localPos);

    if (_element == null) {
      final locks = context.getViewState().locks;
      final hit = await context.getDocumentBloc().rayCast(
        globalPos,
        max(
          _polygonTapHitRadiusScreen / scale,
          data.property.strokeWidth / scale * 2,
        ),
        useCollection: locks.lockCollection,
        useLayer: locks.lockLayer,
      );
      final polygonRenderer = hit.whereType<PolygonRenderer>().lastOrNull;
      if (polygonRenderer != null) {
        editElement(polygonRenderer.element);
        context.refreshForegrounds();
        context.getDocumentBloc().refreshToolbar();
        return;
      }
      addPoint(context, localPos);
      return;
    }

    if (!getSelectionRect()
        .inflate(2 * data.property.strokeWidth)
        .contains(globalPos)) {
      _submitElement(context.getDocumentBloc());
      return;
    }
    if (_editPoint(globalPos, context)) {
      final selectedIndex = _selectedPointIndex;
      final element = _element;
      if (selectedIndex == null || element == null) return;
      final point = element.points[selectedIndex];
      final updatedPoint = point.copyWith(handleIn: null, handleOut: null);
      final updatedPoints = List<PolygonPoint>.from(element.points)
        ..[selectedIndex] = updatedPoint;
      _element = element.copyWith(points: updatedPoints);
      context.refreshForegrounds();
      context.getDocumentBloc().refreshToolbar();
    } else {
      addPoint(context, localPos);
    }
  }

  @override
  void dispose(DocumentBloc bloc) {
    super.dispose(bloc);
    _submitElement(bloc);
  }

  Future<void> _finalizeElement(
    DocumentBloc bloc, {
    bool closeShape = false,
  }) async {
    final element = _element;
    if (element == null || element.points.isEmpty) {
      _submitElement(bloc);
      return;
    }

    if (closeShape && element.points.length > 2) {
      final first = element.points.first;
      final last = element.points.last;
      if ((first.toPoint().toOffset() - last.toPoint().toOffset()).distance >
          1.0) {
        _element = element.copyWith(points: [...element.points, first]);
      }
    }

    _selectedPointIndex = null;
    _dragTarget = _PolygonDragTarget.newHandle;
    unawaited(bloc.refreshForegrounds());
    _submitElement(bloc);
  }

  void _submitElement(DocumentBloc bloc) {
    final element = _element;
    if (element == null || element.points.isEmpty) {
      _resetTool();
      return;
    }
    final id = _elementId;
    if (id != null) {
      bloc.add(
        ElementsChanged({
          id: [element],
        }, pageName: bloc.state.pageName),
      );
    } else {
      bloc.add(
        ElementsCreated(
          [element],
          pageName: bloc.state.pageName,
          layer: bloc.state.currentLayer,
        ),
      );
    }
    _resetTool();
    bloc.editorController.toolCubit.resetTemporaryHandler(
      bloc,
      true,
      bloc.editorController.rendererCubit,
    );
    bloc.delayedBake();
    bloc.refreshToolbar();
  }

  void _deleteCurrentPoint(DocumentBloc bloc) {
    final element = _element;
    if (element == null) return;
    final selectedIndex = _selectedPointIndex;

    // If no point is selected, or we only have 1 point left, delete the entire element
    if (selectedIndex == null ||
        selectedIndex >= element.points.length ||
        element.points.length <= 1) {
      if (_elementId != null) {
        bloc.add(ElementsRemoved([_elementId!], pageName: bloc.state.pageName));
        bloc.refresh();
      }
      _resetTool();
      bloc.refreshForegrounds();
      bloc.refreshToolbar();
      bloc.editorController.toolCubit.resetTemporaryHandler(
        bloc,
        true,
        bloc.editorController.rendererCubit,
      );
      return;
    }

    final updatedPoints = List<PolygonPoint>.from(element.points)
      ..removeAt(selectedIndex);
    _element = element.copyWith(points: updatedPoints);
    if (_element?.points.isEmpty ?? true) {
      if (_elementId != null) {
        bloc.add(ElementsRemoved([_elementId!], pageName: bloc.state.pageName));
        bloc.refresh();
      }
      _resetTool();
      bloc.editorController.toolCubit.resetTemporaryHandler(
        bloc,
        true,
        bloc.editorController.rendererCubit,
      );
    } else {
      _selectedPointIndex = max(0, selectedIndex - 1);
    }
    bloc.refreshForegrounds();
    bloc.refreshToolbar();
  }

  @override
  PreferredSizeWidget? getToolbar(DocumentBloc bloc) {
    final element = _element;
    return PolygonToolbarView(
      bloc: bloc,
      tool: element == null ? data : data.copyWith(property: element.property),
      hasPoints: (element?.points.length ?? 0) > 0,
      onToolChanged: (tool) => _changeTool(bloc, tool),
      onFinishShape: _element == null
          ? null
          : () async {
              await _finalizeElement(bloc, closeShape: true);
            },
      onSubmit: _element == null
          ? null
          : () async {
              await _finalizeElement(bloc);
            },
      onDelete: () {
        _deleteCurrentPoint(bloc);
      },
    );
  }

  @override
  Map<String, RendererState> get rendererStates => {
    ?_element?.id: RendererState.hidden,
  };

  void editElement(PolygonElement element) {
    _resetTool();
    final baked = bakePolygonTransform(element);
    _element = baked;
    _elementId = baked.id;
    _selectedPointIndex = max(0, baked.points.length - 1);
  }
}
