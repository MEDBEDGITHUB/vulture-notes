import 'dart:math' as math;

import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/models/tape_model.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Interactive canvas overlay mounted ONLY while the Study Tape tool is active.
///
/// - Short tap on an existing tape toggles its hidden/revealed state.
/// - Dragging creates a new straight rectangular tape strip with live preview,
///   committing a standard `.bfly` [ShapeElement] on pointer release.
///
/// Strictly unmounted when Pen or other tools are active so regular drawing
/// taps are never intercepted.
class TapeInteractionOverlay extends StatefulWidget {
  final DocumentBloc? documentBloc;
  final TransformCubit? transformCubit;
  final double defaultTapeHeight;
  final int? tapeColor;
  final ValueChanged<ShapeElement>? onTapeCreated;
  final VoidCallback? onTapeToggled;

  const TapeInteractionOverlay({
    super.key,
    this.documentBloc,
    this.transformCubit,
    this.defaultTapeHeight = kDefaultTapeHeight,
    this.tapeColor,
    this.onTapeCreated,
    this.onTapeToggled,
  });

  @override
  State<TapeInteractionOverlay> createState() => _TapeInteractionOverlayState();
}

class _TapeInteractionOverlayState extends State<TapeInteractionOverlay> {
  static const double _dragThresholdPx = 8.0;

  int? _activePointer;
  Offset? _dragStartLocal;
  Offset? _dragCurrentLocal;
  bool _isDragging = false;

