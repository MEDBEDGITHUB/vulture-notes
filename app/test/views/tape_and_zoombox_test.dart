import 'dart:math';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/models/tape_model.dart';
import 'package:butterfly/models/viewport.dart';
import 'package:butterfly/renderers/renderer.dart';
import 'package:butterfly/services/audio_service.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/toolbar/tape_overlay.dart';
import 'package:butterfly/views/toolbar/zoombox_panel.dart';
import 'package:butterfly/views/view/reading_mode.dart';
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

Future<void> _settleBloc(WidgetTester tester) async {
  await tester.runAsync(() async {
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  });
  await tester.pump();
}

class _EditorHarness {
  final MockButterflyFileSystem fileSystem;
  final MockSettingsCubit settingsCubit;
  final TransformCubit transformCubit;
  final EditorController editorController;
  final WindowCubit windowCubit;
  final DocumentBloc bloc;
  final PenTool penTool;
  final EraserTool eraserTool;

  _EditorHarness._({
    required this.fileSystem,
    required this.settingsCubit,
    required this.transformCubit,
    required this.editorController,
    required this.windowCubit,
    required this.bloc,
    required this.penTool,
    required this.eraserTool,
  });

  static Future<_EditorHarness> create({
    WidgetTester? tester,
    List<PadElement> initialElements = const [],
  }) async {
    final fileSystem = MockButterflyFileSystem();
    final settingsCubit = fileSystem.settingsCubit as MockSettingsCubit;
    const settings = ButterflySettings(
      scribbleToErase: false,
      circleToLasso: false,
      ignorePressure: IgnorePressure.always,
    );
    when(() => settingsCubit.state).thenReturn(settings);
    when(() => settingsCubit.stream).thenAnswer((_) => const Stream.empty());

    final penTool = PenTool(
      id: 'pen-1',
      zoomDependent: false,
      shapeDetectionEnabled: false,
      property: const PenProperty(
        strokeWidth: 4.0,
        paint: ElementPaint.solid(color: SRGBColor.black),
      ),
    );
    final eraserTool = EraserTool(
      id: 'eraser-1',
      strokeWidth: 16.0,
      mode: EraserMode.path,
    );

    final page = DocumentPage(
      layers: [DocumentLayer(id: 'layer-1', content: initialElements)],
    );
    final info = DocumentInfo(tools: [penTool, eraserTool]);
    final noteData = NoteData(Archive()).setInfo(info).setPage(page, 'main').$1;

    final transformCubit = TransformCubit(1.0);
    final editorController = EditorController(
      settingsCubit,
      transformCubit,
      const CameraViewport.unbaked(),
    );
    final windowCubit = WindowCubit(fullScreen: false);
    final bloc = DocumentBloc(
      fileSystem,
      editorController,
      windowCubit,
      noteData,
      const AssetLocation(path: 'tape-zoombox-test.bfly'),
      null,
      page,
      'main',
    );
    Future<void> initialize() async {
      await editorController.init(bloc);
      await editorController.reloadRuntime(bloc);
      await editorController.toolCubit.changeTool(
        editorController,
        bloc,
        index: 0,
        handler: PenHandler(penTool),
      );
    }

    if (tester != null) {
      await tester.runAsync(initialize);
    } else {
      await initialize();
    }

    return _EditorHarness._(
      fileSystem: fileSystem,
      settingsCubit: settingsCubit,
      transformCubit: transformCubit,
      editorController: editorController,
      windowCubit: windowCubit,
      bloc: bloc,
      penTool: penTool,
      eraserTool: eraserTool,
    );
  }

  Widget wrap(Widget child, {bool isDark = false}) => MaterialApp(
    theme: getThemeData('Classic', isDark),
    home: MultiProvider(
      providers: [
        BlocProvider<DocumentBloc>.value(value: bloc),
        BlocProvider<TransformCubit>.value(value: transformCubit),
        BlocProvider<SettingsCubit>.value(value: settingsCubit),
        BlocProvider<ToolCubit>.value(value: editorController.toolCubit),
        BlocProvider<RendererCubit>.value(
          value: editorController.rendererCubit,
        ),
        Provider<EditorController>.value(value: editorController),
      ],
      child: Scaffold(body: child),
    ),
  );

  Future<void> dispose([WidgetTester? tester]) async {
    Future<void> closeAll() async {
      await bloc.close();
      await windowCubit.close();
    }

    if (tester != null) {
      await tester.runAsync(closeAll);
    } else {
      await closeAll();
    }
  }
}

