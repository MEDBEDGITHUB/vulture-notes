part of 'handler.dart';

const double kStampSnapGridPx = 8.0;
const double kStampAngleStepDegrees = 15.0;
const double kChemistryBondAngleStepDegrees = 30.0;
const double kStampTapDragThresholdPx = 16.0;

/// Snaps a single canvas coordinate [value] to the stamp placement grid
/// (`8.0 px` by default).
double snapStampCoordinate(double value, {double grid = kStampSnapGridPx}) =>
    (value / grid).round() * grid;

/// Snaps a canvas [Offset] to the stamp placement grid (`8.0 px` by default).
Offset snapStampOffset(Offset offset, {double grid = kStampSnapGridPx}) =>
    Offset(
      snapStampCoordinate(offset.dx, grid: grid),
      snapStampCoordinate(offset.dy, grid: grid),
    );

/// Snaps [radians] to 30° increments when [isChemistryBond] is true, or to 15°
/// increments for all other stamps.
double snapStampAngle(double radians, {bool isChemistryBond = false}) {
  final stepDegrees = isChemistryBond
      ? kChemistryBondAngleStepDegrees
      : kStampAngleStepDegrees;
  final stepRadians = stepDegrees * pi / 180.0;
  return (radians / stepRadians).round() * stepRadians;
}

/// Returns true when [name] identifies a chemistry bond stamp (e.g. `bond-*`,
/// `bond_*`, or namespaced `Chemistry.bfly/bond-*`) that snaps to 30°
/// increments instead of the standard 15° stamp increment.
bool isChemistryBondStamp(String? name) {
  if (name == null) return false;
  final trimmed = name.trim().toLowerCase();
  if (trimmed.isEmpty) return false;
  final segment = trimmed.split('/').last;
  return segment.startsWith('bond-') ||
      segment.startsWith('bond_') ||
      segment == 'bond';
}

SRGBColor _srgbFromNoteColor(Color color) => SRGBColor.from(
  r: (color.r * 255).round(),
  g: (color.g * 255).round(),
  b: (color.b * 255).round(),
  a: (color.a * 255).round(),
);

/// Coordinates "Tap to place" quick-label placement between [QuickLabelsBar]
/// and [StampHandler].
///
/// When [pendingLabel] holds a non-empty label string, tapping anywhere on the
/// canvas with [StampHandler] inserts an editable [TextElement] at that exact
/// canvas point (snapped to 8 px when [StampSnapController] is enabled) and
/// clears [pendingLabel].
class PendingQuickLabelController {
  static final PendingQuickLabelController instance =
      PendingQuickLabelController();

  final ValueNotifier<String?> pendingLabel = ValueNotifier<String?>(null);
  final ValueNotifier<bool> tapToPlaceMode = ValueNotifier<bool>(false);
  SRGBColor? _pendingInk;

  String? get label => pendingLabel.value;
  bool get hasPendingLabel =>
      pendingLabel.value != null && pendingLabel.value!.isNotEmpty;
  bool get isTapToPlaceEnabled => tapToPlaceMode.value;

  SRGBColor get pendingInk =>
      _pendingInk ?? _srgbFromNoteColor(NoteColors.light.ink);

  void setTapToPlaceMode(bool enabled) {
    if (tapToPlaceMode.value != enabled) {
      tapToPlaceMode.value = enabled;
    }
    if (!enabled) {
      clear();
    }
  }

  void toggleTapToPlaceMode() => setTapToPlaceMode(!tapToPlaceMode.value);

  void arm(String label, {Color? inkColor}) {
    if (label.isEmpty) {
      clear();
      return;
    }
    _pendingInk = inkColor == null ? null : _srgbFromNoteColor(inkColor);
    pendingLabel.value = label;
  }

  void clear() {
    _pendingInk = null;
    if (pendingLabel.value != null) {
      pendingLabel.value = null;
    }
  }

  @visibleForTesting
  void resetForTest({bool tapToPlace = false, String? label}) {
    _pendingInk = null;
    tapToPlaceMode.value = tapToPlace;
    pendingLabel.value = label;
  }
}

/// Manages the 8px grid snap preference for [StampHandler], persisted in
/// [SharedPreferences] under `'vulture_stamp_snap'` with a safe in-memory
/// fallback when persistence is unavailable (e.g. unit tests).
class StampSnapController {
  static const String prefsKey = 'vulture_stamp_snap';

  static final StampSnapController instance = StampSnapController();

  final ValueNotifier<bool> snapEnabled;
  Offset? lastPlacedStampCenter;
  bool _loaded = false;
  Future<void>? _loading;

  StampSnapController({bool initialEnabled = true})
    : snapEnabled = ValueNotifier<bool>(initialEnabled);

