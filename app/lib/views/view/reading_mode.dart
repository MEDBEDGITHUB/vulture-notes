import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/models/tape_model.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly/views/toolbar/tape_overlay.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Extracts readable paragraphs from a [DocumentPage] in top-to-bottom,
/// left-to-right reading order.
List<String> extractReadingParagraphs(DocumentPage page) {
  final labels = <({double x, double y, String text})>[];
  for (final layer in page.layers) {
    for (final element in layer.content) {
      if (element is TextElement) {
        final content = element.area.paragraph.text.trim();
        if (content.isNotEmpty) {
          labels.add((
            x: element.position.x,
            y: element.position.y,
            text: content,
          ));
        }
      } else if (element is MarkdownElement) {
        final content = element.text.trim();
        if (content.isNotEmpty) {
          labels.add((
            x: element.position.x,
            y: element.position.y,
            text: content,
          ));
        }
      }
    }
  }
  labels.sort((a, b) {
    final dy = a.y.compareTo(b.y);
    if (dy != 0) return dy;
    return a.x.compareTo(b.x);
  });
  return [
    for (final label in labels)
      for (final block in label.text.split(RegExp(r'\n{2,}')))
        if (block.trim().isNotEmpty) block.trim(),
  ];
}

/// Finds any readable text label whose origin lies inside [tape]'s bounds, so
/// Reading Mode can reveal that formula/term directly when the tape is tapped.
String? _coveredTextForTape(DocumentPage? page, ShapeElement tape) {
  if (page == null) return null;
  final bounds = tapeElementBounds(tape).inflate(8.0);
  final matches = <String>[];
  for (final layer in page.layers) {
    for (final element in layer.content) {
      if (element is TextElement) {
        final pos = Offset(element.position.x, element.position.y);
        final text = element.area.paragraph.text.trim();
        if (text.isNotEmpty && bounds.contains(pos)) {
          matches.add(text);
        }
      } else if (element is MarkdownElement) {
        final pos = Offset(element.position.x, element.position.y);
        final text = element.text.trim();
        if (text.isNotEmpty && bounds.contains(pos)) {
          matches.add(text);
        }
      }
    }
  }
  if (matches.isEmpty) return null;
  return matches.join(' · ');
}

/// Calm single-column reading mode for a note page (`DESIGN.md` §3 & §4), with
/// interactive Study Tape support:
/// - Tapping any tape strip in Reading Mode toggles hidden/revealed.
/// - When the page has tapes, shows a compact [TapeAllTogglePill]
///   («Показать все / Скрыть все») in the reading mode overlay.
class ReadingModeView extends StatefulWidget {
  final String title;
  final List<String> paragraphs;
  final double bodyFontSize;
  final DocumentPage? page;
  final DocumentBloc? documentBloc;

  const ReadingModeView({
    super.key,
    required this.title,
    required this.paragraphs,
    this.bodyFontSize = kReadingBodyFontSize,
    this.page,
    this.documentBloc,
  });

  factory ReadingModeView.fromPage({
    Key? key,
    required String title,
    required DocumentPage page,
    double bodyFontSize = kReadingBodyFontSize,
    DocumentBloc? documentBloc,
  }) => ReadingModeView(
    key: key,
    title: title,
    paragraphs: extractReadingParagraphs(page),
    bodyFontSize: bodyFontSize,
    page: page,
    documentBloc: documentBloc,
  );

  @override
  State<ReadingModeView> createState() => _ReadingModeViewState();
}

class _ReadingModeViewState extends State<ReadingModeView> {
  final Map<String, bool> _localRevealedOverrides = {};

  DocumentBloc? _resolveBloc(BuildContext context) {
    if (widget.documentBloc != null) return widget.documentBloc;
    try {
      return context.read<DocumentBloc>();
    } catch (_) {
      return null;
    }
  }

  String _tapeKey(ShapeElement tape, int index) => tape.id ?? 'tape-$index';

  bool _isRevealed(ShapeElement tape, int index, DocumentBloc? bloc) {
    if (bloc != null) return isTapeRevealed(tape);
    return _localRevealedOverrides[_tapeKey(tape, index)] ??
        isTapeRevealed(tape);
  }

  void _toggleTape(ShapeElement tape, int index, DocumentBloc? bloc) {
    if (bloc != null && !bloc.isClosed) {
      final center = tapeElementBounds(tape).center;
      if (!toggleTapeAt(bloc, center) && tape.id != null) {
        toggleTapeById(bloc, tape.id!);
      }
      return;
    }
    final key = _tapeKey(tape, index);
    setState(() {
      _localRevealedOverrides[key] = !_isRevealed(tape, index, null);
    });
  }

  void _setAllLocal(List<ShapeElement> tapes, bool revealed) {
    setState(() {
      for (var i = 0; i < tapes.length; i++) {
        _localRevealedOverrides[_tapeKey(tapes[i], i)] = revealed;
      }
    });
  }

