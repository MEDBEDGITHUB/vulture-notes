import 'dart:math';

import 'package:butterfly/helpers/color.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_leap/material_leap.dart';

/// Canvas layout mode for a document page.
enum CanvasLayoutMode { paged, infinite }

/// Background paper pattern type.
enum PaperPattern { blank, dots, grid, ruled }

/// Key in [DocumentPage.extra] storing `'paged'` or `'infinite'`.
const String kPaperLayoutModeExtraKey = 'vultureLayoutMode';
const String kPaperLayoutModePagedValue = 'paged';
const String kPaperLayoutModeInfiniteValue = 'infinite';

/// Standard A4 page dimensions at 96 DPI (logical canvas units) and vertical gap.
const double kPagedA4Width = 794.0;
const double kPagedA4Height = 1123.0;
const double kPagedVerticalGap = 48.0;

/// Grid / dot / ruled cell spacing presets and bounds (in canvas units).
const double kCellSizeSmall = 24.0;
const double kCellSizeMedium = 40.0;
const double kCellSizeLarge = 56.0;
const double kCellSizeMin = 16.0;
const double kCellSizeMax = 80.0;

/// A named color swatch used for paper and grid color presets.
@immutable
class PaperColorPreset {
  final Color color;
  final String labelEn;
  final String labelRu;

  const PaperColorPreset({
    required this.color,
    required this.labelEn,
    required this.labelRu,
  });

  String label({required bool isRussian}) => isRussian ? labelRu : labelEn;
}

/// 5 curated Notewise-style paper color presets.
const Color kPaperColorWhite = Color(0xFFFFFFFF);
const Color kPaperColorCream = Color(0xFFFAF6EE);
const Color kPaperColorLightGray = Color(0xFFF2F3F7);
const Color kPaperColorSoftMint = Color(0xFFF1F6F1);
const Color kPaperColorDark = Color(0xFF1E1E22);

const List<PaperColorPreset> kPaperColorPresets = [
  PaperColorPreset(color: kPaperColorWhite, labelEn: 'White', labelRu: 'Белая'),
  PaperColorPreset(
    color: kPaperColorCream,
    labelEn: 'Cream',
    labelRu: 'Кремовая',
  ),
  PaperColorPreset(
    color: kPaperColorLightGray,
    labelEn: 'Light Gray',
    labelRu: 'Светло-серая',
  ),
  PaperColorPreset(
    color: kPaperColorSoftMint,
    labelEn: 'Soft Mint',
    labelRu: 'Мятная',
  ),
  PaperColorPreset(color: kPaperColorDark, labelEn: 'Dark', labelRu: 'Тёмная'),
];

/// 5 curated Notewise-style grid / ruling line color presets.
const Color kGridColorLightGray = Color(0xFFD1D5DB);
const Color kGridColorDarkGray = Color(0xFF6B7280);
const Color kGridColorNotebookBlue = Color(0xFF93C5FD);
const Color kGridColorWarm = Color(0xFFD6C7B2);
const Color kGridColorDarkPaper = Color(0xFF4B5563);

const List<PaperColorPreset> kGridColorPresets = [
  PaperColorPreset(
    color: kGridColorLightGray,
    labelEn: 'Light Gray',
    labelRu: 'Светло-серый',
  ),
  PaperColorPreset(
    color: kGridColorDarkGray,
    labelEn: 'Dark Gray',
    labelRu: 'Тёмно-серый',
  ),
  PaperColorPreset(
    color: kGridColorNotebookBlue,
    labelEn: 'Notebook Blue',
    labelRu: 'Тетрадный синий',
  ),
  PaperColorPreset(color: kGridColorWarm, labelEn: 'Warm', labelRu: 'Тёплый'),
  PaperColorPreset(
    color: kGridColorDarkPaper,
    labelEn: 'Soft Dark',
    labelRu: 'Для тёмной бумаги',
  ),
];

/// Complete paper & grid configuration for a document page.
@immutable
class PaperSettings {
  final CanvasLayoutMode layoutMode;
  final PaperPattern pattern;
  final double cellSize;
  final Color paperColor;
  final Color gridColor;

  const PaperSettings({
    this.layoutMode = CanvasLayoutMode.paged,
    this.pattern = PaperPattern.blank,
    this.cellSize = kCellSizeMedium,
    this.paperColor = kPaperColorWhite,
    this.gridColor = kGridColorLightGray,
  });