  bool get enabled => snapEnabled.value;

  Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    return _loading ??= _loadInternal();
  }

  Future<void> _loadInternal() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool(prefsKey);
      _loaded = true;
      if (saved != null && snapEnabled.value != saved) {
        snapEnabled.value = saved;
      }
    } catch (_) {
      // Safe fallback when SharedPreferences is unavailable (e.g. unit tests).
      _loaded = true;
    } finally {
      _loading = null;
    }
  }

  Future<void> setEnabled(bool enabled) async {
    _loaded = true;
    if (snapEnabled.value != enabled) {
      snapEnabled.value = enabled;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefsKey, enabled);
    } catch (_) {
      // Safe fallback when SharedPreferences is unavailable.
    }
  }

  Future<void> toggle() => setEnabled(!snapEnabled.value);

  @visibleForTesting
  void resetForTest({bool enabled = true}) {
    _loaded = false;
    _loading = null;
    snapEnabled.value = enabled;
    lastPlacedStampCenter = null;
  }
}

class StampHandler extends PastingHandler<StampTool> {
  Rect rect = .zero;
  List<Renderer<PadElement>>? _elements;
  NamedItem<ButterflyComponent>? _loadedComponent;
  bool _disposed = false;
  double _rotationRadians = 0;
  double _dragRotationRadians = 0;
  Offset? _lastTransformedCenter;
  bool _lastTransformWasQuickLabel = false;

  StampHandler(super.data);

  @visibleForTesting
  List<Renderer<PadElement>>? get loadedElements => _elements;

  /// Snaps [radians] to 30° for chemistry bond stamps and 15° for other stamps
  /// whenever [StampSnapController.instance] is enabled.
  double snapAngleForCurrentStamp(double radians) {
    if (!StampSnapController.instance.enabled) return radians;
    return snapStampAngle(
      radians,
      isChemistryBond: isChemistryBondStamp(data.component?.name),
    );
  }

  /// Effective stamp placement rotation in radians.
  double get rotationRadians {
    final total = _rotationRadians + _dragRotationRadians;
    return total == 0 ? 0.0 : snapAngleForCurrentStamp(total);
  }

  /// Sets an explicit placement rotation (in radians) for the current stamp.
  void setRotationRadians(double radians) {
    _rotationRadians = radians == 0 ? 0.0 : snapAngleForCurrentStamp(radians);
  }

  /// Rotates the current stamp by [deltaRadians].
  void rotateBy(double deltaRadians) {
    setRotationRadians(_rotationRadians + deltaRadians);
  }

  @override
  bool get canPreparePaste =>
      !PendingQuickLabelController.instance.hasPendingLabel &&
      data.component != null;

