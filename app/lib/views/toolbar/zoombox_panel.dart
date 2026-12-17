import 'dart:async';
import 'dart:math' as math;

import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/helpers/color.dart';
import 'package:butterfly/models/eraser_filter.dart';
import 'package:butterfly/models/tape_model.dart';
import 'package:butterfly/models/viewport.dart';
import 'package:butterfly/renderers/renderer.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly/view_painter.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Supported magnification presets for the Zoombox writing window.
const List<double> kZoomboxZoomPresets = [2.0, 2.5, 3.0];

/// Default Zoombox magnification factor.
const double kZoomboxDefaultZoom = 2.5;

/// Horizontal manual step ratio (~70% of focus box width).
const double kZoomboxHorizontalStepFactor = 0.70;

/// Vertical new-line manual step ratio (~85% of focus box height).
const double kZoomboxNewLineStepFactor = 0.85;

/// Computes the exact uniform-scale [CameraTransform] mapping pointer coordinates
/// inside a Zoombox panel of size [panelCanvasSize] onto [focusWorldRect].
CameraTransform computeZoomboxTransform(
  Rect focusWorldRect,
  Size panelCanvasSize,
) {
  if (panelCanvasSize.isEmpty ||
      focusWorldRect.width <= 0 ||
      focusWorldRect.height <= 0) {
    return const CameraTransform();
  }
  final scaleX = panelCanvasSize.width / focusWorldRect.width;
  final scaleY = panelCanvasSize.height / focusWorldRect.height;
  final scale = math.min(scaleX, scaleY);
  if (!scale.isFinite || scale <= 0) return const CameraTransform();
  final visibleWorldWidth = panelCanvasSize.width / scale;
  final visibleWorldHeight = panelCanvasSize.height / scale;
  final origin = Offset(
    focusWorldRect.center.dx - visibleWorldWidth / 2,
    focusWorldRect.center.dy - visibleWorldHeight / 2,
  );
  return CameraTransform(1.0, origin, scale, 0.0);
}

/// Controller for the Zoombox magnified writing window.
///
/// Strictly manual navigation ONLY (`moveLeft`, `moveRight`, `newLine`,
/// `moveTo`, `dragBy`, `setZoom`) — zero auto-advance timers or triggers.
class ZoomboxController extends ChangeNotifier {
  bool _open;
  double _zoom;
  Rect _focusRect;
  double _lineStartX;

  ZoomboxController({
    bool isOpen = false,
    double zoomFactor = kZoomboxDefaultZoom,
    Rect focusWorldRect = const Rect.fromLTWH(40, 60, 260, 108),
  }) : _open = isOpen,
       _zoom = zoomFactor.clamp(1.5, 4.0).toDouble(),
       _focusRect = focusWorldRect,
       _lineStartX = focusWorldRect.left;

  bool get isOpen => _open;
  double get zoomFactor => _zoom;
  Rect get focusWorldRect => _focusRect;
  double get lineStartX => _lineStartX;

  /// Opens the Zoombox panel, optionally initializing [focusWorldRect] to a
  /// sensible region inside the current viewport.
  void open({
    Rect? initialRect,
    CameraTransform? transform,
    Size? viewportSize,
  }) {
    if (initialRect != null && !initialRect.isEmpty) {
      _focusRect = initialRect;
      _lineStartX = initialRect.left;
    } else if (transform != null &&
        viewportSize != null &&
        !viewportSize.isEmpty) {
      final scale = transform.size > 0 ? transform.size : 1.0;
      final visibleWorld = transform.localToGlobalRect(
        Offset.zero & viewportSize,
      );
      final targetWidth = (viewportSize.width / _zoom / scale)
          .clamp(140.0, math.max(140.0, visibleWorld.width * 0.72))
          .toDouble();
      final targetHeight = (targetWidth * 0.36)
          .clamp(64.0, math.max(64.0, visibleWorld.height * 0.36))
          .toDouble();
      final left = visibleWorld.left + visibleWorld.width * 0.10;
      final top = visibleWorld.top + visibleWorld.height * 0.22;
      _focusRect = Rect.fromLTWH(left, top, targetWidth, targetHeight);
      _lineStartX = left;
    }
    _open = true;
    notifyListeners();
  }

