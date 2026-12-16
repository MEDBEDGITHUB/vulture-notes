import 'dart:math';

import 'package:archive/archive.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/models/viewport.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

import '../helpers/mocks.dart';

Future<void> _settleBlocEvents(WidgetTester tester) async {
  await tester.runAsync(() async {
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  });
  await tester.pump();
}

List<Offset> _zigzagPath({
  Offset origin = const Offset(100, 100),
  double width = 50,
  double rowHeight = 8,
}) => [
  origin,
  origin + Offset(width, 2),
  origin + Offset(0, rowHeight),
  origin + Offset(width, rowHeight * 2),
  origin + Offset(0, rowHeight * 3),
  origin + Offset(width, rowHeight * 4),
];

List<Offset> _circlePath({
  required Offset center,
  required double radius,
  int steps = 36,
}) => [
  for (var i = 0; i <= steps; i++)
    Offset(
      center.dx + radius * cos(2 * pi * i / steps),
      center.dy + radius * sin(2 * pi * i / steps),
    ),
];

class _GestureHarness {
  final MockButterflyFileSystem fileSystem;
  final MockSettingsCubit settingsCubit;
  final TransformCubit transformCubit;
  final EditorController editorController;
  final WindowCubit windowCubit;
  final DocumentBloc bloc;
  final PenHandler penHandler;
  final BuildContext buildContext;

  _GestureHarness({
    required this.fileSystem,
    required this.settingsCubit,
    required this.transformCubit,
    required this.editorController,
    required this.windowCubit,
    required this.bloc,
    required this.penHandler,
    required this.buildContext,
  });

  EventContext eventContext({
    bool shift = false,
    bool alt = false,
    bool ctrl = false,
  }) => EventContext(buildContext, const Size(800, 600), shift, alt, ctrl);

  Future<void> drawStroke(
    WidgetTester tester,
    List<Offset> localPoints, {
    int pointer = 1,
    PointerDeviceKind kind = PointerDeviceKind.stylus,
  }) async {
    final ctx = eventContext();
    await tester.runAsync(() async {
      penHandler.onPointerDown(
        PointerDownEvent(
          pointer: pointer,
          position: localPoints.first,
          kind: kind,
        ),
        ctx,
      );
      for (var i = 1; i < localPoints.length - 1; i++) {
        penHandler.onPointerMove(
          PointerMoveEvent(
            pointer: pointer,
            position: localPoints[i],
            kind: kind,
          ),
          ctx,
        );
      }
      await penHandler.onPointerUp(
        PointerUpEvent(
          pointer: pointer,
          position: localPoints.last,
          kind: kind,
        ),
        ctx,
      );
    });
    await _settleBlocEvents(tester);
  }

  List<PadElement> get pageContent =>
      (bloc.state as DocumentLoadSuccess).page.content;

  Future<void> dispose(WidgetTester tester) async {
    await tester.runAsync(() async {
      if (!bloc.isClosed) await bloc.close();
      if (!editorController.isClosed) await editorController.close();
      await transformCubit.close();
      await windowCubit.close();
    });
  }
}