  Widget _buildTapeStrip(
    BuildContext context, {
    required ShapeElement tape,
    required int index,
    required bool revealed,
    required String? coveredText,
    required VoidCallback onTap,
  }) {
    final colors = NoteColors.of(context);
    final rawColor = tape.property.paint.previewColor;
    final accent = rawColor.a > 0 ? rawColor.toColor() : colors.accent;
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    final label = revealed
        ? (coveredText ?? 'Шторка ${index + 1} · Открыто')
        : 'Шторка ${index + 1} · Нажмите, чтобы открыть';

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('reading-mode-tape-${tape.id ?? index}'),
        borderRadius: BorderRadius.circular(kRadiusCard),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: kSpace3,
            vertical: kSpace2,
          ),
          decoration: BoxDecoration(
            color: revealed ? accent.withValues(alpha: 0.12) : accent,
            borderRadius: BorderRadius.circular(kRadiusCard),
            border: Border.all(
              color: revealed ? accent.withValues(alpha: 0.7) : colors.border,
              width: 1.5,
            ),
          ),
          child: Row(
            children: [
              Icon(
                revealed
                    ? PhosphorIconsRegular.eye
                    : PhosphorIconsRegular.eyeSlash,
                size: 16,
                color: revealed ? accent : onPrimary,
              ),
              const SizedBox(width: kSpace2),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: revealed ? colors.textPrimary : onPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildContent(
    BuildContext context, {
    required DocumentPage? activePage,
    required List<String> paragraphs,
    required List<ShapeElement> tapes,
    required DocumentBloc? bloc,
  }) {
    final noteColors = NoteColors.of(context);
    final columnWidth = readingColumnMaxWidth(widget.bodyFontSize);
    final effectiveTitle = widget.title.trim().isEmpty
        ? 'Untitled'
        : widget.title.trim();

    final sortedTapes = List<ShapeElement>.of(tapes)
      ..sort((a, b) {
        final aRect = tapeElementBounds(a);
        final bRect = tapeElementBounds(b);
        final dy = aRect.top.compareTo(bRect.top);
        if (dy != 0) return dy;
        return aRect.left.compareTo(bRect.left);
      });

    final hasTapes = sortedTapes.isNotEmpty;
    final allRevealed =
        hasTapes &&
        sortedTapes.indexed.every(
          (entry) => _isRevealed(entry.$2, entry.$1, bloc),
        );

    final scrollView = SingleChildScrollView(
      padding: const EdgeInsets.symmetric(
        horizontal: kSpace6,
        vertical: kSpace6,
      ),
      child: Center(
        child: ConstrainedBox(
          key: const Key('reading-mode-column'),
          constraints: BoxConstraints(maxWidth: columnWidth + kSpace6 * 2),
          child: DecoratedBox(
            key: const Key('reading-mode-page'),
            decoration: notePageDecoration(noteColors),
            child: Padding(
              padding: const EdgeInsets.all(kSpace6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(
                    effectiveTitle,
                    key: const Key('reading-mode-title'),
                    textAlign: TextAlign.left,
                    style: TextStyle(
                      fontSize: kReadingTitleFontSize,
                      fontWeight: FontWeight.w600,
                      height: kReadingUiLineHeight,
                      color: noteColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: kSpace4),
                  Divider(height: 1, thickness: 1, color: noteColors.border),
                  const SizedBox(height: kSpace4),
                  if (paragraphs.isEmpty && !hasTapes)
                    Text(
                      'This page has no text elements yet.',
                      key: const Key('reading-mode-empty'),
                      textAlign: TextAlign.left,
                      style: TextStyle(
                        fontSize: widget.bodyFontSize,
                        height: kReadingLineHeight,
                        color: noteColors.textSecondary,
                      ),
                    )
                  else ...[
                    for (var i = 0; i < paragraphs.length; i++) ...[
                      if (i > 0) const SizedBox(height: kSpace4),
                      SelectableText(
                        paragraphs[i],
                        textAlign: TextAlign.left,
                        style: TextStyle(
                          fontSize: widget.bodyFontSize,
                          height: kReadingLineHeight,
                          color: noteColors.textPrimary,
                        ),
                      ),
                    ],
                    if (hasTapes) ...[
                      if (paragraphs.isNotEmpty)
                        const SizedBox(height: kSpace6),
                      Text(
                        'Шторки самопроверки',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: noteColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: kSpace2),
                      for (var i = 0; i < sortedTapes.length; i++) ...[
                        if (i > 0) const SizedBox(height: kSpace2),
                        _buildTapeStrip(
                          context,
                          tape: sortedTapes[i],
                          index: i,
                          revealed: _isRevealed(sortedTapes[i], i, bloc),
                          coveredText: _coveredTextForTape(
                            activePage,
                            sortedTapes[i],
                          ),
                          onTap: () => _toggleTape(sortedTapes[i], i, bloc),
                        ),
                      ],
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (!hasTapes) {
      return ColoredBox(
        key: const Key('reading-mode-background'),
        color: noteColors.canvasBg,
        child: scrollView,
      );
    }

    return ColoredBox(
      key: const Key('reading-mode-background'),
      color: noteColors.canvasBg,
      child: Stack(
        children: [
          Positioned.fill(child: scrollView),
          Positioned(
            top: kSpace3,
            right: kSpace4,
            child: SafeArea(
              child: bloc != null
                  ? TapeAllTogglePill(documentBloc: bloc)
                  : TapeAllTogglePill(
                      hasTapesOverride: true,
                      allRevealedOverride: allRevealed,
                      onToggleOverride: () =>
                          _setAllLocal(sortedTapes, !allRevealed),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bloc = _resolveBloc(context);
    if (bloc == null) {
      final tapes = widget.page != null
          ? listTapesOnPage(widget.page!)
          : const <ShapeElement>[];
      return _buildContent(
        context,
        activePage: widget.page,
        paragraphs: widget.paragraphs,
        tapes: tapes,
        bloc: null,
      );
    }

    return BlocBuilder<DocumentBloc, DocumentState>(
      bloc: bloc,
      builder: (context, state) {
        final activePage = state is DocumentLoaded ? state.page : widget.page;
        final paragraphs = activePage != null
            ? extractReadingParagraphs(activePage)
            : widget.paragraphs;
        final tapes = activePage != null
            ? listTapesOnPage(activePage)
            : const <ShapeElement>[];
        return _buildContent(
          context,
          activePage: activePage,
          paragraphs: paragraphs,
          tapes: tapes,
          bloc: bloc,
        );
      },
    );
  }
}
