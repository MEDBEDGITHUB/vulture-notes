import 'dart:async';
import 'dart:math';

import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/helpers/color.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:butterfly_api/butterfly_text.dart' as txt;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

export 'package:butterfly/handlers/handler.dart'
    show PendingQuickLabelController;

/// Quick 1-tap text labels for Stereometry diagrams.
const List<String> kStereometryQuickLabels = [
  'A',
  'B',
  'C',
  'D',
  'S',
  'O',
  'H',
  'M',
  'K',
  'α',
  'β',
  'γ',
  '90°',
];

/// Quick 1-tap text labels for Chemistry diagrams.
const List<String> kChemistryQuickLabels = [
  'C',
  'H',
  'O',
  'N',
  'S',
  'P',
  'Cl',
  '–OH',
  '–COOH',
  '–NH₂',
  '–CH₃',
  '–CHO',
  '–NO₂',
];

/// Builds a crisp, editable `.bfly`-native [TextElement] for a quick diagram
/// label with [NoteColors.ink] foreground and zero SVG baking.
TextElement createQuickLabelElement({
  required String label,
  required Offset position,
  required NoteColors colors,
  String collection = '',
  double fontSize = 18.0,
  double scale = 1.0,
}) {
  final ink = srgbFromColor(colors.ink);
  return TextElement(
    id: createUniqueId(),
    position: Point<double>(position.dx, position.dy),
    scale: scale,
    foreground: ink,
    collection: collection,
    area: txt.TextArea(
      paragraph: txt.TextParagraph(
        textSpans: [
          txt.InlineSpan.text(
            text: label,
            property: txt.SpanProperty.defined(size: fontSize, color: ink),
          ),
        ],
      ),
    ),
  );
}

/// Compact 1-tap quick labels bar for Stereometry & Chemistry study diagrams.
///
/// Tapping any label chip inserts an editable [TextElement] at the current
/// canvas center (or next to the last placed stamp) via [DocumentBloc].
class QuickLabelsBar extends StatefulWidget {
  final DocumentBloc? documentBloc;
  final EditorController? editorController;
  final ValueChanged<TextElement>? onLabelCreated;
  final VoidCallback? onLabelInserted;
  final ValueChanged<String>? onLabelArmed;
  final VoidCallback? onExitTapeMode;
  final bool compact;

  const QuickLabelsBar({
    super.key,
    this.documentBloc,
    this.editorController,
    this.onLabelCreated,
    this.onLabelInserted,
    this.onLabelArmed,
    this.onExitTapeMode,
    this.compact = false,
  });

  @override
  State<QuickLabelsBar> createState() => _QuickLabelsBarState();
}

class _QuickLabelsBarState extends State<QuickLabelsBar> {
  int _insertCount = 0;

  DocumentBloc? _resolveBloc(BuildContext context) {
    if (widget.documentBloc != null) return widget.documentBloc;
    try {
      return context.read<DocumentBloc>();
    } catch (_) {
      return null;
    }
  }

  Offset _resolveInsertionPosition(BuildContext context, DocumentBloc? bloc) {
    final step = _insertCount % 4;
    final controller = _resolveEditorController(context);
    final viewportSize =
        controller?.rendererCubit.state.cameraViewport.viewportSize ??
        MediaQuery.maybeSizeOf(context) ??
        const Size(800, 600);
    final screenCenter = Offset(
      viewportSize.width / 2,
      viewportSize.height / 2,
    );
    Offset canvasCenter = screenCenter;
    Rect? visibleRect;
    final transform =
        controller?.transformCubit.state ??
        bloc?.editorController.transformCubit.state;
    if (transform != null) {
      try {
        canvasCenter = transform.localToGlobal(screenCenter);
        visibleRect = transform.localToGlobalRect(Offset.zero & viewportSize);
      } catch (_) {
        canvasCenter = screenCenter;
      }
    }

    final lastStamp = StampSnapController.instance.lastPlacedStampCenter;
    final useLastStamp =
        lastStamp != null &&
        (visibleRect == null || visibleRect.contains(lastStamp));
    final Offset rawPos = useLastStamp
        ? lastStamp + Offset(24.0 + step * 20.0, -16.0)
        : canvasCenter + Offset(step * 24.0, 0);
    return StampSnapController.instance.snapEnabled.value
        ? snapStampOffset(rawPos)
        : rawPos;
  }

