import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/models/page_bookmarks.dart';
import 'package:butterfly/models/paper_settings.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/home/bookmarks_view.dart';
import 'package:butterfly/views/home/page.dart';
import 'package:butterfly/views/home/paged_manager_sheet.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mocks.dart';

class _MockDocumentBloc extends Mock implements DocumentBloc {}

class _MockEditorController extends Mock implements EditorController {}

class _MockWindowCubit extends Mock implements WindowCubit {}

class _MockFileSystem extends Mock implements ButterflyFileSystem {}

/// In-memory [DirectoryFileSystem] matching [IOFileSystem] root listing
/// semantics (avoiding [MockFileSystem]'s `prefix == '//'` quirk at root).
class _InMemoryDirectoryFileSystem extends MockFileSystem {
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
    if (!_storedDirs.contains(norm)) return null;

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

class _InMemoryTypedDocumentSystem extends TypedDirectoryFileSystem<NoteFile> {
  _InMemoryTypedDocumentSystem()
    : super.raw(
        _InMemoryDirectoryFileSystem(),
        onEncode: encodeNoteFile,
        onDecode: decodeNoteFile,
        config: const MockFileSystemConfig(),
      );
}

class _InMemoryButterflyFileSystem extends MockButterflyFileSystem {
  final DocumentFileSystem _docs = _InMemoryTypedDocumentSystem();

  _InMemoryButterflyFileSystem({super.settingsCubit});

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

DocumentPage _buildThreePagedAreas() {
  return DocumentPage(
    areas: [
      Area(
        name: 'Page 1',
        width: kPagedA4Width,
        height: kPagedA4Height,
        position: const Point(0, 0),
        isInitial: true,
      ),
      Area(
        name: 'Page 2',
        width: kPagedA4Width,
        height: kPagedA4Height,
        position: const Point(0, kPagedSlotStride),
        isInitial: false,
      ),
      Area(
        name: 'Page 3',
        width: kPagedA4Width,
        height: kPagedA4Height,
        position: const Point(0, kPagedSlotStride * 2),
        isInitial: false,
      ),
    ],
    layers: [DocumentLayer(id: 'layer-1')],
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(const AreasCreated([]));
    registerFallbackValue(_MockDocumentBloc());
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PendingPageJump.clear();
    GlobalBookmarksIndex.resetForTest();
  });

  tearDown(() {
    PendingPageJump.clear();
    GlobalBookmarksIndex.resetForTest();
  });

