import 'dart:convert';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/dialogs/packs/bundled.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/renderers/renderer.dart';
import 'package:butterfly/services/asset.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly/views/navigator/components.dart';
import 'package:butterfly/views/toolbar/components.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

import '../helpers/mocks.dart';

class _Context extends Mock implements EventContext {}

class _Controller extends Mock implements EditorController {}

class _Bloc extends Mock implements DocumentBloc {}

class _State extends Mock implements DocumentLoadSuccess {}

class _ToolCubit extends Mock implements ToolCubit {}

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

NamedItem<ButterflyComponent> _svgStamp(
  String name, {
  required double width,
  required double height,
  String stroke = '#111827',
}) {
  final svg =
      '<svg xmlns="http://www.w3.org/2000/svg" width="$width" height="$height" viewBox="0 0 $width $height">'
      '<rect x="1" y="1" width="${width - 2}" height="${height - 2}" fill="none" stroke="$stroke" stroke-width="2"/>'
      '</svg>';
  return NamedItem(
    name: name,
    item: ButterflyComponent(
      elements: [
        SvgElement(
          source: Uri.dataFromString(
            svg,
            mimeType: 'image/svg+xml',
            encoding: utf8,
          ).toString(),
          position: Point(-width / 2, -height / 2),
          width: width,
          height: height,
        ),
      ],
    ),
  );
}

