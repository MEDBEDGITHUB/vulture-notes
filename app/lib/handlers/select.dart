part of 'handler.dart';

class SelectHandler extends Handler<SelectTool> {
  final _selectionManager = RectSelectionForegroundManager();
  List<Renderer<PadElement>> _selected = [];
  bool _returnOnClear = false;
  bool _duplicate = false;
  Offset? _rectangleFreeSelectionStart;
  RectSelectionForegroundRenderer? _rectangleFreeSelection;
  double _rectangleSelectionRotation = 0;
  List<Offset>? _lassoFreeSelection;
  ({Offset position, SelectionTransformCorner? corner})? _pendingTransform;
  ({Offset position, int vertexIndex})? _pendingVertexDrag;
  Renderer<PadElement>? _vertexDragStartRenderer;
  PadElement? _previewVertexElement;
  int? _activeVertexIndex;
  bool _hoveringVertex = false;
  final _submittedTransforms =
      <String, List<Renderer<PadElement> Function()>>{};

  SelectHandler(super.data);

  @visibleForTesting
  int? get activeVertexIndex => _activeVertexIndex;

  bool get _isMovingSelection =>
      _selectionManager.isTransforming && !_duplicate;

  Renderer<PadElement>? get _vertexEditableSelectedRenderer {
    if (_selected.length != 1) return null;
    final renderer = _selected.single;
    return isVertexEditableElement(renderer.element) ? renderer : null;
  }

  int? _hitSelectedVertex(Offset globalPos, double scale) {
    final editable = _vertexEditableSelectedRenderer;
    if (editable == null) return null;
    return hitTestVertexIndex(
      elementVertexPositions(editable.element),
      globalPos,
      scale,
    );
  }

  void _clearVertexDrag() {
    _pendingVertexDrag = null;
    _vertexDragStartRenderer = null;
    _previewVertexElement = null;
    _activeVertexIndex = null;
  }

  Offset _snapVertexGlobalPosition(Offset globalPos, EventContext context) {
    final camera = context.getCameraTransform();
    return camera.localToGlobal(
      PointerManipulationHandler.calculatePointerPosition(
        context.getToolState(),
        camera.globalToLocal(globalPos),
        context.viewportSize,
        camera,
      ),
    );
  }

  bool _submitVertexDrag(DocumentBloc bloc, {String? pageName}) {
    final startRenderer = _vertexDragStartRenderer;
    final updated = _previewVertexElement;
    final wasActive = _activeVertexIndex != null;
    _clearVertexDrag();
    if (!wasActive || startRenderer == null || updated == null) return false;
    if (bloc.embedding?.editable == false) return false;
    final original = startRenderer.element;
    final id = original.id;
    if (id == null || original == updated) return true;
    final updatedRenderer = Renderer.fromInstance(updated, startRenderer.layer);
    _selected
      ..clear()
      ..add(updatedRenderer);
    (_submittedTransforms[id] ??= []).add(
      () => Renderer.fromInstance(updated, startRenderer.layer),
    );
    final resolvedPageName =
        pageName ??
        (bloc.state is DocumentLoadSuccess ? bloc.state.pageName : null);
    bloc.add(
      ElementsChanged({
        id: [updated],
      }, pageName: resolvedPageName),
    );
    _updateSelectionRect();
    return true;
  }

  void transform(
    DocumentBloc bloc,
    SelectionTransformCorner? corner, {
    List<Renderer<PadElement>>? next,
    bool duplicate = false,
    Offset? position,
  }) {
    _clearFreeSelection();
    _clearVertexDrag();
    _selected = next ?? _selected;
    _submitTransform(bloc);
    _updateSelectionRect(-bloc.editorController.transformCubit.state.rotation);
    _selectionManager.startTransformWithCorner(corner, position);
    _duplicate = duplicate;
    bloc.refresh();
  }

  @override
  Map<String, RendererState> get rendererStates => {
    for (final id in _submittedTransforms.keys) id: RendererState.hidden,
    if (_activeVertexIndex != null && _vertexDragStartRenderer != null)
      _vertexDragStartRenderer!.id: RendererState.hidden,
    if (_isMovingSelection)
      for (final renderer in _selected) renderer.id: RendererState.hidden,
  };

