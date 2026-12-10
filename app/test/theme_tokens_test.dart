import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:butterfly/models/viewport.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/view_painter.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('NoteColors', () {
    test('light palette matches exact design tokens', () {
      expect(NoteColors.light.canvasBg, const Color(0xFFFAF8F4));
      expect(NoteColors.light.surface, const Color(0xFFFFFFFF));
      expect(NoteColors.light.surfaceSunken, const Color(0xFFF2EEE6));
      expect(NoteColors.light.border, const Color(0xFFE4DED2));
      expect(NoteColors.light.textPrimary, const Color(0xFF26221E));
      expect(NoteColors.light.textSecondary, const Color(0xFF6F675E));
      expect(NoteColors.light.textTertiary, const Color(0xFFA39A8E));
      expect(NoteColors.light.accent, const Color(0xFFC4840D));
      expect(
        NoteColors.light.accentSoft,
        const Color(0xFFC4840D).withValues(alpha: 0.12),
      );
      expect(NoteColors.light.ink, const Color(0xFF1F1C18));
    });

    test('dark palette matches exact design tokens', () {
      expect(NoteColors.dark.canvasBg, const Color(0xFF17161A));
      expect(NoteColors.dark.surface, const Color(0xFF211F25));
      expect(NoteColors.dark.surfaceSunken, const Color(0xFF1B1A1F));
      expect(NoteColors.dark.border, const Color(0xFF35323A));
      expect(NoteColors.dark.textPrimary, const Color(0xFFE8E4DD));
      expect(NoteColors.dark.textSecondary, const Color(0xFFA49C92));
      expect(NoteColors.dark.textTertiary, const Color(0xFF6F675E));
      expect(NoteColors.dark.accent, const Color(0xFFE0A43A));
      expect(
        NoteColors.dark.accentSoft,
        const Color(0xFFE0A43A).withValues(alpha: 0.14),
      );
      expect(NoteColors.dark.ink, const Color(0xFFF1EDE6));
    });

    test('copyWith and lerp preserve and interpolate tokens', () {
      final modified = NoteColors.light.copyWith(canvasBg: Colors.black);
      expect(modified.canvasBg, Colors.black);
      expect(modified.surface, NoteColors.light.surface);

      expect(NoteColors.light.lerp(NoteColors.dark, 0.0), NoteColors.light);
      expect(NoteColors.light.lerp(NoteColors.dark, 1.0), NoteColors.dark);
      expect(NoteColors.light.lerp(null, 0.5), NoteColors.light);

      final mid = NoteColors.light.lerp(NoteColors.dark, 0.5);
      expect(
        mid.canvasBg,
        Color.lerp(NoteColors.light.canvasBg, NoteColors.dark.canvasBg, 0.5),
      );
    });

    test('getThemeData registers light and dark NoteColors extensions', () {
      final lightTheme = getThemeData('Classic', false);
      final darkTheme = getThemeData('Classic', true);

      expect(lightTheme.extension<NoteColors>(), NoteColors.light);
      expect(darkTheme.extension<NoteColors>(), NoteColors.dark);

      // Existing FlexScheme and classic fork colours stay intact.
      expect(lightTheme.colorScheme.primary, kClassicThemePrimary);
      expect(darkTheme.colorScheme.primary, kClassicThemePrimary);

      final otherScheme = getThemes().firstWhere((t) => t != 'Classic');
      expect(getThemeData(otherScheme, false).extension<NoteColors>(), NoteColors.light);
      expect(getThemeData(otherScheme, true).extension<NoteColors>(), NoteColors.dark);
    });

    testWidgets('switching ThemeMode flips NoteColors and canvas background', (
      tester,
    ) async {
      final themeMode = ValueNotifier<ThemeMode>(ThemeMode.light);
      addTearDown(themeMode.dispose);

      NoteColors? resolved;
      final document = NoteData(Archive());
      final page = DocumentPage();
      final info = DocumentInfo();
      const viewport = CameraViewport.unbaked();

      await tester.pumpWidget(
        ValueListenableBuilder<ThemeMode>(
          valueListenable: themeMode,
          builder: (context, mode, _) => MaterialApp(
            themeMode: mode,
            theme: getThemeData('Classic', false),
            darkTheme: getThemeData('Classic', true),
            home: Builder(
              builder: (context) {
                resolved = Theme.of(context).extension<NoteColors>();
                final noteColors = NoteColors.of(context);
                return Stack(
                  children: [
                    Container(
                      key: const Key('canvas-bg'),
                      color: noteColors.canvasBg,
                    ),
                    CustomPaint(
                      key: const Key('canvas-paint'),
                      size: const Size(200, 200),
                      painter: ViewPainter(
                        document,
                        page,
                        info,
                        cameraViewport: viewport,
                        colorScheme: ColorScheme.of(context),
                        noteColors: noteColors,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );

      expect(resolved, NoteColors.light);
      final lightContainer = tester.widget<Container>(
        find.byKey(const Key('canvas-bg')),
      );
      expect(lightContainer.color, const Color(0xFFFAF8F4));

      final lightPainter =
          tester
                  .widget<CustomPaint>(find.byKey(const Key('canvas-paint')))
                  .painter!
              as ViewPainter;
      expect(lightPainter.noteColors, NoteColors.light);

      // Switch to dark mode.
      themeMode.value = ThemeMode.dark;
      await tester.pumpAndSettle();

      expect(resolved, NoteColors.dark);
      final darkContainer = tester.widget<Container>(
        find.byKey(const Key('canvas-bg')),
      );
      expect(darkContainer.color, const Color(0xFF17161A));

      final darkPainter =
          tester
                  .widget<CustomPaint>(find.byKey(const Key('canvas-paint')))
                  .painter!
              as ViewPainter;
      expect(darkPainter.noteColors, NoteColors.dark);
      expect(darkPainter.shouldRepaint(lightPainter), isTrue);
    });

    test('ViewPainter paints NoteColors.canvasBg when provided', () async {
      final document = NoteData(Archive());
      final page = DocumentPage();
      final info = DocumentInfo();
      const viewport = CameraViewport.unbaked();

      Future<Color> sampleBackground(NoteColors? noteColors) async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, 4, 4));
        ViewPainter(
          document,
          page,
          info,
          cameraViewport: viewport,
          noteColors: noteColors,
        ).paint(canvas, const Size(4, 4));
        final picture = recorder.endRecording();
        final image = await picture.toImage(4, 4);
        final byteData = await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        picture.dispose();
        image.dispose();
        final bytes = byteData!.buffer.asUint8List();
        return Color.fromARGB(bytes[3], bytes[0], bytes[1], bytes[2]);
      }

      expect(await sampleBackground(NoteColors.light), const Color(0xFFFAF8F4));
      expect(await sampleBackground(NoteColors.dark), const Color(0xFF17161A));
      expect(await sampleBackground(null), Colors.white);
    });
  });
}