({
  _Context context,
  _Controller controller,
  _Bloc bloc,
  _State state,
  TransformCubit transform,
  AssetService assets,
  NoteData document,
  DocumentPage page,
  List<DocumentEvent> events,
})
_createHarness({
  required StampHandler handler,
  Offset translation = Offset.zero,
  double scale = 1,
  double rotation = 0,
  bool shiftPressed = false,
}) {
  final context = _Context();
  final controller = _Controller();
  final bloc = _Bloc();
  final state = _State();
  final transform = TransformCubit(1)..teleport(translation, scale, rotation);
  final assets = AssetService();
  final document = NoteData(Archive());
  const page = DocumentPage();
  final events = <DocumentEvent>[];

  when(() => context.getState()).thenReturn(state);
  when(() => context.getEditorController()).thenReturn(controller);
  when(() => controller.transformCubit).thenReturn(transform);
  when(() => bloc.editorController).thenReturn(controller);
  when(() => bloc.state).thenReturn(state);
  when(() => state.data).thenReturn(document);
  when(() => state.assetService).thenReturn(assets);
  when(() => state.page).thenReturn(page);
  when(() => state.pageName).thenReturn('default');
  when(() => state.currentLayer).thenReturn('');
  when(() => state.currentCollection).thenReturn('');
  when(() => context.getCameraTransform()).thenReturn(transform.state);
  when(() => context.getToolState())
      .thenReturn(ToolRuntimeState(handler: handler));
  when(() => context.viewportSize).thenReturn(const Size(800, 600));
  when(() => context.getDocumentBloc()).thenReturn(bloc);
  when(() => bloc.isInBounds(any())).thenReturn(true);
  when(() => bloc.add(any())).thenAnswer((invocation) {
    events.add(invocation.positionalArguments.first as DocumentEvent);
  });
  when(() => context.isShiftPressed).thenReturn(shiftPressed);
  when(() => context.isAltPressed).thenReturn(false);
  when(() => context.refreshForegrounds()).thenAnswer((_) async {});
  when(() => context.refresh(allowBake: any(named: 'allowBake')))
      .thenAnswer((_) async {});

  return (
    context: context,
    controller: controller,
    bloc: bloc,
    state: state,
    transform: transform,
    assets: assets,
    document: document,
    page: page,
    events: events,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(Offset.zero);
    registerFallbackValue(const ElementsCreated([]));
    registerFallbackValue(_Bloc());
  });

  tearDown(clearBundledPackCache);

  test(
    'resizing a stamp on a rotated canvas preserves stroke layout',
    () async {
      final handler = StampHandler(
        StampTool(
          component: NamedItem(
            name: 'Drawing',
            item: ButterflyComponent(
              elements: [
                PenElement(
                  points: const [PathPoint(0, 0), PathPoint(10, 10)],
                  property: const PenProperty(strokeWidth: 2, thinning: 0),
                ),
                PenElement(
                  points: const [PathPoint(20, 5), PathPoint(30, 15)],
                  property: const PenProperty(strokeWidth: 2, thinning: 0),
                ),
                PolygonElement(
                  points: const [PolygonPoint(40, 20), PolygonPoint(50, 30)],
                  property: const PolygonProperty(strokeWidth: 0),
                ),
              ],
            ),
          ),
        ),
      );
      final h = _createHarness(
        handler: handler,
        translation: const Offset(35, -22),
        scale: 2.5,
        rotation: pi / 6,
        shiftPressed: true,
      );
      addTearDown(() {
        handler.dispose(h.bloc);
        h.assets.dispose();
        h.transform.close();
      });

      await handler.preparePaste(h.context);
      handler.onScaleStart(
        ScaleStartDetails(localFocalPoint: const Offset(160, 140)),
        h.context,
      );
      handler.onScaleUpdate(
        ScaleUpdateDetails(localFocalPoint: const Offset(368, 204)),
        h.context,
      );
      final placed = handler.getTransformed(h.controller);
      // The source bounds include stroke padding: (-2, -2) to (50, 30).
      // With Shift held (free aspect ratio), this drag stretches the drawing
      // by 4 horizontally and 2 vertically.
      const expected = [
        [Offset(168, 144), Offset(208, 164)],
        [Offset(248, 154), Offset(288, 174)],
        [Offset(328, 184), Offset(368, 204)],
      ];
      expect(placed, hasLength(expected.length));
      for (var i = 0; i < placed.length; i++) {
        final renderer = Renderer.fromInstance(placed[i]);
        addTearDown(renderer.dispose);
        await renderer.setup(h.transform, h.document, h.assets, h.page);
        final points = switch (placed[i]) {
          PenElement(:final points) => points,
          PolygonElement(:final points) => points,
          _ => throw StateError('Unexpected stamp element'),
        };
        expect(points, hasLength(expected[i].length));
        for (var j = 0; j < points.length; j++) {
          final actual = h.transform.state.globalToLocal(
            renderer.transformPoint(Offset(points[j].x, points[j].y)),
          );
          expect(actual, offsetMoreOrLessEquals(expected[i][j]));
        }
      }
    },
  );

  test('switching stamp A -> B places B (not stale A)', () async {
    final stampA = _svgStamp('stamp-a', width: 60, height: 60, stroke: '#111');
    final stampB = _svgStamp('stamp-b', width: 90, height: 30, stroke: '#222');
    final handler = StampHandler(StampTool(component: stampA));
    final h = _createHarness(handler: handler);
    addTearDown(() {
      handler.dispose(h.bloc);
      h.assets.dispose();
      h.transform.close();
    });

    await handler.onTapUp(
      TapUpDetails(localPosition: const Offset(100, 100), kind: .touch),
      h.context,
    );
    expect(h.events, hasLength(1));
    final firstCreated =
        (h.events.first as ElementsCreated).elements.single as SvgElement;
    expect(firstCreated.width, closeTo(60, 0.01));
    expect(firstCreated.height, closeTo(60, 0.01));

    final firstRenderer = handler.loadedElements!.single as SvgRenderer;
    expect(firstRenderer.pictureInfo, isNotNull);

    // Switch to stamp B on the exact same StampHandler instance.
    handler.data = StampTool(component: stampB);
    expect(firstRenderer.pictureInfo, isNull);
    expect(handler.loadedElements, isNull);

    await handler.onTapUp(
      TapUpDetails(localPosition: const Offset(200, 200), kind: .touch),
      h.context,
    );
    expect(h.events, hasLength(2));
    final secondCreated =
        (h.events.last as ElementsCreated).elements.single as SvgElement;
    expect(secondCreated.width, closeTo(90, 0.01));
    expect(secondCreated.height, closeTo(30, 0.01));
    expect(
      secondCreated.source,
      (stampB.item.elements.single as SvgElement).source,
    );
  });

  test('tapping canvas with component == null then selecting stamp A places A (no poisoned cache)', () async {
    final stampA = _svgStamp('stamp-a', width: 80, height: 40);
    final handler = StampHandler(StampTool(component: null));
    final h = _createHarness(handler: handler);
    addTearDown(() {
      handler.dispose(h.bloc);
      h.assets.dispose();
      h.transform.close();
    });

    await handler.onTapUp(
      TapUpDetails(localPosition: const Offset(50, 50), kind: .touch),
      h.context,
    );
    expect(h.events, isEmpty);

    handler.data = StampTool(component: stampA);
    await handler.onTapUp(
      TapUpDetails(localPosition: const Offset(120, 140), kind: .touch),
      h.context,
    );
    expect(h.events, hasLength(1));
    final placed =
        (h.events.single as ElementsCreated).elements.single as SvgElement;
    expect(placed.width, closeTo(80, 0.01));
    expect(placed.height, closeTo(40, 0.01));
  });

  test('aspect ratio is preserved when dragging non-square delta and never mirrors', () async {
    final bond = _svgStamp('bond-wide', width: 120, height: 40);
    final handler = StampHandler(StampTool(component: bond));
    final h = _createHarness(handler: handler, shiftPressed: false);
    addTearDown(() {
      handler.dispose(h.bloc);
      h.assets.dispose();
      h.transform.close();
    });

    await handler.preparePaste(h.context);
    expect(handler.constraintedAspectRatio, closeTo(3.0, 0.001));

    // Non-square forward drag (dx=60, dy=120) -> preserves 3:1 aspect ratio.
    handler.onScaleStart(
      ScaleStartDetails(localFocalPoint: const Offset(100, 100)),
      h.context,
    );
    handler.onScaleUpdate(
      ScaleUpdateDetails(localFocalPoint: const Offset(160, 220)),
      h.context,
    );
    final forwardPlaced =
        handler.getTransformed(h.controller).single as SvgElement;
    expect(forwardPlaced.width, greaterThan(0));
    expect(forwardPlaced.height, greaterThan(0));
    expect(forwardPlaced.width / forwardPlaced.height, closeTo(3.0, 0.001));

    // Backward drag (dx=-60, dy=-30) -> normalized, never mirrors/negates.
    handler.onScaleStart(
      ScaleStartDetails(localFocalPoint: const Offset(200, 200)),
      h.context,
    );
    handler.onScaleUpdate(
      ScaleUpdateDetails(localFocalPoint: const Offset(140, 170)),
      h.context,
    );
    final backwardPlaced =
        handler.getTransformed(h.controller).single as SvgElement;
    expect(backwardPlaced.width, greaterThan(0));
    expect(backwardPlaced.height, greaterThan(0));
    expect(backwardPlaced.width / backwardPlaced.height, closeTo(3.0, 0.001));
  });

  test('StampHandler.dispose() cleans up renderers safely', () async {
    final stamp = _svgStamp('ring-benzene', width: 120, height: 120);
    final handler = StampHandler(StampTool(component: stamp));
    final h = _createHarness(handler: handler);
    addTearDown(() {
      h.assets.dispose();
      h.transform.close();
    });

    await handler.preparePaste(h.context);
    final renderer = handler.loadedElements!.single as SvgRenderer;
    expect(renderer.pictureInfo, isNotNull);

    handler.dispose(h.bloc);
    expect(handler.loadedElements, isNull);
    expect(handler.rect, Rect.zero);
    expect(renderer.pictureInfo, isNull);
  });

  test('PastingHandler uses onPointerDown touchdown as _firstPos with 0px offset after 30px pan slop', () async {
    final lineHandler = ShapeHandler(
      ShapeTool(property: const ShapeProperty(shape: PathShape.line())),
    );
    final toolCubit = _ToolCubit();
    when(() => toolCubit.refreshToolbar(any())).thenAnswer((_) async {});
    final h = _createHarness(handler: StampHandler(StampTool()));
    when(() => h.controller.toolCubit).thenReturn(toolCubit);
    when(() => h.context.getToolState())
        .thenReturn(ToolRuntimeState(handler: lineHandler));
    addTearDown(() {
      lineHandler.dispose(h.bloc);
      h.assets.dispose();
      h.transform.close();
    });

    const touchdown = Offset(100, 120);
    const scaleStartAfterSlop = Offset(130, 120); // 30 lp past touchdown
    const dragEnd = Offset(220, 180);

    lineHandler.onPointerDown(
      const PointerDownEvent(pointer: 1, kind: .stylus, position: touchdown),
      h.context,
    );
    lineHandler.onScaleStart(
      ScaleStartDetails(localFocalPoint: scaleStartAfterSlop),
      h.context,
    );

    final initialPreview =
        lineHandler.getTransformed(h.controller).single as ShapeElement;
    expect(initialPreview.firstPosition.x, closeTo(touchdown.dx, 0.01));
    expect(initialPreview.firstPosition.y, closeTo(touchdown.dy, 0.01));
    expect(
      initialPreview.secondPosition.x,
      closeTo(scaleStartAfterSlop.dx, 0.01),
    );
    expect(
      initialPreview.secondPosition.y,
      closeTo(scaleStartAfterSlop.dy, 0.01),
    );

    lineHandler.onScaleUpdate(
      ScaleUpdateDetails(localFocalPoint: dragEnd),
      h.context,
    );
    final dragged =
        lineHandler.getTransformed(h.controller).single as ShapeElement;
    expect(dragged.firstPosition.x, closeTo(touchdown.dx, 0.01));
    expect(dragged.firstPosition.y, closeTo(touchdown.dy, 0.01));
    expect(dragged.secondPosition.x, closeTo(dragEnd.dx, 0.01));
    expect(dragged.secondPosition.y, closeTo(dragEnd.dy, 0.01));
  });

  test('dragged stamp starts at exact onPointerDown touchdown point (0px slop offset)', () async {
    final stamp = _svgStamp('ring-benzene', width: 80, height: 80);
    final handler = StampHandler(StampTool(component: stamp));
    final h = _createHarness(handler: handler, shiftPressed: true);
    addTearDown(() {
      handler.dispose(h.bloc);
      h.assets.dispose();
      h.transform.close();
    });

    await handler.preparePaste(h.context);

    const touchdown = Offset(100, 100);
    const scaleStartAfterSlop = Offset(130, 115); // 30px slop
    const dragEnd = Offset(260, 220);

    handler.onPointerDown(
      const PointerDownEvent(pointer: 7, kind: .stylus, position: touchdown),
      h.context,
    );
    handler.onScaleStart(
      ScaleStartDetails(localFocalPoint: scaleStartAfterSlop),
      h.context,
    );
    handler.onScaleUpdate(
      ScaleUpdateDetails(localFocalPoint: dragEnd),
      h.context,
    );

    final placed = handler.getTransformed(h.controller).single as SvgElement;
    expect(placed.position.x, closeTo(touchdown.dx, 0.01));
    expect(placed.position.y, closeTo(touchdown.dy, 0.01));
    expect(placed.width, closeTo(dragEnd.dx - touchdown.dx, 0.01));
    expect(placed.height, closeTo(dragEnd.dy - touchdown.dy, 0.01));
  });

  test(
    'tapped stamp centers sourceRect.center at tap point (not top-left)',
    () async {
      StampSnapController.instance.resetForTest(enabled: false);
      final stamp = _svgStamp('flask', width: 80, height: 60);
      final handler = StampHandler(StampTool(component: stamp));
      final h = _createHarness(handler: handler);
      addTearDown(() {
        StampSnapController.instance.resetForTest();
        handler.dispose(h.bloc);
        h.assets.dispose();
        h.transform.close();
      });

      const tapPoint = Offset(200, 150);
      await handler.onTapUp(
        TapUpDetails(localPosition: tapPoint, kind: .stylus),
        h.context,
      );

      expect(h.events, hasLength(1));
      final placed =
          (h.events.single as ElementsCreated).elements.single as SvgElement;
      expect(placed.width, closeTo(80, 0.01));
      expect(placed.height, closeTo(60, 0.01));
      // Center of the placed stamp must land directly on tapPoint.
      final placedCenter = Offset(
        placed.position.x + placed.width / 2,
        placed.position.y + placed.height / 2,
      );
      expect(placedCenter.dx, closeTo(tapPoint.dx, 0.01));
      expect(placedCenter.dy, closeTo(tapPoint.dy, 0.01));
    },
  );

  test('tapped stamp snaps center to 8 px grid when StampSnapController is enabled', () async {
    StampSnapController.instance.resetForTest(enabled: true);
    final stamp = _svgStamp('flask', width: 80, height: 60);
    final handler = StampHandler(StampTool(component: stamp));
    final h = _createHarness(handler: handler);
    addTearDown(() {
      StampSnapController.instance.resetForTest();
      handler.dispose(h.bloc);
      h.assets.dispose();
      h.transform.close();
    });

    const tapPoint = Offset(203, 150);
    await handler.onTapUp(
      TapUpDetails(localPosition: tapPoint, kind: .stylus),
      h.context,
    );

    final placed =
        (h.events.single as ElementsCreated).elements.single as SvgElement;
    final placedCenter = Offset(
      placed.position.x + placed.width / 2,
      placed.position.y + placed.height / 2,
    );
    expect(placedCenter.dx, closeTo(200, 0.01));
    expect(placedCenter.dy, closeTo(152, 0.01));
    expect(StampSnapController.instance.lastPlacedStampCenter, placedCenter);
  });

  test(
    'snapStampAngle snaps chemistry bonds to 30° and other stamps to 15°',
    () {
      expect(
        snapStampAngle(0.49, isChemistryBond: true),
        closeTo(30 * 3.141592653589793 / 180, 1e-6),
      );
      expect(
        snapStampAngle(0.24, isChemistryBond: false),
        closeTo(15 * 3.141592653589793 / 180, 1e-6),
      );
    },
  );

  testWidgets(
    'StampPickerPopover renders Chemistry pack tabs + readable labels, filters by search, and invokes onSelected',
    (tester) async {
      StampTool? selectedTool;
      final fileSystem = _TestFileSystem();
      await tester.runAsync(
        () => loadBundledPacks(brightness: Brightness.light),
      );

      await tester.pumpWidget(
        RepositoryProvider<ButterflyFileSystem>.value(
          value: fileSystem,
          child: MaterialApp(
            locale: const Locale('en'),
            theme: ThemeData(
              brightness: Brightness.light,
              extensions: const [NoteColors.light],
            ),
            localizationsDelegates: const [
              ...AppLocalizations.localizationsDelegates,
              LeapLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Center(
                child: StampPickerPopover(
                  currentTool: StampTool(),
                  onSelected: (tool) => selectedTool = tool,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Chemistry pack tab is rendered.
      expect(find.text('Chemistry'), findsOneWidget);
      // Readable 1-line labels are rendered below thumbnails.
      expect(find.text('Arrow Curved'), findsOneWidget);

      // Search filters the grid.
      await tester.enterText(find.byType(TextField), 'benzene');
      await tester.pumpAndSettle();
      expect(find.text('Ring Benzene'), findsOneWidget);
      expect(find.text('Arrow Curved'), findsNothing);

      // Tapping invokes onSelected with the exact selected stamp.
      await tester.tap(find.text('Ring Benzene'));
      await tester.pumpAndSettle();
      expect(selectedTool, isNotNull);
      expect(selectedTool!.component?.name, 'ring-benzene');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('showStampPickerPopover selects stamp and closes popover', (
    tester,
  ) async {
    StampTool? selectedTool;
    final fileSystem = _TestFileSystem();
    await tester.runAsync(() => loadBundledPacks(brightness: Brightness.light));

    await tester.pumpWidget(
      RepositoryProvider<ButterflyFileSystem>.value(
        value: fileSystem,
        child: MaterialApp(
          locale: const Locale('en'),
          theme: ThemeData(
            brightness: Brightness.light,
            extensions: const [NoteColors.light],
          ),
          localizationsDelegates: const [
            ...AppLocalizations.localizationsDelegates,
            LeapLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showStampPickerPopover(
                  context,
                  currentTool: StampTool(),
                  onSelected: (tool) => selectedTool = tool,
                ),
                child: const Text('Open Stamps'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Stamps'));
    await tester.pumpAndSettle();
    expect(find.byType(StampPickerPopover), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'equilibrium');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arrow Equilibrium'));
    await tester.pumpAndSettle();

    expect(selectedTool?.component?.name, 'arrow-equilibrium');
    expect(find.byType(StampPickerPopover), findsNothing);
  });

  testWidgets('ComponentsView navigator search filters results', (
    tester,
  ) async {
    final fileSystem = _TestFileSystem();
    final toolCubit = ToolCubit();
    addTearDown(toolCubit.close);
    final controller = _Controller();
    when(() => controller.toolCubit).thenReturn(toolCubit);

    await tester.runAsync(() => loadBundledPacks(brightness: Brightness.light));

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          RepositoryProvider<ButterflyFileSystem>.value(value: fileSystem),
          Provider<EditorController>.value(value: controller),
          BlocProvider<ToolCubit>.value(value: toolCubit),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          theme: ThemeData(brightness: Brightness.light),
          localizationsDelegates: const [
            ...AppLocalizations.localizationsDelegates,
            LeapLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: SizedBox(width: 400, height: 600, child: ComponentsView()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey(('Chemistry.bfly', 'ring-benzene'))),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey(('Chemistry.bfly', 'charge-plus'))),
      findsOneWidget,
    );

    await tester.enterText(find.byType(SearchBar), 'benzene');
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey(('Chemistry.bfly', 'ring-benzene'))),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey(('Chemistry.bfly', 'charge-plus'))),
      findsNothing,
    );
  });
}