  @override
  Future<void> resetInput(DocumentBloc bloc) async {
    _submitVertexDrag(bloc);
    _submitTransform(bloc);
    _rectangleFreeSelectionStart = null;
    _rectangleFreeSelection = null;
    _lassoFreeSelection = null;
    _pendingTransform = null;
    _hoveringVertex = false;
    _selectionManager.reset();
    await bloc.refresh(allowBake: false);
  }

  @override
  bool onRenderersCreated(DocumentPage page, List<Renderer> renderers) {
    var changed = false;
    _selected = _selected
        .map((e) {
          final renderer = renderers.firstWhereOrNull(
            (element) => element.element == e.element,
          );
          if (renderer is! Renderer<PadElement>) return e;
          changed = true;
          return renderer;
        })
        .nonNulls
        .toList();
    _updateSelectionRect();
    return changed;
  }

  @override
  void onDocumentRestored(DocumentBloc bloc) {
    _clearVertexDrag();
    _submittedTransforms.clear();
  }

  @override
  void onRenderersReloaded(
    DocumentPage page,
    List<Renderer<PadElement>> renderers,
  ) {
    _submittedTransforms.clear();
    final renderersById = <String, Renderer<PadElement>>{};
    for (final renderer in renderers) {
      final id = renderer.element.id;
      if (id != null) renderersById[id] = renderer;
    }
    _selected = _selected
        .map((renderer) => renderersById[renderer.element.id])
        .nonNulls
        .toList();
    _updateSelectionRect();
  }

  @override
  bool onRendererUpdated(
    DocumentPage page,
    Renderer old,
    List<Renderer> updated,
  ) {
    if (old is! Renderer<PadElement>) return false;
    final id = old.id;
    final submitted = _submittedTransforms[id];
    if (submitted != null) {
      submitted.removeAt(0);
      if (submitted.isNotEmpty) return true;
      _submittedTransforms.remove(id);
    }
    if (updated is! List<Renderer<PadElement>> ||
        !_selected.any((e) => e.id == id)) {
      return submitted != null;
    }
    _selected.removeWhere((e) => e.id == id);
    _selected.addAll(updated);
    _updateSelectionRect();
    return true;
  }

  Rect? getSelectionRect() {
    Rect? rect;
    for (final element in _selected) {
      final current = element.expandedRect;
      if (current != null && !current.isEmpty) {
        rect = rect?.expandToInclude(current) ?? current;
      }
    }
    return rect;
  }

  void _updateSelectionRect([double? rotation]) {
    final angle = rotation ?? _selectionManager.rotation;
    Rect? bounds;
    for (final renderer in _selected) {
      final rect = renderer.rect;
      if (rect == null) continue;
      // Lines need non-zero selection dimensions for handles and resizing.
      // Pad local bounds before applying element and viewport transforms.
      final selectionRect = rect.isEmpty
          ? Rect.fromCenter(
              center: rect.center,
              width: max(rect.width, 2),
              height: max(rect.height, 2),
            )
          : rect;
      for (final corner in selectionRect.toPolygon()) {
        final point = renderer
            .transformPoint(corner)
            .rotate(Offset.zero, -angle);
        final pointRect = Rect.fromPoints(point, point);
        bounds = bounds?.expandToInclude(pointRect) ?? pointRect;
      }
    }

    if (_selected.isEmpty) {
      _selectionManager.reset();
      _pendingTransform = null;
    }

    _selectionManager.select(bounds, rotation: angle);
  }

  void _clearFreeSelection() {
    _rectangleFreeSelectionStart = null;
    _rectangleFreeSelection = null;
    _lassoFreeSelection = null;
  }

  void _syncSelectionRotation(CameraTransform camera) {
    if (!_selectionManager.isTransforming &&
        _selectionManager.rotation != -camera.rotation) {
      _updateSelectionRect(-camera.rotation);
    }
  }

  bool _isSelectionHit(
    Offset position,
    CameraTransform transform,
    double sensitivity,
  ) =>
      _selectionManager.isValid &&
      _selectionManager.shouldTransform(position, transform.size, sensitivity);

