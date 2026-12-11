import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/settings/plain_settings_rows.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/files/grid.dart';
import 'package:butterfly/views/files/list.dart';
import 'package:butterfly/widgets/page_link.dart';
import 'package:butterfly/widgets/search.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockButterflyFileSystem extends Mock implements ButterflyFileSystem {}

class _MockDocumentFileSystem extends Mock implements DocumentFileSystem {}

void main() {
  group('PR 5 — Library, Search, Settings reskin', () {
    test('NoteColors.pageLink matches classic Notewise blue #2F6FED', () {
      expect(NoteColors.pageLink, const Color(0xFF2F6FED));
    });

    testWidgets(
      'Library grid cover card and list tile use surface, radius 8, single shadow, title, page count, last edited',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final settingsCubit = SettingsCubit(
          await SharedPreferences.getInstance(),
        );
        addTearDown(settingsCubit.close);

        final fileSystem = _MockButterflyFileSystem();
        final docSystem = _MockDocumentFileSystem();
        when(() => fileSystem.settingsCubit).thenReturn(settingsCubit);
        when(() => fileSystem.buildDocumentSystem(any())).thenReturn(docSystem);

        final entity = FileSystemFile<NoteFile>(
          AssetLocation(path: 'Chemistry.bfly'),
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
                value: settingsCubit,
                child: MaterialApp(
                  theme: getThemeData('Classic', isDark),
                  localizationsDelegates: const [
                    ...AppLocalizations.localizationsDelegates,
                    LeapLocalizations.delegate,
                  ],
                  supportedLocales: AppLocalizations.supportedLocales,
                  home: Scaffold(
                    backgroundColor: expectedColors.surfaceSunken,
                    body: Column(
                      children: [
                        FileEntityGridItem(
                          entity: entity,
                          nameController: nameController,
                          icon: PhosphorIconsLight.file,
                          pageCount: 14,
                          modifiedText: '12/10/2026 14:30',
                          actionButton: const SizedBox.shrink(),
                          onTap: () {},
                          onDelete: () {},
                          onEdit: (_) {},
                          onRename: (_) async {},
                          onSelectedChanged: (_) {},
                        ),
                        const SizedBox(height: 12),
                        FileEntityListTile(
                          entity: entity,
                          nameController: nameController,
                          icon: PhosphorIconsLight.file,
                          pageCount: 14,
                          modifiedText: '12/10/2026 14:30',
                          actionButton: const SizedBox.shrink(),
                          onTap: () {},
                          onDelete: () {},
                          onReload: () {},
                          onEdit: (_) {},
                          onRename: (_) async {},
                          onSelectedChanged: (_) {},
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final gridCard = tester.widget<DecoratedBox>(
            find.byKey(const Key('library-cover-card')),
          );
          final gridDecoration = gridCard.decoration as BoxDecoration;
          expect(gridDecoration.color, expectedColors.surface);
          expect(gridDecoration.borderRadius, BorderRadius.circular(8));
          expect(
            gridDecoration.border,
            Border.all(color: expectedColors.border),
          );
          expect(gridDecoration.boxShadow, hasLength(1));

          final listCard = tester.widget<DecoratedBox>(
            find.byKey(const Key('library-list-card')),
          );
          final listDecoration = listCard.decoration as BoxDecoration;
          expect(listDecoration.color, expectedColors.surface);
          expect(listDecoration.borderRadius, BorderRadius.circular(8));
          expect(
            listDecoration.border,
            Border.all(color: expectedColors.border),
          );
          expect(listDecoration.boxShadow, hasLength(1));

          expect(find.text('Chemistry'), findsNWidgets(2));
          expect(find.text('14 pages'), findsWidgets);
          expect(find.text('12/10/2026 14:30'), findsWidgets);
        }
      },
    );

    testWidgets(
      'SearchResultRow shows slate page link and 12% accent snippet highlight without badges',
      (tester) async {
        for (final isDark in [false, true]) {
          final expectedColors = isDark ? NoteColors.dark : NoteColors.light;
          await tester.pumpWidget(
            MaterialApp(
              theme: getThemeData('Classic', isDark),
              home: Scaffold(
                body: SearchResultRow(
                  pageTitle: 'Page 12 · Benzene Ring',
                  snippet: 'A benzene ring has six carbon atoms.',
                  query: 'benzene',
                  icon: PhosphorIconsLight.fileText,
                  onTap: () {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Inter-page link uses slate #7B8F96.
          final pageLink = tester.widget<Text>(
            find.descendant(
              of: find.byType(PageLinkText),
              matching: find.byType(Text),
            ),
          );
          expect(pageLink.style?.color, NoteColors.pageLink);

          // Matched snippet highlighted with accent at 12%, never colored border/badge.
          final spans = buildSearchSnippetSpans(
            'A benzene ring has six carbon atoms.',
            'benzene',
            expectedColors,
          );
          final matchSpan = spans.firstWhere((s) => s.text == 'benzene');
          expect(
            matchSpan.style?.backgroundColor,
            expectedColors.accent.withValues(alpha: 0.12),
          );
          expect(matchSpan.style?.color, expectedColors.textPrimary);

          // No Container badge around leading icon.
          expect(find.byType(Card), findsNothing);
        }
      },
    );

    testWidgets(
      'PlainSettingsList renders flat rows separated by border with zero cards',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final settingsCubit = SettingsCubit(
          await SharedPreferences.getInstance(),
        );
        addTearDown(settingsCubit.close);

        for (final isDark in [false, true]) {
          final expectedColors = isDark ? NoteColors.dark : NoteColors.light;
          await tester.pumpWidget(
            BlocProvider<SettingsCubit>.value(
              value: settingsCubit,
              child: MaterialApp(
                theme: getThemeData('Classic', isDark),
                localizationsDelegates: const [
                  ...AppLocalizations.localizationsDelegates,
                  LeapLocalizations.delegate,
                ],
                supportedLocales: AppLocalizations.supportedLocales,
                home: const Scaffold(body: PlainSettingsList()),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('settings-row-theme')), findsOneWidget);
          expect(
            find.byKey(const Key('settings-row-font-size')),
            findsOneWidget,
          );
          expect(find.byKey(const Key('settings-row-accent')), findsOneWidget);
          expect(find.byType(Card), findsNothing);

          final dividers = tester.widgetList<Divider>(find.byType(Divider));
          expect(dividers, hasLength(2));
          for (final divider in dividers) {
            expect(divider.color, expectedColors.border);
          }
        }

        // Verify font size tap updates settings density.
        await tester.tap(find.text('18'));
        await tester.pumpAndSettle();
        expect(settingsCubit.state.density, ThemeDensity.comfortable);
      },
    );
  });
}
