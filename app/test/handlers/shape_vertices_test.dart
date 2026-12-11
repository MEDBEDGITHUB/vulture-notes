import 'dart:math';
import 'dart:ui';

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/renderers/renderer.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_leap/material_leap.dart';
import 'package:mocktail/mocktail.dart';

class _MockContext extends Mock implements EventContext {}

class _MockBloc extends Mock implements DocumentBloc {}

class _MockController extends Mock implements EditorController {}

class _MockFileSystem extends Mock implements ButterflyFileSystem {}

class _MockWindowCubit extends Mock implements WindowCubit {}

void main() {
  setUpAll(() {
    registerFallbackValue(Offset.zero);
    registerFallbackValue(ElementsChanged(const {}));
    registerFallbackValue(ElementsCreated(const []));
  });

  group('ShapeHandler draggable vertices', () {
    late _MockContext context;
    late _MockBloc bloc;
    late _MockController controller;
    late TransformCubit transform;
    late EditorViewCubit view;
    late List<DocumentEvent> events;
    late Set<Renderer<PadElement>> rayHit;

    setUp(() {
      context = _MockContext();
      bloc = _MockBloc();
      controller = _MockController();
      transform = TransformCubit(1.0);
      view = EditorViewCubit();
      events = [];
      rayHit = {};

      when(() => context.getEditorController()).thenReturn(controller);
      when(() => context.getCameraTransform()).thenReturn(transform.state);
      when(() => context.getToolState())
          .thenReturn(ToolRuntimeState(handler: ShapeHandler(ShapeTool())));
      when(() => context.getViewState()).thenReturn(view.state);
      when(() => context.viewportSize).thenReturn(const Size(800, 600));
      when(() => context.isShiftPressed).thenReturn(false);
      when(() => context.isAltPressed).thenReturn(false);
      when(() => context.isCtrlPressed).thenReturn(false);
      when(() => context.getDocumentBloc()).thenReturn(bloc);
      when(() => context.getState()).thenReturn(null);
      when(() => context.refreshForegrounds()).thenAnswer((_) async {});
      when(() => context.refresh()).thenAnswer((_) async {});
      when(() => bloc.editorController).thenReturn(controller);
      when(() => bloc.isInBounds(any())).thenReturn(true);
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
    });

    Future<void> tapAt(ShapeHandler handler, Offset pos) => handler.onTapUp(
      TapUpDetails(
        kind: PointerDeviceKind.touch,
        localPosition: pos,
        globalPosition: pos,
      ),
      context,
    );

    void dragVertex(ShapeHandler handler, Offset from, Offset to) {
      handler.onPointerDown(
        PointerDownEvent(pointer: 1, position: from),
        context,
      );
      handler.onScaleStart(
        ScaleStartDetails(localFocalPoint: from, focalPoint: from),
        context,
      );
      handler.onScaleUpdate(
        ScaleUpdateDetails(localFocalPoint: to, focalPoint: to),
        context,
      );
      handler.onScaleEnd(ScaleEndDetails(), context);
      handler.onPointerUp(PointerUpEvent(pointer: 1, position: to), context);
    }

    test('selecting LineShape and dragging endpoint updates position via ElementsChanged', () async {
      final line = ShapeElement(
        id: 'line-1',
        firstPosition: const Point(20, 30),
        secondPosition: const Point(120, 30),
        property: const ShapeProperty(shape: LineShape()),
      );
      rayHit = {ShapeRenderer(line)};

      final handler = ShapeHandler(
        ShapeTool(property: const ShapeProperty(shape: LineShape())),
      );

      await tapAt(handler, const Offset(70, 30));
      expect(handler.selectedShape, line);
      expect(shapeVertexPositions(line), const [
        Offset(20, 30),
        Offset(120, 30),
      ]);

      final foregrounds = handler.createForegrounds(
        controller,
        DocumentDefaults.createDocument(),
        const DocumentPage(),
        DocumentInfo(),
      );
      expect(foregrounds, hasLength(1));

      // Drag second endpoint (within generous 24lp hit radius: 130, 35 -> 200, 90)
      dragVertex(handler, const Offset(130, 35), const Offset(200, 90));

      expect(events, hasLength(1));
      final changed = events.single as ElementsChanged;
      final updated = changed.elements['line-1']!.single as ShapeElement;
      expect(updated.firstPosition, const Point<double>(20, 30));
      expect(updated.secondPosition, const Point<double>(200, 90));
    });

    test('selecting RectangleShape and dragging corner updates rect via ElementsChanged', () async {
      final rectShape = ShapeElement(
        id: 'rect-1',
        firstPosition: const Point(50, 50),
        secondPosition: const Point(150, 130),
        property: const ShapeProperty(shape: RectangleShape()),
      );
      rayHit = {ShapeRenderer(rectShape)};

      final handler = ShapeHandler(ShapeTool());
      await tapAt(handler, const Offset(100, 90));
      expect(handler.selectedShape, rectShape);
      expect(shapeVertexPositions(rectShape), hasLength(4));

      // Drag top-right corner (150, 50) to (210, 20)
      dragVertex(handler, const Offset(150, 50), const Offset(210, 20));

      expect(events, hasLength(1));
      final changed = events.single as ElementsChanged;
      final updated = changed.elements['rect-1']!.single as ShapeElement;
      expect(updated.firstPosition, const Point<double>(50, 20));
      expect(updated.secondPosition, const Point<double>(210, 130));
    });

    test('selecting CircleShape and dragging corner updates bounds via ElementsChanged', () async {
      final circle = ShapeElement(
        id: 'circle-1',
        firstPosition: const Point(40, 40),
        secondPosition: const Point(140, 140),
        property: const ShapeProperty(shape: CircleShape()),
      );
      rayHit = {ShapeRenderer(circle)};

      final handler = ShapeHandler(
        ShapeTool(property: const ShapeProperty(shape: CircleShape())),
      );
      await tapAt(handler, const Offset(90, 90));
      expect(handler.selectedShape, circle);
      expect(shapeVertexPositions(circle), hasLength(4));

      // Drag bottom-right corner (140, 140) to (180, 200)
      dragVertex(handler, const Offset(140, 140), const Offset(180, 200));

      expect(events, hasLength(1));
      final changed = events.single as ElementsChanged;
      final updated = changed.elements['circle-1']!.single as ShapeElement;
      expect(updated.firstPosition, const Point<double>(40, 40));
      expect(updated.secondPosition, const Point<double>(180, 200));
    });

    test('selecting TriangleShape and dragging vertex stores custom 3 vertices in extra["vertices"]', () async {
      final triangle = ShapeElement(
        id: 'tri-1',
        firstPosition: const Point(0, 0),
        secondPosition: const Point(100, 100),
        property: const ShapeProperty(shape: TriangleShape()),
      );
      rayHit = {ShapeRenderer(triangle)};

      final handler = ShapeHandler(
        ShapeTool(property: const ShapeProperty(shape: TriangleShape())),
      );
      await tapAt(handler, const Offset(50, 60));
      expect(handler.selectedShape, triangle);
      // Default isosceles vertices: tip=(50,0), left=(0,100), right=(100,100)
      expect(shapeVertexPositions(triangle), const [
        Offset(50, 0),
        Offset(0, 100),
        Offset(100, 100),
      ]);

      // Drag tip vertex (50, 0) freely to (160, 20)
      dragVertex(handler, const Offset(50, 0), const Offset(160, 20));

      expect(events, hasLength(1));
      final changed = events.single as ElementsChanged;
      final updated = changed.elements['tri-1']!.single as ShapeElement;
      expect(updated.extra['vertices'], [
        [160.0, 20.0],
        [0.0, 100.0],
        [100.0, 100.0],
      ]);

      // ShapeRenderer & ShapeHitCalculator read extra['vertices'] cleanly.
      final renderer = ShapeRenderer(updated);
      expect(renderer.rect, const Rect.fromLTRB(0, 20, 160, 100));
      final pts = shapeTrianglePoints(renderer.rect, updated);
      expect(pts.tip, const Offset(160, 20));
      expect(pts.left, const Offset(0, 100));
      expect(pts.right, const Offset(100, 100));

      final hitCalc = renderer.createHitCalculator();
      // Point near the moved tip (145, 35) is inside the new custom triangle.
      expect(
        hitCalc.hitPolygon(const [
          Offset(143, 33),
          Offset(147, 33),
          Offset(147, 37),
          Offset(143, 37),
        ]),
        isTrue,
      );
      // Old tip area (50, 5) is no longer inside the triangle.
      expect(
        hitCalc.hitPolygon(const [
          Offset(48, 3),
          Offset(52, 3),
          Offset(52, 7),
          Offset(48, 7),
        ]),
        isFalse,
      );

      // Legacy triangle without extra['vertices'] still uses default isosceles points.
      final legacyPts = shapeTrianglePoints(
        const Rect.fromLTRB(0, 0, 100, 100),
        triangle,
      );
      expect(legacyPts.tip, const Offset(50, 0));
      expect(legacyPts.left, const Offset(0, 100));
      expect(legacyPts.right, const Offset(100, 100));
    });

    test('tapping empty space deselects and dragging empty space draws a new shape', () async {
      final rectShape = ShapeElement(
        id: 'rect-1',
        firstPosition: const Point(50, 50),
        secondPosition: const Point(150, 150),
        property: const ShapeProperty(shape: RectangleShape()),
      );
      rayHit = {ShapeRenderer(rectShape)};

      final toolCubit = ToolCubit();
      final fileSystem = _MockFileSystem();
      final windowCubit = _MockWindowCubit();
      when(() => controller.toolCubit).thenReturn(toolCubit);
      addTearDown(toolCubit.close);
      when(() => bloc.state).thenReturn(
        DocumentLoadSuccess(
          DocumentDefaults.createDocument(),
          page: const DocumentPage(),
          pageName: 'Page 1',
          fileSystem: fileSystem,
          windowCubit: windowCubit,
        ),
      );

      final handler = ShapeHandler(ShapeTool());
      await tapAt(handler, const Offset(100, 100));
      expect(handler.selectedShape, rectShape);

      // Tap empty space -> deselects
      rayHit = {};
      await tapAt(handler, const Offset(400, 400));
      expect(handler.selectedShape, isNull);

      // Select again, then drag on empty space far from handles -> deselects & creates new shape
      rayHit = {ShapeRenderer(rectShape)};
      await tapAt(handler, const Offset(100, 100));
      expect(handler.selectedShape, rectShape);

      handler.onPointerDown(
        const PointerDownEvent(pointer: 2, position: Offset(300, 300)),
        context,
      );
      handler.onScaleStart(
        ScaleStartDetails(
          localFocalPoint: const Offset(300, 300),
          focalPoint: const Offset(300, 300),
        ),
        context,
      );
      expect(handler.selectedShape, isNull);
      handler.onScaleUpdate(
        ScaleUpdateDetails(
          localFocalPoint: const Offset(420, 380),
          focalPoint: const Offset(420, 380),
        ),
        context,
      );
      handler.onScaleEnd(ScaleEndDetails(), context);
      await Future<void>.delayed(Duration.zero);

      final createdEvents = events.whereType<ElementsCreated>().toList();
      expect(createdEvents, hasLength(1));
      final created = createdEvents.single.elements.single as ShapeElement;
      expect(created.firstPosition, const Point<double>(300, 300));
      expect(created.secondPosition, const Point<double>(420, 380));
    });
  });
}