  /// Returns a new [PaperSettings] with selected fields replaced.
  PaperSettings copyWith({
    CanvasLayoutMode? layoutMode,
    PaperPattern? pattern,
    double? cellSize,
    Color? paperColor,
    Color? gridColor,
  }) {
    return PaperSettings(
      layoutMode: layoutMode ?? this.layoutMode,
      pattern: pattern ?? this.pattern,
      cellSize: (cellSize ?? this.cellSize).clamp(kCellSizeMin, kCellSizeMax),
      paperColor: paperColor ?? this.paperColor,
      gridColor: gridColor ?? this.gridColor,
    );
  }

  /// Converts this configuration into a standard [PatternTexture] without
  /// requiring any schema changes in `butterfly_api`.
  PatternTexture toTexture() {
    final paperSrgb = srgbFromColor(paperColor);
    final gridSrgb = srgbFromColor(gridColor);
    final clampedCell = cellSize.clamp(kCellSizeMin, kCellSizeMax).toDouble();

    switch (pattern) {
      case PaperPattern.blank:
        return PatternTexture(boxColor: paperSrgb);
      case PaperPattern.dots:
        final dotSize = (clampedCell * 0.125).clamp(2.5, 6.0);
        final maskStroke = (clampedCell - dotSize).clamp(1.0, clampedCell);
        return PatternTexture(
          boxColor: paperSrgb,
          boxWidth: clampedCell,
          boxHeight: clampedCell,
          boxXCount: 1,
          boxYCount: 2,
          boxXStroke: dotSize,
          boxYStroke: maskStroke,
          boxXColor: gridSrgb,
          boxYColor: paperSrgb,
        );
      case PaperPattern.grid:
        return PatternTexture(
          boxColor: paperSrgb,
          boxWidth: clampedCell,
          boxHeight: clampedCell,
          boxXColor: gridSrgb,
          boxYColor: gridSrgb,
          boxXStroke: 1.0,
          boxYStroke: 1.0,
        );
      case PaperPattern.ruled:
        return PatternTexture(
          boxColor: paperSrgb,
          boxHeight: clampedCell,
          boxXColor: gridSrgb,
          boxYColor: gridSrgb,
          boxYStroke: 1.0,
        );
    }
  }

  /// Convenience wrapper returning a [TextureBackground] for [toTexture],
  /// storing [kPaperLayoutModeExtraKey] in the background's `extra` metadata
  /// so live updates via `DocumentBackgroundsChanged` persist layout mode.
  Background toBackground({Map<String, dynamic> extra = const {}}) =>
      Background.texture(texture: toTexture(), extra: applyToExtra(extra));

  /// Returns a copy of [existing] `extra` map with [kPaperLayoutModeExtraKey]
  /// updated to reflect [layoutMode].
  Map<String, dynamic> applyToExtra(Map<String, dynamic> existing) {
    return {
      ...existing,
      kPaperLayoutModeExtraKey: layoutMode == CanvasLayoutMode.paged
          ? kPaperLayoutModePagedValue
          : kPaperLayoutModeInfiniteValue,
    };
  }

  /// Parses [PaperSettings] back from an existing [DocumentPage]'s backgrounds
  /// and `extra` metadata.
  static PaperSettings fromPage(DocumentPage page) {
    final mode = isPagedMode(page)
        ? CanvasLayoutMode.paged
        : CanvasLayoutMode.infinite;

    PatternTexture? texture;
    for (final bg in page.backgrounds) {
      if (bg is TextureBackground) {
        final t = bg.texture;
        if (t is PatternTexture) {
          texture = t;
          break;
        }
      }
    }

    if (texture == null) {
      return PaperSettings(layoutMode: mode);
    }

    final paperColor = texture.boxColor.toColor();
    final hasX = texture.boxWidth > 0 && texture.boxXCount > 0;
    final hasY = texture.boxHeight > 0 && texture.boxYCount > 0;

    if (hasX && hasY) {
      final isDots =
          texture.boxYColor == texture.boxColor &&
          texture.boxYStroke > texture.boxXStroke;
      final cell = texture.boxWidth.clamp(kCellSizeMin, kCellSizeMax);
      return PaperSettings(
        layoutMode: mode,
        pattern: isDots ? PaperPattern.dots : PaperPattern.grid,
        cellSize: cell.toDouble(),
        paperColor: paperColor,
        gridColor: texture.boxXColor.toColor(),
      );
    }

    if (hasY) {
      final cell = texture.boxHeight.clamp(kCellSizeMin, kCellSizeMax);
      return PaperSettings(
        layoutMode: mode,
        pattern: PaperPattern.ruled,
        cellSize: cell.toDouble(),
        paperColor: paperColor,
        gridColor: texture.boxYColor.toColor(),
      );
    }

    return PaperSettings(
      layoutMode: mode,
      pattern: PaperPattern.blank,
      cellSize: kCellSizeMedium,
      paperColor: paperColor,
      gridColor: paperColor.isDark()
          ? kGridColorDarkPaper
          : kGridColorLightGray,
    );
  }

