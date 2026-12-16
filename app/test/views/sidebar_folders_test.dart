import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/models/folder_meta.dart';
import 'package:butterfly/services/sync.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/files/view.dart';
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

class _MockSyncService extends Mock implements SyncService {}

/// In-memory [DirectoryFileSystem] fixing [MockFileSystem]'s root listing
/// prefix and empty-directory persistence so widget tests exercise real
/// [IOFileSystem] semantics (root listing, empty folders, rename, delete).
class _TestDirectoryFileSystem extends MockFileSystem {
  final Map<String, Uint8List> _storedFiles = {};
  final Set<String> _storedDirs = {'/'};

  void _ensureParentDirs(String path) {
    final parts = path.split('/').where((p) => p.isNotEmpty).toList();
    var current = '';
    for (var i = 0; i < parts.length - 1; i++) {
      current = '$current/${parts[i]}';
      _storedDirs.add(current);
    }
  }

  @override
  Future<bool> hasAsset(String path) async {
    final norm = normalizePath(path);
    return _storedFiles.containsKey(norm) || _storedDirs.contains(norm);
  }

  @override
  Future<FileSystemDirectory<Uint8List>> createDirectory(String path) async {
    final norm = normalizePath(path);
    _ensureParentDirs(norm);
    _storedDirs.add(norm);
    return FileSystemDirectory(AssetLocation(path: norm, remote: ''));
  }

  @override
  Future<void> updateFile(
    String path,
    Uint8List data, {
    bool forceSync = false,
  }) async {
    final norm = normalizePath(path);
    _ensureParentDirs(norm);
    _storedFiles[norm] = data;
  }

  @override
  Future<void> deleteAsset(String path) async {
    final norm = normalizePath(path);
    final prefix = norm == '/' ? '/' : '$norm/';
    _storedFiles.remove(norm);
    _storedFiles.removeWhere((k, _) => k.startsWith(prefix));
    if (norm != '/') {
      _storedDirs.remove(norm);
      _storedDirs.removeWhere((k) => k.startsWith(prefix));
    }
  }

  @override
  Future<FileSystemEntity<Uint8List>?> moveAsset(
    String path,
    String newPath, {
    bool forceSync = false,
  }) async {
    final oldNorm = normalizePath(path);
    final newNorm = normalizePath(newPath);

    if (_storedFiles.containsKey(oldNorm)) {
      final data = _storedFiles.remove(oldNorm)!;
      _ensureParentDirs(newNorm);
      _storedFiles[newNorm] = data;
      return FileSystemFile(
        AssetLocation(path: newNorm, remote: ''),
        data: data,
      );
    }

    if (_storedDirs.contains(oldNorm)) {
      final prefix = '$oldNorm/';
      final dirsToMove = _storedDirs
          .where((d) => d == oldNorm || d.startsWith(prefix))
          .toList();
      for (final d in dirsToMove) {
        _storedDirs.remove(d);
        final migrated = d == oldNorm
            ? newNorm
            : '$newNorm/${d.substring(prefix.length)}';
        _storedDirs.add(migrated);
      }
      final filesToMove = _storedFiles.keys
          .where((k) => k.startsWith(prefix))
          .toList();
      for (final f in filesToMove) {
        final data = _storedFiles.remove(f)!;
        _storedFiles['$newNorm/${f.substring(prefix.length)}'] = data;
      }
      return FileSystemDirectory(AssetLocation(path: newNorm, remote: ''));
    }

    return null;
  }

