import 'dart:math';

import 'package:butterfly/helpers/color.dart';
import 'package:butterfly/models/paper_settings.dart';
import 'package:butterfly/views/home/new_note_dialog.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PaperSettings presets & constants', () {
    test('exposes 5 paper color presets and 5 grid color presets', () {
      expect(kPaperColorPresets, hasLength(5));
      expect(kGridColorPresets, hasLength(5));
      expect(kPaperColorPresets.first.color, kPaperColorWhite);
      expect(kPaperColorPresets.last.color, kPaperColorDark);
      expect(kGridColorPresets.first.color, kGridColorLightGray);
      expect(kGridColorPresets.last.color, kGridColorDarkPaper);

      for (final preset in [...kPaperColorPresets, ...kGridColorPresets]) {
        expect(preset.label(isRussian: false), isNotEmpty);
        expect(preset.label(isRussian: true), isNotEmpty);
      }
    });

    test('clamps cellSize within [kCellSizeMin, kCellSizeMax]', () {
      const base = PaperSettings();
      expect(base.copyWith(cellSize: 4).cellSize, kCellSizeMin);
      expect(base.copyWith(cellSize: 200).cellSize, kCellSizeMax);
      expect(base.copyWith(cellSize: 32).cellSize, 32.0);
    });
  });

  group('PaperSettings texture & page round-trip', () {
    test('round-trips all 4 patterns with custom colors and cell sizes', () {
      final cases = [
        const PaperSettings(
          layoutMode: CanvasLayoutMode.paged,
          pattern: PaperPattern.blank,
          cellSize: kCellSizeMedium,
          paperColor: kPaperColorCream,
          gridColor: kGridColorLightGray,
        ),
        const PaperSettings(
          layoutMode: CanvasLayoutMode.paged,
          pattern: PaperPattern.dots,
          cellSize: kCellSizeSmall,
          paperColor: kPaperColorLightGray,
          gridColor: kGridColorDarkGray,
        ),
        const PaperSettings(
          layoutMode: CanvasLayoutMode.infinite,
          pattern: PaperPattern.grid,
          cellSize: kCellSizeLarge,
          paperColor: kPaperColorSoftMint,
          gridColor: kGridColorNotebookBlue,
        ),
        const PaperSettings(
          layoutMode: CanvasLayoutMode.paged,
          pattern: PaperPattern.ruled,
          cellSize: 64.0,
          paperColor: kPaperColorDark,
          gridColor: kGridColorDarkPaper,
        ),
      ];

      for (final original in cases) {
        final page = DocumentPage(
          backgrounds: [original.toBackground()],
          extra: original.applyToExtra(const {}),
        );
        final parsed = PaperSettings.fromPage(page);
        expect(parsed.layoutMode, original.layoutMode);
        expect(parsed.pattern, original.pattern);
        expect(parsed.paperColor.toARGB32(), original.paperColor.toARGB32());
        if (original.pattern != PaperPattern.blank) {
          expect(parsed.cellSize, original.cellSize);
          expect(parsed.gridColor.toARGB32(), original.gridColor.toARGB32());
        }
      }
    });

    test('dots pattern scales stroke widths cleanly across cell sizes', () {
      for (final size in [16.0, 24.0, 40.0, 56.0, 80.0]) {
        final settings = PaperSettings(
          pattern: PaperPattern.dots,
          cellSize: size,
          paperColor: kPaperColorCream,
          gridColor: kGridColorNotebookBlue,
        );
        final texture = settings.toTexture();
        expect(texture.boxWidth, size);
        expect(texture.boxHeight, size);
        expect(texture.boxColor, srgbFromColor(kPaperColorCream));
        expect(texture.boxXColor, srgbFromColor(kGridColorNotebookBlue));
        expect(texture.boxYColor, srgbFromColor(kPaperColorCream));
        expect(texture.boxXStroke, inInclusiveRange(2.5, 6.0));
        expect(texture.boxYStroke, closeTo(size - texture.boxXStroke, 0.001));
      }
    });

    test(
      'isPagedMode reads background.extra first and falls back to page.extra',
      () {
        const defaultPage = DocumentPage();
        expect(PaperSettings.isPagedMode(defaultPage), isFalse);

        const pagedByPageExtra = DocumentPage(
          extra: {kPaperLayoutModeExtraKey: kPaperLayoutModePagedValue},
        );
        expect(PaperSettings.isPagedMode(pagedByPageExtra), isTrue);

        final overriddenToInfinite = DocumentPage(
          extra: const {kPaperLayoutModeExtraKey: kPaperLayoutModePagedValue},
          backgrounds: [
            const PaperSettings(layoutMode: CanvasLayoutMode.infinite)
                .toBackground(),
          ],
        );
        expect(PaperSettings.isPagedMode(overriddenToInfinite), isFalse);

        final overriddenToPaged = DocumentPage(
          backgrounds: [
            const PaperSettings(layoutMode: CanvasLayoutMode.paged)
                .toBackground(),
          ],
        );
        expect(PaperSettings.isPagedMode(overriddenToPaged), isTrue);
      },
    );
  });

  group('PaperSettings paged A4 area helpers', () {
    test('ensureInitialPagedAreas creates A4 Page 1 when empty and preserves existing', () {
      final created = PaperSettings.ensureInitialPagedAreas(const []);
      expect(created, hasLength(1));
      expect(created.first.name, 'Page 1');
      expect(created.first.width, kPagedA4Width);
      expect(created.first.height, kPagedA4Height);
      expect(created.first.position, const Point<double>(0, 0));
      expect(created.first.isInitial, isTrue);

      final preserved = PaperSettings.ensureInitialPagedAreas(created);
      expect(preserved, equals(created));
    });

    test('createNextPagedArea stacks pages vertically with 48 px gap', () {
      final page1 = PaperSettings.createNextPagedArea(const []);
      expect(page1.name, 'Page 1');
      expect(page1.position, const Point<double>(0, 0));

      final page2 = PaperSettings.createNextPagedArea([page1]);
      expect(page2.name, 'Page 2');
      expect(page2.width, kPagedA4Width);
      expect(page2.height, kPagedA4Height);
      expect(
        page2.position,
        const Point<double>(0, kPagedA4Height + kPagedVerticalGap),
      );

      final page3 = PaperSettings.createNextPagedArea([page1, page2]);
      expect(page3.name, 'Page 3');
      expect(
        page3.position.y,
        closeTo((kPagedA4Height + kPagedVerticalGap) * 2, 0.001),
      );
    });

    test('pagedAreasOf sorts areas top-to-bottom', () {
      const p2 = Area(
        name: 'Page 2',
        width: kPagedA4Width,
        height: kPagedA4Height,
        position: Point<double>(0, 1171),
      );
      const p1 = Area(
        name: 'Page 1',
        width: kPagedA4Width,
        height: kPagedA4Height,
        position: Point<double>(0, 0),
      );
      final page = const DocumentPage(areas: [p2, p1]);
      final sorted = PaperSettings.pagedAreasOf(page);
      expect(sorted.map((a) => a.name).toList(), ['Page 1', 'Page 2']);
    });
  });

  group('createPaperTemplate with PaperSettings', () {
    test(
      'creates paged template with initial A4 area and matching settings',
      () async {
        const settings = PaperSettings(
          layoutMode: CanvasLayoutMode.paged,
          pattern: PaperPattern.grid,
          cellSize: kCellSizeLarge,
          paperColor: kPaperColorCream,
          gridColor: kGridColorNotebookBlue,
        );
        final template = await createPaperTemplate(
          NewNoteChoice.grid,
          settings: settings,
        );
        final page = template.getPage()!;
        expect(PaperSettings.isPagedMode(page), isTrue);
        expect(page.areas, hasLength(1));
        expect(page.areas.first.width, kPagedA4Width);
        expect(page.areas.first.height, kPagedA4Height);
        expect(PaperSettings.fromPage(page), settings);
      },
    );

    test('creates infinite template with no initial areas', () async {
      const settings = PaperSettings(
        layoutMode: CanvasLayoutMode.infinite,
        pattern: PaperPattern.dots,
        cellSize: kCellSizeSmall,
        paperColor: kPaperColorDark,
        gridColor: kGridColorDarkPaper,
      );
      final template = await createPaperTemplate(
        NewNoteChoice.dots,
        settings: settings,
      );
      final page = template.getPage()!;
      expect(PaperSettings.isPagedMode(page), isFalse);
      expect(page.areas, isEmpty);
      expect(PaperSettings.fromPage(page), settings);
    });
  });
}