  void close() {
    if (!_open) return;
    _open = false;
    notifyListeners();
  }

  void toggle({CameraTransform? transform, Size? viewportSize}) {
    if (_open) {
      close();
    } else {
      open(transform: transform, viewportSize: viewportSize);
    }
  }

  /// Manually steps the focus frame left by ~70% of its width.
  void moveLeft() {
    _focusRect = _focusRect.shift(
      Offset(-_focusRect.width * kZoomboxHorizontalStepFactor, 0),
    );
    notifyListeners();
  }

  /// Manually steps the focus frame right by ~70% of its width.
  void moveRight() {
    _focusRect = _focusRect.shift(
      Offset(_focusRect.width * kZoomboxHorizontalStepFactor, 0),
    );
    notifyListeners();
  }

  /// Manually resets X to [lineStartX] and steps Y down by ~85% of box height.
  void newLine() {
    _focusRect = Rect.fromLTWH(
      _lineStartX,
      _focusRect.top + _focusRect.height * kZoomboxNewLineStepFactor,
      _focusRect.width,
      _focusRect.height,
    );
    notifyListeners();
  }

  /// Moves the focus frame to [topLeft] in world coordinates.
  void moveTo(Offset topLeft, {bool updateLineStart = false}) {
    _focusRect = Rect.fromLTWH(
      topLeft.dx,
      topLeft.dy,
      _focusRect.width,
      _focusRect.height,
    );
    if (updateLineStart) {
      _lineStartX = topLeft.dx;
    }
    notifyListeners();
  }

  /// Drags the focus frame by [worldDelta] in world coordinates.
  void dragBy(Offset worldDelta, {bool updateLineStart = true}) {
    _focusRect = _focusRect.shift(worldDelta);
    if (updateLineStart) {
      _lineStartX = _focusRect.left;
    }
    notifyListeners();
  }

  /// Sets the magnification factor (`2.0`, `2.5`, `3.0`) and rescales
  /// [focusWorldRect] inversely around its center so the frame reflects the
  /// exact magnified world region.
  void setZoom(double factor) {
    final clamped = factor.clamp(1.5, 4.0).toDouble();
    if ((clamped - _zoom).abs() < 1e-6) return;
    final ratio = _zoom / clamped;
    final center = _focusRect.center;
    final nextWidth = (_focusRect.width * ratio).clamp(80.0, 900.0).toDouble();
    final nextHeight = (_focusRect.height * ratio)
        .clamp(40.0, 450.0)
        .toDouble();
    _zoom = clamped;
    _focusRect = Rect.fromCenter(
      center: center,
      width: nextWidth,
      height: nextHeight,
    );
    notifyListeners();
  }
}

/// Draggable focus frame rendered over the main canvas showing the exact world
/// area magnified by [ZoomboxDockedPanel].
class ZoomboxFocusFrameOverlay extends StatelessWidget {
  final ZoomboxController controller;
  final TransformCubit? transformCubit;

  const ZoomboxFocusFrameOverlay({
    super.key,
    required this.controller,
    this.transformCubit,
  });

  TransformCubit? _resolveTransformCubit(BuildContext context) {
    if (transformCubit != null) return transformCubit;
    try {
      return context.read<TransformCubit>();
    } catch (_) {
      return null;
    }
  }

  String _formatZoom(double zoom) =>
      zoom == zoom.roundToDouble() ? '${zoom.round()}x' : '${zoom}x';