  DocumentBloc? _resolveBloc(BuildContext context) {
    if (widget.documentBloc != null) return widget.documentBloc;
    try {
      return context.read<DocumentBloc>();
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

  CameraTransform _currentTransform(BuildContext context) =>
      _resolveTransformCubit(context)?.state ?? const CameraTransform();

  void _handlePointerDown(PointerDownEvent event) {
    if (_activePointer != null) return;
    setState(() {
      _activePointer = event.pointer;
      _dragStartLocal = event.localPosition;
      _dragCurrentLocal = event.localPosition;
      _isDragging = false;
    });
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointer || _dragStartLocal == null) return;
    final movedDistance = (event.localPosition - _dragStartLocal!).distance;
    setState(() {
      _dragCurrentLocal = event.localPosition;
      if (movedDistance >= _dragThresholdPx) {
        _isDragging = true;
      }
    });
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (event.pointer != _activePointer || _dragStartLocal == null) return;
    final startLocal = _dragStartLocal!;
    final endLocal = event.localPosition;
    final wasDragging =
        _isDragging || (endLocal - startLocal).distance >= _dragThresholdPx;

    setState(() {
      _activePointer = null;
      _dragStartLocal = null;
      _dragCurrentLocal = null;
      _isDragging = false;
    });

    final bloc = _resolveBloc(context);
    if (bloc == null || bloc.isClosed) return;
    final state = bloc.state;
    if (state is! DocumentLoadSuccess) return;

    final transform = _currentTransform(context);
    final worldStart = transform.localToGlobal(startLocal);
    final worldEnd = transform.localToGlobal(endLocal);

    if (!wasDragging) {
      if (toggleTapeAt(bloc, worldEnd)) {
        widget.onTapeToggled?.call();
      }
      return;
    }

    final colors = NoteColors.of(context);
    final tapeColor = widget.tapeColor ?? colors.accent.toARGB32();
    final tape = createTapeElement(
      start: worldStart,
      end: worldEnd,
      height: widget.defaultTapeHeight,
      color: tapeColor,
      collection: state.currentCollection,
    );
    bloc.add(
      ElementsCreated(
        [tape],
        pageName: state.pageName,
        layer: state.currentLayer,
      ),
    );
    widget.onTapeCreated?.call(tape);
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) return;
    setState(() {
      _activePointer = null;
      _dragStartLocal = null;
      _dragCurrentLocal = null;
      _isDragging = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = NoteColors.of(context);
    final transform = _currentTransform(context);

    Rect? previewLocalRect;
    if (_isDragging && _dragStartLocal != null && _dragCurrentLocal != null) {
      final worldStart = transform.localToGlobal(_dragStartLocal!);
      final worldEnd = transform.localToGlobal(_dragCurrentLocal!);
      final worldRect = computeTapeRect(
        start: worldStart,
        end: worldEnd,
        height: widget.defaultTapeHeight,
      );
      previewLocalRect = transform.globalToLocalRect(worldRect);
    }

    return MouseRegion(
      cursor: SystemMouseCursors.precise,
      child: Listener(
        key: const Key('tape-interaction-overlay'),
        behavior: HitTestBehavior.opaque,
        onPointerDown: _handlePointerDown,
        onPointerMove: _handlePointerMove,
        onPointerUp: _handlePointerUp,
        onPointerCancel: _handlePointerCancel,
        child: CustomPaint(
          size: Size.infinite,
          painter: _TapeDragPreviewPainter(
            previewRect: previewLocalRect,
            accentColor: colors.accent,
            onAccentColor: Theme.of(context).colorScheme.onPrimary,
          ),
        ),
      ),
    );
  }
}

class _TapeDragPreviewPainter extends CustomPainter {
  final Rect? previewRect;
  final Color accentColor;
  final Color onAccentColor;

  const _TapeDragPreviewPainter({
    required this.previewRect,
    required this.accentColor,
    required this.onAccentColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = previewRect;
    if (rect == null || rect.isEmpty) return;
    final radius = Radius.circular(
      math.min(8.0, math.max(2.0, rect.shortestSide * 0.22)),
    );
    final rrect = RRect.fromRectAndRadius(rect, radius);

    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.fill
        ..color = accentColor.withValues(alpha: 0.85)
        ..isAntiAlias = true,
    );

    canvas.save();
    canvas.clipRRect(rrect);
    final hatchPaint = Paint()
      ..style = PaintingStyle.stroke
      ..color = onAccentColor.withValues(alpha: 0.2)
      ..strokeWidth = 3.0
      ..isAntiAlias = true;
    const step = 12.0;
    final span = rect.height;
    for (double x = rect.left - span; x <= rect.right + span; x += step) {
      canvas.drawLine(
        Offset(x, rect.bottom),
        Offset(x + span, rect.top),
        hatchPaint,
      );
    }
    canvas.restore();

    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = accentColor
        ..strokeWidth = 1.5
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_TapeDragPreviewPainter oldDelegate) =>
      oldDelegate.previewRect != previewRect ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.onAccentColor != onAccentColor;
}

/// Compact pill button («Показать все» / «Скрыть все») for Study Tape mode
/// and Reading Mode.
class TapeAllTogglePill extends StatelessWidget {
  final DocumentBloc? documentBloc;
  final bool? hasTapesOverride;
  final bool? allRevealedOverride;
  final VoidCallback? onToggleOverride;

  const TapeAllTogglePill({
    super.key,
    this.documentBloc,
    this.hasTapesOverride,
    this.allRevealedOverride,
    this.onToggleOverride,
  });

  DocumentBloc? _resolveBloc(BuildContext context) {
    if (documentBloc != null) return documentBloc;
    try {
      return context.read<DocumentBloc>();
    } catch (_) {
      return null;
    }
  }

  Widget _buildPill(
    BuildContext context, {
    required bool allRevealed,
    required VoidCallback onTap,
  }) {
    final colors = NoteColors.of(context);
    final label = allRevealed ? 'Скрыть все' : 'Показать все';
    final icon = allRevealed
        ? PhosphorIconsRegular.eyeSlash
        : PhosphorIconsRegular.eye;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const Key('tape-all-toggle-pill'),
        borderRadius: BorderRadius.circular(kRadiusChip),
        onTap: onTap,
        child: Ink(
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(kRadiusChip),
            border: Border.all(color: colors.border),
            boxShadow: notewisePillShadow(colors),
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: kSpace3,
            vertical: kSpace2,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: colors.accent),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: colors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (onToggleOverride != null &&
        hasTapesOverride != null &&
        allRevealedOverride != null) {
      if (!hasTapesOverride!) return const SizedBox.shrink();
      return _buildPill(
        context,
        allRevealed: allRevealedOverride!,
        onTap: onToggleOverride!,
      );
    }

    final bloc = _resolveBloc(context);
    if (bloc == null) return const SizedBox.shrink();

    return BlocBuilder<DocumentBloc, DocumentState>(
      bloc: bloc,
      builder: (context, state) {
        if (!hasAnyTapes(state)) return const SizedBox.shrink();
        final allRevealed = areAllTapesRevealed(state);
        return _buildPill(
          context,
          allRevealed: allRevealed,
          onTap: () => setAllTapesRevealed(bloc, !allRevealed),
        );
      },
    );
  }
}