  List<Renderer<PadElement> Function()>? _getTransformPreviews() {
    final selectionRect = _selectionManager.selection;
    final pivot = _selectionManager.pivot;
    final transform = _selectionManager.getTransform();
    if (transform == null) return null;

    final angle = _selectionManager.rotation;
    final transformedPivot = transform.scalePoint(pivot, selectionRect);
    return _selected.map((renderer) {
      final center = (renderer.rect?.center ?? Offset.zero).rotate(
        Offset.zero,
        -angle,
      );
      final target = transform
          .scalePoint(center, selectionRect)
          .rotate(transformedPivot, transform.rotation * pi / 180)
          .rotate(Offset.zero, angle);
      return () =>
          renderer.transform(
            center: target,
            scaleX: transform.scaleX,
            scaleY: transform.scaleY,
            scaleRotation: angle,
            rotation: transform.rotation,
            scaleStrokeWidth: data.proportionalResizing,
          ) ??
          renderer;
    }).toList();
  }

  @override
  List<Renderer> createForegrounds(
    EditorController editorController,
    NoteData document,
    DocumentPage page,
    DocumentInfo info, [
    Area? currentArea,
  ]) {
    _syncSelectionRotation(editorController.transformCubit.state);
    final isMoving = _isMovingSelection;
    final isDraggingVertex =
        _activeVertexIndex != null && _previewVertexElement != null;
    final movingIds = isMoving ? _selected.map((e) => e.id).toSet() : null;
    final draggingVertexId = isDraggingVertex
        ? _vertexDragStartRenderer?.id
        : null;
    final foregrounds = <Renderer>[
      for (final entry in _submittedTransforms.entries)
        if (movingIds?.contains(entry.key) != true &&
            entry.key != draggingVertexId)
          entry.value.last(),
    ];
    if (isDraggingVertex) {
      foregrounds.add(Renderer.fromInstance(_previewVertexElement!));
      foregrounds.add(
        VertexHandlesForegroundRenderer(
          _previewVertexElement!,
          activeVertexIndex: _activeVertexIndex,
        ),
      );
    } else {
      // At the start of a drag, draw the originals in the foreground until
      // the pointer moves. The main layer already hides them.
      foregrounds.addAll(
        _getTransformPreviews()?.map((build) => build()) ??
            (isMoving ? _selected : []),
      );
      final selectionRect = getSelectionRect();
      if (selectionRect != null) {
        foregrounds.add(
          _selectionManager.createRenderer(showMovementGuide: true),
        );
      }
      final editable = _vertexEditableSelectedRenderer;
      if (editable != null && !_selectionManager.isTransforming) {
        foregrounds.add(VertexHandlesForegroundRenderer(editable.element));
      }
    }
    final settings = editorController.settingsCubit.state;
    final scheme = getThemeData(settings.design, false).colorScheme;
    if (_rectangleFreeSelection != null) {
      foregrounds.add(_rectangleFreeSelection!);
    }
    if (_lassoFreeSelection != null) {
      foregrounds.add(
        LassoSelectionForegroundRenderer(_lassoFreeSelection!, scheme),
      );
    }
    return foregrounds;
  }

  List<Renderer<PadElement>>? _submitTransform(DocumentBloc bloc) {
    if (!_selectionManager.isTransforming) return null;
    final state = bloc.state;
    if (state is! DocumentLoadSuccess) return null;
    final previews = _getTransformPreviews();
    _selectionManager.deselect();
    if (previews == null || bloc.embedding?.editable == false) return null;
    final current = previews.map((build) => build()).toList();
    if (_duplicate) {
      final elements = current
          .map((e) => e.element.copyWith(id: createUniqueId()))
          .toList();
      bloc.add(
        ElementsCreated(
          elements,
          pageName: bloc.state.pageName,
          layer: bloc.state.currentLayer,
        ),
      );
      return [];
    }

    if (state.settingsCubit.state.bringMovedElementsToFront) {
      bloc.add(
        ElementsArranged(
          Arrangement.front,
          current.map((e) => e.id).toList(),
          pageName: bloc.state.pageName,
        ),
      );
    }
    final changes = <String, List<PadElement>>{};
    for (final (index, renderer) in current.indexed) {
      final original = _selected[index].element;
      final id = original.id;
      if (id == null || original == renderer.element) continue;
      changes[id] = [renderer.element];
      // Keep drawing the moved element until its replacement is ready.
      (_submittedTransforms[id] ??= []).add(previews[index]);
    }
    if (changes.isNotEmpty) {
      bloc.add(ElementsChanged(changes, pageName: bloc.state.pageName));
    }
    return current;
  }