  group('NoteBookmarksStore', () {
    test('reads empty list for fresh note and malformed json gracefully', () {
      final fresh = DocumentDefaults.createDocument(name: 'Fresh');
      expect(NoteBookmarksStore.readBookmarks(fresh), isEmpty);
      expect(NoteBookmarksStore.isPageBookmarked(fresh, 0), isFalse);

      final broken = fresh.setAsset(
        NoteBookmarksStore.assetName,
        Uint8List.fromList(utf8.encode('{not valid json')),
      );
      expect(NoteBookmarksStore.readBookmarks(broken), isEmpty);
    });

    test('toggles bookmarks and persists inside .bfly archive round-trip', () {
      final doc = DocumentDefaults.createDocument(name: 'Physics');
      expect(
        NoteBookmarksStore.togglePageBookmark(doc, 2, label: 'Exam formulas'),
        isTrue,
      );
      expect(NoteBookmarksStore.togglePageBookmark(doc, 0), isTrue);
      expect(NoteBookmarksStore.isPageBookmarked(doc, 0), isTrue);
      expect(NoteBookmarksStore.isPageBookmarked(doc, 2), isTrue);
      expect(NoteBookmarksStore.isPageBookmarked(doc, 1), isFalse);

      // Verify JSON schema stored at vulture_bookmarks.json.
      final raw = doc.getAsset(NoteBookmarksStore.assetName);
      expect(raw, isNotNull);
      final decoded = jsonDecode(utf8.decode(raw!)) as Map<String, dynamic>;
      expect(decoded['v'], 1);
      final pages = decoded['pages'] as List<dynamic>;
      expect(pages, hasLength(2));
      expect((pages[0] as Map)['pageIndex'], 0);
      expect((pages[1] as Map)['pageIndex'], 2);
      expect((pages[1] as Map)['label'], 'Exam formulas');
      expect(
        DateTime.tryParse((pages[1] as Map)['createdAt'] as String),
        isNotNull,
      );

      // Round-trip through full .bfly ZIP export/import.
      final exportedBytes = doc.exportAsBytes();
      final reloaded = NoteData.fromData(exportedBytes);
      final bookmarks = NoteBookmarksStore.readBookmarks(reloaded);
      expect(bookmarks, hasLength(2));
      expect(bookmarks[0].pageIndex, 0);
      expect(bookmarks[1].pageIndex, 2);
      expect(bookmarks[1].label, 'Exam formulas');

      // Toggle off removes cleanly.
      expect(NoteBookmarksStore.togglePageBookmark(reloaded, 2), isFalse);
      expect(NoteBookmarksStore.isPageBookmarked(reloaded, 2), isFalse);
      expect(NoteBookmarksStore.readBookmarks(reloaded), hasLength(1));
    });

    test('writeBookmarks via setAsset and subsequent toggle stay in sync', () {
      var doc = DocumentDefaults.createDocument(name: 'Chem');
      doc = NoteBookmarksStore.writeBookmarks(doc, [
        PageBookmark(
          pageIndex: 1,
          label: 'Organic',
          createdAt: DateTime.utc(2026, 5, 1),
        ),
      ]);
      expect(NoteBookmarksStore.isPageBookmarked(doc, 1), isTrue);
      expect(NoteBookmarksStore.togglePageBookmark(doc, 1), isFalse);
      expect(NoteBookmarksStore.isPageBookmarked(doc, 1), isFalse);
    });

    test('remaps bookmark page indices on insert, delete, and reorder', () {
      final doc = DocumentDefaults.createDocument(name: 'Math');
      NoteBookmarksStore.togglePageBookmark(doc, 1, label: 'Theorem');
      NoteBookmarksStore.togglePageBookmark(doc, 3, label: 'Proof');

      NoteBookmarksStore.remapOnInsertAfter(doc, 0);
      expect(
        NoteBookmarksStore.readBookmarks(doc).map((b) => b.pageIndex).toList(),
        [2, 4],
      );

      NoteBookmarksStore.remapOnDelete(doc, 2);
      expect(
        NoteBookmarksStore.readBookmarks(doc).map((b) => b.pageIndex).toList(),
        [3],
      );

      NoteBookmarksStore.remapOnReorder(doc, 3, 0);
      expect(
        NoteBookmarksStore.readBookmarks(doc).map((b) => b.pageIndex).toList(),
        [0],
      );
    });
  });

  group('PendingPageJump', () {
    test('normalizes paths and consumes jump target once', () {
      PendingPageJump.setTarget('/Physics/Lecture1.bfly', 4);
      expect(PendingPageJump.peekFor('Physics/Lecture1.bfly'), 4);

      // Unrelated path does not consume target.
      expect(PendingPageJump.consumeFor('/Other.bfly'), isNull);
      expect(PendingPageJump.peekFor('/Physics/Lecture1.bfly'), 4);

      // Matching path consumes once.
      expect(PendingPageJump.consumeFor('Physics\\Lecture1.bfly'), 4);
      expect(PendingPageJump.consumeFor('/Physics/Lecture1.bfly'), isNull);
    });
  });

  group('GlobalBookmarksIndex', () {
    test(
      'scans nested .bfly files, skips corrupted notes, and removes bookmarks',
      () async {
        final settingsCubit = MockSettingsCubit();
        final fs = _InMemoryButterflyFileSystem(settingsCubit: settingsCubit);
        final docFs = fs.buildDocumentSystem();

        final noteA = DocumentDefaults.createDocument(name: 'Linear Algebra');
        NoteBookmarksStore.togglePageBookmark(noteA, 1, label: 'Eigenvalues');
        await docFs.updateFile('/LinearAlgebra.bfly', noteA.toFile());

        await docFs.createDirectory('/Physics');
        final noteB = DocumentDefaults.createDocument(name: 'Mechanics');
        NoteBookmarksStore.togglePageBookmark(noteB, 0, label: 'Newton');
        NoteBookmarksStore.togglePageBookmark(noteB, 3);
        await docFs.updateFile('/Physics/Mechanics.bfly', noteB.toFile());

        // Corrupted & empty notes must be skipped safely without throwing.
        await docFs.updateFile(
          '/Corrupted.bfly',
          NoteFile(Uint8List.fromList([1, 2, 3, 4, 5])),
        );
        await docFs.updateFile('/Empty.bfly', NoteFile(Uint8List(0)));

        final entries = await GlobalBookmarksIndex.loadAll(fs);
        expect(entries, hasLength(3));
        expect(
          entries.map((e) => (e.noteName, e.pageIndex, e.label)).toSet(),
          containsAll([
            ('Linear Algebra', 1, 'Eigenvalues'),
            ('Mechanics', 0, 'Newton'),
            ('Mechanics', 3, ''),
          ]),
        );

        // Remove one bookmark from disk and verify persistence.
        final target = entries.firstWhere(
          (e) => e.noteName == 'Linear Algebra' && e.pageIndex == 1,
        );
        final removed = await GlobalBookmarksIndex.removeBookmark(fs, target);
        expect(removed, isTrue);

        final afterRemove = await GlobalBookmarksIndex.loadAll(fs);
        expect(afterRemove, hasLength(2));
        expect(afterRemove.any((e) => e.noteName == 'Linear Algebra'), isFalse);
      },
    );
  });