Future<Color> _sampleShapeCenterPixel(ShapeElement element) async {
  final renderer = ShapeRenderer(element);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, 200, 100));
  // Paint bright red formula background underneath so hidden vs revealed differs.
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 200, 100),
    Paint()..color = Colors.red,
  );
  renderer.build(
    canvas,
    const Size(200, 100),
    NoteData(Archive()),
    const DocumentPage(),
    DocumentInfo(),
    const CameraTransform(),
    ColorScheme.fromSeed(seedColor: Colors.blue),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(200, 100);
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!
      .buffer
      .asUint8List();
  picture.dispose();
  image.dispose();
  final center = tapeElementBounds(element).center;
  final x = center.dx.round().clamp(0, 199);
  final y = center.dy.round().clamp(0, 99);
  final i = (y * 200 + x) * 4;
  return Color.fromARGB(bytes[i + 3], bytes[i], bytes[i + 1], bytes[i + 2]);
}

void main() {
  group('Tape model & helpers', () {
    test(
      'createTapeElement creates standard RectangleShape with extra metadata',
      () {
        final tape = createTapeElement(
          start: const Offset(20, 50),
          end: const Offset(160, 54),
        );
        expect(tape, isA<ShapeElement>());
        expect(tape.property.shape, isA<RectangleShape>());
        expect(isTapeElement(tape), isTrue);
        expect(isTapeRevealed(tape), isFalse);
        expect(tape.extra[kTapeExtraKey], {'v': 1, 'revealed': false});

        final bounds = tapeElementBounds(tape);
        expect(bounds.width, closeTo(140.0, 0.01));
        expect(bounds.height, closeTo(kDefaultTapeHeight, 0.01));
      },
    );

    test('createTapeElement enforces minimum dimensions for tiny drags', () {
      final tiny = createTapeElement(
        start: const Offset(100, 100),
        end: const Offset(105, 102),
      );
      final bounds = tapeElementBounds(tiny);
      expect(bounds.width, greaterThanOrEqualTo(kMinTapeWidth));
      expect(bounds.height, greaterThanOrEqualTo(kMinTapeHeight));
    });

    test('isTapeElement returns false for regular shapes and pen strokes', () {
      final plainRect = ShapeElement(
        id: 'rect-1',
        firstPosition: const Point(0, 0),
        secondPosition: const Point(100, 30),
        property: const ShapeProperty(shape: RectangleShape()),
      );
      final pen = PenElement(
        id: 'pen-stroke',
        points: const [PathPoint(0, 0, 1), PathPoint(20, 20, 1)],
      );
      expect(isTapeElement(plainRect), isFalse);
      expect(isTapeRevealed(plainRect), isFalse);
      expect(isTapeElement(pen), isFalse);
    });

    test('copyTapeWithRevealed toggles state without losing metadata', () {
      final hidden = createTapeElement(
        start: const Offset(10, 10),
        end: const Offset(120, 10),
      );
      final revealed = copyTapeWithRevealed(hidden, true);
      expect(isTapeRevealed(hidden), isFalse);
      expect(isTapeRevealed(revealed), isTrue);
      expect((revealed.extra[kTapeExtraKey] as Map)['v'], 1);

      final hiddenAgain = copyTapeWithRevealed(revealed, false);
      expect(isTapeRevealed(hiddenAgain), isFalse);
    });

    test('findTapeIndexAt, hasAnyTapes, areAllTapesRevealed, toggleTapeAt & setAllTapesRevealed', () async {
      final tape1 = createTapeElement(
        start: const Offset(20, 40),
        end: const Offset(140, 40),
      );
      final tape2 = createTapeElement(
        start: const Offset(20, 120),
        end: const Offset(140, 120),
      );
      final harness = await _EditorHarness.create(
        initialElements: [tape1, tape2],
      );
      addTearDown(harness.dispose);

      expect(hasAnyTapes(harness.bloc.state), isTrue);
      expect(areAllTapesRevealed(harness.bloc.state), isFalse);
      expect(findTapeIndexAt(harness.bloc.state, const Offset(80, 40)), 0);
      expect(findTapeIndexAt(harness.bloc.state, const Offset(80, 120)), 1);
      expect(
        findTapeIndexAt(harness.bloc.state, const Offset(400, 400)),
        isNull,
      );

      expect(toggleTapeAt(harness.bloc, const Offset(80, 40)), isTrue);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(isTapeRevealed(harness.bloc.state.page!.content[0]), isTrue);
      expect(isTapeRevealed(harness.bloc.state.page!.content[1]), isFalse);
      expect(areAllTapesRevealed(harness.bloc.state), isFalse);

      setAllTapesRevealed(harness.bloc, true);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(areAllTapesRevealed(harness.bloc.state), isTrue);

      setAllTapesRevealed(harness.bloc, false);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(areAllTapesRevealed(harness.bloc.state), isFalse);
    });

    test(
      'findAudioTagAt locates audio-tagged pen strokes within tolerance',
      () async {
        final taggedStroke = PenElement(
          id: 'stroke-audio-1',
          points: const [PathPoint(100, 100, 1), PathPoint(200, 100, 1)],
          extra: const {
            'audio': {'recId': 'rec_42', 'ms': 12345},
          },
        );
        final untaggedStroke = PenElement(
          id: 'stroke-plain',
          points: const [PathPoint(100, 200, 1), PathPoint(200, 200, 1)],
        );
        final harness = await _EditorHarness.create(
          initialElements: [taggedStroke, untaggedStroke],
        );
        addTearDown(harness.dispose);

        final hit = findAudioTagAt(
          harness.bloc.state,
          const Offset(150, 110),
          tolerance: 18,
        );
        expect(hit, isNotNull);
        expect(hit!['recId'], 'rec_42');
        expect(hit['ms'], 12345);

        expect(
          findAudioTagAt(
            harness.bloc.state,
            const Offset(150, 200),
            tolerance: 18,
          ),
          isNull,
        );
        expect(
          findAudioTagAt(
            harness.bloc.state,
            const Offset(150, 150),
            tolerance: 18,
          ),
          isNull,
        );
      },
    );
  });

  group('Tape renderer', () {
    test('hidden tape covers ink opaquely while revealed tape lets ink show through', () async {
      final hiddenTape = createTapeElement(
        start: const Offset(20, 50),
        end: const Offset(180, 50),
      );
      final revealedTape = copyTapeWithRevealed(hiddenTape, true);

      final hiddenPixel = await _sampleShapeCenterPixel(hiddenTape);
      final revealedPixel = await _sampleShapeCenterPixel(revealedTape);

      // Underlying canvas is bright red (R ~ 244, G ~ 67, B ~ 54).
      // Hidden tape is opaque accent blue -> B >> R.
      expect(hiddenPixel.b, greaterThan(hiddenPixel.r));
      // Revealed tape is faint translucent tint over red -> red shines through (R > B).
      expect(revealedPixel.r, greaterThan(revealedPixel.b));
    });
  });

  group('TapeInteractionOverlay & TapeAllTogglePill', () {
    testWidgets('drag creates a tape strip and short tap toggles revealed', (
      tester,
    ) async {
      final harness = await _EditorHarness.create(tester: tester);
      addTearDown(() => harness.dispose(tester));

      await tester.pumpWidget(
        harness.wrap(
          Stack(
            children: const [
              Positioned.fill(child: TapeInteractionOverlay()),
              Positioned(top: 12, right: 12, child: TapeAllTogglePill()),
            ],
          ),
        ),
      );
      await tester.pump();

      // Initially no tapes -> pill is hidden.
      expect(find.byKey(const Key('tape-all-toggle-pill')), findsNothing);

      // Drag to create a horizontal tape strip across y = 120.
      final gesture = await tester.startGesture(const Offset(60, 120));
      await gesture.moveTo(const Offset(220, 122));
      await tester.pump();
      await gesture.up();
      await _settleBloc(tester);

      final tapes = listTapesOnPage(harness.bloc.state.page!);
      expect(tapes, hasLength(1));
      expect(isTapeRevealed(tapes.single), isFalse);

      // Pill appears with «Показать все».
      expect(find.byKey(const Key('tape-all-toggle-pill')), findsOneWidget);
      expect(find.text('Показать все'), findsOneWidget);

      // Short tap directly on the tape toggles it to revealed.
      await tester.tapAt(const Offset(140, 120));
      await _settleBloc(tester);
      expect(
        isTapeRevealed(listTapesOnPage(harness.bloc.state.page!).single),
        isTrue,
      );
      expect(find.text('Скрыть все'), findsOneWidget);

      // Tapping the pill hides all tapes again.
      await tester.tap(find.byKey(const Key('tape-all-toggle-pill')));
      await _settleBloc(tester);
      expect(
        isTapeRevealed(listTapesOnPage(harness.bloc.state.page!).single),
        isFalse,
      );
      expect(find.text('Показать все'), findsOneWidget);
    });
  });

  group('ReadingModeView tape support', () {
    testWidgets('shows TapeAllTogglePill and toggles tapes on tap', (
      tester,
    ) async {
      final tape = createTapeElement(
        start: const Offset(20, 40),
        end: const Offset(160, 40),
      );
      final harness = await _EditorHarness.create(
        tester: tester,
        initialElements: [
          MarkdownElement(
            id: 'md-1',
            position: const Point(30, 40),
            text: 'E = mc^2',
          ),
          tape,
        ],
      );
      addTearDown(() => harness.dispose(tester));

      await tester.pumpWidget(
        harness.wrap(
          ReadingModeView.fromPage(
            title: 'Physics',
            page: harness.bloc.state.page!,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('tape-all-toggle-pill')), findsOneWidget);
      expect(find.text('Показать все'), findsOneWidget);
      expect(find.byKey(Key('reading-mode-tape-${tape.id}')), findsOneWidget);

      // Tap the tape strip -> reveals it in DocumentBloc.
      await tester.tap(find.byKey(Key('reading-mode-tape-${tape.id}')));
      await _settleBloc(tester);
      expect(
        isTapeRevealed(listTapesOnPage(harness.bloc.state.page!).single),
        isTrue,
      );
      expect(find.text('Скрыть все'), findsOneWidget);

      // Tap «Скрыть все» -> hides all tapes.
      await tester.tap(find.byKey(const Key('tape-all-toggle-pill')));
      await _settleBloc(tester);
      expect(
        isTapeRevealed(listTapesOnPage(harness.bloc.state.page!).single),
        isFalse,
      );
    });
  });

  group('Stroke-to-Audio tagging in PenHandler', () {
    setUp(() {
      AudioSessionController.instance.resetForTest();
      AudioSessionController.instance.debugDisableTicker = true;
    });

    tearDown(() {
      AudioSessionController.instance.resetForTest();
    });

    testWidgets(
      'attaches extra["audio"] only while AudioSessionController is recording',
      (tester) async {
        final harness = await _EditorHarness.create(tester: tester);
        addTearDown(() => harness.dispose(tester));

        late BuildContext capturedContext;
        await tester.pumpWidget(
          harness.wrap(
            Builder(
              builder: (context) {
                capturedContext = context;
                return const SizedBox.expand();
              },
            ),
          ),
        );
        await tester.pump();

        final penHandler =
            harness.editorController.toolCubit.state.handler as PenHandler;
        final eventContext = EventContext(
          capturedContext,
          const Size(800, 600),
          false,
          false,
          false,
        );

        // 1) Draw while NOT recording -> no audio tag.
        await tester.runAsync(() async {
          penHandler.onPointerDown(
            const PointerDownEvent(
              pointer: 1,
              position: Offset(40, 40),
              kind: PointerDeviceKind.stylus,
            ),
            eventContext,
          );
          penHandler.onPointerMove(
            const PointerMoveEvent(
              pointer: 1,
              position: Offset(90, 40),
              kind: PointerDeviceKind.stylus,
            ),
            eventContext,
          );
          await penHandler.onPointerUp(
            const PointerUpEvent(
              pointer: 1,
              position: Offset(120, 40),
              kind: PointerDeviceKind.stylus,
            ),
            eventContext,
          );
        });
        await _settleBloc(tester);

        final firstStroke = harness.bloc.state.page!.content
            .whereType<PenElement>()
            .single;
        expect(firstStroke.extra.containsKey('audio'), isFalse);

        // 2) Start recording via mocked native channel -> stroke gets audio tag!
        AudioSessionController.instance.debugMethodCallHandler = (
          method,
          args,
        ) async => true;
        await tester.runAsync(() async {
          final recId = await AudioSessionController.instance.startRecording(
            recordingId: 'lec_test_1',
          );
          expect(recId, 'lec_test_1');
        });

        await tester.runAsync(() async {
          penHandler.onPointerDown(
            const PointerDownEvent(
              pointer: 2,
              position: Offset(40, 120),
              kind: PointerDeviceKind.stylus,
            ),
            eventContext,
          );
          penHandler.onPointerMove(
            const PointerMoveEvent(
              pointer: 2,
              position: Offset(100, 120),
              kind: PointerDeviceKind.stylus,
            ),
            eventContext,
          );
          await penHandler.onPointerUp(
            const PointerUpEvent(
              pointer: 2,
              position: Offset(160, 120),
              kind: PointerDeviceKind.stylus,
            ),
            eventContext,
          );
        });
        await _settleBloc(tester);

        final tagged = harness.bloc.state.page!.content
            .whereType<PenElement>()
            .last;
        expect(tagged.extra['audio'], isA<Map>());
        expect((tagged.extra['audio'] as Map)['recId'], 'lec_test_1');
        expect((tagged.extra['audio'] as Map)['ms'], isA<int>());

        final foundTag = findAudioTagAt(
          harness.bloc.state,
          const Offset(100, 120),
        );
        expect(foundTag, isNotNull);
        expect(foundTag!['recId'], 'lec_test_1');
      },
    );
  });

  group('ZoomboxController, FocusFrameOverlay & DockedPanel', () {
    test('manual navigation steps strictly without any auto-advance', () {
      final controller = ZoomboxController(
        isOpen: true,
        zoomFactor: 2.0,
        focusWorldRect: const Rect.fromLTWH(100, 50, 200, 100),
      );
      addTearDown(controller.dispose);

      // Move right by 70% of 200 = +140 -> left = 240.
      controller.moveRight();
      expect(controller.focusWorldRect.left, closeTo(240, 0.01));
      expect(controller.focusWorldRect.top, closeTo(50, 0.01));

      // Move right again -> left = 380.
      controller.moveRight();
      expect(controller.focusWorldRect.left, closeTo(380, 0.01));

      // Move left by 70% -> left = 240.
      controller.moveLeft();
      expect(controller.focusWorldRect.left, closeTo(240, 0.01));

      // New line resets X to lineStartX (100) and moves Y down by 85% of 100 = +85 -> top = 135.
      controller.newLine();
      expect(controller.focusWorldRect.left, closeTo(100, 0.01));
      expect(controller.focusWorldRect.top, closeTo(135, 0.01));

      // Set zoom to 3.0 shrinks world box inversely around center.
      final centerBefore = controller.focusWorldRect.center;
      controller.setZoom(3.0);
      expect(controller.zoomFactor, 3.0);
      expect(
        controller.focusWorldRect.center.dx,
        closeTo(centerBefore.dx, 0.01),
      );
      expect(
        controller.focusWorldRect.center.dy,
        closeTo(centerBefore.dy, 0.01),
      );
      expect(controller.focusWorldRect.width, lessThan(200));
    });

    testWidgets(
      'focus frame drag moves focusWorldRect and drawing in Zoombox writes exact world stroke',
      (tester) async {
        final harness = await _EditorHarness.create(tester: tester);
        addTearDown(() => harness.dispose(tester));

        final controller = ZoomboxController(
          isOpen: true,
          zoomFactor: 2.5,
          focusWorldRect: const Rect.fromLTWH(50, 40, 200, 100),
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          harness.wrap(
            Column(
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: ZoomboxFocusFrameOverlay(controller: controller),
                      ),
                    ],
                  ),
                ),
                ZoomboxDockedPanel(controller: controller, height: 240),
              ],
            ),
          ),
        );
        await tester.pump();

        // Drag the focus frame by (+30, +20) at scale 1.0 -> focusWorldRect shifts by (+30, +20).
        final frameCenter = tester.getCenter(
          find.byKey(const Key('zoombox-focus-frame')),
        );
        await tester.dragFrom(frameCenter, const Offset(30, 20));
        await tester.pump();
        expect(controller.focusWorldRect.left, closeTo(80, 1.0));
        expect(controller.focusWorldRect.top, closeTo(60, 1.0));

        // Record exact rect before drawing to prove ZERO auto-advance after stroke.
        final rectBeforeStroke = controller.focusWorldRect;

        // Draw a stroke across the Zoombox canvas!
        final canvasFinder = find.byKey(const Key('zoombox-canvas'));
        final canvasRect = tester.getRect(canvasFinder);
        final zoomTransform = computeZoomboxTransform(
          controller.focusWorldRect,
          canvasRect.size,
        );
        final localStart = Offset(
          canvasRect.width * 0.25,
          canvasRect.height * 0.5,
        );
        final localEnd = Offset(
          canvasRect.width * 0.75,
          canvasRect.height * 0.5,
        );
        final expectedWorldStart = zoomTransform.localToGlobal(localStart);
        final expectedWorldEnd = zoomTransform.localToGlobal(localEnd);

        final strokeGesture = await tester.startGesture(
          canvasRect.topLeft + localStart,
          kind: PointerDeviceKind.stylus,
        );
        await strokeGesture.moveTo(canvasRect.topLeft + localEnd);
        await tester.pump();
        await strokeGesture.up();
        await _settleBloc(tester);

        // Verify stroke landed on the real DocumentBloc at exact world coordinates.
        final strokes = harness.bloc.state.page!.content
            .whereType<PenElement>()
            .toList();
        expect(strokes, hasLength(1));
        expect(
          strokes.single.points.first.x,
          closeTo(expectedWorldStart.dx, 2.0),
        );
        expect(
          strokes.single.points.first.y,
          closeTo(expectedWorldStart.dy, 2.0),
        );
        expect(strokes.single.points.last.x, closeTo(expectedWorldEnd.dx, 2.0));
        expect(strokes.single.points.last.y, closeTo(expectedWorldEnd.dy, 2.0));

        // Verify ZERO auto-advance happened after finishing the stroke!
        await tester.pump(const Duration(seconds: 2));
        expect(controller.focusWorldRect, rectBeforeStroke);

        // Verify micro-bar controls work: →, ←, ↵, 3x, Close.
        await tester.tap(find.byKey(const Key('zoombox-move-right')));
        await tester.pump();
        expect(
          controller.focusWorldRect.left,
          greaterThan(rectBeforeStroke.left),
        );

        await tester.tap(find.byKey(const Key('zoombox-move-left')));
        await tester.pump();
        expect(
          controller.focusWorldRect.left,
          closeTo(rectBeforeStroke.left, 0.01),
        );

        await tester.tap(find.byKey(const Key('zoombox-new-line')));
        await tester.pump();
        expect(
          controller.focusWorldRect.top,
          greaterThan(rectBeforeStroke.top),
        );

        await tester.tap(find.byKey(const Key('zoombox-zoom-3x')));
        await tester.pump();
        expect(controller.zoomFactor, 3.0);

        await tester.tap(find.byKey(const Key('zoombox-close')));
        await tester.pump();
        expect(controller.isOpen, isFalse);
        expect(find.byKey(const Key('zoombox-docked-panel')), findsNothing);
      },
    );

    testWidgets(
      'drawing with active Eraser in Zoombox erases stroke on DocumentBloc',
      (tester) async {
        final existingStroke = PenElement(
          id: 'stroke-to-erase',
          points: const [
            PathPoint(90, 90, 1.0),
            PathPoint(150, 90, 1.0),
            PathPoint(210, 90, 1.0),
          ],
        );
        final harness = await _EditorHarness.create(
          tester: tester,
          initialElements: [existingStroke],
        );
        addTearDown(() => harness.dispose(tester));

        await tester.runAsync(() async {
          await harness.editorController.toolCubit.changeTool(
            harness.editorController,
            harness.bloc,
            index: 1,
            handler: EraserHandler(harness.eraserTool),
          );
        });

        final controller = ZoomboxController(
          isOpen: true,
          zoomFactor: 2.0,
          focusWorldRect: const Rect.fromLTWH(50, 40, 200, 100),
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          harness.wrap(ZoomboxDockedPanel(controller: controller, height: 240)),
        );
        await tester.pump();

        final canvasRect = tester.getRect(
          find.byKey(const Key('zoombox-canvas')),
        );
        final zoomTransform = computeZoomboxTransform(
          controller.focusWorldRect,
          canvasRect.size,
        );
        final hitLocal = zoomTransform.globalToLocal(const Offset(150, 90));

        final eraseGesture = await tester.startGesture(
          canvasRect.topLeft + hitLocal,
          kind: PointerDeviceKind.stylus,
        );
        await eraseGesture.moveBy(const Offset(8, 0));
        await tester.pump();
        await eraseGesture.up();
        await _settleBloc(tester);

        expect(
          harness.bloc.state.page!.content.whereType<PenElement>(),
          isEmpty,
        );
      },
    );
  });
}
