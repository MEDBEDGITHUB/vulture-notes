import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/settings/home.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/files/grid.dart';
import 'package:butterfly/views/files/view.dart';
import 'package:butterfly/views/home/new_note_dialog.dart';
import 'package:butterfly/views/home/page.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mocks.dart';

void main() {
  late MockSettingsCubit settingsCubit;
  late MockButterflyFileSystem butterflyFileSystem;

  setUp(() {
    settingsCubit = MockSettingsCubit();
    butterflyFileSystem = MockButterflyFileSystem(settingsCubit: settingsCubit);

    when(() => settingsCubit.state).thenReturn(const ButterflySettings());
    when(() => settingsCubit.stream).thenAnswer((_) => const Stream.empty());
    when(() => settingsCubit.hasNewerVersion()).thenAnswer((_) async => false);
    when(() => settingsCubit.getRemote(any())).thenReturn(null);
    when(() => settingsCubit.toggleGridView()).thenAnswer((_) async {});
  });

  Widget buildHomeApp({bool isDark = false}) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<ButterflyFileSystem>.value(
          value: butterflyFileSystem,
        ),
      ],
      child: MaterialApp(
        theme: getThemeData('Classic', isDark),
        localizationsDelegates: const [
          ...AppLocalizations.localizationsDelegates,
          LeapLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: BlocProvider<SettingsCubit>.value(
          value: settingsCubit,
          child: const HomePage(),
        ),
      ),
    );
  }

  group('Notewise Library — Sidebar & Main Area', () {
    testWidgets(
      'renders collapsible 220px sidebar on tablet (>= 600) with All Notes, Recent, Folders, Settings and switches views cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(buildHomeApp());
        await tester.pumpAndSettle();

        final sidebarFinder = find.byKey(const Key('notewise-sidebar'));
        expect(sidebarFinder, findsOneWidget);
        expect(tester.getSize(sidebarFinder).width, 220.0);

        expect(find.byKey(const Key('sidebar-nav-all')), findsOneWidget);
        expect(find.byKey(const Key('sidebar-nav-recent')), findsOneWidget);
        expect(find.byKey(const Key('sidebar-nav-folders')), findsOneWidget);
        expect(find.byKey(const Key('sidebar-nav-settings')), findsOneWidget);

        // Default view is All Notes showing FilesView.
        expect(find.byType(FilesView), findsOneWidget);

        // Collapse sidebar and verify width shrinks.
        await tester.tap(find.byKey(const Key('notewise-sidebar-toggle')));
        await tester.pumpAndSettle();
        expect(tester.getSize(sidebarFinder).width, lessThan(100.0));

        // Expand back.
        await tester.tap(find.byKey(const Key('notewise-sidebar-toggle')));
        await tester.pumpAndSettle();
        expect(tester.getSize(sidebarFinder).width, 220.0);

        // Switch to Recent.
        await tester.tap(find.byKey(const Key('sidebar-nav-recent')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('recent-empty-state')), findsOneWidget);

        // Switch to Folders.
        await tester.tap(find.byKey(const Key('sidebar-nav-folders')));
        await tester.pumpAndSettle();
        expect(find.byType(FilesView), findsOneWidget);

        // Switch to Settings.
        await tester.tap(find.byKey(const Key('sidebar-nav-settings')));
        await tester.pumpAndSettle();
        expect(find.byType(SettingsPage), findsOneWidget);
        expect(find.byType(FilesView), findsNothing);
      },
    );

    testWidgets(
      'top bar has search input, grid/list toggle, and accent + New button',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(buildHomeApp());
        await tester.pumpAndSettle();

        // Search input accepts text.
        final searchFinder = find.byKey(const Key('library-search-input'));
        expect(searchFinder, findsOneWidget);
        await tester.enterText(searchFinder, 'Organic');
        await tester.pumpAndSettle();
        expect(find.text('Organic'), findsOneWidget);

        // Grid/List toggle invokes SettingsCubit.toggleGridView().
        final toggleFinder = find.byKey(const Key('library-view-toggle'));
        expect(toggleFinder, findsOneWidget);
        await tester.tap(toggleFinder);
        await tester.pumpAndSettle();
        verify(() => settingsCubit.toggleGridView()).called(1);

        // Prominent accent + New button uses NoteColors.accent.
        final newButtonFinder = find.byKey(const Key('library-new-button'));
        expect(newButtonFinder, findsOneWidget);
        final newButton = tester.widget<FilledButton>(newButtonFinder);
        final bgColor = newButton.style?.backgroundColor?.resolve({});
        expect(bgColor, NoteColors.light.accent);
      },
    );

    testWidgets('narrow mobile (< 600) uses bottom NavigationBar fallback', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(420, 840);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(buildHomeApp());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('notewise-sidebar')), findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byKey(const Key('library-new-button')), findsOneWidget);
    });
  });

  group('Notewise Library — NewNoteDialog', () {
    testWidgets(
      'tapping + New opens NewNoteDialog with all 5 options and returns expected choice',
      (tester) async {
        final expectedCases = [
          (const Key('new-note-blank'), 'Blank', NewNoteChoice.blank),
          (const Key('new-note-dots'), 'Dots', NewNoteChoice.dots),
          (const Key('new-note-grid'), 'Grid', NewNoteChoice.grid),
          (const Key('new-note-ruled'), 'Ruled', NewNoteChoice.ruled),
          (
            const Key('new-note-import-pdf'),
            'Import PDF',
            NewNoteChoice.importPdf,
          ),
        ];

        for (final (optionKey, label, expectedChoice) in expectedCases) {
          NewNoteChoice? result;
          await tester.pumpWidget(
            MaterialApp(
              theme: getThemeData('Classic', false),
              localizationsDelegates: const [
                ...AppLocalizations.localizationsDelegates,
                LeapLocalizations.delegate,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: FilledButton(
                      key: const Key('open-dialog-trigger'),
                      onPressed: () async {
                        result = await showNewNoteDialog(context);
                      },
                      child: const Text('+ New'),
                    ),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.byKey(const Key('open-dialog-trigger')));
          await tester.pumpAndSettle();

          expect(find.byType(NewNoteDialog), findsOneWidget);
          expect(find.text('Blank'), findsOneWidget);
          expect(find.text('Dots'), findsOneWidget);
          expect(find.text('Grid'), findsOneWidget);
          expect(find.text('Ruled'), findsOneWidget);
          expect(find.text('Import PDF'), findsOneWidget);
          expect(find.text(label), findsOneWidget);

          await tester.tap(find.byKey(optionKey));
          await tester.pumpAndSettle();

          if (expectedChoice != NewNoteChoice.importPdf) {
            await tester.ensureVisible(
              find.byKey(const Key('new-note-create')),
            );
            await tester.tap(find.byKey(const Key('new-note-create')));
            await tester.pumpAndSettle();
          }

          expect(find.byType(NewNoteDialog), findsNothing);
          expect(result, expectedChoice);
        }
      },
    );

    test('createPaperTemplate attaches matching background pattern', () async {
      for (final choice in [
        NewNoteChoice.blank,
        NewNoteChoice.dots,
        NewNoteChoice.grid,
        NewNoteChoice.ruled,
      ]) {
        final template = await createPaperTemplate(choice);
        final page = template.getPage();
        expect(page, isNotNull);
        expect(page!.backgrounds, hasLength(1));
      }
    });
  });

  group('Notewise Library — 3:4 Portrait Preview Card', () {
    testWidgets(
      'renders 3:4 portrait preview above and title, date/pages, and ... menu below in light & dark themes',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final realSettings = SettingsCubit(
          await SharedPreferences.getInstance(),
        );
        addTearDown(realSettings.close);

        final fileSystem = MockButterflyFileSystem(settingsCubit: realSettings);
        final entity = FileSystemFile<NoteFile>(
          const AssetLocation(path: 'Organic Chemistry.bfly'),
        );
        final nameController = TextEditingController();
        addTearDown(nameController.dispose);

        for (final isDark in [false, true]) {
          final expectedColors = isDark ? NoteColors.dark : NoteColors.light;
          await tester.pumpWidget(
            MultiRepositoryProvider(
              providers: [
                RepositoryProvider<ButterflyFileSystem>.value(
                  value: fileSystem,
                ),
              ],
              child: BlocProvider<SettingsCubit>.value(
                value: realSettings,
                child: MaterialApp(
                  theme: getThemeData('Classic', isDark),
                  localizationsDelegates: const [
                    ...AppLocalizations.localizationsDelegates,
                    LeapLocalizations.delegate,
                  ],
                  supportedLocales: AppLocalizations.supportedLocales,
                  home: Scaffold(
                    backgroundColor: expectedColors.canvasBg,
                    body: Center(
                      child: FileEntityGridItem(
                        entity: entity,
                        nameController: nameController,
                        icon: PhosphorIconsLight.file,
                        pageCount: 6,
                        modifiedText: '12/11/2026 10:15',
                        actionButton: IconButton(
                          key: const Key('card-more-button'),
                          onPressed: () {},
                          icon: const PhosphorIcon(
                            PhosphorIconsLight.dotsThreeVertical,
                            size: 18,
                          ),
                        ),
                        onTap: () {},
                        onDelete: () {},
                        onEdit: (_) {},
                        onRename: (_) async {},
                        onSelectedChanged: (_) {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final previewFinder = find.byKey(const Key('library-card-preview'));
          final footerFinder = find.byKey(const Key('library-card-footer'));
          final moreFinder = find.byKey(const Key('card-more-button'));

          expect(previewFinder, findsOneWidget);
          expect(footerFinder, findsOneWidget);
          expect(moreFinder, findsOneWidget);

          // Verify 3:4 portrait aspect ratio.
          final previewSize = tester.getSize(previewFinder);
          expect(previewSize.width / previewSize.height, closeTo(3 / 4, 0.02));

          // Verify footer (title, date, ... menu) is strictly BELOW preview.
          final previewRect = tester.getRect(previewFinder);
          final footerRect = tester.getRect(footerFinder);
          final titleRect = tester.getRect(find.text('Organic Chemistry'));
          final moreRect = tester.getRect(moreFinder);
          expect(footerRect.top, greaterThanOrEqualTo(previewRect.bottom));
          expect(titleRect.top, greaterThanOrEqualTo(previewRect.bottom));
          expect(moreRect.top, greaterThanOrEqualTo(previewRect.bottom));

          // Verify metadata & card tokens.
          expect(find.textContaining('6 pages'), findsOneWidget);
          expect(find.textContaining('12/11/2026 10:15'), findsOneWidget);
          final coverCard = tester.widget<DecoratedBox>(
            find.byKey(const Key('library-cover-card')),
          );
          final decoration = coverCard.decoration as BoxDecoration;
          expect(decoration.color, expectedColors.surface);
          expect(decoration.border, Border.all(color: expectedColors.border));
          expect(decoration.boxShadow, hasLength(1));
        }
      },
    );
  });
}