  group('PagedManagerSheet bookmarks UI', () {
    testWidgets(
      'toggles page bookmarks, marks bloc dirty, and filters to Bookmarks',
      (tester) async {
        final bloc = _MockDocumentBloc();
        final editorController = _MockEditorController();
        final settingsCubit = MockSettingsCubit();
        final windowCubit = _MockWindowCubit();
        final fileSystem = _MockFileSystem();
        when(() => settingsCubit.state).thenReturn(const ButterflySettings());
        when(() => fileSystem.settingsCubit).thenReturn(settingsCubit);
        when(() => windowCubit.state)
            .thenReturn(WindowState(fullScreen: false));
        when(() => bloc.editorController).thenReturn(editorController);
        when(() => editorController.markDocumentChanged(any()))
            .thenReturn(null);

        final page = _buildThreePagedAreas();
        final doc = DocumentDefaults.createDocument(name: 'Calculus');
        final state = DocumentLoadSuccess(
          doc,
          page: page,
          pageName: 'Page 1',
          fileSystem: fileSystem,
          windowCubit: windowCubit,
        );
        final controller = StreamController<DocumentState>.broadcast();
        addTearDown(controller.close);
        when(() => bloc.state).thenReturn(state);
        when(() => bloc.stream).thenAnswer((_) => controller.stream);
        when(() => bloc.add(any())).thenReturn(null);

        Area? jumped;
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('ru'),
            theme: getThemeData('Classic', false),
            localizationsDelegates: const [
              ...AppLocalizations.localizationsDelegates,
              LeapLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: PagedManagerSheet(
                bloc: bloc,
                onJumpToPage: (area) => jumped = area,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('paged-manager-filter-all')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('paged-manager-filter-bookmarks')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('paged-manager-bookmark-1')),
          findsOneWidget,
        );

        // Switch to Bookmarks filter before adding any -> empty state.
        await tester.tap(
          find.byKey(const Key('paged-manager-filter-bookmarks')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('paged-manager-bookmarks-empty')),
          findsOneWidget,
        );

        // Switch back to All, bookmark page index 1 (Page 2).
        await tester.tap(find.byKey(const Key('paged-manager-filter-all')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('paged-manager-bookmark-1')));
        await tester.pumpAndSettle();

        expect(NoteBookmarksStore.isPageBookmarked(doc, 1), isTrue);
        verify(() => editorController.markDocumentChanged(bloc)).called(1);

        // Filter to Bookmarks -> only Page 2 card is visible.
        await tester.tap(
          find.byKey(const Key('paged-manager-filter-bookmarks')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('paged-manager-card-0')), findsNothing);
        expect(find.byKey(const Key('paged-manager-card-1')), findsOneWidget);
        expect(find.byKey(const Key('paged-manager-card-2')), findsNothing);

        // Tapping filtered card jumps to Page 2.
        await tester.tap(find.byKey(const Key('paged-manager-jump-1')));
        await tester.pumpAndSettle();
        expect(jumped?.name, 'Page 2');
      },
    );
  });

