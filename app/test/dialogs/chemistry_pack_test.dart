import 'dart:convert';

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/dialogs/packs/bundled.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/views/toolbar/components.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(clearBundledPackCache);

  test('Chemistry pack is registered with all 28 asset ids', () {
    expect(kBundledAssetPacks.map((pack) => pack.name), contains('Chemistry'));
    expect(kChemistryPack.assetIds, hasLength(28));
    expect(kChemistryPack.assetIds.toSet(), hasLength(28));
    expect(
      kChemistryPack.assetIds,
      containsAll(<String>[
        'bond-single-00',
        'ring-benzene',
        'arrow-equilibrium',
        'charge-plus',
        'stereo-wedge',
        'solid-cube-isometric',
      ]),
    );
  });

  test(
    'Chemistry pack resolves all 28 SVGs in light and dark themes',
    () async {
      final lightPack = await kChemistryPack.loadPack(
        brightness: Brightness.light,
      );
      final darkPack = await kChemistryPack.loadPack(
        brightness: Brightness.dark,
      );

      expect(lightPack.getMetadata()?.name, 'Chemistry');
      expect(darkPack.getMetadata()?.name, 'Chemistry');

      final lightIds = lightPack.getComponents().toList();
      final darkIds = darkPack.getComponents().toList();
      expect(lightIds, unorderedEquals(kChemistryPack.assetIds));
      expect(darkIds, unorderedEquals(kChemistryPack.assetIds));

      for (final id in kChemistryPack.assetIds) {
        final lightComponent = lightPack.getComponent(id);
        final darkComponent = darkPack.getComponent(id);
        expect(lightComponent, isNotNull, reason: 'Missing light $id');
        expect(darkComponent, isNotNull, reason: 'Missing dark $id');
        expect(lightComponent!.elements, hasLength(1));
        expect(darkComponent!.elements, hasLength(1));

        final lightSvgElement = lightComponent.elements.single as SvgElement;
        final darkSvgElement = darkComponent.elements.single as SvgElement;
        final lightSvg = utf8.decode(
          Uri.parse(lightSvgElement.source).data!.contentAsBytes(),
        );
        final darkSvg = utf8.decode(
          Uri.parse(darkSvgElement.source).data!.contentAsBytes(),
        );

        expect(lightSvg, contains('#1f1c18'), reason: 'Light stroke for $id');
        expect(darkSvg, contains('#f1ede6'), reason: 'Dark stroke for $id');
        expect(lightSvgElement.width, darkSvgElement.width);
        expect(lightSvgElement.height, darkSvgElement.height);
        expect(lightSvgElement.width, greaterThan(0));
        expect(lightSvgElement.height, greaterThan(0));
      }

      final benzene =
          lightPack.getComponent('ring-benzene')!.elements.single as SvgElement;
      expect(benzene.width, 120);
      expect(benzene.height, 120);
    },
  );

  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets(
      'ComponentsToolbarView renders Chemistry pack in ${brightness.name} theme',
      (tester) async {
        NamedItem<ButterflyComponent>? selected;
        final fileSystem = _TestFileSystem();

        await tester.runAsync(
          () => kChemistryPack.loadPack(brightness: brightness),
        );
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

        expect(find.byType(SvgPicture), findsWidgets);

        final firstAsset = find.byTooltip(kChemistryPack.assetIds.first);
        expect(firstAsset, findsOneWidget);
        await tester.tap(firstAsset);
        await tester.pumpAndSettle();

        expect(selected, isNotNull);
        expect(selected!.name, kChemistryPack.assetIds.first);
        final element = selected!.item.elements.single as SvgElement;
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
}