Future<_GestureHarness> _pumpHarness(
  WidgetTester tester, {
  required List<PadElement> initialElements,
  ButterflySettings settings = const ButterflySettings(autosave: false),
  CameraTransform? camera,
}) async {
  final fileSystem = MockButterflyFileSystem();
  final settingsCubit = fileSystem.settingsCubit as MockSettingsCubit;
  when(() => settingsCubit.state).thenReturn(settings);
  when(() => settingsCubit.stream).thenAnswer((_) => const Stream.empty());

  final transformCubit = TransformCubit(1);
  if (camera != null) {
    transformCubit.emit(camera);
  }
  final editorController = EditorController(
    settingsCubit,
    transformCubit,
    const CameraViewport.unbaked(),
  );
  final windowCubit = WindowCubit(fullScreen: false);

  final penTool = PenTool(
    id: 'pen-1',
    property: const PenProperty(strokeWidth: 5),
  );
  final selectTool = SelectTool(id: 'select-1');
  final page = DocumentPage(
    layers: [DocumentLayer(id: 'layer-1', content: initialElements)],
  );
  final info = DocumentInfo(tools: [penTool, selectTool]);
  var data = NoteData(Archive()).setInfo(info);
  final (nextData, pageName) = data.setPage(page, 'Page 1');
  data = nextData;

  final bloc = DocumentBloc(
    fileSystem,
    editorController,
    windowCubit,
    data,
    const AssetLocation(path: 'gestures-test.bfly'),
    null,
    page,
    pageName,
  );

  await tester.runAsync(() async {
    await editorController.init(bloc);
    await editorController.reloadRuntime(bloc);
  });

  final penHandler = editorController.toolCubit.state.handler as PenHandler;

  late BuildContext capturedContext;
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<EditorController>.value(value: editorController),
        BlocProvider<DocumentBloc>.value(value: bloc),
        BlocProvider<TransformCubit>.value(value: transformCubit),
        BlocProvider<SettingsCubit>.value(value: settingsCubit),
        BlocProvider<ToolCubit>.value(value: editorController.toolCubit),
        BlocProvider<RendererCubit>.value(
          value: editorController.rendererCubit,
        ),
        BlocProvider<EditorInputCubit>.value(
          value: editorController.inputCubit,
        ),
        BlocProvider<EditorViewCubit>.value(value: editorController.viewCubit),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) {
            capturedContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    ),
  );

  return _GestureHarness(
    fileSystem: fileSystem,
    settingsCubit: settingsCubit,
    transformCubit: transformCubit,
    editorController: editorController,
    windowCubit: windowCubit,
    bloc: bloc,
    penHandler: penHandler,
    buildContext: capturedContext,
  );
}