  /// Whether [page] is configured in paged A4 layout mode.
  ///
  /// Checks the first background's `extra[kPaperLayoutModeExtraKey]` first
  /// (updated live by `DocumentBackgroundsChanged`), falling back to
  /// `page.extra[kPaperLayoutModeExtraKey]`.
  static bool isPagedMode(DocumentPage page) {
    for (final bg in page.backgrounds) {
      if (bg.extra.containsKey(kPaperLayoutModeExtraKey)) {
        return bg.extra[kPaperLayoutModeExtraKey] == kPaperLayoutModePagedValue;
      }
    }
    return page.extra[kPaperLayoutModeExtraKey] == kPaperLayoutModePagedValue;
  }

  /// Returns all page [Area]s of [page] sorted top-to-bottom (then left-to-right).
  static List<Area> pagedAreasOf(DocumentPage page) {
    final sorted = List<Area>.of(page.areas);
    sorted.sort((a, b) {
      final yCmp = a.position.y.compareTo(b.position.y);
      if (yCmp != 0) return yCmp;
      return a.position.x.compareTo(b.position.x);
    });
    return sorted;
  }

  /// Returns the combined bounding [Rect] covering all [areas] in paged mode
  /// (including the vertical spacing between pages), or `null` when [areas] is
  /// empty.
  static Rect? combinedPagedBounds(List<Area> areas) {
    if (areas.isEmpty) return null;
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    for (final area in areas) {
      final left = area.position.x;
      final top = area.position.y;
      final right = left + area.width;
      final bottom = top + area.height;
      if (left < minX) minX = left;
      if (top < minY) minY = top;
      if (right > maxX) maxX = right;
      if (bottom > maxY) maxY = bottom;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  /// Ensures at least one initial A4 [Area] exists when switching to paged mode.
  static List<Area> ensureInitialPagedAreas(List<Area> existing) {
    if (existing.isNotEmpty) {
      return List<Area>.of(existing);
    }
    return const [
      Area(
        name: 'Page 1',
        width: kPagedA4Width,
        height: kPagedA4Height,
        position: Point<double>(0, 0),
        isInitial: true,
      ),
    ];
  }

  /// Creates the next vertical A4 [Area] directly below the bottom-most area in
  /// [existing] with a [kPagedVerticalGap] (`48 px`) gap.
  static Area createNextPagedArea(List<Area> existing) {
    if (existing.isEmpty) {
      return const Area(
        name: 'Page 1',
        width: kPagedA4Width,
        height: kPagedA4Height,
        position: Point<double>(0, 0),
        isInitial: true,
      );
    }

    var bottomMost = existing.first;
    var maxBottom = bottomMost.position.y + bottomMost.height;
    for (final area in existing.skip(1)) {
      final bottom = area.position.y + area.height;
      if (bottom > maxBottom) {
        maxBottom = bottom;
        bottomMost = area;
      }
    }

    final existingNames = existing.map((a) => a.name).toSet();
    var pageNumber = existing.length + 1;
    while (existingNames.contains('Page $pageNumber')) {
      pageNumber++;
    }

    return Area(
      name: 'Page $pageNumber',
      width: kPagedA4Width,
      height: kPagedA4Height,
      position: Point<double>(
        bottomMost.position.x,
        maxBottom + kPagedVerticalGap,
      ),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PaperSettings &&
        other.layoutMode == layoutMode &&
        other.pattern == pattern &&
        other.cellSize == cellSize &&
        other.paperColor == paperColor &&
        other.gridColor == gridColor;
  }

  @override
  int get hashCode =>
      Object.hash(layoutMode, pattern, cellSize, paperColor, gridColor);

  @override
  String toString() =>
      'PaperSettings(layoutMode: $layoutMode, pattern: $pattern, '
      'cellSize: $cellSize, paperColor: $paperColor, gridColor: $gridColor)';
}
