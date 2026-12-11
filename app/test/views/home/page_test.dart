import 'package:archive/archive.dart';
import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/settings/home.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/views/files/recent.dart';
import 'package:butterfly/views/files/view.dart';
import 'package:butterfly/views/home/new_note_dialog.dart';
import 'package:butterfly/views/home/page.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_leap/l10n/leap_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/mocks.dart';

void main() {
  late MockSettingsCubit settingsCubit;
  late MockButterflyFileSystem butterflyFileSystem;

  setUpAll(() {
    registerFallbackValue(BannerVisibility.always);
  });

  setUp(() {
    settingsCubit = MockSettingsCubit();
    butterflyFileSystem = MockButterflyFileSystem(settingsCubit: settingsCubit);

    when(() => settingsCubit.state).thenReturn(const ButterflySettings());
    when(() => settingsCubit.stream).thenAnswer((_) => const Stream.empty());
    when(() => settingsCubit.hasNewerVersion()).thenAnswer((_) async => false);
    when(() => settingsCubit.getRemote(any())).thenReturn(null);
    when(() => settingsCubit.toggleGridView()).thenAnswer((_) async {});
  });

  Widget createWidgetUnderTest() {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<ButterflyFileSystem>.value(
          value: butterflyFileSystem,
        ),
      ],
      child: MaterialApp(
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

  testWidgets('HomePage renders desktop layout with Notewise sidebar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(createWidgetUnderTest());
    await tester.pumpAndSettle();

    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byKey(const Key('notewise-sidebar')), findsOneWidget);
    expect(find.byType(FilesView), findsOneWidget);
    expect(find.byKey(const Key('library-search-input')), findsOneWidget);
    expect(find.byKey(const Key('library-view-toggle')), findsOneWidget);
    expect(find.byKey(const Key('library-new-button')), findsOneWidget);
  });

  testWidgets('HomePage renders tablet layout with collapsible sidebar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(createWidgetUnderTest());
    await tester.pumpAndSettle();

    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byKey(const Key('notewise-sidebar')), findsOneWidget);
    expect(find.byType(FilesView), findsOneWidget);

    // Sidebar is to the left of FilesView.
    final sidebarCenter = tester.getCenter(
      find.byKey(const Key('notewise-sidebar')),
    );
    final filesViewCenter = tester.getCenter(find.byType(FilesView));
    expect(sidebarCenter.dx, lessThan(filesViewCenter.dx));
  });

  testWidgets('HomePage renders mobile layout with NavigationBar fallback', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(createWidgetUnderTest());
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byKey(const Key('notewise-sidebar')), findsNothing);
    expect(find.byType(FilesView), findsOneWidget);

    // Switch to Recent tab.
    await tester.tap(find.text('Recent'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('recent-empty-state')), findsOneWidget);

    // Switch to Folders tab.
    await tester.tap(find.text('Folders'));
    await tester.pumpAndSettle();
    expect(find.byType(FilesView), findsOneWidget);

    // Switch to Settings tab.
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(find.byType(FilesView), findsNothing);
  });

  testWidgets('HomePage Recent view shows recent files when history exists', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    when(() => settingsCubit.state).thenReturn(
      const ButterflySettings(history: [AssetLocation(path: '/Lecture1.bfly')]),
    );
    await butterflyFileSystem.buildDocumentSystem().updateFile(
      '/Lecture1.bfly',
      NoteData(Archive()).toFile(),
    );

    await tester.pumpWidget(createWidgetUnderTest());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('sidebar-nav-recent')));
    await tester.pumpAndSettle();

    expect(find.byType(RecentFilesView), findsOneWidget);
  });

  testWidgets('HomePage + New button opens NewNoteDialog', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(createWidgetUnderTest());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('library-new-button')));
    await tester.pumpAndSettle();

    expect(find.byType(NewNoteDialog), findsOneWidget);
    expect(find.text('Blank'), findsOneWidget);
    expect(find.text('Dots'), findsOneWidget);
    expect(find.text('Grid'), findsOneWidget);
    expect(find.text('Ruled'), findsOneWidget);
    expect(find.text('Import PDF'), findsOneWidget);
  });
}
