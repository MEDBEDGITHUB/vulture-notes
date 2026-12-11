part of 'handler.dart';

class StampHandler extends PastingHandler<StampTool> {
  Rect rect = .zero;
  List<Renderer<PadElement>>? _elements;
  NamedItem<ButterflyComponent>? _loadedComponent;
  bool _disposed = false;

  StampHandler(super.data);

  @visibleForTesting
  List<Renderer<PadElement>>? get loadedElements => _elements;

  @override
  bool get canPreparePaste => data.component != null;

  @override
  set data(StampTool value) {
    final previous = super.data;
    super.data = value;
    if (previous.component != value.component) {
      _clearLoadedComponent();
    }
  }

  void _disposeElements(List<Renderer<PadElement>>? elements) {
    if (elements == null) return;
    for (final element in elements) {
      element.dispose();
    }
  }

  void _clearLoadedComponent() {
    _disposeElements(_elements);
    _elements = null;
    _loadedComponent = null;
    rect = Rect.zero;
    resetPreparedPaste();
  }

  @override
  Future<void> preparePaste(EventContext context) async {
    final target = data.component;
    if (target == null) {
      _clearLoadedComponent();
      return;
    }
    if (_loadedComponent != target) {
      _clearLoadedComponent();
    } else if (_elements != null) {
      return;
    }
    final state = context.getState();
    if (state == null) {
      resetPreparedPaste();
      return;
    }
    await _loadComponent(
      target,
      context.getEditorController().transformCubit,
      state.data,
      state.assetService,
      state.page,
    );
  }

  ButterflyComponent? getComponent() => data.component?.item;

  Future<void> _loadComponent(
    NamedItem<ButterflyComponent> target,
    TransformCubit transformCubit,
    NoteData document,
    AssetService assetService,
    DocumentPage page,
  ) async {
    final elements = await Future.wait(
      target.item.elements.map(Renderer.fromInstance).map((e) async {
        await e.setup(transformCubit, document, assetService, page);
        return e;
      }),
    );
    if (_disposed || data.component != target) {
      _disposeElements(elements);
      return;
    }
    _disposeElements(_elements);
    _elements = elements;
    _loadedComponent = target;
    rect =
        elements
            .map((e) => e.expandedRect ?? e.rect)
            .nonNulls
            .fold<Rect?>(
              null,
              (value, element) => value?.expandToInclude(element) ?? element,
            ) ??
        Rect.zero;
  }

  @override
  void dispose(DocumentBloc bloc) {
    _disposed = true;
    _clearLoadedComponent();
    super.dispose(bloc);
  }

  @override
  PreferredSizeWidget getToolbar(DocumentBloc bloc) => ComponentsToolbarView(
    component: data.component,
    onChanged: (value) {
      final state = bloc.state;
      if (state is! DocumentLoaded) return;
      bloc.add(ToolsChanged([data.copyWith(component: value)]));
    },
  );
  @override
  MouseCursor get cursor => SystemMouseCursors.click;
  @override
  bool get showHoverPreview => true;
  @override
  bool get shouldNormalize => true;
  @override
  double get constraintedAspectRatio =>
      rect.width > 0 && rect.height > 0 ? rect.width / rect.height : 0;

  @visibleForTesting
  static (double, double) calculateScale(Rect sourceRect, Rect targetRect) {
    if (sourceRect.isEmpty ||
        (targetRect.width.abs() < precisionErrorTolerance &&
            targetRect.height.abs() < precisionErrorTolerance)) {
      return (1, 1);
    }
    return (
      targetRect.width / sourceRect.width,
      targetRect.height / sourceRect.height,
    );
  }

  @override
  List<PadElement> transformElements(
    Rect rect,
    String collection,
    EditorController cubit,
  ) {
    final elements = _elements;
    if (elements == null || elements.isEmpty) return [];

    final sourceRect = this.rect;
    final (scaleX, scaleY) = calculateScale(sourceRect, rect);
    final isPointPlacement =
        rect.width.abs() < precisionErrorTolerance &&
        rect.height.abs() < precisionErrorTolerance;
    final sourceAnchor = isPointPlacement
        ? sourceRect.center
        : sourceRect.topLeft;

    Offset applyScaleAndTranslate(Offset original) {
      final relative = original - sourceAnchor;
      return Offset(relative.dx * scaleX, relative.dy * scaleY) + rect.topLeft;
    }

    return elements
        .map((renderer) {
          // Map every element's pivot through the same group transform. Stroke
          // padding and existing rotation must not shift individual elements.
          final center = (renderer.rect ?? Rect.zero).center;
          return renderer
                  .transform(
                    center: applyScaleAndTranslate(center),
                    scaleX: scaleX,
                    scaleY: scaleY,
                    relative: true,
                  )
                  ?.element ??
              renderer.element;
        })
        .map((element) => element.copyWith(id: createUniqueId()))
        .toList();
  }
}
