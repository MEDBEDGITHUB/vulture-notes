import 'dart:io';

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/models/paper_settings.dart';
import 'package:butterfly/models/viewport.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/home/new_note_dialog.dart';
import 'package:butterfly/views/home/page.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SettingsCubit settingsCubit;
  late MockButterflyFileSystem fileSystem;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    settingsCubit = SettingsCubit(prefs);
    fileSystem = MockButterflyFileSystem(settingsCubit: settingsCubit);
  });

  tearDown(() async {
    await settingsCubit.close();
  });

  group('Note creation & saving regression tests', () {
    testWidgets(
      'handleNewNoteChoice creates a persisted .bfly file (not temporary) in the target directory',
      (tester) async {
        String? openedPath;
        String? openedDirectory;
        Object? openedExtra;
        var completed = false;

        final router = GoRouter(
          initialLocation: '/',
          routes: [
            GoRoute(
              path: '/',
              builder: (context, state) => Scaffold(
                body: TextButton(
                  onPressed: () => handleNewNoteChoice(
                    context,
                    NewNoteChoice.grid,
                    settings: const PaperSettings(
                      pattern: PaperPattern.grid,
                      layoutMode: CanvasLayoutMode.paged,
                    ),
                    directory: 'school/math',
                    onCompleted: () => completed = true,
                  ),
                  child: const Text('Create Note'),
                ),
              ),
            ),
            GoRoute(
              name: 'new',
              path: '/new',
              builder: (context, state) {
                openedPath = state.uri.queryParameters['path'];
                openedDirectory = state.uri.queryParameters['directory'];
                openedExtra = state.extra;
                return Scaffold(
                  body: TextButton(
                    onPressed: () => GoRouter.of(context).pop(),
                    child: const Text('Back'),
                  ),
                );
              },
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          RepositoryProvider<ButterflyFileSystem>.value(
            value: fileSystem,
            child: BlocProvider<SettingsCubit>.value(
              value: settingsCubit,
              child: MaterialApp.router(routerConfig: router),
            ),
          ),
        );

        await tester.tap(find.text('Create Note'));
        await tester.pumpAndSettle();

        expect(find.text('Back'), findsOneWidget);
        expect(openedPath, isNotNull);
        expect(openedPath, isNotEmpty);
        expect(openedPath, endsWith('.bfly'));
        expect(openedPath, contains('school/math/'));
        expect(openedDirectory, isNull);
        expect(openedExtra, isA<NoteData>());

        // File must exist in the document filesystem immediately.
        final asset = await fileSystem.buildDocumentSystem().getAsset(
          openedPath!,
        );
        expect(asset, isA<FileSystemFile<NoteFile>>());
        final loaded = NoteData.fromData(
          (asset as FileSystemFile<NoteFile>).data!.data,
        );
        expect(
          PaperSettings.fromPage(loaded.getPage()!).pattern,
          PaperPattern.grid,
        );
        expect(
          PaperSettings.fromPage(loaded.getPage()!).layoutMode,
          CanvasLayoutMode.paged,
        );

        // Recent history includes the created note.
        expect(
          settingsCubit.state.history.any(
            (loc) => loc.path.endsWith(openedPath!.replaceFirst('/', '')),
          ),
          isTrue,
        );

        // Returning invokes onCompleted.
        await tester.tap(find.text('Back'));
        await tester.pumpAndSettle();
        expect(completed, isTrue);
      },
    );

    test('editing a note with delayed autosave flushes pending save immediately and reloads elements intact', () async {
      // Default settings have autosave=true, delayedAutosave=true (3s).
      expect(settingsCubit.state.autosave, isTrue);
      expect(settingsCubit.state.delayedAutosave, isTrue);

      final template = await createPaperTemplate(NewNoteChoice.blank);
      final initialDoc = template.createDocument(name: 'Persisted Note');
      final docSystem = fileSystem.buildDocumentSystem();
      final created = await docSystem.createFileWithName(
        initialDoc.toFile(),
        directory: '',
        name: 'Persisted Note',
        suffix: '.bfly',
      );

      final windowCubit = WindowCubit(fullScreen: false);
      addTearDown(windowCubit.close);

      final transformCubit = TransformCubit(1.0);
      final editorController = EditorController(
        settingsCubit,
        transformCubit,
        CameraViewport.unbaked(),
      );
      final bloc = DocumentBloc(
        fileSystem,
        editorController,
        windowCubit,
        initialDoc,
        created.location,
      );
      await bloc.load();

      // Add a stroke element (triggers delayed 3s autosave).
      final stroke = PenElement(
        id: 'stroke-save-regression',
        points: [
          const PathPoint(10, 20),
          const PathPoint(40, 60),
          const PathPoint(80, 90),
        ],
        property: const PenProperty(strokeWidth: 4),
      );
      final delayedFuture = editorController.saveCubit.stream.firstWhere(
        (s) => s.isSaveDelayed,
      );
      bloc.add(ElementsCreated([stroke]));
      await delayedFuture.timeout(const Duration(seconds: 5));

      // Save is still pending (delayed 3s) before explicit flush.
      expect(editorController.saveCubit.hasPendingAutosave, isTrue);
      expect(editorController.saveCubit.state.saved, SaveState.unsaved);

      // Flush immediately (as back navigation / pause / close does) without waiting 3s.
      await bloc.save();

      expect(editorController.saveCubit.hasPendingAutosave, isFalse);
      expect(editorController.saveCubit.state.saved, SaveState.saved);

      await bloc.close();

      // Reload from filesystem and verify the stroke persisted intact.
      final reloadedAsset = await docSystem.getAsset(created.path);
      expect(reloadedAsset, isA<FileSystemFile<NoteFile>>());
      final reloadedData = NoteData.fromData(
        (reloadedAsset as FileSystemFile<NoteFile>).data!.data,
      );
      final elements = reloadedData
          .getPage()!
          .layers
          .expand((layer) => layer.content)
          .toList();
      expect(
        elements.whereType<PenElement>().any(
          (e) => e.id == 'stroke-save-regression' && e.points.length == 3,
        ),
        isTrue,
      );
    });

    testWidgets(
      'Library refreshes and displays the newly created note after returning from editor',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        String? createdPath;
        final router = GoRouter(
          initialLocation: '/',
          routes: [
            GoRoute(
              name: 'home',
              path: '/',
              builder: (context, state) => const HomePage(),
            ),
            GoRoute(
              name: 'new',
              path: '/new',
              builder: (context, state) {
                createdPath = state.uri.queryParameters['path'];
                return Scaffold(
                  body: Center(
                    child: TextButton(
                      key: const Key('mock-editor-back'),
                      onPressed: () => GoRouter.of(context).pop(),
                      child: const Text('Return to Library'),
                    ),
                  ),
                );
              },
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          BlocProvider<SettingsCubit>.value(
            value: settingsCubit,
            child: RepositoryProvider<ButterflyFileSystem>.value(
              value: fileSystem,
              child: MaterialApp.router(
                theme: getThemeData('Classic', false),
                localizationsDelegates: const [
                  ...AppLocalizations.localizationsDelegates,
                  LeapLocalizations.delegate,
                ],
                supportedLocales: AppLocalizations.supportedLocales,
                routerConfig: router,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap + New in the library top bar.
        await tester.tap(find.byKey(const Key('library-new-button')));
        await tester.pumpAndSettle();

        // Confirm note creation in NewNoteDialog.
        final createFinder = find.byKey(const Key('new-note-create'));
        expect(createFinder, findsOneWidget);
        await tester.ensureVisible(createFinder);
        await tester.pumpAndSettle();
        await tester.tap(createFinder);
        await tester.pumpAndSettle();

        // Verify we navigated to the editor with a real persisted file path.
        expect(find.byKey(const Key('mock-editor-back')), findsOneWidget);
        expect(createdPath, isNotNull);
        expect(createdPath, endsWith('.bfly'));

        final persisted = await fileSystem.buildDocumentSystem().getAsset(
          createdPath!,
        );
        expect(persisted, isA<FileSystemFile<NoteFile>>());

        // Return to Library and verify Recent history shows the newly created note.
        await tester.tap(find.byKey(const Key('mock-editor-back')));
        await tester.pumpAndSettle();

        expect(
          settingsCubit.state.history.any((loc) => loc.path == createdPath),
          isTrue,
        );

        await tester.tap(find.byKey(const Key('sidebar-nav-recent')));
        await tester.pumpAndSettle();

        final expectedName = createdPath!
            .split('/')
            .last
            .replaceFirst(RegExp(r'\.bfly$'), '');
        expect(find.textContaining(expectedName), findsAtLeastNWidgets(1));
      },
    );

    test('getButterflyDocumentsDirectory creates missing VultureNotes/Documents directory automatically', () async {
      final tempRoot = await Directory.systemTemp.createTemp(
        'vulture_notes_save_test_',
      );
      final previousOverride = overrideButterflyDirectory;
      overrideButterflyDirectory =
          '${tempRoot.path.replaceAll('\\', '/')}/VultureNotes';
      addTearDown(() async {
        overrideButterflyDirectory = previousOverride;
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      });

      final docsPath = await getButterflyDocumentsDirectory();
      expect(docsPath, endsWith('/VultureNotes/Documents'));
      expect(await Directory(docsPath).exists(), isTrue);
    });
  });
}
