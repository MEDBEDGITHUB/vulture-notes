import 'dart:async';
import 'dart:math';

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/models/paper_settings.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/home/paged_manager_sheet.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

class _MockDocumentBloc extends Mock implements DocumentBloc {}

class _MockSettingsCubit extends Mock implements SettingsCubit {}

class _MockWindowCubit extends Mock implements WindowCubit {}

class _MockFileSystem extends Mock implements ButterflyFileSystem {}

DocumentPage _buildThreePageDocument() {
  final a1 = Area(
    name: 'Page 1',
    width: kPagedA4Width,
    height: kPagedA4Height,
    position: const Point(0, 0),
    isInitial: true,
  );
  final a2 = Area(
    name: 'Page 2',
    width: kPagedA4Width,
    height: kPagedA4Height,
    position: const Point(0, kPagedSlotStride),
    isInitial: false,
  );
  final a3 = Area(
    name: 'Page 3',
    width: kPagedA4Width,
    height: kPagedA4Height,
    position: const Point(0, kPagedSlotStride * 2),
    isInitial: false,
  );

  final p1Dot = PenElement(
    id: 'el-p1',
    points: const [PathPoint(100, 120), PathPoint(140, 160)],
  );
  final p2Dot = PenElement(
    id: 'el-p2',
    points: const [
      PathPoint(100, kPagedSlotStride + 120),
      PathPoint(140, kPagedSlotStride + 160),
    ],
  );
  final p3Dot = PenElement(
    id: 'el-p3',
    points: const [
      PathPoint(100, kPagedSlotStride * 2 + 120),
      PathPoint(140, kPagedSlotStride * 2 + 160),
    ],
  );

  return DocumentPage(
    areas: [a1, a2, a3],
    layers: [
      DocumentLayer(id: 'layer-1', content: [p1Dot, p2Dot, p3Dot]),
    ],
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(const AreasCreated([]));
  });

  group('Paged Manager pure helpers', () {
    test('insertPagedAreaAfterOnPage inserts after index 0 and shifts page 2+ elements down', () {
      final page = _buildThreePageDocument();
      final updated = insertPagedAreaAfterOnPage(page, 0);

      final areas = PaperSettings.pagedAreasOf(updated);
      expect(areas, hasLength(4));
      expect(areas[0].position.y, closeTo(0, 0.01));
      expect(areas[1].position.y, closeTo(kPagedSlotStride, 0.01));
      expect(areas[2].position.y, closeTo(kPagedSlotStride * 2, 0.01));
      expect(areas[3].position.y, closeTo(kPagedSlotStride * 3, 0.01));

      final elements = updated.layers.single.content
          .whereType<PenElement>()
          .toList();
      final el1 = elements.firstWhere((e) => e.id == 'el-p1');
      final el2 = elements.firstWhere((e) => e.id == 'el-p2');
      final el3 = elements.firstWhere((e) => e.id == 'el-p3');
      expect(el1.points.first.y, closeTo(120, 0.01));
      expect(el2.points.first.y, closeTo(kPagedSlotStride * 2 + 120, 0.01));
      expect(el3.points.first.y, closeTo(kPagedSlotStride * 3 + 120, 0.01));
    });

    test('duplicatePagedAreaAt clones elements into the duplicated slot and shifts later pages', () {
      final page = _buildThreePageDocument();
      final updated = duplicatePagedAreaAt(page, 0);

      final areas = PaperSettings.pagedAreasOf(updated);
      expect(areas, hasLength(4));
      final elements = updated.layers.single.content
          .whereType<PenElement>()
          .toList();
      // 3 original + 1 cloned from Page 1
      expect(elements, hasLength(4));
      final cloned = elements.firstWhere(
        (e) => e.id != 'el-p1' && e.id != 'el-p2' && e.id != 'el-p3',
      );
      expect(cloned.points.first.y, closeTo(kPagedSlotStride + 120, 0.01));
    });

    test('deletePagedAreaAt removes page and elements, shifting later pages up, and preserves last remaining page', () {
      final page = _buildThreePageDocument();
      final afterDelete = deletePagedAreaAt(page, 1);
      final areas = PaperSettings.pagedAreasOf(afterDelete);
      expect(areas, hasLength(2));
      expect(areas[1].position.y, closeTo(kPagedSlotStride, 0.01));

      final remainingIds = afterDelete.layers.single.content
          .map((e) => e.id)
          .toSet();
      expect(remainingIds, containsAll(['el-p1', 'el-p3']));
      expect(remainingIds, isNot(contains('el-p2')));

      final el3 = afterDelete.layers.single.content
          .whereType<PenElement>()
          .firstWhere((e) => e.id == 'el-p3');
      expect(el3.points.first.y, closeTo(kPagedSlotStride + 120, 0.01));

      // Cannot delete the very last page
      final onePage = deletePagedAreaAt(afterDelete, 1);
      expect(PaperSettings.pagedAreasOf(onePage), hasLength(1));
      final stillOnePage = deletePagedAreaAt(onePage, 0);
      expect(PaperSettings.pagedAreasOf(stillOnePage), hasLength(1));
    });

    test('reorderPagedAreas swaps page 0 to slot 2 and translates elements with their pages', () {
      final page = _buildThreePageDocument();
      final reordered = reorderPagedAreas(page, 0, 2);

      final areas = PaperSettings.pagedAreasOf(reordered);
      expect(areas, hasLength(3));
      final elements = reordered.layers.single.content
          .whereType<PenElement>()
          .toList();
      final el1 = elements.firstWhere((e) => e.id == 'el-p1');
      final el2 = elements.firstWhere((e) => e.id == 'el-p2');
      final el3 = elements.firstWhere((e) => e.id == 'el-p3');

      // Page 1 moved to index 2, Page 2 moved to index 0, Page 3 moved to index 1
      expect(el2.points.first.y, closeTo(120, 0.01));
      expect(el3.points.first.y, closeTo(kPagedSlotStride + 120, 0.01));
      expect(el1.points.first.y, closeTo(kPagedSlotStride * 2 + 120, 0.01));
    });
  });

  group('PagedManagerSheet widget', () {
    testWidgets('renders 3 paged rows and invokes onJumpToPage on tap', (
      tester,
    ) async {
      final bloc = _MockDocumentBloc();
      final settingsCubit = _MockSettingsCubit();
      final windowCubit = _MockWindowCubit();
      final fileSystem = _MockFileSystem();
      when(() => settingsCubit.state).thenReturn(const ButterflySettings());
      when(() => fileSystem.settingsCubit).thenReturn(settingsCubit);
      when(() => windowCubit.state).thenReturn(WindowState(fullScreen: false));

      final page = _buildThreePageDocument();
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
          theme: getThemeData('Classic', false),
          localizationsDelegates: const [
            ...AppLocalizations.localizationsDelegates,
            LeapLocalizations.delegate,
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

      expect(find.byKey(const Key('paged-manager-sheet')), findsOneWidget);
      expect(find.text('Page 1'), findsWidgets);
      expect(find.text('Page 2'), findsWidgets);
      expect(find.text('Page 3'), findsWidgets);

      await tester.tap(find.text('Page 2').first);
      await tester.pumpAndSettle();
      expect(jumped?.name, 'Page 2');
    });
  });
}