  @override
  void onTapUp(TapUpDetails details, EventContext context) async {
    _pendingVertexDrag = null;
    final transform = context.getCameraTransform();
    _syncSelectionRotation(transform);
    final globalPos = transform.localToGlobal(details.localPosition);
    if (_selectionManager.isTransforming) {
      _updateTransformPosition(globalPos, context);
      _selected = _submitTransform(context.getDocumentBloc()) ?? _selected;
      _updateSelectionRect();
      context.refreshForegrounds();
      return;
    }
    await _onSelectionAdd(context, details.localPosition, false);
  }

  @override
  void onLongPressEnd(LongPressEndDetails details, EventContext context) async {
    final transform = context.getCameraTransform();
    _syncSelectionRotation(transform);
    final globalPos = transform.localToGlobal(details.localPosition);
    final hitSelection = _isSelectionHit(
      globalPos,
      transform,
      context.getSettings().touchSensitivity,
    );
    if (!hitSelection) {
      await _onSelectionAdd(context, details.localPosition, true);
    }
    _onSelectionContext(context, details.localPosition);
  }

  Future<void> _onSelectionAdd(
    EventContext context,
    Offset localPosition, [
    bool forceAdd = false,
  ]) async {
    if (_selectionManager.isTransforming) {
      return;
    }
    final locks = context.getViewState().locks;
    final transform = context.getCameraTransform();
    _syncSelectionRotation(transform);
    final globalPos = transform.localToGlobal(localPosition);
    if (_hitSelectedVertex(globalPos, transform.size) != null) {
      context.refreshForegrounds();
      return;
    }
    if (_selectionManager.contains(globalPos)) {
      _selectionManager.toggleTransformMode();
      context.refresh();
      return;
    }
    _selectionManager.resetTransform();
    final settings = context.getSettings();
    final radius = settings.selectSensitivity / transform.size;
    final hits = await context.getDocumentBloc().rayCast(
      globalPos,
      radius,
      useCollection: locks.lockCollection,
      useLayer: locks.lockLayer,
    );
    final hit = hits.lastOrNull;
    if (hit == null) {
      if (!context.isCtrlPressed) {
        _selected.clear();
        _updateSelectionRect();
        if (_returnToPreviousTool(context.getDocumentBloc())) return;
        context.refresh();
      }
      return;
    }
    if (context.isCtrlPressed || forceAdd) {
      if (_selected.contains(hit)) {
        _selected.remove(hit);
      } else {
        _selected.add(hit);
      }
    } else {
      _selected.clear();
      _selected.add(hit);
    }
    _updateSelectionRect();
    if (_selected.isEmpty && _returnToPreviousTool(context.getDocumentBloc())) {
      return;
    }
    context.refresh();
  }

  @override
  void onSecondaryTapUp(TapUpDetails details, EventContext context) async {
    _onSelectionContext(context, details.localPosition);
  }

  @override
  void onContextMenu(Offset localPosition, EventContext context) {
    final selectionRect = getSelectionRect();
    final position = selectionRect == null
        ? localPosition
        : context.getCameraTransform().globalToLocal(selectionRect.center);
    _onSelectionContext(context, position);
  }

  Future<void> _onSelectionContext(
    EventContext context,
    Offset localPosition,
  ) async {
    if (_selectionManager.isTransforming) {
      return;
    }
    final camera = context.getCameraTransform();
    final position = camera.localToGlobal(localPosition);
    final bloc = context.getDocumentBloc();
    final state = bloc.state;
    if (state is! DocumentLoadSuccess) return;
    final locks = context.getViewState().locks;
    final hits = await bloc.rayCast(
      position,
      0.0,
      useCollection: locks.lockCollection,
      useLayer: locks.lockLayer,
    );
    final hit = hits.lastOrNull;
    final rect = hit?.expandedRect;
    final hitSelection = _isSelectionHit(
      position,
      context.getCameraTransform(),
      context.getSettings().touchSensitivity,
    );
    if ((rect != null && !hitSelection) && !context.isCtrlPressed) {
      _selected.clear();
      if (hit != null) _selected.add(hit);
    }
    context.refresh();
    final buildContext = context.buildContext;
    if (buildContext.mounted) {
      final result = await showContextMenu<bool>(
        context: buildContext,
        position: localPosition,
        builder: buildElementsContextMenu(
          bloc,
          state,
          context.getImportService(),
          context.getExportService(),
          context.getClipboardManager(),
          position,
          camera.rotation,
          _selected,
          getSelectionRect(),
        ),
      );
      if (result ?? false) {
        _selected.clear();
        _updateSelectionRect();
        if (_returnToPreviousTool(bloc)) return;
      }
    }
    context.refresh();
  }