  @override
  Future<FileSystemEntity<Uint8List>?> readAsset(
    String path, {
    bool readData = true,
    bool forceRemote = false,
  }) async {
    final norm = normalizePath(path);
    if (_storedFiles.containsKey(norm)) {
      return FileSystemFile(
        AssetLocation(path: norm, remote: ''),
        data: readData ? _storedFiles[norm] : null,
      );
    }
    if (!_storedDirs.contains(norm)) {
      return null;
    }

    final prefix = norm == '/' ? '/' : '$norm/';
    final assets = <FileSystemEntity<Uint8List>>[];
    final seen = <String>{};

    for (final dir in _storedDirs) {
      if (dir == norm || !dir.startsWith(prefix)) continue;
      final relative = dir.substring(prefix.length);
      if (relative.isEmpty || relative.contains('/')) continue;
      if (seen.add(relative)) {
        assets.add(FileSystemDirectory(AssetLocation(path: dir, remote: '')));
      }
    }

    for (final entry in _storedFiles.entries) {
      if (!entry.key.startsWith(prefix)) continue;
      final relative = entry.key.substring(prefix.length);
      if (relative.isEmpty || relative.contains('/')) continue;
      if (seen.add(relative)) {
        assets.add(
          FileSystemFile(
            AssetLocation(path: entry.key, remote: ''),
            data: readData ? entry.value : null,
          ),
        );
      }
    }

    return FileSystemDirectory(
      AssetLocation(path: norm, remote: ''),
      assets: assets,
    );
  }
}

class _TestTypedDocumentSystem extends TypedDirectoryFileSystem<NoteFile> {
  _TestTypedDocumentSystem()
    : super.raw(
        _TestDirectoryFileSystem(),
        onEncode: encodeNoteFile,
        onDecode: decodeNoteFile,
        config: const MockFileSystemConfig(),
      );
}

class _TestButterflyFileSystem extends MockButterflyFileSystem {
  final DocumentFileSystem _docs = _TestTypedDocumentSystem();

  _TestButterflyFileSystem({super.settingsCubit});

  @override
  Map<String, DocumentFileSystem> buildAllDocumentSystems({
    bool includeLocal = true,
    bool forceRecreate = false,
  }) => {'': _docs};

  @override
  DocumentFileSystem buildDefaultDocumentSystem({bool forceRecreate = false}) =>
      _docs;

  @override
  TypedDirectoryFileSystem<NoteFile> buildDocumentSystem([
    ExternalStorage? storage,
    bool forceRecreate = false,
  ]) => _docs;
}