  @override
  set data(StampTool value) {
    final previous = super.data;
    super.data = value;
    if (value.component != null) {
      PendingQuickLabelController.instance.clear();
    }
    if (previous.component != value.component) {
      _rotationRadians = 0;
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
    _dragRotationRadians = 0;
    _firstPos = null;
    _secondPos = null;
    _hoverPos = null;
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
    PendingQuickLabelController.instance.clear();
    super.dispose(bloc);
  }

  @override
  PreferredSizeWidget getToolbar(DocumentBloc bloc) => ComponentsToolbarView(
    component: data.component,
    onChanged: (value) {
      final state = bloc.state;
      if (state is! DocumentLoaded) return;
      if (value != null) {
        PendingQuickLabelController.instance.clear();
      }
      final updated = data.copyWith(component: value);
      data = updated;
      bloc.add(ToolsChanged([updated]));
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
      PendingQuickLabelController.instance.hasPendingLabel
      ? 0
      : (rect.width > 0 && rect.height > 0 ? rect.width / rect.height : 0);

  @override
  void onPointerHover(PointerHoverEvent event, EventContext context) {
    _dragRotationRadians = 0;
    super.onPointerHover(event, context);
  }

  @override
  void onPointerExit(PointerExitEvent event, EventContext context) {
    if (_hoverPos != null) {
      _hoverPos = null;
      context.refreshForegrounds();
    }
    super.onPointerExit(event, context);
  }

  @override
  void resetInput(DocumentBloc bloc) {
    _dragRotationRadians = 0;
    _hoverPos = null;
    _firstPos = null;
    _secondPos = null;
    super.resetInput(bloc);
  }

  @override
  Future<void> onTapUp(TapUpDetails details, EventContext context) async {
    _dragRotationRadians = 0;
    _lastTransformedCenter = null;
    _lastTransformWasQuickLabel = false;
    final hadPendingLabel =
        PendingQuickLabelController.instance.hasPendingLabel;
    await super.onTapUp(details, context);
    if (hadPendingLabel && _lastTransformWasQuickLabel) {
      PendingQuickLabelController.instance.clear();
    } else if (!hadPendingLabel && _lastTransformedCenter != null) {
      StampSnapController.instance.lastPlacedStampCenter =
          _lastTransformedCenter;
    }
    _lastTransformedCenter = null;
    _lastTransformWasQuickLabel = false;
  }

  @override
  bool onScaleStart(ScaleStartDetails details, EventContext context) {
    _dragRotationRadians = 0;
    return super.onScaleStart(details, context);
  }

  @override
  void onScaleUpdate(ScaleUpdateDetails details, EventContext context) {
    if (details.rotation != 0) {
      _dragRotationRadians = snapAngleForCurrentStamp(details.rotation);
    }
    super.onScaleUpdate(details, context);
  }

  @override
  Future<void> onScaleEnd(ScaleEndDetails details, EventContext context) async {
    _lastTransformedCenter = null;
    _lastTransformWasQuickLabel = false;
    final hadPendingLabel =
        PendingQuickLabelController.instance.hasPendingLabel;
    final hadPlacement = currentlyPasting;
    await _preparePaste(context);
    if (hadPlacement && !_disposed) {
      _createElements(context.getDocumentBloc(), context);
    }
    if (hadPlacement && hadPendingLabel && _lastTransformWasQuickLabel) {
      PendingQuickLabelController.instance.clear();
    } else if (hadPlacement &&
        !hadPendingLabel &&
        _lastTransformedCenter != null) {
      StampSnapController.instance.lastPlacedStampCenter =
          _lastTransformedCenter;
    }
    _dragRotationRadians = 0;
    _lastTransformedCenter = null;
    _lastTransformWasQuickLabel = false;
    super.onScaleEnd(details, context);
  }

  @override
  void onScaleStartAbort(ScaleStartDetails details, EventContext context) {
    _dragRotationRadians = 0;
    super.onScaleStartAbort(details, context);
  }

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
    final pendingLabel =
        PendingQuickLabelController.instance.pendingLabel.value;
    if (pendingLabel != null && pendingLabel.isNotEmpty) {
      final snapEnabled = StampSnapController.instance.enabled;
      final isExactPoint =
          rect.width.abs() < precisionErrorTolerance &&
          rect.height.abs() < precisionErrorTolerance;
      final rawAnchor = isExactPoint ? rect.topLeft : rect.center;
      final position = snapEnabled ? snapStampOffset(rawAnchor) : rawAnchor;
      final ink = PendingQuickLabelController.instance.pendingInk;
      _lastTransformWasQuickLabel = true;
      _lastTransformedCenter = null;
      return [
        TextElement(
          id: createUniqueId(),
          position: Point<double>(position.dx, position.dy),
          scale: 1.0,
          foreground: ink,
          collection: collection,
          area: text.TextArea(
            paragraph: text.TextParagraph(
              textSpans: [
                text.InlineSpan.text(
                  text: pendingLabel,
                  property: text.SpanProperty.defined(size: 18.0, color: ink),
                ),
              ],
            ),
          ),
        ),
      ];
    }

    _lastTransformWasQuickLabel = false;
    final elements = _elements;
    if (elements == null || elements.isEmpty) {
      _lastTransformedCenter = null;
      return [];
    }

    final sourceRect = this.rect;
    final rawViewportScale = cubit.transformCubit.state.size;
    final viewportScale = rawViewportScale.isFinite && rawViewportScale > 0
        ? rawViewportScale
        : 1.0;
    final maxScreenExtent =
        max(rect.width.abs(), rect.height.abs()) * viewportScale;
    final isPointPlacement = maxScreenExtent < kStampTapDragThresholdPx;
    final (scaleX, scaleY) = isPointPlacement
        ? (1.0, 1.0)
        : calculateScale(sourceRect, rect);
    final isExactPoint =
        rect.width.abs() < precisionErrorTolerance &&
        rect.height.abs() < precisionErrorTolerance;
    final pointAnchor = isExactPoint ? rect.topLeft : rect.center;
    final sourceAnchor = isPointPlacement
        ? sourceRect.center
        : sourceRect.topLeft;
    final snapEnabled = StampSnapController.instance.enabled;
    final targetOrigin = isPointPlacement
        ? (snapEnabled ? snapStampOffset(pointAnchor) : pointAnchor)
        : rect.topLeft;
    _lastTransformedCenter = isPointPlacement ? targetOrigin : rect.center;

    final effectiveRotationRadians = rotationRadians;
    final rotationDegrees = effectiveRotationRadians * 180.0 / pi;
    final groupCenter = isPointPlacement ? targetOrigin : rect.center;

    Offset applyScaleAndTranslate(Offset original) {
      final relative = original - sourceAnchor;
      final scaled =
          Offset(relative.dx * scaleX, relative.dy * scaleY) + targetOrigin;
      if (effectiveRotationRadians == 0) return scaled;
      return scaled.rotate(groupCenter, effectiveRotationRadians);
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
                    rotation: rotationDegrees,
                    relative: true,
                  )
                  ?.element ??
              renderer.element;
        })
        .map(
          (element) =>
              element.copyWith(id: createUniqueId(), collection: collection),
        )
        .toList();
  }
}