  void _insertLabel(BuildContext context, String label) {
    final colors = NoteColors.of(context);
    final bloc = _resolveBloc(context);
    final position = _resolveInsertionPosition(context, bloc);
    _insertCount++;

    final state = bloc?.state;
    final pageName = state is DocumentLoadSuccess ? state.pageName : null;
    final layer = state is DocumentLoadSuccess ? state.currentLayer : null;
    final collection = state is DocumentLoadSuccess
        ? state.currentCollection
        : '';

    final element = createQuickLabelElement(
      label: label,
      position: position,
      colors: colors,
      collection: collection,
    );

    bloc?.add(ElementsCreated([element], pageName: pageName, layer: layer));
    widget.onLabelCreated?.call(element);
    widget.onLabelInserted?.call();
  }

  EditorController? _resolveEditorController(BuildContext context) {
    if (widget.editorController != null) return widget.editorController;
    try {
      return context.read<EditorController>();
    } catch (_) {
      final bloc = widget.documentBloc;
      if (bloc != null) {
        try {
          return bloc.editorController;
        } catch (_) {
          return null;
        }
      }
      return null;
    }
  }

  void _activateStampToolIfAvailable(BuildContext context) {
    final bloc = _resolveBloc(context);
    final controller = _resolveEditorController(context);
    if (bloc == null || controller == null || bloc.isClosed) return;
    if (controller.toolCubit.state.handler is StampHandler) {
      if (controller.toolCubit.state.temporaryHandler != null) {
        controller.toolCubit.resetTemporaryHandler(
          bloc,
          true,
          controller.rendererCubit,
        );
      }
      return;
    }
    final state = bloc.state;
    if (state is! DocumentLoadSuccess) return;
    final tools = state.info.tools;
    final stampIndex = tools.indexWhere((tool) => tool is StampTool);
    if (stampIndex >= 0) {
      controller.toolCubit.resetSelection();
      unawaited(
        controller.toolCubit.changeTool(
          controller,
          bloc,
          index: stampIndex,
          handler: Handler.fromTool(tools[stampIndex]),
          context: context,
        ),
      );
    } else {
      final stampTool = StampTool(id: createUniqueId());
      bloc.add(ToolCreated(stampTool));
      controller.toolCubit.resetSelection();
      unawaited(
        controller.toolCubit.changeTool(
          controller,
          bloc,
          index: tools.length,
          handler: Handler.fromTool(stampTool),
          context: context,
        ),
      );
    }
  }

  void _handleChipTap(BuildContext context, String label) {
    final pendingController = PendingQuickLabelController.instance;
    if (!pendingController.isTapToPlaceEnabled) {
      _insertLabel(context, label);
      return;
    }
    if (pendingController.pendingLabel.value == label) {
      pendingController.clear();
      return;
    }
    widget.onExitTapeMode?.call();
    final colors = NoteColors.of(context);
    pendingController.arm(label, inkColor: colors.ink);
    _activateStampToolIfAvailable(context);
    widget.onLabelArmed?.call(label);
  }