  group('BookmarksView & Library «Закладки» tab', () {
    late MockSettingsCubit settingsCubit;
    late MockButterflyFileSystem butterflyFileSystem;

    setUp(() {
      settingsCubit = MockSettingsCubit();
      butterflyFileSystem = MockButterflyFileSystem(
        settingsCubit: settingsCubit,
      );
      when(() => settingsCubit.state).thenReturn(const ButterflySettings());
      when(() => settingsCubit.stream).thenAnswer((_) => const Stream.empty());
      when(() => settingsCubit.hasNewerVersion())
          .thenAnswer((_) async => false);
      when(() => settingsCubit.getRemote(any())).thenReturn(null);
      when(() => settingsCubit.toggleGridView()).thenAnswer((_) async {});
    });

    Widget buildBookmarksApp({
      Locale locale = const Locale('ru'),
      bool isDark = false,
      String searchQuery = '',
      Future<void> Function(GlobalBookmarkEntry)? onOpenEntry,
    }) {
      return MultiRepositoryProvider(
        providers: [
          RepositoryProvider<ButterflyFileSystem>.value(
            value: butterflyFileSystem,
          ),
        ],
        child: MaterialApp(
          locale: locale,
          theme: getThemeData('Classic', isDark),
          localizationsDelegates: const [
            ...AppLocalizations.localizationsDelegates,
            LeapLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: BookmarksView(
              searchQuery: searchQuery,
              onOpenEntry: onOpenEntry,
            ),
          ),
        ),
      );
    }

    Widget buildHomeApp({
      Locale locale = const Locale('ru'),
      bool isDark = false,
    }) {
      return MultiRepositoryProvider(
        providers: [
          RepositoryProvider<ButterflyFileSystem>.value(
            value: butterflyFileSystem,
          ),
        ],
        child: MaterialApp(
          locale: locale,
          theme: getThemeData('Classic', isDark),
          localizationsDelegates: const [
            ...AppLocalizations.localizationsDelegates,
            LeapLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: BlocProvider<SettingsCubit>.value(
            value: settingsCubit,
            child: const HomePage(),
          ),
        ),
      );
    }

    testWidgets('shows empty state when there are no bookmarks', (
      tester,
    ) async {
      await tester.pumpWidget(buildBookmarksApp());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bookmarks-empty-state')), findsOneWidget);
      expect(find.text('Закладок пока нет'), findsOneWidget);
    });

    testWidgets(
      'lists bookmarks, sets PendingPageJump on tap, and removes bookmark',
      (tester) async {
        final entries = <GlobalBookmarkEntry>[
          GlobalBookmarkEntry(
            notePath: '/Organic.bfly',
            noteName: 'Органическая химия',
            pageIndex: 2,
            label: 'Бензольное кольцо',
            createdAt: DateTime.utc(2026, 6, 10),
          ),
          GlobalBookmarkEntry(
            notePath: '/Calculus.bfly',
            noteName: 'Матанализ',
            pageIndex: 0,
            createdAt: DateTime.utc(2026, 6, 9),
          ),
        ];
        GlobalBookmarksIndex.debugLoaderOverride = (_) async =>
            List<GlobalBookmarkEntry>.of(entries);
        GlobalBookmarksIndex.debugRemoverOverride = (_, entry) async {
          entries.remove(entry);
          return true;
        };

        GlobalBookmarkEntry? opened;
        await tester.pumpWidget(
          buildBookmarksApp(
            onOpenEntry: (entry) async {
              opened = entry;
            },
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('bookmarks-list')), findsOneWidget);
        expect(find.text('Органическая химия'), findsOneWidget);
        expect(find.text('Стр. 3'), findsOneWidget);
        expect(find.text('Бензольное кольцо'), findsOneWidget);
        expect(find.text('Матанализ'), findsOneWidget);
        expect(find.text('Стр. 1'), findsOneWidget);

        // Tap first bookmark -> arms PendingPageJump & triggers open.
        await tester.tap(find.byKey(const Key('bookmark-open-0')));
        await tester.pumpAndSettle();

        expect(opened?.notePath, '/Organic.bfly');
        expect(PendingPageJump.consumeFor('/Organic.bfly'), 2);

        // Remove first bookmark -> disappears from list.
        await tester.tap(find.byKey(const Key('bookmark-remove-0')));
        await tester.pumpAndSettle();

        expect(find.text('Органическая химия'), findsNothing);
        expect(find.text('Матанализ'), findsOneWidget);
      },
    );

    testWidgets(
      'HomePage tablet 700px and phone 360px show Bookmarks tab without overflow',
      (tester) async {
        // Tablet 700px (RU)
        tester.view.physicalSize = const Size(700, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(buildHomeApp(locale: const Locale('ru')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('sidebar-nav-bookmarks')), findsOneWidget);
        await tester.tap(find.byKey(const Key('sidebar-nav-bookmarks')));
        await tester.pumpAndSettle();
        expect(find.byType(BookmarksView), findsOneWidget);
        expect(find.byKey(const Key('bookmarks-empty-state')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Compact phone 360px (RU, dark theme)
        tester.view.physicalSize = const Size(360, 800);
        await tester.pumpWidget(
          buildHomeApp(locale: const Locale('ru'), isDark: true),
        );
        await tester.pumpAndSettle();

        expect(find.byType(NavigationBar), findsOneWidget);
        expect(find.text('Закладки'), findsWidgets);
        await tester.tap(find.text('Закладки').last);
        await tester.pumpAndSettle();
        expect(find.byType(BookmarksView), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