  Widget _buildFrame(BuildContext context, CameraTransform transform) {
    if (!controller.isOpen) return const SizedBox.shrink();

    final colors = NoteColors.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    final screenRect = transform.globalToLocalRect(controller.focusWorldRect);
    final width = math.max(screenRect.width, 32.0);
    final height = math.max(screenRect.height, 24.0);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: screenRect.left,
          top: screenRect.top,
          width: width,
          height: height,
          child: GestureDetector(
            key: const Key('zoombox-focus-frame'),
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (details) {
              final worldDelta = transform.localToGlobalDelta(details.delta);
              controller.dragBy(worldDelta);
            },
            child: MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(kRadiusCard),
                  border: Border.all(color: primary, width: 2.0),
                ),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Container(
                    margin: const EdgeInsets.all(4),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: primary,
                      borderRadius: BorderRadius.circular(kRadiusChip),
                      boxShadow: notePageShadow(colors),
                    ),
                    child: Text(
                      _formatZoom(controller.zoomFactor),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: onPrimary,
                        height: 1.2,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cubit = _resolveTransformCubit(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.isOpen) return const SizedBox.shrink();
        if (cubit == null) {
          return _buildFrame(context, const CameraTransform());
        }
        return BlocBuilder<TransformCubit, CameraTransform>(
          bloc: cubit,
          builder: (context, transform) => _buildFrame(context, transform),
        );
      },
    );
  }
}

/// Docked bottom panel (~28% screen height) with manual navigation micro-bar
/// (`←`, `→`, `↵`, `2x / 2.5x / 3x`, Close) and a live magnified canvas where
/// drawing with active Pen / Highlighter / Eraser maps directly to exact world
/// coordinates on [DocumentBloc].
class ZoomboxDockedPanel extends StatefulWidget {
  final ZoomboxController controller;
  final VoidCallback? onClose;
  final double? height;
  final DocumentBloc? documentBloc;
  final EditorController? editorController;
  final TransformCubit? transformCubit;
  final Map<String, dynamic>? Function()? audioTagProvider;

  const ZoomboxDockedPanel({
    super.key,
    required this.controller,
    this.onClose,
    this.height,
    this.documentBloc,
    this.editorController,
    this.transformCubit,
    this.audioTagProvider,
  });

  @override
  State<ZoomboxDockedPanel> createState() => _ZoomboxDockedPanelState();
}

List<List<PathPoint>>? _cutStrokePoints(
  List<PathPoint> points,
  Offset center,
  double radius,
) {
  if (points.isEmpty || radius <= 0 || !radius.isFinite) return null;
  final radiusSq = radius * radius;
  bool isOutside(PathPoint p) {
    final dx = p.x - center.dx;
    final dy = p.y - center.dy;
    return dx * dx + dy * dy >= radiusSq;
  }

  final fragments = <List<PathPoint>>[];
  var current = <PathPoint>[];
  var changed = false;
  for (final p in points) {
    if (isOutside(p)) {
      current.add(p);
    } else {
      changed = true;
      if (current.length >= 2) {
        fragments.add(current);
      }
      current = <PathPoint>[];
    }
  }
  if (!changed) return null;
  if (current.length >= 2) {
    fragments.add(current);
  }
  return fragments;
}

class _ZoomboxDockedPanelState extends State<ZoomboxDockedPanel> {
  int? _activePointer;
  PenElement? _activeStroke;
  List<PathPoint> _activePoints = [];
  Offset? _lastErasedWorld;

  DocumentBloc? _resolveBloc(BuildContext context) {
    if (widget.documentBloc != null) return widget.documentBloc;
    try {
      return context.read<DocumentBloc>();
    } catch (_) {
      return null;
    }
  }

  EditorController? _resolveEditorController(BuildContext context) {
    if (widget.editorController != null) return widget.editorController;
    try {
      return context.read<EditorController>();
    } catch (_) {
      return null;
    }
  }

  TransformCubit? _resolveTransformCubit(BuildContext context) {
    if (widget.transformCubit != null) return widget.transformCubit;
    try {
      return context.read<TransformCubit>();
    } catch (_) {
      return null;
    }
  }

