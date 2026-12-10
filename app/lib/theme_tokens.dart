import 'package:material_ui/material_ui.dart';

@immutable
class NoteColors extends ThemeExtension<NoteColors> {
  final Color canvasBg;
  final Color surface;
  final Color surfaceSunken;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color accent;
  final Color accentSoft;
  final Color ink;

  const NoteColors({
    required this.canvasBg,
    required this.surface,
    required this.surfaceSunken,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.accent,
    required this.accentSoft,
    required this.ink,
  });

  static const NoteColors light = NoteColors(
    canvasBg: Color(0xFFFAF8F4),
    surface: Color(0xFFFFFFFF),
    surfaceSunken: Color(0xFFF2EEE6),
    border: Color(0xFFE4DED2),
    textPrimary: Color(0xFF26221E),
    textSecondary: Color(0xFF6F675E),
    textTertiary: Color(0xFFA39A8E),
    accent: Color(0xFFC4840D),
    accentSoft: Color.from(
      alpha: 0.12,
      red: 0xC4 / 255,
      green: 0x84 / 255,
      blue: 0x0D / 255,
    ),
    ink: Color(0xFF1F1C18),
  );

  static const NoteColors dark = NoteColors(
    canvasBg: Color(0xFF17161A),
    surface: Color(0xFF211F25),
    surfaceSunken: Color(0xFF1B1A1F),
    border: Color(0xFF35323A),
    textPrimary: Color(0xFFE8E4DD),
    textSecondary: Color(0xFFA49C92),
    textTertiary: Color(0xFF6F675E),
    accent: Color(0xFFE0A43A),
    accentSoft: Color.from(
      alpha: 0.14,
      red: 0xE0 / 255,
      green: 0xA4 / 255,
      blue: 0x3A / 255,
    ),
    ink: Color(0xFFF1EDE6),
  );

  /// Slate token (`#7B8F96`) reserved exclusively for inter-page links and
  /// agent-discovered page link markers. Never used for buttons.
  static const Color pageLink = Color(0xFF7B8F96);

  static NoteColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<NoteColors>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  NoteColors copyWith({
    Color? canvasBg,
    Color? surface,
    Color? surfaceSunken,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
    Color? accent,
    Color? accentSoft,
    Color? ink,
  }) {
    return NoteColors(
      canvasBg: canvasBg ?? this.canvasBg,
      surface: surface ?? this.surface,
      surfaceSunken: surfaceSunken ?? this.surfaceSunken,
      border: border ?? this.border,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      ink: ink ?? this.ink,
    );
  }

  @override
  NoteColors lerp(covariant ThemeExtension<NoteColors>? other, double t) {
    if (other is! NoteColors) return this;
    return NoteColors(
      canvasBg: Color.lerp(canvasBg, other.canvasBg, t) ?? canvasBg,
      surface: Color.lerp(surface, other.surface, t) ?? surface,
      surfaceSunken:
          Color.lerp(surfaceSunken, other.surfaceSunken, t) ?? surfaceSunken,
      border: Color.lerp(border, other.border, t) ?? border,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t) ?? textPrimary,
      textSecondary:
          Color.lerp(textSecondary, other.textSecondary, t) ?? textSecondary,
      textTertiary:
          Color.lerp(textTertiary, other.textTertiary, t) ?? textTertiary,
      accent: Color.lerp(accent, other.accent, t) ?? accent,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t) ?? accentSoft,
      ink: Color.lerp(ink, other.ink, t) ?? ink,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is NoteColors &&
        other.canvasBg == canvasBg &&
        other.surface == surface &&
        other.surfaceSunken == surfaceSunken &&
        other.border == border &&
        other.textPrimary == textPrimary &&
        other.textSecondary == textSecondary &&
        other.textTertiary == textTertiary &&
        other.accent == accent &&
        other.accentSoft == accentSoft &&
        other.ink == ink;
  }

  @override
  int get hashCode => Object.hash(
    canvasBg,
    surface,
    surfaceSunken,
    border,
    textPrimary,
    textSecondary,
    textTertiary,
    accent,
    accentSoft,
    ink,
  );
}