void main() {
  setUpAll(() {
    registerFallbackValue(const AssetLocation(path: ''));
    registerFallbackValue(SortBy.name);
    registerFallbackValue(SortOrder.ascending);
  });

  group('FolderColorTag & FolderMetaStore', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FolderMetaStore.instance.resetForTest();
    });

    tearDown(() {
      FolderMetaStore.instance.resetForTest();
    });

    test(
      'resolveColor maps every tag using semantic tokens in light & dark',
      () {
        final lightColors = {
          for (final tag in FolderColorTag.values)
            tag: tag.resolveColor(NoteColors.light, Brightness.light),
        };
        final darkColors = {
          for (final tag in FolderColorTag.values)
            tag: tag.resolveColor(NoteColors.dark, Brightness.dark),
        };

        expect(lightColors[FolderColorTag.blue], NoteColors.light.accent);
        expect(darkColors[FolderColorTag.blue], NoteColors.dark.accent);
        expect(lightColors[FolderColorTag.red], NoteColors.inkRedLight);
        expect(darkColors[FolderColorTag.red], NoteColors.inkRedDark);
        expect(
          lightColors[FolderColorTag.slate],
          NoteColors.light.textSecondary,
        );
        expect(darkColors[FolderColorTag.slate], NoteColors.dark.textSecondary);

        // All 6 tags resolve to distinct colors in both themes.
        expect(
          lightColors.values.toSet(),
          hasLength(FolderColorTag.values.length),
        );
        expect(
          darkColors.values.toSet(),
          hasLength(FolderColorTag.values.length),
        );
      },
    );

    test(
      'persists setColor, renamePath, and removePath in SharedPreferences',
      () async {
        final store = FolderMetaStore.instance;
        await store.ensureLoaded();

        await store.setColor('/Math/', FolderColorTag.red);
        await store.setColor('Math/Calculus', FolderColorTag.green);
        expect(store.colorFor('Math'), FolderColorTag.red);
        expect(store.colorFor('/Math'), FolderColorTag.red);
        expect(store.colorFor('Math/Calculus'), FolderColorTag.green);

        // Reload from SharedPreferences after resetting in-memory state.
        store.resetForTest();
        expect(store.tagFor('Math'), isNull);
        await store.ensureLoaded();
        expect(store.colorFor('Math'), FolderColorTag.red);
        expect(store.colorFor('Math/Calculus'), FolderColorTag.green);

        // Rename migrates exact path and nested subfolders.
        await store.renamePath('/Math', 'Algebra');
        expect(store.tagFor('Math'), isNull);
        expect(store.colorFor('Algebra'), FolderColorTag.red);
        expect(store.colorFor('Algebra/Calculus'), FolderColorTag.green);

        store.resetForTest();
        await store.ensureLoaded();
        expect(store.colorFor('Algebra'), FolderColorTag.red);
        expect(store.colorFor('Algebra/Calculus'), FolderColorTag.green);

        // Remove deletes exact path and nested subfolders.
        await store.removePath('Algebra');
        expect(store.tagFor('Algebra'), isNull);
        expect(store.tagFor('Algebra/Calculus'), isNull);

        store.resetForTest();
        await store.ensureLoaded();
        expect(store.value, isEmpty);
      },
    );
  });

  group('Sidebar Subject Folders', () {
    late MockSettingsCubit settingsCubit;
    late _TestButterflyFileSystem butterflyFileSystem;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FolderMetaStore.instance.resetForTest();
      settingsCubit = MockSettingsCubit();
      butterflyFileSystem = _TestButterflyFileSystem(
        settingsCubit: settingsCubit,
      );

      when(() => settingsCubit.state).thenReturn(const ButterflySettings());
      when(() => settingsCubit.stream).thenAnswer((_) => const Stream.empty());
      when(() => settingsCubit.hasNewerVersion())
          .thenAnswer((_) async => false);
      when(() => settingsCubit.getRemote(any())).thenReturn(null);
      when(() => settingsCubit.toggleGridView()).thenAnswer((_) async {});
      when(
        () => settingsCubit.moveAssetReferences(
          any(),
          any(),
          directory: any(named: 'directory'),
        ),
      ).thenAnswer((_) async {});
      when(() => settingsCubit.removeRecentHistory(any()))
          .thenAnswer((_) async {});
    });

    tearDown(() {
      FolderMetaStore.instance.resetForTest();
    });

    Widget buildHomeApp({bool isDark = false, Locale? locale, Key? pageKey}) {
      return MultiRepositoryProvider(
        providers: [
          RepositoryProvider<ButterflyFileSystem>.value(
            value: butterflyFileSystem,
          ),
          RepositoryProvider<SyncService>.value(value: _MockSyncService()),
        ],
        child: MaterialApp(
          theme: getThemeData('Classic', isDark),
          locale: locale,
          localizationsDelegates: const [
            ...AppLocalizations.localizationsDelegates,
            LeapLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: BlocProvider<SettingsCubit>.value(
            value: settingsCubit,
            child: HomePage(key: pageKey),
          ),
        ),
      );
    }

    testWidgets(
      'renders subject folders cleanly in light & dark themes on tablet (700px) and desktop (1280px)',
      (tester) async {
        final docSystem = butterflyFileSystem.buildDocumentSystem();
        await docSystem.updateFile(
          '/Physics/Optics.bfly',
          NoteData(Archive()).toFile(),
        );
        await docSystem.updateFile(
          '/Chemistry/Atoms.bfly',
          NoteData(Archive()).toFile(),
        );
        await FolderMetaStore.instance.setColor(
          'Physics',
          FolderColorTag.purple,
        );

        for (final size in const [Size(700, 1000), Size(1280, 800)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          for (final isDark in [false, true]) {
            await tester.pumpWidget(
              buildHomeApp(
                isDark: isDark,
                pageKey: ValueKey('${size.width}-$isDark'),
              ),
            );
            await tester.pumpAndSettle();

            expect(find.text('Subjects'), findsOneWidget);
            expect(
              find.byKey(const Key('sidebar-add-folder-button')),
              findsOneWidget,
            );
            expect(
              find.byKey(const Key('sidebar-folder-Physics')),
              findsOneWidget,
            );
            expect(
              find.byKey(const Key('sidebar-folder-Chemistry')),
              findsOneWidget,
            );

            final physicsIcon = tester.widget<PhosphorIcon>(
              find.descendant(
                of: find.byKey(const Key('sidebar-folder-Physics')),
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is PhosphorIcon && w.icon == PhosphorIconsFill.folder,
                ),
              ),
            );
            final expectedColor = FolderColorTag.purple.resolveColor(
              isDark ? NoteColors.dark : NoteColors.light,
              isDark ? Brightness.dark : Brightness.light,
            );
            expect(physicsIcon.color, expectedColor);
            expect(tester.takeException(), isNull);
          }
        }
      },
    );

    testWidgets(
      'creates a folder via sidebar + button and filters FilesView on tap',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final docSystem = butterflyFileSystem.buildDocumentSystem();
        await docSystem.createDirectory('/Biology');
        await docSystem.updateFile(
          '/Biology/CellNotes.bfly',
          NoteData(Archive()).toFile(),
        );
        await docSystem.updateFile(
          '/RootNote.bfly',
          NoteData(Archive()).toFile(),
        );

        await tester.pumpWidget(buildHomeApp());
        await tester.pumpAndSettle();

        // Create a new subject folder via sidebar + button.
        await tester.tap(find.byKey(const Key('sidebar-add-folder-button')));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);

        await tester.enterText(find.byType(TextFormField).last, 'History');
        await tester.pumpAndSettle();
        await tester.tap(find.byType(ElevatedButton).last);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('sidebar-folder-History')), findsOneWidget);
        expect(find.byKey(const Key('sidebar-folder-Biology')), findsOneWidget);

        // Tap Biology in sidebar -> switches to Folders and filters FilesView.
        await tester.tap(find.byKey(const Key('sidebar-folder-Biology')));
        await tester.pumpAndSettle();

        final filesState = tester.state<FilesViewState>(find.byType(FilesView));
        expect(filesState.currentPath, 'Biology');
        expect(find.text('CellNotes'), findsOneWidget);
        expect(find.text('RootNote'), findsNothing);

        // Tap History -> FilesView immediately updates to History (empty).
        await tester.tap(find.byKey(const Key('sidebar-folder-History')));
        await tester.pumpAndSettle();

        expect(filesState.currentPath, 'History');
        expect(find.text('CellNotes'), findsNothing);

        // Return to All Notes -> FilesView resets back to root.
        await tester.tap(find.byKey(const Key('sidebar-nav-all')));
        await tester.pumpAndSettle();
        expect(filesState.currentPath, isEmpty);
        expect(find.text('RootNote'), findsOneWidget);
      },
    );

    testWidgets(
      'picks color, renames, and deletes a subject folder from sidebar menu',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final docSystem = butterflyFileSystem.buildDocumentSystem();
        await docSystem.updateFile(
          '/Math/Algebra.bfly',
          NoteData(Archive()).toFile(),
        );

        await tester.pumpWidget(buildHomeApp());
        await tester.pumpAndSettle();

        // Select Math first so we also verify active path updates on rename/delete.
        await tester.tap(find.byKey(const Key('sidebar-folder-Math')));
        await tester.pumpAndSettle();
        final filesState = tester.state<FilesViewState>(find.byType(FilesView));
        expect(filesState.currentPath, 'Math');

        // 1. Pick Color -> Red.
        await tester.tap(find.byKey(const Key('sidebar-folder-menu-Math')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('sidebar-folder-action-color-Math')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('folder-color-dialog')), findsOneWidget);

        await tester.tap(find.byKey(const Key('folder-color-option-red')));
        await tester.pumpAndSettle();

        expect(FolderMetaStore.instance.colorFor('Math'), FolderColorTag.red);
        final redIcon = tester.widget<PhosphorIcon>(
          find.descendant(
            of: find.byKey(const Key('sidebar-folder-Math')),
            matching: find.byWidgetPredicate(
              (w) => w is PhosphorIcon && w.icon == PhosphorIconsFill.folder,
            ),
          ),
        );
        expect(redIcon.color, NoteColors.inkRedLight);

        // 2. Rename Math -> Calculus.
        await tester.tap(find.byKey(const Key('sidebar-folder-menu-Math')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('sidebar-folder-action-rename-Math')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextFormField).last, 'Calculus');
        await tester.pumpAndSettle();
        await tester.tap(find.byType(ElevatedButton).last);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('sidebar-folder-Math')), findsNothing);
        expect(
          find.byKey(const Key('sidebar-folder-Calculus')),
          findsOneWidget,
        );
        expect(FolderMetaStore.instance.tagFor('Math'), isNull);
        expect(
          FolderMetaStore.instance.colorFor('Calculus'),
          FolderColorTag.red,
        );
        expect(filesState.currentPath, 'Calculus');

        // 3. Delete Calculus.
        await tester.tap(find.byKey(const Key('sidebar-folder-menu-Calculus')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('sidebar-folder-action-delete-Calculus')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('sidebar-delete-folder-dialog')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('sidebar-delete-folder-confirm')),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('sidebar-folder-Calculus')), findsNothing);
        expect(FolderMetaStore.instance.tagFor('Calculus'), isNull);
        expect(filesState.currentPath, isEmpty);
      },
    );

    testWidgets('renders Russian labels when locale is ru', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await butterflyFileSystem.buildDocumentSystem().updateFile(
        '/Физика/Лекция.bfly',
        NoteData(Archive()).toFile(),
      );

      await tester.pumpWidget(buildHomeApp(locale: const Locale('ru')));
      await tester.pumpAndSettle();

      expect(find.text('Предметы'), findsOneWidget);
      expect(find.byKey(const Key('sidebar-folder-Физика')), findsOneWidget);

      await tester.tap(find.byKey(const Key('sidebar-folder-menu-Физика')));
      await tester.pumpAndSettle();

      expect(find.text('Цвет'), findsOneWidget);
      expect(find.text('Переименовать'), findsOneWidget);
      expect(find.text('Удалить'), findsOneWidget);
    });

    testWidgets(
      'FilesView reacts to initialPath updates and notifies onFoldersChanged',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final docSystem = butterflyFileSystem.buildDocumentSystem();
        await docSystem.createDirectory('/LabA');
        await docSystem.updateFile(
          '/LabA/Experiment1.bfly',
          NoteData(Archive()).toFile(),
        );

        var foldersChangedCount = 0;
        final filesKey = GlobalKey<FilesViewState>();

        Widget buildFiles(String? initialPath) {
          return MultiRepositoryProvider(
            providers: [
              RepositoryProvider<ButterflyFileSystem>.value(
                value: butterflyFileSystem,
              ),
              RepositoryProvider<SyncService>.value(value: _MockSyncService()),
            ],
            child: MaterialApp(
              theme: getThemeData('Classic', false),
              localizationsDelegates: const [
                ...AppLocalizations.localizationsDelegates,
                LeapLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              home: BlocProvider<SettingsCubit>.value(
                value: settingsCubit,
                child: Scaffold(
                  body: SingleChildScrollView(
                    child: FilesView(
                      key: filesKey,
                      initialPath: initialPath,
                      embeddedInLibrary: true,
                      onFoldersChanged: () => foldersChangedCount++,
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        await tester.pumpWidget(buildFiles(''));
        await tester.pumpAndSettle();
        expect(find.text('Experiment1'), findsNothing);

        // Updating initialPath triggers didUpdateWidget and filters FilesView.
        await tester.pumpWidget(buildFiles('LabA'));
        await tester.pumpAndSettle();
        expect(filesKey.currentState?.currentPath, 'LabA');
        expect(find.text('Experiment1'), findsOneWidget);

        // Creating a folder via createFolderDialog fires onFoldersChanged once.
        final future = filesKey.currentState!.createFolderDialog();
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField).last, 'SubLab');
        await tester.pumpAndSettle();
        await tester.tap(find.byType(ElevatedButton).last);
        await tester.pumpAndSettle();
        await future;

        expect(foldersChangedCount, 1);
      },
    );
  });
}
