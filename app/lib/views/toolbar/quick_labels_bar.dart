import 'dart:math';

import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/helpers/color.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:butterfly_api/butterfly_text.dart' as txt;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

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
  final ValueChanged<TextElement>? onLabelCreated;
  final VoidCallback? onLabelInserted;
  final bool compact;

  const QuickLabelsBar({
    super.key,
    this.documentBloc,
    this.onLabelCreated,
    this.onLabelInserted,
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
    final lastStamp = StampSnapController.instance.lastPlacedStampCenter;
    Offset rawPos;
    if (lastStamp != null) {
      rawPos = lastStamp + Offset(24.0 + step * 20.0, -16.0);
    } else {
      final viewportSize =
          MediaQuery.maybeSizeOf(context) ?? const Size(800, 600);
      final screenCenter = Offset(
        viewportSize.width / 2,
        viewportSize.height / 2,
      );
      Offset canvasCenter = screenCenter;
      if (bloc != null) {
        try {
          canvasCenter = bloc.editorController.transformCubit.state
              .localToGlobal(screenCenter);
        } catch (_) {
          canvasCenter = screenCenter;
        }
      }
      rawPos = canvasCenter + Offset(step * 24.0, 0);
    }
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

  @override
  Widget build(BuildContext context) {
    final colors = NoteColors.of(context);
    final isRu =
        Localizations.maybeLocaleOf(context)?.languageCode.toLowerCase() ==
        'ru';
    final padding = widget.compact ? 6.0 : kSpace2;

    return SingleChildScrollView(
      key: const Key('quick-labels-bar'),
      padding: EdgeInsets.all(padding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildSection(
            context: context,
            colors: colors,
            sectionId: 'stereometry',
            title: isRu ? 'Стереометрия' : 'Stereometry',
            labels: kStereometryQuickLabels,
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
          ),
        ],
      ),
    );
  }

  Widget _buildSection({
    required BuildContext context,
    required NoteColors colors,
    required String sectionId,
    required String title,
    required List<String> labels,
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
                colors: colors,
                onTap: () => _insertLabel(context, label),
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
  final NoteColors colors;
  final VoidCallback onTap;

  const _QuickLabelChip({
    super.key,
    required this.label,
    required this.compact,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceSunken,
        borderRadius: BorderRadius.circular(kRadiusCard),
        border: Border.all(color: colors.border),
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
              color: colors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