  @override
  Widget build(BuildContext context) {
    final colors = NoteColors.of(context);
    final isRu =
        Localizations.maybeLocaleOf(context)?.languageCode.toLowerCase() ==
        'ru';
    final padding = widget.compact ? 6.0 : kSpace2;
    final pendingController = PendingQuickLabelController.instance;

    return ValueListenableBuilder<bool>(
      valueListenable: pendingController.tapToPlaceMode,
      builder: (context, tapToPlaceMode, _) {
        return ValueListenableBuilder<String?>(
          valueListenable: pendingController.pendingLabel,
          builder: (context, pendingLabel, _) {
            return SingleChildScrollView(
              key: const Key('quick-labels-bar'),
              padding: EdgeInsets.all(padding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildTapModeBar(
                    colors: colors,
                    isRu: isRu,
                    tapToPlaceMode: tapToPlaceMode,
                    pendingLabel: pendingLabel,
                  ),
                  SizedBox(height: widget.compact ? 6 : kSpace2),
                  _buildSection(
                    context: context,
                    colors: colors,
                    sectionId: 'stereometry',
                    title: isRu ? 'Стереометрия' : 'Stereometry',
                    labels: kStereometryQuickLabels,
                    tapToPlaceMode: tapToPlaceMode,
                    pendingLabel: pendingLabel,
                  ),
                  SizedBox(height: widget.compact ? 6 : kSpace2),
                  Divider(height: 1, thickness: 1, color: colors.border),
                  SizedBox(height: widget.compact ? 6 : kSpace2),
                  _buildSection(
                    context: context,
                    colors: colors,
                    sectionId: 'chemistry',
                    title: isRu ? 'Химия' : 'Chemistry',
                    labels: kChemistryQuickLabels,
                    tapToPlaceMode: tapToPlaceMode,
                    pendingLabel: pendingLabel,
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildTapModeBar({
    required NoteColors colors,
    required bool isRu,
    required bool tapToPlaceMode,
    required String? pendingLabel,
  }) {
    final labelText = isRu ? 'Тап на холст' : 'Tap to place';
    return Row(
      children: [
        InkWell(
          key: const Key('quick-labels-tap-mode-toggle'),
          borderRadius: BorderRadius.circular(kRadiusChip),
          onTap: () =>
              PendingQuickLabelController.instance.toggleTapToPlaceMode(),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: tapToPlaceMode ? colors.accentSoft : colors.surfaceSunken,
              borderRadius: BorderRadius.circular(kRadiusChip),
              border: Border.all(
                color: tapToPlaceMode ? colors.accent : colors.border,
              ),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: widget.compact ? 7 : 9,
                vertical: widget.compact ? 3 : 4,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PhosphorIcon(
                    PhosphorIconsLight.crosshairSimple,
                    size: widget.compact ? 11 : 12,
                    color: tapToPlaceMode
                        ? colors.accent
                        : colors.textSecondary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    labelText,
                    style: TextStyle(
                      fontSize: widget.compact ? 10 : 11,
                      fontWeight: tapToPlaceMode
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: tapToPlaceMode
                          ? colors.accent
                          : colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (tapToPlaceMode && pendingLabel != null) ...[
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              isRu
                  ? 'Нажмите на холст: $pendingLabel'
                  : 'Tap canvas: $pendingLabel',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: widget.compact ? 10 : 11,
                fontWeight: FontWeight.w500,
                color: colors.accent,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSection({
    required BuildContext context,
    required NoteColors colors,
    required String sectionId,
    required String title,
    required List<String> labels,
    required bool tapToPlaceMode,
    required String? pendingLabel,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: widget.compact ? 10 : 11,
            fontWeight: FontWeight.w600,
            color: colors.textSecondary,
          ),
        ),
        SizedBox(height: widget.compact ? 4 : 6),
        Wrap(
          spacing: widget.compact ? 4 : 6,
          runSpacing: widget.compact ? 4 : 6,
          children: [
            for (final label in labels)
              _QuickLabelChip(
                key: Key('quick-label-$sectionId-$label'),
                label: label,
                compact: widget.compact,
                selected: tapToPlaceMode && pendingLabel == label,
                colors: colors,
                onTap: () => _handleChipTap(context, label),
              ),
          ],
        ),
      ],
    );
  }
}

class _QuickLabelChip extends StatelessWidget {
  final String label;
  final bool compact;
  final bool selected;
  final NoteColors colors;
  final VoidCallback onTap;

  const _QuickLabelChip({
    super.key,
    required this.label,
    required this.compact,
    required this.selected,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: selected ? colors.accentSoft : colors.surfaceSunken,
        borderRadius: BorderRadius.circular(kRadiusCard),
        border: Border.all(
          color: selected ? colors.accent : colors.border,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadiusCard),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 7 : 9,
            vertical: compact ? 4 : 5,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: compact ? 11.5 : 13,
              fontWeight: FontWeight.w600,
              color: selected ? colors.accent : colors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