  @override
  bool onScaleStart(ScaleStartDetails details, EventContext context) {
    final pendingTransform = _pendingTransform;
    _pendingTransform = null;
    final pendingVertex = _pendingVertexDrag;
    _pendingVertexDrag = null;
    final toolState = context.getToolState();
    final inputState = context.getInputState();
    if (inputState.buttons == kSecondaryMouseButton &&
        toolState.temporaryHandler == null) {
      return false;
    }
    final cameraTransform = context.getCameraTransform();
    _syncSelectionRotation(cameraTransform);
    final globalPos = cameraTransform.localToGlobal(details.localFocalPoint);
    final editable = _vertexEditableSelectedRenderer;
    final vertexHit =
        pendingVertex?.vertexIndex ??
        _hitSelectedVertex(globalPos, cameraTransform.size);
    if (editable != null && vertexHit != null) {
      _clearFreeSelection();
      _activeVertexIndex = vertexHit;
      _vertexDragStartRenderer = editable;
      _previewVertexElement = editable.element;
      if (pendingVertex != null && pendingVertex.position != globalPos) {
        final snappedGlobal = _snapVertexGlobalPosition(globalPos, context);
        _previewVertexElement = updateElementVertex(
          editable.element,
          vertexHit,
          snappedGlobal,
          constrainLine: context.isShiftPressed,
        );
      }
      context.refreshForegrounds();
      return true;
    }
    final shouldTransform = _selectionManager.shouldTransform(
      globalPos,
      cameraTransform.size,
      context.getSettings().touchSensitivity,
    );
    if (pendingTransform != null || shouldTransform) {
      transform(
        context.getDocumentBloc(),
        pendingTransform != null
            ? pendingTransform.corner
            : _selectionManager.getCornerHit(
                globalPos,
                cameraTransform.size,
                context.getSettings().touchSensitivity,
              ),
        position: pendingTransform?.position ?? globalPos,
      );
      return true;
    }
    _rectangleSelectionRotation = cameraTransform.rotation;
    _rectangleFreeSelectionStart = data.mode == .rectangle ? globalPos : null;
    context.refresh();
    return true;
  }

  @override
  void onScaleStartAbort(ScaleStartDetails details, EventContext context) {
    if (_activeVertexIndex != null || _pendingVertexDrag != null) {
      _clearVertexDrag();
      context.refreshForegrounds();
    }
    super.onScaleStartAbort(details, context);
  }

  @override
  bool canChange(PointerDownEvent event, EventContext context) {
    final cameraTransform = context.getCameraTransform();
    _syncSelectionRotation(cameraTransform);
    final globalPos = cameraTransform.localToGlobal(event.localPosition);
    final vertexHit = _hitSelectedVertex(globalPos, cameraTransform.size);
    if (vertexHit != null) {
      _pendingVertexDrag = (position: globalPos, vertexIndex: vertexHit);
      _pendingTransform = null;
      return false;
    }
    _pendingVertexDrag = null;
    final selectionRect = getSelectionRect();
    final shouldTransform = _selectionManager.shouldTransform(
      globalPos,
      cameraTransform.size,
      context.getSettings().touchSensitivity,
    );
    if (shouldTransform) {
      _pendingTransform = (
        position: globalPos,
        corner: _selectionManager.getCornerHit(
          globalPos,
          cameraTransform.size,
          context.getSettings().touchSensitivity,
        ),
      );
    } else {
      _pendingTransform = null;
    }
    if (selectionRect != null && _selectionManager.contains(globalPos)) {
      return false;
    }
    if (shouldTransform) {
      return false;
    }
    return true;
  }

  void _updateTransformPosition(Offset position, EventContext context) {
    final camera = context.getCameraTransform();
    _selectionManager.updateModifiers(
      proportional: context.isShiftPressed,
      centered: context.isAltPressed,
    );
    _selectionManager.updateCurrentPosition(
      position,
      snapPosition: (target) => camera.localToGlobal(
        PointerManipulationHandler.calculatePointerPosition(
          context.getToolState(),
          camera.globalToLocal(target),
          context.viewportSize,
          camera,
        ),
      ),
    );
  }

