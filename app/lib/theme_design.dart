import 'package:butterfly/theme_tokens.dart';
import 'package:material_ui/material_ui.dart';

/// 4 px spacing grid constants (`DESIGN.md` §4).
const double kSpace1 = 4.0;
const double kSpace2 = 8.0;
const double kSpace3 = 12.0;
const double kSpace4 = 16.0;
const double kSpace6 = 24.0;

/// Radii constants (`DESIGN.md` §4): 8 card / 12 panel / 28 Notewise pill / full chip.
const double kRadiusCard = 8.0;
const double kRadiusPanel = 12.0;
const double kNotewisePillRadius = 28.0;
const double kRadiusChip = 999.0;

/// Quick stroke-width presets exposed in the Notewise floating pill toolbar.
const List<double> kToolbarStrokeWidthPresets = [1.5, 3.0, 6.0];

/// Canvas dot grid specification (`DESIGN.md` §2).
const double kCanvasDotGridSpacing = 24.0;
const double kCanvasDotGridOpacity = 0.6;
const double kCanvasDotRadius = 1.0;

/// Selection tint alpha (`AGY_BRIEF.md` PR 4 §5).
const double kSelectionTintOpacity = 0.12;

/// Maximum visible icon buttons in the note toolbar (`DESIGN.md` §6).
const int kMaxVisibleToolbarButtons = 8;

/// Reading mode typography and column specification (`DESIGN.md` §3).
const double kReadingTitleFontSize = 24.0;
const double kReadingBodyFontSize = 16.0;
const double kReadingLineHeight = 1.55;
const double kReadingUiLineHeight = 1.3;
const int kReadingMinChars = 62;
const int kReadingMaxChars = 72;

/// Target character count centered in the 62–72 ch reading column range.
const double kReadingTargetChars = 66.0;

/// Approximate average character advance ratio for Inter / system sans-serif.
const double kReadingCharAdvanceRatio = 0.56;

/// Maximum text column width in logical pixels for a given body font size,
/// keeping lines within the 62–72 character range.
double readingColumnMaxWidth([double bodyFontSize = kReadingBodyFontSize]) =>
    kReadingTargetChars * bodyFontSize * kReadingCharAdvanceRatio;

/// Single subtle shadow level: `0 1px 2px rgba(38,34,30,.06)`.
///
/// Uses [NoteColors.textPrimary] at 6 % opacity (`#26221E` in light mode) so no
/// raw hex literals appear outside `theme_tokens.dart`.
List<BoxShadow> notePageShadow(NoteColors colors) => [
  BoxShadow(
    color: colors.textPrimary.withValues(alpha: 0.06),
    offset: const Offset(0, 1),
    blurRadius: 2,
  ),
];

/// Paper surface decoration for pages and cards (radius 8, hairline border,
/// single subtle shadow).
BoxDecoration notePageDecoration(NoteColors colors) => BoxDecoration(
  color: colors.surface,
  borderRadius: BorderRadius.circular(kRadiusCard),
  border: Border.all(color: colors.border),
  boxShadow: notePageShadow(colors),
);

/// Panel decoration for floating toolbars and popovers (radius 12, hairline
/// border, single subtle shadow).
BoxDecoration notePanelDecoration(NoteColors colors) => BoxDecoration(
  color: colors.surface,
  borderRadius: BorderRadius.circular(kRadiusPanel),
  border: Border.all(color: colors.border),
  boxShadow: notePageShadow(colors),
);

/// Subtle two-layer floating shadow for the centered Notewise pill toolbar.
List<BoxShadow> notewisePillShadow(NoteColors colors) => [
  BoxShadow(
    color: colors.textPrimary.withValues(alpha: 0.08),
    offset: const Offset(0, 4),
    blurRadius: 16,
  ),
  BoxShadow(
    color: colors.textPrimary.withValues(alpha: 0.04),
    offset: const Offset(0, 1),
    blurRadius: 3,
  ),
];

/// Centered floating pill toolbar decoration (radius 28, hairline border,
/// subtle floating shadow).
BoxDecoration notewisePillDecoration(NoteColors colors) => BoxDecoration(
  color: colors.surface,
  borderRadius: BorderRadius.circular(kNotewisePillRadius),
  border: Border.all(color: colors.border),
  boxShadow: notewisePillShadow(colors),
);