  SettingsCubit? _resolveSettingsCubit(BuildContext context) {
    try {
      return context.read<SettingsCubit>();
    } catch (_) {
      return null;
    }
  }

  Handler? _activeHandler(BuildContext context) {
    final controller = _resolveEditorController(context);
    if (controller == null) return null;
    return controller.toolCubit.state.temporaryHandler ??
        controller.toolCubit.state.handler;
  }

  PenTool _resolvePenTool(BuildContext context, DocumentLoadSuccess state) {
    final handler = _activeHandler(context);
    if (handler is PenHandler) return handler.data;
    for (final tool in state.info.tools) {
      if (tool is PenTool) return tool;
    }
    return PenTool(
      property: PenProperty(
        strokeWidth: 3.0,
        paint: ElementPaint.solid(color: getDefaultInkForPage(state.page)),
      ),
    );
  }

  double _resolvePressure(BuildContext context, PointerEvent event) {
    final settings = _resolveSettingsCubit(context)?.state;
    if (settings?.ignorePressure == IgnorePressure.always) return 1.0;
    if (event.pressureMin == event.pressureMax || event.pressure <= 0) {
      return 1.0;
    }
    return event.pressure;
  }

  void _handlePointerDown(
    PointerDownEvent event,
    CameraTransform zoomTransform,
  ) {
    if (_activePointer != null) return;
    final bloc = _resolveBloc(context);
    if (bloc == null || bloc.isClosed) return;
    final state = bloc.state;
    if (state is! DocumentLoadSuccess) return;

    final editorController = _resolveEditorController(context);
    final penOnlyInput =
        editorController?.inputCubit.effectivePenOnlyInput ?? false;
    if (penOnlyInput &&
        event.kind != PointerDeviceKind.stylus &&
        event.kind != PointerDeviceKind.invertedStylus) {
      return;
    }

    final worldPos = zoomTransform.localToGlobal(event.localPosition);
    if (!bloc.isInBounds(worldPos)) return;

    _activePointer = event.pointer;
    final handler = _activeHandler(context);

    if (handler is EraserHandler) {
      _lastErasedWorld = null;
      unawaited(_eraseAtWorld(bloc, state, handler.data, worldPos));
      return;
    }

    final penTool = _resolvePenTool(context, state);
    final mainScale = _resolveTransformCubit(context)?.state.size ?? 1.0;
    final strokeWidth =
        penTool.property.strokeWidth /
        (penTool.zoomDependent && mainScale > 0 ? mainScale : 1.0);
    final pressure = _resolvePressure(context, event);
    final firstPoint = PathPoint(worldPos.dx, worldPos.dy, pressure);

    final audioTag =
        widget.audioTagProvider?.call() ?? PenHandler.currentStrokeAudioTag();
    final extra = audioTag != null
        ? <String, dynamic>{kStrokeAudioExtraKey: audioTag}
        : const <String, dynamic>{};

    final points = <PathPoint>[firstPoint];
    setState(() {
      _activePoints = points;
      _activeStroke = PenElement(
        id: createUniqueId(),
        zoom: mainScale,
        combineId: penTool.combinePaths ? penTool.id : null,
        collection: state.currentCollection,
        property: penTool.property.copyWith(strokeWidth: strokeWidth),
        points: points,
        extra: extra,
      );
    });
  }