  @override
  void onScaleUpdate(ScaleUpdateDetails details, EventContext context) {
    final globalPos = context.getCameraTransform().localToGlobal(
      details.localFocalPoint,
    );
    if (details.pointerCount > 1) return;
    if (_activeVertexIndex != null && _vertexDragStartRenderer != null) {
      final snappedGlobal = _snapVertexGlobalPosition(globalPos, context);
      _previewVertexElement = updateElementVertex(
        _vertexDragStartRenderer!.element,
        _activeVertexIndex!,
        snappedGlobal,
        constrainLine: context.isShiftPressed,
      );
      context.refreshForegrounds();
      return;
    }
    if (_selectionManager.isTransforming) {
      _updateTransformPosition(globalPos, context);
      context.refreshForegrounds();
      return;
    }
    final start = _rectangleFreeSelectionStart ?? globalPos;
    if (data.mode == .rectangle) {
      final angle = _rectangleSelectionRotation;
      final rect = Rect.fromPoints(start, globalPos.rotate(start, angle));
      _rectangleFreeSelection = RectSelectionForegroundRenderer(
        rect.shift(rect.center.rotate(start, -angle) - rect.center),
        rotation: -angle * 180 / pi,
      );
    } else {
      _rectangleFreeSelection = null;
    }
    if (data.mode == .lasso) {
      _lassoFreeSelection ??= [];
      _lassoFreeSelection!.add(globalPos);
    } else {
      _lassoFreeSelection = null;
    }
    context.refreshForegrounds();
  }

  @override
  void dispose(DocumentBloc bloc) {
    _submitVertexDrag(bloc);
    _submitTransform(bloc);
  }

  @override
  Future<void> onScaleEnd(ScaleEndDetails details, EventContext context) async {
    _pendingTransform = null;
    _pendingVertexDrag = null;

    if (_activeVertexIndex != null) {
      _submitVertexDrag(
        context.getDocumentBloc(),
        pageName: context.getState()?.pageName,
      );
      await context.refreshForegrounds();
      return;
    }

    final locks = context.getViewState().locks;

    final rectangleSelection = _rectangleFreeSelection;
    final lassoSelection = _lassoFreeSelection;

    final transformed = _submitTransform(context.getDocumentBloc());

    _clearFreeSelection();
    if (transformed != null) {
      _selected.clear();
      _selected.addAll(transformed);
      _updateSelectionRect();
      context.refreshForegrounds();
      return;
    }

    context.refreshForegrounds();
    if (!context.isCtrlPressed) {
      _selected.clear();
    }

    if (rectangleSelection != null && !rectangleSelection.rect.isEmpty) {
      final hits = await context.getDocumentBloc().rayCastRect(
        rectangleSelection.rect,
        rotation: rectangleSelection.rotation,
        useCollection: locks.lockCollection,
        useLayer: locks.lockLayer,
        hitElementMode: data.hitElementMode,
      );
      _selected.addAll(hits);
    } else if (lassoSelection != null && lassoSelection.isNotEmpty) {
      final hits = await context.getDocumentBloc().rayCastPolygon(
        lassoSelection,
        useCollection: locks.lockCollection,
        useLayer: locks.lockLayer,
        hitElementMode: data.hitElementMode,
      );
      _selected.addAll(hits);
    } else {
      _updateSelectionRect();
      return;
    }

    _updateSelectionRect();
    if (_selected.isEmpty && _returnToPreviousTool(context.getDocumentBloc())) {
      return;
    }
    context.refresh();
  }

  @override
  void onPointerHover(PointerHoverEvent event, EventContext context) {
    final transform = context.getCameraTransform();
    _syncSelectionRotation(transform);
    final globalPos = transform.localToGlobal(event.localPosition);
    _hoveringVertex = _hitSelectedVertex(globalPos, transform.size) != null;
    _selectionManager
      ..updateCurrentPosition(globalPos)
      ..updateCursor(
        transform.size,
        context.getSettings().touchSensitivity,
        transform.rotation,
      );
    context.refreshForegrounds();
  }

  @override
  void onPointerUp(PointerUpEvent event, EventContext context) {
    Focus.of(context.buildContext).requestFocus();
  }

  @override
  MouseCursor? get cursor {
    if (_activeVertexIndex != null) return SystemMouseCursors.grabbing;
    if (_hoveringVertex) return SystemMouseCursors.grab;
    return _selectionManager.cursor;
  }

