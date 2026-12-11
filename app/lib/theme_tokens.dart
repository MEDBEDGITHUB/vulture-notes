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
    canvasBg: Color(0xFFF2F3F7),
    surface: Color(0xFFFFFFFF),
    surfaceSunken: Color(0xFFF8F9FB),
    border: Color(0xFFE5E7EB),
    textPrimary: Color(0xFF111827),
    textSecondary: Color(0xFF6B7280),
    textTertiary: Color(0xFF9CA3AF),
    accent: Color(0xFF2F6FED),
    accentSoft: Color.from(
      alpha: 0.12,
      red: 0x2F / 255,
      green: 0x6F / 255,
      blue: 0xED / 255,
    ),
    ink: Color(0xFF111827),
  );

  static const NoteColors dark = NoteColors(
    canvasBg: Color(0xFF121214),
    surface: Color(0xFF1E1E22),
    surfaceSunken: Color(0xFF26262B),
    border: Color(0xFF32323A),
    textPrimary: Color(0xFFF3F4F6),
    textSecondary: Color(0xFF9CA3AF),
    textTertiary: Color(0xFF6B7280),
    accent: Color(0xFF4C8DFF),
    accentSoft: Color.from(
      alpha: 0.16,
      red: 0x4C / 255,
      green: 0x8D / 255,
      blue: 0xFF / 255,
    ),
    ink: Color(0xFFF3F4F6),
  );

  /// Classic Notewise blue token (`#2F6FED` light / `#4C8DFF` dark) for
  /// inter-page links and agent-discovered page link markers.
  static const Color pageLink = Color(0xFF2F6FED);
  static const Color pageLinkDark = Color(0xFF4C8DFF);

  /// Quick ink & highlighter palette tokens for the floating pill toolbar.
  static const Color inkRedLight = Color(0xFFDC2626);
  static const Color inkRedDark = Color(0xFFF87171);
  static const Color highlighterYellow = Color(0x66FACC15);
  static const Color highlighterBlue = Color(0x553B82F6);
  static const Color highlighterPink = Color(0x55F472B6);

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