  void _handlePointerMove(
    PointerMoveEvent event,
    CameraTransform zoomTransform,
  ) {
    if (event.pointer != _activePointer) return;
    final bloc = _resolveBloc(context);
    if (bloc == null || bloc.isClosed) return;
    final state = bloc.state;
    if (state is! DocumentLoadSuccess) return;

    final worldPos = zoomTransform.localToGlobal(event.localPosition);
    if (!bloc.isInBounds(worldPos)) return;

    final handler = _activeHandler(context);
    if (handler is EraserHandler && _activeStroke == null) {
      unawaited(_eraseAtWorld(bloc, state, handler.data, worldPos));
      return;
    }

    final active = _activeStroke;
    if (active == null) return;
    final pressure = _resolvePressure(context, event);
    final nextPoint = PathPoint(worldPos.dx, worldPos.dy, pressure);
    final updatedPoints = List<PathPoint>.of(_activePoints)..add(nextPoint);
    setState(() {
      _activePoints = updatedPoints;
      _activeStroke = active.copyWith(points: updatedPoints);
    });
  }

  void _handlePointerUp(PointerUpEvent event, CameraTransform zoomTransform) {
    if (event.pointer != _activePointer) return;
    final bloc = _resolveBloc(context);
    final stroke = _activeStroke;
    final points = List<PathPoint>.of(_activePoints);

    setState(() {
      _activePointer = null;
      _activeStroke = null;
      _activePoints = [];
      _lastErasedWorld = null;
    });

    if (stroke == null || bloc == null || bloc.isClosed) return;
    final state = bloc.state;
    if (state is! DocumentLoadSuccess) return;

    final worldPos = zoomTransform.localToGlobal(event.localPosition);
    if (bloc.isInBounds(worldPos)) {
      final pressure = _resolvePressure(context, event);
      final endPoint = PathPoint(worldPos.dx, worldPos.dy, pressure);
      if (points.isEmpty ||
          points.last.x != endPoint.x ||
          points.last.y != endPoint.y) {
        points.add(endPoint);
      }
    }
    if (points.length < 2) {
      // Ensure a tiny tap still produces a visible dot stroke.
      final p = points.isNotEmpty
          ? points.first
          : PathPoint(worldPos.dx, worldPos.dy, 1.0);
      points
        ..clear()
        ..add(p)
        ..add(PathPoint(p.x + 0.1, p.y + 0.1, p.pressure));
    }

    final finalized = stroke.copyWith(points: points);
    bloc.add(
      ElementsCreated(
        [finalized],
        pageName: state.pageName,
        layer: state.currentLayer,
      ),
    );
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) return;
    setState(() {
      _activePointer = null;
      _activeStroke = null;
      _activePoints = [];
      _lastErasedWorld = null;
    });
  }

  Future<void> _eraseAtWorld(
    DocumentBloc bloc,
    DocumentLoadSuccess state,
    EraserTool tool,
    Offset worldPos,
  ) async {
    final radius = math.max(tool.strokeWidth, 4.0);
    if (_lastErasedWorld != null &&
        (worldPos - _lastErasedWorld!).distanceSquared <
            (radius * radius) * 0.25) {
      return;
    }
    _lastErasedWorld = worldPos;

    final editorController = _resolveEditorController(context);
    final locks = editorController?.viewCubit.state.locks;
    final hits = await bloc.rayCast(
      worldPos,
      radius,
      useCollection: locks?.lockCollection ?? false,
      useLayer: locks?.lockLayer ?? false,
      hitElementMode: tool.hitElementMode,
    );
    if (!mounted || bloc.isClosed || hits.isEmpty) return;

    final filter = EraserFilterController.instance.value;
    final matching = hits
        .map((r) => r.element)
        .where((e) => filter.matches(e, eraseElements: tool.eraseElements))
        .toList();
    if (matching.isEmpty) return;

    if (tool.mode == EraserMode.path) {
      final ids = matching.map((e) => e.id).nonNulls.toList();
      if (ids.isNotEmpty) {
        bloc.add(ElementsRemoved(ids, pageName: state.pageName));
      }
      return;
    }

    final changes = <String, List<PadElement>>{};
    final removals = <String>[];
    for (final element in matching) {
      final id = element.id;
      if (id == null) continue;
      if (element is PenElement) {
        final fragments = _cutStrokePoints(element.points, worldPos, radius);
        if (fragments == null) continue;
        if (fragments.isEmpty) {
          removals.add(id);
        } else {
          changes[id] = [
            for (var i = 0; i < fragments.length; i++)
              element.copyWith(
                id: i == 0 ? id : createUniqueId(),
                points: fragments[i],
              ),
          ];
        }
      } else {
        removals.add(id);
      }
    }
    if (changes.isNotEmpty) {
      bloc.add(ElementsChanged(changes, pageName: state.pageName));
    }
    if (removals.isNotEmpty) {
      bloc.add(ElementsRemoved(removals, pageName: state.pageName));
    }
  }

  Widget _buildMicroBar(BuildContext context, NoteColors colors) {
    final primary = Theme.of(context).colorScheme.primary;
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    final handler = _activeHandler(context);
    final isEraser = handler is EraserHandler;

    Widget navButton({
      required Key key,
      required IconData icon,
      required String tooltip,
      required VoidCallback onPressed,
    }) => IconButton(
      key: key,
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.all(6),
      constraints: const BoxConstraints(minWidth: 34, minHeight: 32),
      icon: Icon(icon, size: 17, color: colors.textPrimary),
      onPressed: onPressed,
    );

    Widget zoomChip(double preset) {
      final selected = (widget.controller.zoomFactor - preset).abs() < 0.05;
      final label = preset == preset.roundToDouble()
          ? '${preset.round()}x'
          : '${preset}x';
      return InkWell(
        key: Key('zoombox-zoom-$label'),
        borderRadius: BorderRadius.circular(kRadiusChip),
        onTap: () => widget.controller.setZoom(preset),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: selected ? primary : colors.surfaceSunken,
            borderRadius: BorderRadius.circular(kRadiusChip),
            border: Border.all(color: selected ? primary : colors.border),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: selected ? onPrimary : colors.textSecondary,
            ),
          ),
        ),
      );
    }

    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: kSpace2),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      child: Row(
        children: [
          navButton(
            key: const Key('zoombox-move-left'),
            icon: PhosphorIconsRegular.arrowLeft,
            tooltip: 'Влево',
            onPressed: widget.controller.moveLeft,
          ),
          navButton(
            key: const Key('zoombox-move-right'),
            icon: PhosphorIconsRegular.arrowRight,
            tooltip: 'Вправо',
            onPressed: widget.controller.moveRight,
          ),
          navButton(
            key: const Key('zoombox-new-line'),
            icon: PhosphorIconsRegular.arrowElbowDownLeft,
            tooltip: 'Новая строка',
            onPressed: widget.controller.newLine,
          ),
          const SizedBox(width: kSpace2),
          for (final preset in kZoomboxZoomPresets) ...[
            zoomChip(preset),
            const SizedBox(width: 4),
          ],
          const Spacer(),
          if (isEraser)
            Padding(
              padding: const EdgeInsets.only(right: kSpace2),
              child: Icon(
                PhosphorIconsRegular.eraser,
                size: 16,
                color: colors.textSecondary,
              ),
            ),
          IconButton(
            key: const Key('zoombox-close'),
            tooltip: 'Закрыть лупу',
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.all(6),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 32),
            icon: Icon(
              PhosphorIconsRegular.x,
              size: 17,
              color: colors.textSecondary,
            ),
            onPressed: widget.onClose ?? widget.controller.close,
          ),
        ],
      ),
    );
  }

  Widget _buildMagnifiedCanvas(
    BuildContext context,
    DocumentLoadSuccess state,
    NoteColors colors,
  ) {
    final editorController = _resolveEditorController(context);
    final colorScheme = ColorScheme.of(context);

    Widget buildWithRenderers(
      List<Renderer<PadElement>> allRenderers,
      List<Renderer<Background>> backgrounds,
      Listenable? repaint,
    ) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final canvasSize = constraints.biggest;
          final zoomTransform = computeZoomboxTransform(
            widget.controller.focusWorldRect,
            canvasSize,
          );
          final visibleWorld = zoomTransform
              .localToGlobalRect(Offset.zero & canvasSize)
              .inflate(32.0);
          final visibleRenderers = allRenderers.where((renderer) {
            final bounds = renderer.expandedRect;
            return bounds == null || bounds.overlaps(visibleWorld);
          }).toList();

          final unbakedViewport = CameraViewport.unbaked(
            backgrounds: backgrounds,
            unbakedElements: visibleRenderers,
            visibleElements: visibleRenderers,
            visibleUnbakedElements: visibleRenderers,
          );

          final foregroundRenderers = <Renderer>[
            if (_activeStroke != null && _activeStroke!.points.length > 1)
              PenRenderer(_activeStroke!),
          ];

          return ClipRect(
            child: Listener(
              key: const Key('zoombox-canvas'),
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) => _handlePointerDown(e, zoomTransform),
              onPointerMove: (e) => _handlePointerMove(e, zoomTransform),
              onPointerUp: (e) => _handlePointerUp(e, zoomTransform),
              onPointerCancel: _handlePointerCancel,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CustomPaint(
                    size: canvasSize,
                    painter: ViewPainter(
                      state.data,
                      state.page,
                      state.info,
                      repaint: repaint,
                      cameraViewport: unbakedViewport,
                      transform: zoomTransform,
                      renderBaked: false,
                      renderBakedLayers: false,
                      invisibleLayers: state.invisibleLayers,
                      currentArea: state.currentArea,
                      colorScheme: colorScheme,
                      noteColors: colors,
                    ),
                  ),
                  if (foregroundRenderers.isNotEmpty)
                    CustomPaint(
                      size: canvasSize,
                      painter: ForegroundPainter(
                        foregroundRenderers,
                        state.data,
                        state.page,
                        state.info,
                        colorScheme,
                        zoomTransform,
                        null,
                        NavigatorPosition.left,
                        colors,
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      );
    }

    if (editorController != null) {
      return BlocBuilder<RendererCubit, RendererRuntimeState>(
        bloc: editorController.rendererCubit,
        builder: (context, rendererState) {
          return buildWithRenderers(
            editorController.rendererCubit.renderers,
            rendererState.cameraViewport.backgrounds,
            editorController.rendererCubit.repaint,
          );
        },
      );
    }

    final fallbackRenderers = state.page.layers
        .expand(
          (layer) =>
              layer.content.map((e) => Renderer.fromInstance(e, layer.id)),
        )
        .toList();
    final fallbackBackgrounds = state.page.backgrounds
        .map(Renderer.fromInstance)
        .toList();
    return buildWithRenderers(fallbackRenderers, fallbackBackgrounds, null);
  }

  @override
  Widget build(BuildContext context) {
    final bloc = _resolveBloc(context);
    final colors = NoteColors.of(context);
    final screenHeight = MediaQuery.maybeSizeOf(context)?.height ?? 800.0;
    final panelHeight =
        widget.height ?? (screenHeight * 0.28).clamp(200.0, 320.0);

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        if (!widget.controller.isOpen) return const SizedBox.shrink();

        return Material(
          key: const Key('zoombox-docked-panel'),
          color: colors.surface,
          child: Container(
            height: panelHeight,
            decoration: BoxDecoration(
              color: colors.surface,
              border: Border(top: BorderSide(color: colors.border, width: 1.5)),
              boxShadow: notewisePillShadow(colors),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildMicroBar(context, colors),
                Expanded(
                  child: bloc == null
                      ? ColoredBox(color: colors.canvasBg)
                      : BlocBuilder<DocumentBloc, DocumentState>(
                          bloc: bloc,
                          builder: (context, state) {
                            if (state is! DocumentLoadSuccess) {
                              return ColoredBox(color: colors.canvasBg);
                            }
                            return _buildMagnifiedCanvas(
                              context,
                              state,
                              colors,
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
