import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/models/paper_settings.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/home/new_note_dialog.dart';
import 'package:butterfly/views/home/paper_settings_sheet.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

class _MockDocumentBloc extends Mock implements DocumentBloc {}

class _FakeDocumentLoadSuccess extends Fake implements DocumentLoadSuccess {
  @override
  final DocumentPage page;

  @override
  final String pageName;

  _FakeDocumentLoadSuccess({required this.page, this.pageName = 'default'});
}

Widget _wrapApp(Widget child, {bool isDark = false}) {
  return MaterialApp(
    theme: getThemeData('Classic', isDark),
    localizationsDelegates: const [
      ...AppLocalizations.localizationsDelegates,
      LeapLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(const DocumentBackgroundsChanged([]));
  });

  group('PaperSettingsControls widget', () {
    testWidgets(
      'hides cell size & grid color on blank and reveals them for dots/grid/ruled',
      (tester) async {
        var current = const PaperSettings(pattern: PaperPattern.blank);

        await tester.pumpWidget(
          _wrapApp(
            StatefulBuilder(
              builder: (context, setState) => SingleChildScrollView(
                child: PaperSettingsControls(
                  value: current,
                  onChanged: (next) => setState(() => current = next),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('paper-settings-preview')), findsOneWidget);
        expect(find.byKey(const Key('paper-cell-size-section')), findsNothing);
        expect(find.byKey(const Key('paper-grid-color-section')), findsNothing);

        // Switch to Grid -> cell size and grid color appear.
        await tester.tap(find.byKey(const Key('paper-pattern-grid')));
        await tester.pumpAndSettle();

        expect(current.pattern, PaperPattern.grid);
        expect(
          find.byKey(const Key('paper-cell-size-section')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('paper-grid-color-section')),
          findsOneWidget,
        );

        // Cell size S / M / L chips + slider.
        await tester.tap(find.byKey(const Key('paper-cell-size-s')));
        await tester.pumpAndSettle();
        expect(current.cellSize, kCellSizeSmall);

        await tester.tap(find.byKey(const Key('paper-cell-size-l')));
        await tester.pumpAndSettle();
        expect(current.cellSize, kCellSizeLarge);

        // Toggle layout mode to Infinite.
        await tester.tap(find.byKey(const Key('paper-mode-infinite')));
        await tester.pumpAndSettle();
        expect(current.layoutMode, CanvasLayoutMode.infinite);

        // Select Cream paper preset (#FAF6EE) and Notebook Blue grid preset (#93C5FD).
        await tester.tap(find.byKey(const Key('paper-color-preset-1')));
        await tester.pumpAndSettle();
        expect(current.paperColor, kPaperColorCream);

        await tester.tap(find.byKey(const Key('grid-color-preset-2')));
        await tester.pumpAndSettle();
        expect(current.gridColor, kGridColorNotebookBlue);
      },
    );

    testWidgets('renders cleanly in dark theme and English locale', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          SingleChildScrollView(
            child: PaperSettingsControls(
              value: const PaperSettings(pattern: PaperPattern.dots),
              onChanged: (_) {},
            ),
          ),
          isDark: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Paged (A4)'), findsOneWidget);
      expect(find.text('Infinite'), findsOneWidget);
      expect(find.text('Dots'), findsOneWidget);
      expect(find.byKey(const Key('paper-color-custom')), findsOneWidget);
      expect(find.byKey(const Key('grid-color-custom')), findsOneWidget);
    });
  });

  group('showPaperSettingsSheet', () {
    testWidgets('streams live updates on every control change', (tester) async {
      final updates = <PaperSettings>[];

      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (context) => Center(
              child: FilledButton(
                key: const Key('open-paper-sheet'),
                onPressed: () => showPaperSettingsSheet(
                  context,
                  initial: const PaperSettings(
                    layoutMode: CanvasLayoutMode.infinite,
                    pattern: PaperPattern.blank,
                  ),
                  onChanged: updates.add,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('open-paper-sheet')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('paper-settings-sheet')), findsOneWidget);
      expect(find.text('Paper Settings'), findsOneWidget);

      await tester.tap(find.byKey(const Key('paper-mode-paged')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('paper-pattern-ruled')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('paper-cell-size-s')));
      await tester.pumpAndSettle();

      expect(updates, hasLength(3));
      expect(updates.last.layoutMode, CanvasLayoutMode.paged);
      expect(updates.last.pattern, PaperPattern.ruled);
      expect(updates.last.cellSize, kCellSizeSmall);
    });
  });

  group('NewNoteDialog upgraded flow', () {
    testWidgets(
      'customizes mode, pattern, cell size, colors and returns matching choice + settings',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        NewNoteChoice? result;
        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (context) => Center(
                child: FilledButton(
                  key: const Key('open-new-note'),
                  onPressed: () async {
                    result = await showNewNoteDialog(context);
                  },
                  child: const Text('New'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open-new-note')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('paper-mode-infinite')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('new-note-grid')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('paper-cell-size-l')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('paper-color-preset-1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('grid-color-preset-2')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('new-note-create')));
        await tester.tap(find.byKey(const Key('new-note-create')));
        await tester.pumpAndSettle();

        expect(result, NewNoteChoice.grid);
        expect(
          NewNoteDialog.lastConfirmedSettings,
          const PaperSettings(
            layoutMode: CanvasLayoutMode.infinite,
            pattern: PaperPattern.grid,
            cellSize: kCellSizeLarge,
            paperColor: kPaperColorCream,
            gridColor: kGridColorNotebookBlue,
          ),
        );
      },
    );
  });

  group('applyPaperSettingsToDocumentBloc', () {
    test('dispatches background update and creates initial A4 area when switching to paged', () {
      final bloc = _MockDocumentBloc();
      when(() => bloc.state).thenReturn(
        _FakeDocumentLoadSuccess(page: const DocumentPage(), pageName: 'p1'),
      );
      when(() => bloc.add(any())).thenReturn(null);

      const settings = PaperSettings(
        layoutMode: CanvasLayoutMode.paged,
        pattern: PaperPattern.grid,
        cellSize: kCellSizeMedium,
        paperColor: kPaperColorCream,
        gridColor: kGridColorNotebookBlue,
      );
      applyPaperSettingsToDocumentBloc(bloc, settings);

      final captured = verify(() => bloc.add(captureAny())).captured;
      expect(captured, hasLength(2));
      expect(captured[0], isA<DocumentBackgroundsChanged>());
      final bgEvent = captured[0] as DocumentBackgroundsChanged;
      expect(bgEvent.pageName, 'p1');
      expect(bgEvent.backgrounds, hasLength(1));
      expect(
        bgEvent.backgrounds.first.extra[kPaperLayoutModeExtraKey],
        kPaperLayoutModePagedValue,
      );

      expect(captured[1], isA<AreasCreated>());
      final areaEvent = captured[1] as AreasCreated;
      expect(areaEvent.areas, hasLength(1));
      expect(areaEvent.areas.first.area?.width, kPagedA4Width);
      expect(areaEvent.areas.first.area?.height, kPagedA4Height);
    });

    test('dispatches only background update when switching to infinite', () {
      final bloc = _MockDocumentBloc();
      when(() => bloc.state).thenReturn(
        _FakeDocumentLoadSuccess(page: const DocumentPage(), pageName: 'p1'),
      );
      when(() => bloc.add(any())).thenReturn(null);

      const settings = PaperSettings(
        layoutMode: CanvasLayoutMode.infinite,
        pattern: PaperPattern.blank,
      );
      applyPaperSettingsToDocumentBloc(bloc, settings);

      final captured = verify(() => bloc.add(captureAny())).captured;
      expect(captured, hasLength(1));
      expect(captured[0], isA<DocumentBackgroundsChanged>());
      final bgEvent = captured[0] as DocumentBackgroundsChanged;
      expect(
        bgEvent.backgrounds.first.extra[kPaperLayoutModeExtraKey],
        kPaperLayoutModeInfiniteValue,
      );
    });
  });
}
