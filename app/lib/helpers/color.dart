import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';

SRGBColor srgbFromColor(Color color) => SRGBColor.from(
  r: (color.r * 255).round(),
  g: (color.g * 255).round(),
  b: (color.b * 255).round(),
  a: (color.a * 255).round(),
);

SRGBColor getDefaultColor(SRGBColor background) {
  final ink = background.toColor().isDark()
      ? NoteColors.dark.ink
      : NoteColors.light.ink;
  return srgbFromColor(ink);
}

SRGBColor _updateColor(
  SRGBColor color,
  SRGBColor defaultColor, {
  bool force = false,
}) {
  return force ||
          color == .black ||
          color == srgbFromColor(NoteColors.light.ink) ||
          color == srgbFromColor(NoteColors.dark.ink)
      ? defaultColor
      : color;
}

ElementPaint _updatePaintDefaultColor(
  ElementPaint paint,
  SRGBColor defaultColor, {
  bool force = false,
}) {
  return switch (paint) {
    SolidElementPaint e => e.copyWith(
      color: _updateColor(e.color, defaultColor, force: force),
    ),
    _ when force => ElementPaint.solid(color: defaultColor, blur: paint.blur),
    _ => paint,
  };
}

Tool updateToolDefaultColor(Tool tool, SRGBColor color, {bool force = false}) {
  final defaultColor = getDefaultColor(color);

  return switch (tool) {
    PenTool e => e.copyWith(
      property: e.property.copyWith(
        paint: _updatePaintDefaultColor(
          e.property.paint,
          defaultColor,
          force: force,
        ),
      ),
    ),
    ShapeTool e => e.copyWith(
      property: e.property.copyWith(
        paint: _updatePaintDefaultColor(
          e.property.paint,
          defaultColor,
          force: force,
        ),
      ),
    ),
    TableTool e => e.copyWith(
      border: e.border.copyWith(
        color: _updateColor(e.border.color, defaultColor, force: force),
      ),
    ),
    PolygonTool e => e.copyWith(
      property: e.property.copyWith(
        paint: _updatePaintDefaultColor(
          e.property.paint,
          defaultColor,
          force: force,
        ),
      ),
    ),
    LabelTool e => e.copyWith(
      foreground: _updateColor(e.foreground, defaultColor, force: force),
    ),
    BarcodeTool e => e.copyWith(
      color: _updateColor(e.color, defaultColor, force: force),
    ),
    _ => tool,
  };
}
