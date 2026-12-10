import 'package:butterfly/theme_tokens.dart';
import 'package:material_ui/material_ui.dart';

/// Inter-page link text styled exclusively with the slate [NoteColors.pageLink]
/// token (`#7B8F96`).
///
/// Slate is reserved for page-to-page links and agent link markers only; it is
/// never applied to buttons.
class PageLinkText extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final double fontSize;
  final int maxLines;

  const PageLinkText({
    super.key,
    required this.label,
    this.onTap,
    this.fontSize = 13,
    this.maxLines = 1,
  });

  @override
  Widget build(BuildContext context) {
    final text = Text(
      label,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: fontSize,
        height: 1.3,
        color: NoteColors.pageLink,
        decoration: onTap != null ? TextDecoration.underline : null,
        decorationColor: NoteColors.pageLink,
      ),
    );
    if (onTap == null) return text;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: text),
    );
  }
}