  Future<void> copySelection(
    DocumentBloc bloc,
    ClipboardManager clipboardManager, [
    bool cut = false,
  ]) async {
    final state = bloc.state;
    if (state is! DocumentLoadSuccess) return;
    final point = getSelectionRect()?.topLeft;
    if (point == null) return;
    final camera = bloc.editorController.transformCubit.state;
    if (camera.rotation != 0) _updateSelectionRect(-camera.rotation);
    final placement = camera.rotation == 0
        ? CameraTransform(1, -point)
        : CameraTransform(
            1,
            -_selectionManager.selection.topLeft,
            1,
            -camera.rotation,
          );
    final selection = _selected.toList();
    final page = DocumentPage(
      layers: [
        DocumentLayer(
          id: createUniqueId(),
          content: selection
              .map((renderer) => placeImportedElement(renderer, placement))
              .toList(),
        ),
      ],
    );
    final copied = await writeClipboardData(
      clipboardManager,
      AssetFileType.page,
      utf8.encode(json.encode(page.toDataJson(state.data))),
    );
    if (!copied || bloc.isClosed) return;
    if (cut) {
      bloc.add(
        ElementsRemoved(
          selection.map((renderer) => renderer.element.id).nonNulls.toList(),
          pageName: state.pageName,
        ),
      );
    }
    _selected.removeWhere(selection.contains);
    _updateSelectionRect();
    if (_selected.isEmpty && _returnToPreviousTool(bloc)) return;
    bloc.refresh();
  }

  void selectAll(
    DocumentBloc bloc, [
    bool Function(Renderer<PadElement>)? filter,
  ]) {
    final state = bloc.state;
    if (state is! DocumentLoadSuccess) return;
    _selected.clear();
    _selected.addAll(
      bloc.editorController.rendererCubit.renderers.where(
        (e) => filter?.call(e) ?? true,
      ),
    );
    _updateSelectionRect();
    bloc.refreshForegrounds();
  }

  @override
  Map<Type, Action<Intent>> getActions(BuildContext context) {
    final bloc = context.read<DocumentBloc>();
    final clipboardManager = context.read<ClipboardManager>();

    return {
      ...super.getActions(context),
      SelectAllTextIntent: CallbackAction<SelectAllTextIntent>(
        onInvoke: (intent) => selectAll(bloc),
      ),
      DeleteCharacterIntent: CallbackAction<DeleteCharacterIntent>(
        onInvoke: (intent) {
          final state = bloc.state;
          if (state is! DocumentLoadSuccess) return null;
          context.read<DocumentBloc>().add(
            ElementsRemoved(
              _selected.map((r) => r.element.id).nonNulls.toList(),
              pageName: bloc.state.pageName,
            ),
          );
          _selected.clear();
          _updateSelectionRect();
          if (_returnToPreviousTool(bloc)) return null;
          bloc.refreshForegrounds();
          return null;
        },
      ),
      CopySelectionTextIntent: CallbackAction<CopySelectionTextIntent>(
        onInvoke: (intent) {
          copySelection(bloc, clipboardManager, intent.collapseSelection);
          return null;
        },
      ),
    };
  }

  List<Renderer<PadElement>> get selectedElements =>
      List.unmodifiable(_selected);

  Future<void> selectElements(
    DocumentBloc bloc,
    Iterable<Renderer<PadElement>> elements, {
    bool returnOnClear = false,
  }) async {
    final state = bloc.state;
    if (state is! DocumentLoadSuccess) return;
    _clearFreeSelection();
    _clearVertexDrag();
    _selected
      ..clear()
      ..addAll(elements);
    _returnOnClear = returnOnClear;
    _updateSelectionRect(-bloc.editorController.transformCubit.state.rotation);
    await bloc.refreshForegrounds();
  }

  bool _returnToPreviousTool(DocumentBloc bloc) {
    if (!_returnOnClear) return false;
    final controller = bloc.editorController;
    if (!identical(controller.toolCubit.state.temporaryHandler, this)) {
      return false;
    }
    _returnOnClear = false;
    controller.toolCubit.resetTemporaryHandler(
      bloc,
      true,
      controller.rendererCubit,
    );
    unawaited(bloc.refreshForegrounds());
    return true;
  }

  void clearSelection(DocumentBloc bloc) {
    _clearVertexDrag();
    _selected.clear();
    _updateSelectionRect();
    if (_returnToPreviousTool(bloc)) return;
    bloc.refreshForegrounds();
  }
}