void main() {
  group('B1 scribble-to-erase', () {
    testWidgets(
      'zigzag over pen stroke erases it, adds no new ink, and undo restores it',
      (tester) async {
        final existingStroke = PenElement(
          id: 'stroke-1',
          points: const [PathPoint(125, 95), PathPoint(125, 145)],
          property: const PenProperty(strokeWidth: 5),
        );
        final harness = await _pumpHarness(
          tester,
          initialElements: [existingStroke],
        );
        addTearDown(() => harness.dispose(tester));

        await harness.drawStroke(tester, _zigzagPath());

        expect(harness.pageContent, isEmpty);

        await tester.runAsync(() async {
          harness.bloc.undo();
        });
        await _settleBlocEvents(tester);

        expect(harness.pageContent, hasLength(1));
        expect(harness.pageContent.single.id, 'stroke-1');
      },
    );

    testWidgets(
      'zigzag in empty space keeps the stroke as normal ink and deletes nothing',
      (tester) async {
        final farStroke = PenElement(
          id: 'far-stroke',
          points: const [PathPoint(400, 400), PathPoint(450, 400)],
        );
        final harness = await _pumpHarness(
          tester,
          initialElements: [farStroke],
        );
        addTearDown(() => harness.dispose(tester));

        await harness.drawStroke(tester, _zigzagPath());

        expect(harness.pageContent, hasLength(2));
        expect(
          harness.pageContent.whereType<PenElement>().map((e) => e.id),
          contains('far-stroke'),
        );
      },
    );

    testWidgets(
      'zigzag over non-Pen element respects scribbleEraseAllElements=false vs true',
      (tester) async {
        final shape = ShapeElement(
          id: 'rect-1',
          firstPosition: const Point(110, 100),
          secondPosition: const Point(140, 130),
          property: const ShapeProperty(shape: RectangleShape()),
        );

        // Default: scribbleEraseAllElements == false -> shape untouched, ink added.
        final defaultHarness = await _pumpHarness(
          tester,
          initialElements: [shape],
          settings: const ButterflySettings(
            autosave: false,
            scribbleToErase: true,
            scribbleEraseAllElements: false,
          ),
        );
        await defaultHarness.drawStroke(tester, _zigzagPath());
        expect(defaultHarness.pageContent.any((e) => e.id == 'rect-1'), isTrue);
        expect(
          defaultHarness.pageContent.whereType<PenElement>(),
          hasLength(1),
        );
        await defaultHarness.dispose(tester);

        // scribbleEraseAllElements == true -> shape erased, no new PenElement.
        final eraseAllHarness = await _pumpHarness(
          tester,
          initialElements: [shape],
          settings: const ButterflySettings(
            autosave: false,
            scribbleToErase: true,
            scribbleEraseAllElements: true,
          ),
        );
        addTearDown(() => eraseAllHarness.dispose(tester));
        await eraseAllHarness.drawStroke(tester, _zigzagPath());
        expect(eraseAllHarness.pageContent, isEmpty);

        await tester.runAsync(() async {
          eraseAllHarness.bloc.undo();
        });
        await _settleBlocEvents(tester);
        expect(eraseAllHarness.pageContent.single.id, 'rect-1');
      },
    );

    testWidgets('scribbleToErase=false draws ink even over a stroke', (
      tester,
    ) async {
      final existingStroke = PenElement(
        id: 'stroke-1',
        points: const [PathPoint(125, 95), PathPoint(125, 145)],
      );
      final harness = await _pumpHarness(
        tester,
        initialElements: [existingStroke],
        settings: const ButterflySettings(
          autosave: false,
          scribbleToErase: false,
        ),
      );
      addTearDown(() => harness.dispose(tester));

      await harness.drawStroke(tester, _zigzagPath());

      expect(harness.pageContent, hasLength(2));
      expect(harness.pageContent.any((e) => e.id == 'stroke-1'), isTrue);
    });
  });

  group('B2 circle-to-lasso', () {
    testWidgets(
      'circle around 2 elements selects both, adds no ink, and clearing selection returns to Pen',
      (tester) async {
        final first = PenElement(
          id: 'pen-a',
          points: const [PathPoint(185, 195), PathPoint(200, 195)],
        );
        final second = ShapeElement(
          id: 'shape-b',
          firstPosition: const Point(205, 190),
          secondPosition: const Point(220, 210),
          property: const ShapeProperty(shape: RectangleShape()),
        );
        final harness = await _pumpHarness(
          tester,
          initialElements: [first, second],
        );
        addTearDown(() => harness.dispose(tester));

        await harness.drawStroke(
          tester,
          _circlePath(center: const Offset(200, 200), radius: 50),
        );

        // No new PenElement was added.
        expect(harness.pageContent, hasLength(2));
        expect(harness.pageContent.map((e) => e.id).toSet(), {
          'pen-a',
          'shape-b',
        });

        // Active handler is now SelectHandler with both elements selected.
        final activeHandler = harness.editorController.toolCubit.getHandler();
        expect(activeHandler, isA<SelectHandler>());
        final selectHandler = activeHandler as SelectHandler;
        expect(
          selectHandler.selectedElements.map((r) => r.element.id).toSet(),
          {'pen-a', 'shape-b'},
        );
        expect(selectHandler.getSelectionRect(), isNotNull);

        // Clearing selection returns automatically to the previous PenHandler.
        await tester.runAsync(() async {
          selectHandler.clearSelection(harness.bloc);
        });
        await _settleBlocEvents(tester);

        expect(
          harness.editorController.toolCubit.getHandler(),
          same(harness.penHandler),
        );
        expect(
          harness.editorController.toolCubit.state.temporaryHandler,
          isNull,
        );
      },
    );

    testWidgets(
      'tapping outside lasso selection via SelectHandler returns to previous Pen tool',
      (tester) async {
        final first = PenElement(
          id: 'pen-a',
          points: const [PathPoint(190, 200), PathPoint(210, 200)],
        );
        final harness = await _pumpHarness(tester, initialElements: [first]);
        addTearDown(() => harness.dispose(tester));

        await harness.drawStroke(
          tester,
          _circlePath(center: const Offset(200, 200), radius: 45),
        );

        final selectHandler =
            harness.editorController.toolCubit.getHandler() as SelectHandler;
        expect(selectHandler.selectedElements, hasLength(1));

        await tester.runAsync(() async {
          selectHandler.onTapUp(
            TapUpDetails(
              localPosition: const Offset(500, 500),
              kind: PointerDeviceKind.stylus,
            ),
            harness.eventContext(),
          );
        });
        await _settleBlocEvents(tester);

        expect(
          harness.editorController.toolCubit.getHandler(),
          same(harness.penHandler),
        );
      },
    );

    testWidgets(
      'circle in empty space saves stroke as normal ink and keeps Pen active',
      (tester) async {
        final farStroke = PenElement(
          id: 'far-stroke',
          points: const [PathPoint(500, 500), PathPoint(520, 500)],
        );
        final harness = await _pumpHarness(
          tester,
          initialElements: [farStroke],
        );
        addTearDown(() => harness.dispose(tester));

        await harness.drawStroke(
          tester,
          _circlePath(center: const Offset(150, 150), radius: 40),
        );

        expect(harness.pageContent, hasLength(2));
        expect(
          harness.editorController.toolCubit.getHandler(),
          same(harness.penHandler),
        );
      },
    );

    testWidgets('circleToLasso=false draws ink even around elements', (
      tester,
    ) async {
      final first = PenElement(
        id: 'pen-a',
        points: const [PathPoint(190, 200), PathPoint(210, 200)],
      );
      final harness = await _pumpHarness(
        tester,
        initialElements: [first],
        settings: const ButterflySettings(
          autosave: false,
          circleToLasso: false,
        ),
      );
      addTearDown(() => harness.dispose(tester));

      await harness.drawStroke(
        tester,
        _circlePath(center: const Offset(200, 200), radius: 45),
      );

      expect(harness.pageContent, hasLength(2));
      expect(
        harness.editorController.toolCubit.getHandler(),
        same(harness.penHandler),
      );
    });

    testWidgets(
      'circle merely grazing an adjacent stroke outside it stays ink (no false lasso)',
      (tester) async {
        // Stroke extends far outside the circle, only touched at the edge.
        final adjacentStroke = PenElement(
          id: 'adjacent-stroke',
          points: const [PathPoint(242, 200), PathPoint(360, 200)],
        );
        final harness = await _pumpHarness(
          tester,
          initialElements: [adjacentStroke],
        );
        addTearDown(() => harness.dispose(tester));

        await harness.drawStroke(
          tester,
          _circlePath(center: const Offset(200, 200), radius: 45),
        );

        expect(harness.pageContent, hasLength(2));
        expect(
          harness.editorController.toolCubit.getHandler(),
          same(harness.penHandler),
        );
      },
    );

    testWidgets('gestures respect camera zoom and rotation via localToGlobal', (
      tester,
    ) async {
      const camera = CameraTransform(1, Offset(30, -20), 2.0, pi / 4);
      final targetGlobal = camera.localToGlobal(const Offset(200, 200));
      final stroke = PenElement(
        id: 'rotated-stroke',
        points: [
          PathPoint(targetGlobal.dx - 5, targetGlobal.dy),
          PathPoint(targetGlobal.dx + 5, targetGlobal.dy),
        ],
      );
      final harness = await _pumpHarness(
        tester,
        initialElements: [stroke],
        camera: camera,
      );
      addTearDown(() => harness.dispose(tester));

      await harness.drawStroke(
        tester,
        _circlePath(center: const Offset(200, 200), radius: 40),
      );

      final active = harness.editorController.toolCubit.getHandler();
      expect(active, isA<SelectHandler>());
      expect(
        (active as SelectHandler).selectedElements.single.element.id,
        'rotated-stroke',
      );
    });
  });
}
