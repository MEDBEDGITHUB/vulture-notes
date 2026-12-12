import 'dart:convert';

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/dialogs/packs/bundled.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/views/navigator/components.dart';
import 'package:butterfly/views/toolbar/components.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xml/xml.dart';

import '../helpers/mocks.dart';

class _EmptyPackFileSystem extends TypedKeyFileSystem<NoteData> {
  _EmptyPackFileSystem()
    : super.raw(
        MockKeyFileSystem(),
        config: const MockFileSystemConfig(),
        onEncode: encodeNoteData,
        onDecode: decodeNoteData,
      );

  @override
  Future<List<FileSystemFile<NoteData>>> getFiles() async => [];
}

class _TestFileSystem extends MockButterflyFileSystem {
  final _packs = _EmptyPackFileSystem();

  @override
  PackFileSystem buildDefaultPackSystem({bool forceRecreate = false}) => _packs;

  @override
  PackFileSystem buildPackSystem([
    ExternalStorage? storage,
    bool forceRecreate = false,
  ]) => _packs;
}

const _expectedAssetIds = <String>[
  'cube-isometric',
  'cube-isometric-hidden',
  'cuboid-isometric',
  'cuboid-isometric-hidden',
  'prism-triangular',
  'prism-triangular-hidden',
  'prism-hexagonal',
  'pyramid-quadrangular',
  'pyramid-quadrangular-hidden',
  'pyramid-triangular',
  'cylinder',
  'cylinder-hidden',
  'cone',
  'cone-hidden',
  'sphere',
  'sphere-hidden',
  'plane',
  'mark-right-angle',
  'mark-parallel',
  'mark-equal-segments',
  'mark-angle-arc',
  'axis-dashed',
  'height-segment',
  'section-triangle',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(clearBundledPackCache);

  test('Stereometry pack is registered after Chemistry with 24 unique ids', () {
    final names = kBundledAssetPacks.map((pack) => pack.name).toList();
    expect(names, containsAllInOrder(<String>['Chemistry', 'Stereometry']));
    expect(kStereometryPack.id, 'stereometry');
    expect(kStereometryPack.name, 'Stereometry');
    expect(kStereometryPack.assetDirectory, 'assets/packs/stereometry');
    expect(kStereometryPack.assetIds, hasLength(24));
    expect(kStereometryPack.assetIds.toSet(), hasLength(24));
    expect(kStereometryPack.assetIds, unorderedEquals(_expectedAssetIds));
  });

  test(
    'Stereometry pack loads all 24 SVGs as 200x200 in light and dark themes',
    () async {
      final lightPack = await kStereometryPack.loadPack(
        brightness: Brightness.light,
      );
      final darkPack = await kStereometryPack.loadPack(
        brightness: Brightness.dark,
      );

      expect(lightPack.getMetadata()?.name, 'Stereometry');
      expect(darkPack.getMetadata()?.name, 'Stereometry');

      final lightIds = lightPack.getComponents().toList();
      final darkIds = darkPack.getComponents().toList();
      expect(lightIds, unorderedEquals(kStereometryPack.assetIds));
      expect(darkIds, unorderedEquals(kStereometryPack.assetIds));

      for (final id in kStereometryPack.assetIds) {
        final lightComponent = lightPack.getComponent(id);
        final darkComponent = darkPack.getComponent(id);
        expect(lightComponent, isNotNull, reason: 'Missing light $id');
        expect(darkComponent, isNotNull, reason: 'Missing dark $id');
        expect(lightComponent!.elements, hasLength(1));
        expect(darkComponent!.elements, hasLength(1));

        final lightSvgElement = lightComponent.elements.single as SvgElement;
        final darkSvgElement = darkComponent.elements.single as SvgElement;
        expect(lightSvgElement.source, isNotEmpty);
        expect(darkSvgElement.source, isNotEmpty);

        // Verify _parseSvgSize parsed 200x200 instead of falling back to 64x64.
        expect(lightSvgElement.width, 200, reason: 'Light width for $id');
        expect(lightSvgElement.height, 200, reason: 'Light height for $id');
        expect(darkSvgElement.width, 200, reason: 'Dark width for $id');
        expect(darkSvgElement.height, 200, reason: 'Dark height for $id');

        final lightSvg = utf8.decode(
          Uri.parse(lightSvgElement.source).data!.contentAsBytes(),
        );
        final darkSvg = utf8.decode(
          Uri.parse(darkSvgElement.source).data!.contentAsBytes(),
        );

        expect(lightSvg, contains('#1f1c18'), reason: 'Light stroke for $id');
        expect(darkSvg, contains('#f1ede6'), reason: 'Dark stroke for $id');

        final root = XmlDocument.parse(lightSvg).rootElement;
        expect(
          root.getAttribute('stroke-dasharray'),
          isNull,
          reason: 'stroke-dasharray must not be set on <svg> root for $id',
        );
        if (id.endsWith('-hidden')) {
          expect(
            lightSvg,
            contains('stroke-dasharray="6 4"'),
            reason: 'Expected dashed hidden edges for $id',
          );
        }
      }
    },
  );

  test(
    'loadBundledPacks returns both Chemistry and Stereometry in both themes',
    () async {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        final packs = await loadBundledPacks(brightness: brightness);
        expect(packs.map((e) => e.$1).toList(), <String>[
          'Chemistry.bfly',
          'Stereometry.bfly',
        ]);
        expect(packs.map((e) => e.$2.getMetadata()?.name).toList(), <String>[
          'Chemistry',
          'Stereometry',
        ]);
        expect(packs[0].$2.getComponents().length, 28);
        expect(packs[1].$2.getComponents().length, 24);
      }
    },
  );

  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets(
      'ComponentsToolbarView switches between Chemistry and Stereometry in ${brightness.name} theme',
      (tester) async {
        NamedItem<ButterflyComponent>? selected;
        final fileSystem = _TestFileSystem();

        await tester.runAsync(() => loadBundledPacks(brightness: brightness));
        await tester.pumpWidget(
          RepositoryProvider<ButterflyFileSystem>.value(
            value: fileSystem,
            child: MaterialApp(
              locale: const Locale('en'),
              theme: ThemeData(brightness: brightness),
              localizationsDelegates: const [
                ...AppLocalizations.localizationsDelegates,
                LeapLocalizations.delegate,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: SizedBox(
                  width: 900,
                  height: 100,
                  child: ComponentsToolbarView(
                    component: null,
                    onChanged: (value) => selected = value,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Chemistry pack is rendered first by default.
        expect(find.byTooltip(kChemistryPack.assetIds.first), findsOneWidget);

        // Open pack selector menu and verify both Chemistry and Stereometry appear.
        await tester.tap(find.byTooltip('Pack'));
        await tester.pumpAndSettle();
        expect(find.text('Chemistry'), findsOneWidget);
        expect(find.text('Stereometry'), findsOneWidget);

        // Switch to Stereometry and select its first component.
        await tester.tap(find.text('Stereometry'));
        await tester.pumpAndSettle();

        expect(find.byType(SvgPicture), findsWidgets);
        final firstStereo = find.byTooltip(kStereometryPack.assetIds.first);
        expect(firstStereo, findsOneWidget);
        await tester.tap(firstStereo);
        await tester.pumpAndSettle();

        expect(selected, isNotNull);
        expect(selected!.name, kStereometryPack.assetIds.first);
        final element = selected!.item.elements.single as SvgElement;
        expect(element.width, 200);
        expect(element.height, 200);
        final svg = utf8.decode(
          Uri.parse(element.source).data!.contentAsBytes(),
        );
        expect(
          svg,
          contains(brightness == Brightness.dark ? '#f1ede6' : '#1f1c18'),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'ComponentsView navigator renders both Chemistry and Stereometry',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final fileSystem = _TestFileSystem();
      final toolCubit = ToolCubit();
      addTearDown(toolCubit.close);

      await tester.runAsync(
        () => loadBundledPacks(brightness: Brightness.light),
      );
      await tester.pumpWidget(
        RepositoryProvider<ButterflyFileSystem>.value(
          value: fileSystem,
          child: BlocProvider<ToolCubit>.value(
            value: toolCubit,
            child: MaterialApp(
              locale: const Locale('en'),
              theme: ThemeData(brightness: Brightness.light),
              localizationsDelegates: const [
                ...AppLocalizations.localizationsDelegates,
                LeapLocalizations.delegate,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              home: const Scaffold(body: ComponentsView()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Components from both packs appear together in the navigator.
      expect(find.text('ring-benzene'), findsOneWidget);
      expect(find.text('cube-isometric'), findsOneWidget);
      expect(find.text('section-triangle'), findsOneWidget);

      // Filter menu lists both bundled packs.
      await tester.tap(find.byType(IconButton).first);
      await tester.pumpAndSettle();
      expect(find.text('Chemistry'), findsOneWidget);
      expect(find.text('Stereometry'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
