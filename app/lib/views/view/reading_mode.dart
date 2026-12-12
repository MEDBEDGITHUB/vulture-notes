import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:material_ui/material_ui.dart';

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

/// Calm single-column reading mode for a note page (`DESIGN.md` §3 & §4).
///
/// - Single column constrained to 62–72 characters (~66 ch target)
/// - Centered on wide screens; paragraphs strictly left-aligned
/// - Line height 1.55 for body text; page title 24 px (never larger)
/// - Paper sheet (`surface`, radius 8 px, `border` hairline, single subtle
///   shadow) resting on `canvasBg` with calm 24 px margins
class ReadingModeView extends StatelessWidget {
  final String title;
  final List<String> paragraphs;
  final double bodyFontSize;

  const ReadingModeView({
    super.key,
    required this.title,
    required this.paragraphs,
    this.bodyFontSize = kReadingBodyFontSize,
  });

  factory ReadingModeView.fromPage({
    Key? key,
    required String title,
    required DocumentPage page,
    double bodyFontSize = kReadingBodyFontSize,
  }) => ReadingModeView(
    key: key,
    title: title,
    paragraphs: extractReadingParagraphs(page),
    bodyFontSize: bodyFontSize,
  );

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final columnWidth = readingColumnMaxWidth(bodyFontSize);
    final effectiveTitle = title.trim().isEmpty ? 'Untitled' : title.trim();

    return ColoredBox(
      key: const Key('reading-mode-background'),
      color: noteColors.canvasBg,
      child: SingleChildScrollView(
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
                    if (paragraphs.isEmpty)
                      Text(
                        'This page has no text elements yet.',
                        key: const Key('reading-mode-empty'),
                        textAlign: TextAlign.left,
                        style: TextStyle(
                          fontSize: bodyFontSize,
                          height: kReadingLineHeight,
                          color: noteColors.textSecondary,
                        ),
                      )
                    else
                      for (var i = 0; i < paragraphs.length; i++) ...[
                        if (i > 0) const SizedBox(height: kSpace4),
                        SelectableText(
                          paragraphs[i],
                          textAlign: TextAlign.left,
                          style: TextStyle(
                            fontSize: bodyFontSize,
                            height: kReadingLineHeight,
                            color: noteColors.textPrimary,
                          ),
                        ),
                      ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
