import 'dart:math' show Point;
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/helpers/color.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/models/viewport.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/view_painter.dart';
import 'package:butterfly/views/edit.dart';
import 'package:butterfly/views/view/reading_mode.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

class _MockDocumentBloc extends Mock implements DocumentBloc {}

class _MockSettingsCubit extends Mock implements SettingsCubit {}

class _MockWindowCubit extends Mock implements WindowCubit {}

class _MockFileSystem extends Mock implements ButterflyFileSystem {}

void main() {
  group('PR 4 — Note screen reskin', () {
    test(
      'ViewPainter paints canvasBg and 24px dot grid in light and dark',
      () async {
        final document = NoteData(Archive());
        final page = DocumentPage();
        final info = DocumentInfo();
        const viewport = CameraViewport.unbaked();

        Future<({Color bg, Color dot})> sampleCanvas(NoteColors colors) async {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, 48, 48));
          ViewPainter(
            document,
            page,
            info,
            cameraViewport: viewport,
            noteColors: colors,
          ).paint(canvas, const Size(48, 48));
          final picture = recorder.endRecording();
          final image = await picture.toImage(48, 48);
          final byteData = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          picture.dispose();
          image.dispose();
          final bytes = byteData!.buffer.asUint8List();
          Color pixelAt(int x, int y) {
            final i = (y * 48 + x) * 4;
            return Color.fromARGB(
              bytes[i + 3],
              bytes[i],
              bytes[i + 1],
              bytes[i + 2],
            );
          }

          return (bg: pixelAt(0, 0), dot: pixelAt(12, 12));
        }

        for (final colors in [NoteColors.light, NoteColors.dark]) {
          final sampled = await sampleCanvas(colors);
          expect(sampled.bg, colors.canvasBg);
          expect(sampled.dot, isNot(colors.canvasBg));
        }
      },
    );

    test('Page decoration uses surface, radius 8, hairline border, and single subtle shadow', () {
      for (final colors in [NoteColors.light, NoteColors.dark]) {
        final decoration = notePageDecoration(colors);
        expect(decoration.color, colors.surface);
        expect(decoration.borderRadius, BorderRadius.circular(8));
        expect(decoration.border, Border.all(color: colors.border));
        expect(decoration.boxShadow, hasLength(1));
        final shadow = decoration.boxShadow!.single;
        expect(shadow.offset, const Offset(0, 1));
        expect(shadow.blurRadius, 2);
        expect(shadow.color, colors.textPrimary.withValues(alpha: 0.06));
      }
      // Verify light shadow uses NoteColors.light.textPrimary (#111827) at 6% alpha.
      final lightShadowColor = notePageShadow(NoteColors.light).single.color;
      expect((lightShadowColor.r * 255).round(), 0x11);
      expect((lightShadowColor.g * 255).round(), 0x18);
      expect((lightShadowColor.b * 255).round(), 0x27);
      expect(lightShadowColor.a, closeTo(0.06, 0.005));
    });

    test(
      'Spacing grid and radii follow 4px grid (8/12/16/24, 8/12/28/full)',
      () {
        expect(kSpace1, 4.0);
        expect(kSpace2, 8.0);
        expect(kSpace3, 12.0);
        expect(kSpace4, 16.0);
        expect(kSpace6, 24.0);
        expect(kRadiusCard, 8.0);
        expect(kRadiusPanel, 12.0);
        expect(kNotewisePillRadius, 28.0);
        expect(kRadiusChip, greaterThanOrEqualTo(999.0));
      },
    );

    test('Pen default color is ink and never recolored to accent', () {
      final lightTools = DocumentDefaults.createTools();
      final lightPen = lightTools.whereType<PenTool>().first;
      final lightPaint = lightPen.property.paint as SolidElementPaint;
      expect(lightPaint.color, srgbFromColor(NoteColors.light.ink));
      expect(lightPaint.color, isNot(srgbFromColor(NoteColors.light.accent)));

      final darkBg = srgbFromColor(NoteColors.dark.surface);
      final darkDefault = getDefaultColor(darkBg);
      expect(darkDefault, srgbFromColor(NoteColors.dark.ink));
      expect(darkDefault, isNot(srgbFromColor(NoteColors.dark.accent)));

      final lightBg = srgbFromColor(NoteColors.light.surface);
      expect(getDefaultColor(lightBg), srgbFromColor(NoteColors.light.ink));
    });

    test('Theme registers 12% accent selection tint', () {
      final lightTheme = getThemeData('Classic', false);
      final darkTheme = getThemeData('Classic', true);
      expect(
        lightTheme.textSelectionTheme.selectionColor,
        NoteColors.light.accent.withValues(alpha: 0.12),
      );
      expect(
        darkTheme.textSelectionTheme.selectionColor,
        NoteColors.dark.accent.withValues(alpha: 0.12),
      );
    });

    testWidgets(
      'ReadingModeView follows 62-72ch column, 1.55 line height, 24 title, left-aligned in light and dark',
      (tester) async {
        final page = DocumentPage(
          layers: [
            DocumentLayer(
              id: 'default',
              content: [
                MarkdownElement(
                  position: const Point(0, 20),
                  text: 'Second paragraph of notes.',
                ),
                MarkdownElement(
                  position: const Point(0, 0),
                  text: 'First paragraph of notes.',
                ),
              ],
            ),
          ],
        );

        for (final isDark in [false, true]) {
          final expectedColors = isDark ? NoteColors.dark : NoteColors.light;
          await tester.pumpWidget(
            MaterialApp(
              theme: getThemeData('Classic', isDark),
              home: Scaffold(
                body: SizedBox(
                  width: 1200,
                  height: 800,
                  child: ReadingModeView.fromPage(
                    title: 'Organic Chemistry Notes',
                    page: page,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final bg = tester.widget<ColoredBox>(
            find.byKey(const Key('reading-mode-background')),
          );
          expect(bg.color, expectedColors.canvasBg);

          final pageBox = tester.widget<DecoratedBox>(
            find.byKey(const Key('reading-mode-page')),
          );
          expect(pageBox.decoration, notePageDecoration(expectedColors));

          final titleWidget = tester.widget<SelectableText>(
            find.byKey(const Key('reading-mode-title')),
          );
          expect(titleWidget.data, 'Organic Chemistry Notes');
          expect(titleWidget.textAlign, TextAlign.left);
          expect(titleWidget.style?.fontSize, 24.0);
          expect(titleWidget.style?.color, expectedColors.textPrimary);

          final firstPara = tester.widget<SelectableText>(
            find.widgetWithText(SelectableText, 'First paragraph of notes.'),
          );
          expect(firstPara.textAlign, TextAlign.left);
          expect(firstPara.style?.height, 1.55);
          expect(firstPara.style?.color, expectedColors.textPrimary);

          final columnBox = tester.widget<ConstrainedBox>(
            find.byKey(const Key('reading-mode-column')),
          );
          final innerWidth = columnBox.constraints.maxWidth - kSpace6 * 2;
          final charEstimate =
              innerWidth / (kReadingBodyFontSize * kReadingCharAdvanceRatio);
          expect(charEstimate, greaterThanOrEqualTo(62));
          expect(charEstimate, lessThanOrEqualTo(72));
        }
      },
    );

    testWidgets(
      'EditToolbar renders centered Notewise pill with 7 tools, 3 color dots, palette, and 3 width dots',
      (tester) async {
        final bloc = _MockDocumentBloc();
        final settingsCubit = _MockSettingsCubit();
        final windowCubit = _MockWindowCubit();
        final transformCubit = TransformCubit(1.0);
        addTearDown(transformCubit.close);

        const settings = ButterflySettings();
        when(() => settingsCubit.state).thenReturn(settings);
        when(() => settingsCubit.stream)
            .thenAnswer((_) => const Stream.empty());

        final windowState = WindowState(fullScreen: false);
        when(() => windowCubit.state).thenReturn(windowState);
        when(() => windowCubit.stream).thenAnswer((_) => const Stream.empty());

        final controller = EditorController(
          settingsCubit,
          transformCubit,
          const CameraViewport.unbaked(),
        );
        addTearDown(() async {
          await controller.rendererCubit.close();
          await controller.toolCubit.close();
          await controller.inputCubit.close();
          await controller.saveCubit.close();
          await controller.viewCubit.close();
        });

        final fileSystem = _MockFileSystem();
        final loadedState = DocumentLoadSuccess(
          NoteData(Archive())
              .setInfo(DocumentInfo(tools: DocumentDefaults.createTools())),
          page: DocumentPage(),
          pageName: 'Page 1',
          fileSystem: fileSystem,
          windowCubit: windowCubit,
        );
        when(() => bloc.state).thenReturn(loadedState);
        when(() => bloc.stream).thenAnswer((_) => const Stream.empty());

        await tester.pumpWidget(
          MaterialApp(
            theme: getThemeData('Classic', false),
            localizationsDelegates: [
              ...AppLocalizations.localizationsDelegates,
              LeapLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: MultiBlocProvider(
              providers: [
                BlocProvider<DocumentBloc>.value(value: bloc),
                BlocProvider<SettingsCubit>.value(value: settingsCubit),
                BlocProvider<WindowCubit>.value(value: windowCubit),
                BlocProvider<ToolCubit>.value(value: controller.toolCubit),
                BlocProvider<DocumentSaveCubit>.value(
                  value: controller.saveCubit,
                ),
                BlocProvider<EditorViewCubit>.value(
                  value: controller.viewCubit,
                ),
              ],
              child: RepositoryProvider<EditorController>.value(
                value: controller,
                child: const Scaffold(
                  body: Center(child: EditToolbar(isMobile: false)),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final surface = tester.widget<DecoratedBox>(
          find.byKey(const Key('edit-toolbar-surface')),
        );
        expect(surface.decoration, notewisePillDecoration(NoteColors.light));

        for (final key in [
          'pill-tool-pen',
          'pill-tool-highlighter',
          'pill-tool-eraser',
          'pill-tool-select',
          'pill-tool-shape',
          'pill-tool-text',
          'pill-tool-stamp',
          'pill-color-dot-0',
          'pill-color-dot-1',
          'pill-color-dot-2',
          'pill-color-palette-button',
          'pill-width-dot-0',
          'pill-width-dot-1',
          'pill-width-dot-2',
        ]) {
          expect(find.byKey(Key(key)), findsOneWidget, reason: 'missing $key');
        }
      },
    );
  });
}
