import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/home/page.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/mocks.dart';

void main() {
  setUpAll(() {
    registerFallbackValue(SortBy.name);
    registerFallbackValue(SortOrder.ascending);
  });

  group('Library Folders & Sort Selector', () {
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
      when(() => settingsCubit.changeSortBy(any())).thenAnswer((_) async {});
      when(() => settingsCubit.changeSortOrder(any())).thenAnswer((_) async {});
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
            child: HomePage(key: ValueKey(isDark)),
          ),
        ),
      );
    }

    testWidgets('Sort selector updates SettingsCubit sortBy & sortOrder', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(buildHomeApp());
      await tester.pumpAndSettle();

      final sortBtn = find.byKey(const Key('library-sort-button'));
      expect(sortBtn, findsOneWidget);

      await tester.tap(sortBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('library-sort-modified')));
      await tester.pumpAndSettle();
      verify(() => settingsCubit.changeSortBy(SortBy.modified)).called(1);

      await tester.tap(sortBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('library-sort-order-toggle')));
      await tester.pumpAndSettle();
      verify(() => settingsCubit.changeSortOrder(SortOrder.ascending))
          .called(1);
    });

    testWidgets(
      'Folders section exposes + Folder button in Light & Dark themes',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        for (final isDark in [false, true]) {
          await tester.pumpWidget(buildHomeApp(isDark: isDark));
          await tester.pumpAndSettle();

          // Not shown on All Notes
          expect(
            find.byKey(const Key('library-new-folder-button')),
            findsNothing,
          );

          // Switch to Folders
          await tester.tap(find.byKey(const Key('sidebar-nav-folders')));
          await tester.pumpAndSettle();

          final folderBtn = find.byKey(const Key('library-new-folder-button'));
          expect(folderBtn, findsOneWidget);

          // Tapping opens NameDialog for folder creation
          await tester.tap(folderBtn);
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget);

          // Dismiss dialog
          await tester.tap(find.byType(TextButton).first);
          await tester.pumpAndSettle();
        }
      },
    );
  });
}
