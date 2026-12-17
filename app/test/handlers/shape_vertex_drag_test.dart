import 'dart:math';
import 'dart:ui';

import 'package:archive/archive.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/models/tape_model.dart';
import 'package:butterfly/models/viewport.dart';
import 'package:butterfly/renderers/renderer.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_leap/material_leap.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/mocks.dart';

class _MockContext extends Mock implements EventContext {}

class _MockBloc extends Mock implements DocumentBloc {}

class _MockController extends Mock implements EditorController {}

class _MockSettingsCubit extends Mock implements SettingsCubit {}

class _MockState extends Mock implements DocumentLoadSuccess {}

Future<void> _settleBloc() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(Offset.zero);
    registerFallbackValue(Rect.zero);
    registerFallbackValue(const ElementsChanged({}));
    registerFallbackValue(const ElementsCreated([]));
  });

  group('ShapeHandler vertex dragging', () {
    late _MockContext context;
    late _MockBloc bloc;
    late _MockController controller;
    late _MockState state;
    late TransformCubit transform;
    late EditorViewCubit view;
    late ToolCubit toolCubit;
    late List<DocumentEvent> events;
    late Set<Renderer<PadElement>> rayHit;

    setUp(() {
      context = _MockContext();
      bloc = _MockBloc();
      controller = _MockController();
      state = _MockState();
      transform = TransformCubit(1.0);
      view = EditorViewCubit();
      toolCubit = ToolCubit();
      events = [];
      rayHit = {};

      when(() => state.pageName).thenReturn('Page 1');
      when(() => state.currentLayer).thenReturn('');
      when(() => state.currentCollection).thenReturn('');
      when(() => context.getEditorController()).thenReturn(controller);
      when(() => context.getCameraTransform())
          .thenAnswer((_) => transform.state);
      when(() => context.getToolState())
          .thenReturn(ToolRuntimeState(handler: ShapeHandler(ShapeTool())));
      when(() => context.getViewState()).thenReturn(view.state);
      when(() => context.viewportSize).thenReturn(const Size(800, 600));
      when(() => context.isShiftPressed).thenReturn(false);
      when(() => context.isAltPressed).thenReturn(false);
      when(() => context.isCtrlPressed).thenReturn(false);
      when(() => context.getDocumentBloc()).thenReturn(bloc);
      when(() => context.getState()).thenReturn(state);
      when(() => context.refreshForegrounds()).thenAnswer((_) async {});
      when(() => context.refresh(allowBake: any(named: 'allowBake')))
          .thenAnswer((_) async {});
      when(() => bloc.editorController).thenReturn(controller);
      when(() => bloc.state).thenReturn(state);
      when(() => bloc.isInBounds(any())).thenReturn(true);
      when(() => controller.toolCubit).thenReturn(toolCubit);
      when(() => bloc.add(any())).thenAnswer((invocation) {
        events.add(invocation.positionalArguments.single as DocumentEvent);
      });
      when(
        () => bloc.rayCast(
          any(),
          any(),
          useCollection: any(named: 'useCollection'),
          useLayer: any(named: 'useLayer'),
          hitElementMode: any(named: 'hitElementMode'),
        ),
      ).thenAnswer((_) async => rayHit);
    });

    tearDown(() async {
      await transform.close();
      await view.close();
      await toolCubit.close();
    });

    Future<void> tapAt(
      ShapeHandler handler,
      Offset localPos, {
      PointerDeviceKind kind = PointerDeviceKind.touch,
    }) => handler.onTapUp(
      TapUpDetails(
        kind: kind,
        localPosition: localPos,
        globalPosition: localPos,
      ),
      context,
    );

    void drag(
      ShapeHandler handler,
      Offset fromLocal,
      Offset toLocal, {
      PointerDeviceKind kind = PointerDeviceKind.touch,
      Offset? scaleStartLocal,
    }) {
      final down = PointerDownEvent(
        pointer: 1,
        kind: kind,
        position: fromLocal,
      );
      handler.canChange(down, context);
      handler.onPointerDown(down, context);
      final startFocal = scaleStartLocal ?? fromLocal;
      handler.onScaleStart(
        ScaleStartDetails(localFocalPoint: startFocal, focalPoint: startFocal),
        context,
      );
      handler.onScaleUpdate(
        ScaleUpdateDetails(localFocalPoint: toLocal, focalPoint: toLocal),
        context,
      );
      handler.onScaleEnd(ScaleEndDetails(), context);
      handler.onPointerUp(
        PointerUpEvent(pointer: 1, kind: kind, position: toLocal),
        context,
      );
    }

    test('LineShape: drags both endpoints independently and blocks finger tool switch on handles', () async {
      final line = ShapeElement(
        id: 'line-1',
        firstPosition: const Point(40, 60),
        secondPosition: const Point(200, 60),
        property: const ShapeProperty(shape: LineShape()),
      );
      rayHit = {ShapeRenderer(line)};

      final handler = ShapeHandler(
        ShapeTool(property: const ShapeProperty(shape: LineShape())),
      );
      await tapAt(handler, const Offset(120, 60));
      expect(handler.selectedShape, line);

      // Touching a vertex handle with a finger prevents switching to HandTool.
      expect(
        handler.canChange(
          const PointerDownEvent(
            kind: PointerDeviceKind.touch,
            position: Offset(45, 65),
          ),
          context,
        ),
        isFalse,
      );
      // Touching far empty canvas allows finger panning in pen-only mode.
      expect(
        handler.canChange(
          const PointerDownEvent(
            kind: PointerDeviceKind.touch,
            position: Offset(400, 400),
          ),
          context,
        ),
        isTrue,
      );

      // Drag first endpoint with finger.
      drag(
        handler,
        const Offset(40, 60),
        const Offset(20, 110),
        kind: PointerDeviceKind.touch,
      );
      var updated =
          (events.last as ElementsChanged).elements['line-1']!.single
              as ShapeElement;
      expect(updated.firstPosition, const Point<double>(20, 110));
      expect(updated.secondPosition, const Point<double>(200, 60));

      // Drag second endpoint with stylus.
      drag(
        handler,
        const Offset(200, 60),
        const Offset(260, 140),
        kind: PointerDeviceKind.stylus,
      );
      updated =
          (events.last as ElementsChanged).elements['line-1']!.single
              as ShapeElement;
      expect(updated.firstPosition, const Point<double>(20, 110));
      expect(updated.secondPosition, const Point<double>(260, 140));
    });

    test('RectangleShape: drags all 4 corners including negative flip across opposite corner', () async {
      final rect = ShapeElement(
        id: 'rect-1',
        firstPosition: const Point(100, 100),
        secondPosition: const Point(200, 180),
        property: const ShapeProperty(shape: RectangleShape()),
      );
      rayHit = {ShapeRenderer(rect)};

      final handler = ShapeHandler(ShapeTool());
      await tapAt(handler, const Offset(150, 140));

      // Corner 0 (top-left 100,100) -> (80, 90)
      drag(handler, const Offset(100, 100), const Offset(80, 90));
      var current =
          (events.last as ElementsChanged).elements['rect-1']!.single
              as ShapeElement;
      expect(current.firstPosition, const Point<double>(80, 90));
      expect(current.secondPosition, const Point<double>(200, 180));

      // Corner 1 (top-right 200,90) -> (240, 70)
      drag(handler, const Offset(200, 90), const Offset(240, 70));
      current =
          (events.last as ElementsChanged).elements['rect-1']!.single
              as ShapeElement;
      expect(current.firstPosition, const Point<double>(80, 70));
      expect(current.secondPosition, const Point<double>(240, 180));

      // Corner 2 (bottom-right 240,180) -> (260, 210)
      drag(handler, const Offset(240, 180), const Offset(260, 210));
      current =
          (events.last as ElementsChanged).elements['rect-1']!.single
              as ShapeElement;
      expect(current.firstPosition, const Point<double>(80, 70));
      expect(current.secondPosition, const Point<double>(260, 210));

      // Corner 3 (bottom-left 80,210) -> negative flip past top-right (260,70) to (310, 20)
      drag(handler, const Offset(80, 210), const Offset(310, 20));
      current =
          (events.last as ElementsChanged).elements['rect-1']!.single
              as ShapeElement;
      expect(current.firstPosition, const Point<double>(260, 20));
      expect(current.secondPosition, const Point<double>(310, 70));
    });

    test('RectangleShape: rotated corner drag keeps opposite anchor fixed in world space', () {
      final rotated = ShapeElement(
        id: 'rot-rect',
        firstPosition: const Point(100, 100),
        secondPosition: const Point(200, 160),
        rotation: 45,
        property: const ShapeProperty(shape: RectangleShape()),
      );
      final beforeCorners = shapeVertexPositions(rotated);
      final anchorBefore = beforeCorners[2]; // bottom-right opposite top-left

      const targetWorld = Offset(60, 80);
      final updated =
          updateElementVertex(rotated, 0, targetWorld) as ShapeElement;
      final afterCorners = shapeVertexPositions(updated);

      expect(afterCorners[0].dx, closeTo(targetWorld.dx, 1e-6));
      expect(afterCorners[0].dy, closeTo(targetWorld.dy, 1e-6));
      expect(afterCorners[2].dx, closeTo(anchorBefore.dx, 1e-6));
      expect(afterCorners[2].dy, closeTo(anchorBefore.dy, 1e-6));
    });

    test('CircleShape: drags bounding-box corner to resize and center handle to move', () async {
      final circle = ShapeElement(
        id: 'circle-1',
        firstPosition: const Point(100, 100),
        secondPosition: const Point(200, 200),
        property: const ShapeProperty(shape: CircleShape()),
      );
      rayHit = {ShapeRenderer(circle)};

      final handler = ShapeHandler(
        ShapeTool(property: const ShapeProperty(shape: CircleShape())),
      );
      await tapAt(handler, const Offset(150, 150));

      // Drag center (150, 150) by (+30, +40) -> moves whole circle cleanly.
      drag(handler, const Offset(150, 150), const Offset(180, 190));
      var current =
          (events.last as ElementsChanged).elements['circle-1']!.single
              as ShapeElement;
      expect(current.firstPosition, const Point<double>(130, 140));
      expect(current.secondPosition, const Point<double>(230, 240));

      // Drag bottom-right corner (230, 240) -> oval resize to (290, 260).
      drag(handler, const Offset(230, 240), const Offset(290, 260));
      current =
          (events.last as ElementsChanged).elements['circle-1']!.single
              as ShapeElement;
      expect(current.firstPosition, const Point<double>(130, 140));
      expect(current.secondPosition, const Point<double>(290, 260));
    });

    test('PolygonElement: drags individual vertices of closed stereometry polygon in ShapeHandler', () async {
      // Closed 3D pyramid base/prism polygon (5 points where last == first).
      final stereometryPoly = PolygonElement(
        id: 'poly-stereo',
        points: const [
          PolygonPoint(100, 200),
          PolygonPoint(220, 200),
          PolygonPoint(260, 140),
          PolygonPoint(160, 60),
          PolygonPoint(100, 200),
        ],
        property: const PolygonProperty(),
      );
      rayHit = {PolygonRenderer(stereometryPoly)};

      final handler = ShapeHandler(ShapeTool());
      await tapAt(handler, const Offset(160, 140));
      expect(handler.selectedElement, stereometryPoly);
      expect(polygonVertexPositions(stereometryPoly), hasLength(4));

      // Drag apex vertex index 3 (160, 60) -> (190, 30)
      drag(handler, const Offset(160, 60), const Offset(190, 30));
      var updated =
          (events.last as ElementsChanged).elements['poly-stereo']!.single
              as PolygonElement;
      expect(updated.points[3].x, closeTo(190, 1e-6));
      expect(updated.points[3].y, closeTo(30, 1e-6));

      // Drag seam vertex index 0 (100, 200) -> (80, 230): both first & last stay closed!
      drag(handler, const Offset(100, 200), const Offset(80, 230));
      updated =
          (events.last as ElementsChanged).elements['poly-stereo']!.single
              as PolygonElement;
      expect(updated.points.first.x, closeTo(80, 1e-6));
      expect(updated.points.first.y, closeTo(230, 1e-6));
      expect(updated.points.last.x, closeTo(80, 1e-6));
      expect(updated.points.last.y, closeTo(230, 1e-6));
    });

    test('drawing a new shape keeps handles active immediately; dragging empty canvas draws another; Tape is ignored', () async {
      final handler = ShapeHandler(
        ShapeTool(property: const ShapeProperty(shape: RectangleShape())),
      );

      // Draw a new rectangle on empty canvas.
      drag(handler, const Offset(100, 100), const Offset(220, 200));
      await Future<void>.delayed(Duration.zero);

      final createdEvent = events.whereType<ElementsCreated>().single;
      final createdShape = createdEvent.elements.single as ShapeElement;
      expect(createdShape.id, isNotNull);
      expect(handler.selectedShape, isNotNull);
      expect(handler.selectedShape!.id, createdShape.id);

      // Handles are immediately visible in foregrounds.
      final foregrounds = handler.createForegrounds(
        controller,
        DocumentDefaults.createDocument(),
        const DocumentPage(),
        DocumentInfo(),
      );
      expect(
        foregrounds.whereType<VertexHandlesForegroundRenderer>(),
        hasLength(1),
      );

      // Immediately drag bottom-right corner without tapping first!
      drag(handler, const Offset(220, 200), const Offset(280, 250));
      final changed = events.whereType<ElementsChanged>().single;
      expect(changed.elements.containsKey(createdShape.id), isTrue);
      final resized = changed.elements[createdShape.id]!.single as ShapeElement;
      expect(resized.secondPosition, const Point<double>(280, 250));

      // Dragging on empty canvas away from handles draws a second new shape.
      drag(handler, const Offset(450, 400), const Offset(550, 480));
      await Future<void>.delayed(Duration.zero);
      expect(events.whereType<ElementsCreated>(), hasLength(2));

      // Tapping a Study Tape element is completely ignored by ShapeHandler.
      final tape = createTapeElement(
        start: const Offset(10, 10),
        end: const Offset(140, 40),
      );
      rayHit = {ShapeRenderer(tape)};
      await tapAt(handler, const Offset(70, 25));
      expect(handler.selectedElement, isNull);
    });

    test(
      'screen-space hit radius scales cleanly at 50% zoom and 300% zoom',
      () async {
        final line = ShapeElement(
          id: 'zoom-line',
          firstPosition: const Point(100, 100),
          secondPosition: const Point(300, 100),
          property: const ShapeProperty(shape: LineShape()),
        );
        rayHit = {ShapeRenderer(line)};
        final handler = ShapeHandler(
          ShapeTool(property: const ShapeProperty(shape: LineShape())),
        );

        // 50% zoom: screen offset of 22 logical px == 44 document units.
        transform.teleport(Offset.zero, 0.5, 0);
        await tapAt(
          handler,
          transform.state.globalToLocal(const Offset(200, 100)),
        );
        expect(handler.selectedShape, line);

        final endScreen50 = transform.state.globalToLocal(
          const Offset(300, 100),
        );
        final targetScreen50 = transform.state.globalToLocal(
          const Offset(340, 160),
        );
        drag(handler, endScreen50 + const Offset(22, 0), targetScreen50);
        var updated =
            (events.last as ElementsChanged).elements['zoom-line']!.single
                as ShapeElement;
        expect(updated.secondPosition.x, closeTo(340, 1e-5));
        expect(updated.secondPosition.y, closeTo(160, 1e-5));

        // 300% zoom: screen offset of 22 logical px == 7.33 document units.
        transform.teleport(Offset.zero, 3.0, 0);
        final startScreen300 = transform.state.globalToLocal(
          const Offset(100, 100),
        );
        final targetScreen300 = transform.state.globalToLocal(
          const Offset(120, 140),
        );
        drag(handler, startScreen300 + const Offset(0, -22), targetScreen300);
        updated =
            (events.last as ElementsChanged).elements['zoom-line']!.single
                as ShapeElement;
        expect(updated.firstPosition.x, closeTo(120, 1e-5));
        expect(updated.firstPosition.y, closeTo(140, 1e-5));
      },
    );

    test('VertexHandlesForegroundRenderer paints theme colors and never double-rotates', () {
      final rotatedTri = ShapeElement(
        id: 'rot-tri',
        firstPosition: const Point(50, 50),
        secondPosition: const Point(150, 150),
        rotation: 35,
        shear: 0.2,
        property: const ShapeProperty(shape: TriangleShape()),
      );
      final renderer = VertexHandlesForegroundRenderer(
        rotatedTri,
        activeVertexIndex: 0,
        showCenterHandle: false,
      );
      expect(renderer.rotation, 0.0);
      expect(renderer.shear, 0.0);

      for (final dark in [false, true]) {
        final recorder = PictureRecorder();
        final canvas = Canvas(recorder);
        final scheme = getThemeData('Classic', dark).colorScheme;
        renderer.build(
          canvas,
          const Size(800, 600),
          DocumentDefaults.createDocument(),
          const DocumentPage(),
          DocumentInfo(),
          const CameraTransform(1, Offset.zero, 1.5, 0),
          scheme,
          true,
        );
        recorder.endRecording().dispose();
      }
    });
  });

  group('SelectHandler vertex dragging', () {
    late _MockContext context;
    late _MockBloc bloc;
    late _MockController controller;
    late _MockSettingsCubit settingsCubit;
    late _MockState state;
    late TransformCubit transform;
    late List<DocumentEvent> events;

    setUp(() {
      context = _MockContext();
      bloc = _MockBloc();
      controller = _MockController();
      settingsCubit = _MockSettingsCubit();
      state = _MockState();
      transform = TransformCubit(1.0);
      events = [];

      when(() => state.pageName).thenReturn('Page 1');
      when(() => state.settingsCubit).thenReturn(settingsCubit);
      when(() => bloc.state).thenReturn(state);
      when(() => bloc.embedding).thenReturn(null);
      when(() => bloc.editorController).thenReturn(controller);
      when(() => bloc.refreshForegrounds()).thenAnswer((_) async {});
      when(() => bloc.refresh(allowBake: any(named: 'allowBake')))
          .thenAnswer((_) async {});
      when(() => bloc.add(any())).thenAnswer((invocation) {
        events.add(invocation.positionalArguments.single as DocumentEvent);
      });
      when(() => controller.transformCubit).thenReturn(transform);
      when(() => controller.settingsCubit).thenReturn(settingsCubit);
      when(() => settingsCubit.state).thenReturn(const ButterflySettings());
      when(() => context.getDocumentBloc()).thenReturn(bloc);
      when(() => context.getState()).thenReturn(state);
      when(() => context.getCameraTransform())
          .thenAnswer((_) => transform.state);
      when(() => context.getSettings()).thenReturn(const ButterflySettings());
      when(() => context.getInputState()).thenReturn(const EditorInputState());
      when(() => context.getViewState()).thenReturn(const EditorViewState());
      when(() => context.viewportSize).thenReturn(const Size(800, 600));
      when(() => context.isShiftPressed).thenReturn(false);
      when(() => context.isAltPressed).thenReturn(false);
      when(() => context.isCtrlPressed).thenReturn(false);
      when(() => context.refreshForegrounds()).thenAnswer((_) async {});
      when(() => context.refresh(allowBake: any(named: 'allowBake')))
          .thenAnswer((_) async {});
    });

    tearDown(() async {
      await transform.close();
    });

    Future<void> dragInSelect(
      SelectHandler handler,
      Offset from,
      Offset to, {
      PointerDeviceKind kind = PointerDeviceKind.touch,
    }) async {
      when(() => context.getToolState())
          .thenReturn(ToolRuntimeState(handler: handler));
      final down = PointerDownEvent(pointer: 1, kind: kind, position: from);
      handler.canChange(down, context);
      handler.onScaleStart(
        ScaleStartDetails(localFocalPoint: from, focalPoint: from),
        context,
      );
      handler.onScaleUpdate(
        ScaleUpdateDetails(
          localFocalPoint: to,
          focalPoint: to,
          pointerCount: 1,
        ),
        context,
      );
      await handler.onScaleEnd(ScaleEndDetails(), context);
    }

    test('LineShape in SelectHandler shows vertex handles and drags single endpoint', () async {
      final line = ShapeElement(
        id: 'sel-line',
        firstPosition: const Point(50, 80),
        secondPosition: const Point(220, 80),
        property: const ShapeProperty(shape: LineShape()),
      );
      final handler = SelectHandler(SelectTool());
      await handler.selectElements(bloc, [ShapeRenderer(line)]);

      final fg = handler.createForegrounds(
        controller,
        DocumentDefaults.createDocument(),
        const DocumentPage(),
        DocumentInfo(),
      );
      expect(fg.whereType<VertexHandlesForegroundRenderer>(), hasLength(1));

      await dragInSelect(
        handler,
        const Offset(220, 80),
        const Offset(260, 150),
      );

      final changed = events.whereType<ElementsChanged>().single;
      final updated = changed.elements['sel-line']!.single as ShapeElement;
      expect(updated.firstPosition, const Point<double>(50, 80));
      expect(updated.secondPosition, const Point<double>(260, 150));
    });

    test('RectangleShape in SelectHandler drags corner with negative flip AND drags body to move whole shape', () async {
      final rect = ShapeElement(
        id: 'sel-rect',
        firstPosition: const Point(100, 100),
        secondPosition: const Point(220, 200),
        property: const ShapeProperty(shape: RectangleShape()),
      );
      final handler = SelectHandler(SelectTool());
      await handler.selectElements(bloc, [ShapeRenderer(rect)]);

      // Drag bottom-right corner past top-left (negative flip).
      await dragInSelect(handler, const Offset(220, 200), const Offset(40, 50));
      var updated =
          (events.last as ElementsChanged).elements['sel-rect']!.single
              as ShapeElement;
      expect(updated.firstPosition, const Point<double>(40, 50));
      expect(updated.secondPosition, const Point<double>(100, 100));

      // Drag inside body (70, 75) -> moves whole shape by (+50, +60).
      // First make rect larger so interior is >26px from corners.
      final bigRect = ShapeElement(
        id: 'sel-rect',
        firstPosition: const Point(100, 100),
        secondPosition: const Point(300, 300),
        property: const ShapeProperty(shape: RectangleShape()),
      );
      await handler.selectElements(bloc, [ShapeRenderer(bigRect)]);
      await dragInSelect(
        handler,
        const Offset(200, 200),
        const Offset(250, 260),
      );
      updated =
          (events.last as ElementsChanged).elements['sel-rect']!.single
              as ShapeElement;
      expect(updated.firstPosition.x, closeTo(150, 1e-5));
      expect(updated.firstPosition.y, closeTo(160, 1e-5));
      expect(updated.secondPosition.x, closeTo(350, 1e-5));
      expect(updated.secondPosition.y, closeTo(360, 1e-5));
    });

    test('PolygonElement in SelectHandler drags single vertex while keeping other vertices fixed', () async {
      final poly = PolygonElement(
        id: 'sel-poly',
        points: const [
          PolygonPoint(60, 180),
          PolygonPoint(200, 180),
          PolygonPoint(130, 50),
          PolygonPoint(60, 180),
        ],
        property: const PolygonProperty(),
      );
      final handler = SelectHandler(SelectTool());
      await handler.selectElements(bloc, [PolygonRenderer(poly)]);

      final fg = handler.createForegrounds(
        controller,
        DocumentDefaults.createDocument(),
        const DocumentPage(),
        DocumentInfo(),
      );
      expect(fg.whereType<VertexHandlesForegroundRenderer>(), hasLength(1));

      // Drag top vertex (130, 50) -> (175, 25)
      await dragInSelect(handler, const Offset(130, 50), const Offset(175, 25));
      final updated =
          (events.last as ElementsChanged).elements['sel-poly']!.single
              as PolygonElement;
      expect(updated.points[2].x, closeTo(175, 1e-6));
      expect(updated.points[2].y, closeTo(25, 1e-6));
      expect(updated.points[0].x, closeTo(60, 1e-6));
      expect(updated.points[1].x, closeTo(200, 1e-6));
    });

    test(
      'CircleShape and TriangleShape in SelectHandler drag vertices cleanly',
      () async {
        final circle = ShapeElement(
          id: 'sel-circle',
          firstPosition: const Point(100, 100),
          secondPosition: const Point(200, 200),
          property: const ShapeProperty(shape: CircleShape()),
        );
        final handler = SelectHandler(SelectTool());
        await handler.selectElements(bloc, [ShapeRenderer(circle)]);

        await dragInSelect(
          handler,
          const Offset(200, 200),
          const Offset(260, 240),
        );
        var updated =
            (events.last as ElementsChanged).elements['sel-circle']!.single
                as ShapeElement;
        expect(updated.firstPosition, const Point<double>(100, 100));
        expect(updated.secondPosition, const Point<double>(260, 240));

        final triangle = ShapeElement(
          id: 'sel-tri',
          firstPosition: const Point(0, 0),
          secondPosition: const Point(100, 100),
          property: const ShapeProperty(shape: TriangleShape()),
        );
        await handler.selectElements(bloc, [ShapeRenderer(triangle)]);
        // Drag tip (50, 0) -> (90, -20)
        await dragInSelect(handler, const Offset(50, 0), const Offset(90, -20));
        updated =
            (events.last as ElementsChanged).elements['sel-tri']!.single
                as ShapeElement;
        expect(shapeVertexPositions(updated).first, const Offset(90, -20));
        expect(shapeVertexPositions(updated)[1], const Offset(0, 100));
        expect(shapeVertexPositions(updated)[2], const Offset(100, 100));
      },
    );

    test(
      'Study Tape element in SelectHandler does not expose vertex handles',
      () async {
        final tape = createTapeElement(
          start: const Offset(100, 100),
          end: const Offset(260, 130),
        );
        final handler = SelectHandler(SelectTool());
        await handler.selectElements(bloc, [ShapeRenderer(tape)]);

        final fg = handler.createForegrounds(
          controller,
          DocumentDefaults.createDocument(),
          const DocumentPage(),
          DocumentInfo(),
        );
        expect(fg.whereType<VertexHandlesForegroundRenderer>(), isEmpty);
      },
    );
  });

  group(
    'PolygonHandler existing polygon vertex dragging & real DocumentBloc undo',
    () {
      late MockButterflyFileSystem fileSystem;
      late MockSettingsCubit settingsCubit;
      late EditorController editorController;
      late WindowCubit windowCubit;
      late _MockContext context;
      DocumentBloc? bloc;

      setUp(() {
        fileSystem = MockButterflyFileSystem();
        settingsCubit = fileSystem.settingsCubit as MockSettingsCubit;
        when(() => settingsCubit.state)
            .thenReturn(const ButterflySettings(autosave: false));
        when(() => settingsCubit.stream)
            .thenAnswer((_) => const Stream.empty());
        windowCubit = WindowCubit(fullScreen: false);
        context = _MockContext();
      });

      tearDown(() async {
        if (bloc != null && !bloc!.isClosed) {
          await bloc!.close();
        }
        if (!editorController.isClosed) {
          await editorController.close();
        }
        windowCubit.close();
      });

      DocumentBloc createBlocWithElements(List<PadElement> elements) {
        final page = DocumentPage(
          layers: [DocumentLayer(id: 'layer-1', content: elements)],
        );
        final (data, pageName) = NoteData(Archive()).setPage(page, 'Page 1');
        final renderers = elements
            .map((e) => Renderer.fromInstance(e, 'layer-1'))
            .toList();
        editorController = EditorController(
          settingsCubit,
          TransformCubit(1.0),
          CameraViewport.unbaked(
            viewportSize: const Size(800, 600),
            unbakedElements: renderers,
            visibleElements: renderers,
            visibleUnbakedElements: renderers,
          ),
        );
        editorController.rendererCubit.enableDirectRendering();
        final instance = DocumentBloc(
          fileSystem,
          editorController,
          windowCubit,
          data,
          const AssetLocation(path: 'vertex-undo-test.bfly'),
          null,
          page,
          pageName,
        );
        when(() => context.getDocumentBloc()).thenReturn(instance);
        when(() => context.getEditorController()).thenReturn(editorController);
        when(() => context.getCameraTransform())
            .thenAnswer((_) => editorController.transformCubit.state);
        when(() => context.getSettings()).thenReturn(settingsCubit.state);
        when(() => context.getInputState())
            .thenReturn(const EditorInputState());
        when(() => context.getViewState()).thenReturn(const EditorViewState());
        when(() => context.getState())
            .thenAnswer((_) => instance.state as DocumentLoadSuccess);
        when(() => context.viewportSize).thenReturn(const Size(800, 600));
        when(() => context.isShiftPressed).thenReturn(false);
        when(() => context.isAltPressed).thenReturn(false);
        when(() => context.isCtrlPressed).thenReturn(false);
        when(() => context.refreshForegrounds())
            .thenAnswer((_) => instance.refreshForegrounds());
        when(() => context.refresh(allowBake: any(named: 'allowBake')))
            .thenAnswer((_) => instance.refresh(allowBake: false));
        return instance;
      }

      test('Undo cleanly reverts vertex drag in ShapeHandler', () async {
        final triangle = ShapeElement(
          id: 'undo-tri',
          firstPosition: const Point(0, 0),
          secondPosition: const Point(100, 100),
          property: const ShapeProperty(shape: TriangleShape()),
        );
        bloc = createBlocWithElements([triangle]);
        final handler = ShapeHandler(
          ShapeTool(property: const ShapeProperty(shape: TriangleShape())),
        );
        await editorController.toolCubit.updateHandler(
          bloc!,
          editorController.rendererCubit,
          handler,
        );
        when(() => context.getToolState())
            .thenReturn(ToolRuntimeState(handler: handler));

        // Tap inside triangle to select, then drag tip (50, 0) -> (140, 20).
        handler.onTapUp(
          TapUpDetails(
            kind: PointerDeviceKind.stylus,
            localPosition: const Offset(50, 60),
          ),
          context,
        );
        await _settleBloc();
        expect(handler.selectedShape?.id, 'undo-tri');

        handler.onPointerDown(
          const PointerDownEvent(pointer: 1, position: Offset(50, 0)),
          context,
        );
        handler.onScaleStart(
          ScaleStartDetails(localFocalPoint: const Offset(50, 0)),
          context,
        );
        handler.onScaleUpdate(
          ScaleUpdateDetails(localFocalPoint: const Offset(140, 20)),
          context,
        );
        handler.onScaleEnd(ScaleEndDetails(), context);
        await _settleBloc();

        var live =
            (bloc!.state as DocumentLoadSuccess).page.content.single
                as ShapeElement;
        expect(shapeVertexPositions(live).first, const Offset(140, 20));

        // Undo reverts back to original isosceles triangle.
        bloc!.sendUndo();
        await _settleBloc();

        live =
            (bloc!.state as DocumentLoadSuccess).page.content.single
                as ShapeElement;
        expect(shapeVertexPositions(live).first, const Offset(50, 0));
        expect(
          shapeVertexPositions(handler.selectedShape!).first,
          const Offset(50, 0),
        );
      });

      test('PolygonHandler drags any unselected vertex directly with touch slop and Undo reverts cleanly', () async {
        final poly = PolygonElement(
          id: 'undo-poly',
          points: const [
            PolygonPoint(40, 160),
            PolygonPoint(180, 160),
            PolygonPoint(110, 40),
            PolygonPoint(40, 160),
          ],
          property: const PolygonProperty(),
        );
        bloc = createBlocWithElements([poly]);
        final handler = PolygonHandler(PolygonTool())..editElement(poly);
        await editorController.toolCubit.updateHandler(
          bloc!,
          editorController.rendererCubit,
          handler,
        );
        when(() => context.getToolState())
            .thenReturn(ToolRuntimeState(handler: handler));

        // Currently selected point is index 3 (last). Drag vertex 2 (110, 40)
        // directly WITHOUT tapping it first, with a 20px touch slop shift
        // between onPointerDown and onScaleStart!
        handler.onPointerDown(
          const PointerDownEvent(
            pointer: 1,
            kind: PointerDeviceKind.touch,
            position: Offset(110, 40),
          ),
          context,
        );
        handler.onScaleStart(
          ScaleStartDetails(localFocalPoint: const Offset(130, 40)),
          context,
        );
        handler.onScaleUpdate(
          ScaleUpdateDetails(localFocalPoint: const Offset(160, 20)),
          context,
        );
        handler.onScaleEnd(ScaleEndDetails(), context);
        await _settleBloc();

        var live =
            (bloc!.state as DocumentLoadSuccess).page.content.single
                as PolygonElement;
        expect(live.points[2].x, closeTo(160, 1e-6));
        expect(live.points[2].y, closeTo(20, 1e-6));
        // Must NOT have accidentally created Bezier handles on the old point!
        expect(live.points[2].handleIn, isNull);
        expect(live.points[2].handleOut, isNull);

        // Undo reverts the polygon vertex cleanly!
        bloc!.sendUndo();
        await _settleBloc();

        live =
            (bloc!.state as DocumentLoadSuccess).page.content.single
                as PolygonElement;
        expect(live.points[2].x, closeTo(110, 1e-6));
        expect(live.points[2].y, closeTo(40, 1e-6));
        expect(handler.editingElement!.points[2].x, closeTo(110, 1e-6));
      });

      test('SelectHandler vertex drag commits to real DocumentBloc and Undo reverts cleanly', () async {
        final rect = ShapeElement(
          id: 'undo-sel-rect',
          firstPosition: const Point(60, 60),
          secondPosition: const Point(160, 160),
          property: const ShapeProperty(shape: RectangleShape()),
        );
        bloc = createBlocWithElements([rect]);
        final handler = SelectHandler(SelectTool());
        await editorController.toolCubit.updateHandler(
          bloc!,
          editorController.rendererCubit,
          handler,
        );
        when(() => context.getToolState())
            .thenReturn(ToolRuntimeState(handler: handler));

        await handler.selectElements(bloc!, [ShapeRenderer(rect, 'layer-1')]);

        handler.canChange(
          const PointerDownEvent(
            pointer: 1,
            kind: PointerDeviceKind.stylus,
            position: Offset(160, 160),
          ),
          context,
        );
        handler.onScaleStart(
          ScaleStartDetails(localFocalPoint: const Offset(160, 160)),
          context,
        );
        handler.onScaleUpdate(
          ScaleUpdateDetails(
            localFocalPoint: const Offset(240, 220),
            pointerCount: 1,
          ),
          context,
        );
        await handler.onScaleEnd(ScaleEndDetails(), context);
        await _settleBloc();

        var live =
            (bloc!.state as DocumentLoadSuccess).page.content.single
                as ShapeElement;
        expect(live.secondPosition, const Point<double>(240, 220));
        expect(
          bloc!.canUndo,
          isTrue,
          reason: 'canUndo should be true before sendUndo',
        );

        final reverted = bloc!.stream
            .where((s) => s is DocumentLoadSuccess)
            .cast<DocumentLoadSuccess>()
            .firstWhere(
              (s) =>
                  (s.page.content.single as ShapeElement).secondPosition ==
                  const Point<double>(160, 160),
            );
        editorController.rendererCubit.cancelDelayedBake();
        bloc!.sendUndo();
        await reverted.timeout(const Duration(seconds: 2));
        expect(bloc!.canRedo, isTrue);

        live =
            (bloc!.state as DocumentLoadSuccess).page.content.single
                as ShapeElement;
        expect(live.secondPosition, const Point<double>(160, 160));
      });

      test('PolygonHandler tapping an existing polygon selects it for vertex editing instead of adding a stray point', () async {
        final poly = PolygonElement(
          id: 'existing-poly',
          points: const [
            PolygonPoint(50, 150),
            PolygonPoint(170, 150),
            PolygonPoint(110, 50),
            PolygonPoint(50, 150),
          ],
          property: const PolygonProperty(),
        );
        bloc = createBlocWithElements([poly]);
        final handler = PolygonHandler(PolygonTool());
        await editorController.toolCubit.updateHandler(
          bloc!,
          editorController.rendererCubit,
          handler,
        );
        when(() => context.getToolState())
            .thenReturn(ToolRuntimeState(handler: handler));

        // Tap inside the existing polygon when _element is null.
        handler.onTapUp(
          TapUpDetails(
            kind: PointerDeviceKind.touch,
            localPosition: const Offset(110, 110),
          ),
          context,
        );
        await _settleBloc();

        expect(handler.editingElement?.id, 'existing-poly');
        expect(handler.editingElement?.points, hasLength(4));
      });
    },
  );
}
