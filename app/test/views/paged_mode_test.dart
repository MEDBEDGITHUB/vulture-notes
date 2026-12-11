import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/models/viewport.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/view_painter.dart';
import 'package:butterfly/views/home/paper_settings_sheet.dart';
import 'package:butterfly/views/main.dart';
import 'package:butterfly/views/view.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

class _MockDocumentBloc extends Mock implements DocumentBloc {}

class _MockSettingsCubit extends Mock implements SettingsCubit {}

class _MockWindowCubit extends Mock implements WindowCubit {}

class _MockFileSystem extends Mock implements ButterflyFileSystem {}

void main() {
  setUpAll(() {
    registerFallbackValue(const AreasCreated([]));
  });

  group('Paged Mode — Overscroll & Index Helpers', () {
    test('computePagedBottomOverscroll measures distance pulled past last page bottom', () {
      const lastPageRect = Rect.fromLTWH(0, 0, kPagedA4Width, kPagedA4Height);
      const viewportSize = Size(1280, 800);

      // Camera at top of Page 1: bottom is at y=1123 (below viewport 800).
      const atTop = CameraTransform(1.0, Offset.zero, 1.0);
      expect(
        computePagedBottomOverscroll(
          lastPageRect: lastPageRect,
          transform: atTop,
          viewportSize: viewportSize,
        ),
        closeTo(-323.0, 0.01),
      );

      // Camera panned down to exact bottom edge (y=323): overscroll == 0.
      const atBottom = CameraTransform(1.0, Offset(0, 323), 1.0);
      expect(
        computePagedBottomOverscroll(
          lastPageRect: lastPageRect,
          transform: atBottom,
          viewportSize: viewportSize,
        ),
        closeTo(0.0, 0.01),
      );

      // Pulled 110 lp past bottom edge: overscroll == 110 > 96 threshold.
      const pulledPast = CameraTransform(1.0, Offset(0, 433), 1.0);
      expect(
        computePagedBottomOverscroll(
          lastPageRect: lastPageRect,
          transform: pulledPast,
          viewportSize: viewportSize,
        ),
        closeTo(110.0, 0.01),
      );
    });

    test('computeEffectivePullUpOverscroll requires active upward pull when zoomed out', () {
      // Normal case: started below bottom (startOverscroll <= 0).
      expect(
        computeEffectivePullUpOverscroll(
          rawOverscroll: 50,
          startOverscroll: -200,
        ),
        50.0,
      );
      expect(
        computeEffectivePullUpOverscroll(
          rawOverscroll: 100,
          startOverscroll: 0,
        ),
        100.0,
      );

      // Zoomed-out case: started already 200 lp past bottom.
      expect(
        computeEffectivePullUpOverscroll(
          rawOverscroll: 240,
          startOverscroll: 200,
        ),
        40.0,
      );
      expect(
        computeEffectivePullUpOverscroll(
          rawOverscroll: 300,
          startOverscroll: 200,
        ),
        100.0,
      );
      expect(
        computeEffectivePullUpOverscroll(
          rawOverscroll: 180,
          startOverscroll: 200,
        ),
        0.0,
      );
    });

    test('computeCurrentPagedIndex tracks visible page as camera scrolls', () {
      final page1 = PaperSettings.ensureInitialPagedAreas(const []).single;
      final page2 = PaperSettings.createNextPagedArea([page1]);
      final areas = [page1, page2];
      const viewportSize = Size(1280, 800);

      expect(
        computeCurrentPagedIndex(
          pagedAreas: areas,
          transform: const CameraTransform(1.0, Offset(0, 0), 1.0),
          viewportSize: viewportSize,
        ),
        1,
      );
      expect(
        computeCurrentPagedIndex(
          pagedAreas: areas,
          transform: const CameraTransform(1.0, Offset(0, 1171), 1.0),
          viewportSize: viewportSize,
        ),
        2,
      );
    });

    test(
      'combinedPagedBounds covers all paged areas including vertical gaps',
      () {
        expect(PaperSettings.combinedPagedBounds(const []), isNull);

        final page1 = PaperSettings.ensureInitialPagedAreas(const []).single;
        final page2 = PaperSettings.createNextPagedArea([page1]);
        final page3 = PaperSettings.createNextPagedArea([page1, page2]);

        final bounds = PaperSettings.combinedPagedBounds([page1, page2, page3]);
        expect(bounds, isNotNull);
        expect(bounds!.left, 0.0);
        expect(bounds.top, 0.0);
        expect(bounds.right, kPagedA4Width);
        expect(bounds.bottom, page3.position.y + kPagedA4Height);
      },
    );
  });

  group('Paged Mode — ViewPainter, Page Counter Pill, Pull-Up & Mode Switch', () {
    late _MockDocumentBloc bloc;
    late _MockSettingsCubit settingsCubit;
    late _MockWindowCubit windowCubit;
    late TransformCubit transformCubit;
    late EditorController controller;
    late _MockFileSystem fileSystem;
    late List<DocumentEvent> dispatchedEvents;
    late StreamController<DocumentState> stateController;
    late DocumentLoadSuccess currentState;

    DocumentPage createPagedDocumentPage({
      List<Area>? areas,
      List<DocumentLayer>? layers,
      PaperSettings settings = const PaperSettings(
        layoutMode: CanvasLayoutMode.paged,
        pattern: PaperPattern.grid,
      ),
    }) {
      return DocumentPage(
        backgrounds: [settings.toBackground()],
        areas: areas ?? PaperSettings.ensureInitialPagedAreas(const []),
        layers: layers ?? const [],
        extra: settings.applyToExtra(const {}),
      );
    }

    void emitPage(DocumentPage nextPage) {
      currentState = currentState.copyWith(page: nextPage);
      stateController.add(currentState);
    }

    setUp(() {
      bloc = _MockDocumentBloc();
      settingsCubit = _MockSettingsCubit();
      windowCubit = _MockWindowCubit();
      transformCubit = TransformCubit(1.0);
      fileSystem = _MockFileSystem();
      dispatchedEvents = [];
      stateController = StreamController<DocumentState>.broadcast();

      when(() => settingsCubit.state).thenReturn(const ButterflySettings());
      when(() => settingsCubit.stream).thenAnswer((_) => const Stream.empty());
      when(() => fileSystem.settingsCubit).thenReturn(settingsCubit);
      when(() => windowCubit.state).thenReturn(WindowState(fullScreen: false));
      when(() => windowCubit.stream).thenAnswer((_) => const Stream.empty());

      controller = EditorController(
        settingsCubit,
        transformCubit,
        const CameraViewport.unbaked(),
      );

      final doc = DocumentDefaults.createDocument(name: 'Paged Physics');
      currentState = DocumentLoadSuccess(
        doc,
        page: createPagedDocumentPage(),
        pageName: 'Page 1',
        fileSystem: fileSystem,
        windowCubit: windowCubit,
      );

      when(() => bloc.state).thenAnswer((_) => currentState);
      when(() => bloc.stream).thenAnswer((_) => stateController.stream);
      when(() => bloc.transformCubit).thenReturn(transformCubit);
      when(() => bloc.editorController).thenReturn(controller);
      when(() => bloc.isClosed).thenReturn(false);
      when(
        () => bloc.bake(
          viewportSize: any(named: 'viewportSize'),
          pixelRatio: any(named: 'pixelRatio'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => bloc.delayedBake(
          viewportSize: any(named: 'viewportSize'),
          pixelRatio: any(named: 'pixelRatio'),
          testTransform: any(named: 'testTransform'),
        ),
      ).thenAnswer((_) async {});
      when(() => bloc.add(any())).thenAnswer((invocation) {
        final event = invocation.positionalArguments.first as DocumentEvent;
        dispatchedEvents.add(event);
        if (event is AreasCreated) {
          final added = event.areas.map((e) => e.area).nonNulls.toList();
          emitPage(
            currentState.page.copyWith(
              areas: [...currentState.page.areas, ...added],
            ),
          );
        }
      });
    });

    tearDown(() async {
      await stateController.close();
      await controller.close();
      await transformCubit.close();
    });

    Widget buildPagedHarness({bool includeViewport = true}) {
      return MaterialApp(
        theme: getThemeData('Classic', false),
        localizationsDelegates: const [
          ...AppLocalizations.localizationsDelegates,
          LeapLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: MultiBlocProvider(
          providers: [
            BlocProvider<DocumentBloc>.value(value: bloc),
            BlocProvider<TransformCubit>.value(value: transformCubit),
            BlocProvider<SettingsCubit>.value(value: settingsCubit),
            BlocProvider<WindowCubit>.value(value: windowCubit),
            BlocProvider<RendererCubit>.value(value: controller.rendererCubit),
            BlocProvider<ToolCubit>.value(value: controller.toolCubit),
            BlocProvider<EditorInputCubit>.value(value: controller.inputCubit),
            BlocProvider<DocumentSaveCubit>.value(value: controller.saveCubit),
            BlocProvider<EditorViewCubit>.value(value: controller.viewCubit),
          ],
          child: RepositoryProvider<EditorController>.value(
            value: controller,
            child: Scaffold(
              body: Stack(
                fit: StackFit.expand,
                children: [
                  if (includeViewport) const MainViewViewport(),
                  const Align(
                    alignment: Alignment.bottomRight,
                    child: Padding(
                      padding: EdgeInsets.all(kSpace4),
                      child: PagedModePageCounterPill(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    testWidgets(
      'paged mode renders discrete page areas with ViewPainter and shows 1 / 1 counter pill',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // Verify ViewPainter paints discrete A4 sheet cleanly onto a real Canvas.
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        final painter = ViewPainter(
          currentState.data,
          currentState.page,
          currentState.info,
          cameraViewport: const CameraViewport.unbaked(),
          transform: const CameraTransform(1.0, Offset.zero, 1.0),
          noteColors: NoteColors.light,
        );
        painter.paint(canvas, const Size(1280, 800));
        final picture = recorder.endRecording();
        picture.dispose();

        await tester.pumpWidget(buildPagedHarness());
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('paged-page-counter-pill')),
          findsOneWidget,
        );
        expect(find.text('1 / 1'), findsOneWidget);
        expect(find.byKey(const Key('paged-add-page-button')), findsOneWidget);
      },
    );

    testWidgets(
      'tapping + appends Page 2 at exact y = 1171 with 794x1123 A4 dimensions and pans to it',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(buildPagedHarness());
        await tester.pumpAndSettle();

        expect(find.text('1 / 1'), findsOneWidget);

        await tester.tap(find.byKey(const Key('paged-add-page-button')));
        await tester.pumpAndSettle();

        final areaEvents = dispatchedEvents.whereType<AreasCreated>().toList();
        expect(areaEvents, hasLength(1));
        final addedArea = areaEvents.single.areas.single.area!;
        expect(addedArea.name, 'Page 2');
        expect(addedArea.width, kPagedA4Width);
        expect(addedArea.height, kPagedA4Height);
        expect(addedArea.position.x, 0.0);
        expect(addedArea.position.y, kPagedA4Height + kPagedVerticalGap);
        expect(addedArea.position.y, 1171.0);

        // Camera smoothly panned to Page 2 and counter updated to 2 / 2.
        expect(transformCubit.state.position.dy, closeTo(1171.0 - 72.0, 1.0));
        expect(find.text('2 / 2'), findsOneWidget);
      },
    );

    testWidgets(
      'pull-up overscroll below threshold shows hint and does NOT append page on release',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // Start right at the bottom edge of Page 1 (overscroll == 0).
        transformCubit.teleport(const Offset(0, 323), 1.0);

        await tester.pumpWidget(buildPagedHarness());
        await tester.pumpAndSettle();

        // 1-finger touch drag upward by 60 lp (< 96 lp threshold).
        final gesture = await tester.startGesture(
          const Offset(640, 500),
          kind: PointerDeviceKind.touch,
        );
        await tester.pump();
        await gesture.moveBy(const Offset(0, -30));
        await tester.pump();
        await gesture.moveBy(const Offset(0, -30));
        await tester.pump();

        expect(
          find.byKey(const Key('paged-pull-up-indicator')),
          findsOneWidget,
        );
        expect(
          find.text('Потяните вверх, чтобы добавить страницу'),
          findsOneWidget,
        );

        await gesture.up();
        await tester.pumpAndSettle();

        expect(dispatchedEvents.whereType<AreasCreated>(), isEmpty);
        expect(currentState.page.areas, hasLength(1));
        expect(find.byKey(const Key('paged-pull-up-indicator')), findsNothing);
      },
    );

    testWidgets(
      'pull-up overscroll past 96 lp shows release prompt and auto-appends Page 2 on release',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // Start right at the bottom edge of Page 1 (overscroll == 0).
        transformCubit.teleport(const Offset(0, 323), 1.0);

        await tester.pumpWidget(buildPagedHarness());
        await tester.pumpAndSettle();

        // 1-finger touch drag upward by 130 lp (> 96 lp threshold).
        final gesture = await tester.startGesture(
          const Offset(640, 600),
          kind: PointerDeviceKind.touch,
        );
        await tester.pump();
        await gesture.moveBy(const Offset(0, -50));
        await tester.pump();
        await gesture.moveBy(const Offset(0, -80));
        await tester.pump();

        expect(
          find.byKey(const Key('paged-pull-up-indicator')),
          findsOneWidget,
        );
        expect(find.text('Отпустите для новой страницы'), findsOneWidget);

        await gesture.up();
        await tester.pumpAndSettle();

        final areaEvents = dispatchedEvents.whereType<AreasCreated>().toList();
        expect(areaEvents, hasLength(1));
        final addedArea = areaEvents.single.areas.single.area!;
        expect(addedArea.name, 'Page 2');
        expect(addedArea.width, kPagedA4Width);
        expect(addedArea.height, kPagedA4Height);
        expect(addedArea.position.y, 1171.0);
        expect(currentState.page.areas, hasLength(2));
        expect(find.text('2 / 2'), findsOneWidget);
      },
    );

    testWidgets(
      'switching Paged <-> Infinite preserves existing page elements and toggles counter pill',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final stroke = PadElement.pen(
          points: [const PathPoint(100, 120, 4), const PathPoint(200, 180, 4)],
          property: PenProperty(),
        );
        final layer = DocumentLayer(id: 'layer-1', content: [stroke]);
        emitPage(createPagedDocumentPage(layers: [layer]));

        await tester.pumpWidget(buildPagedHarness());
        await tester.pumpAndSettle();

        // Paged mode shows the floating counter pill and keeps the stroke.
        expect(
          find.byKey(const Key('paged-page-counter-pill')),
          findsOneWidget,
        );
        expect(currentState.page.layers.single.content, hasLength(1));

        // Switch to Infinite mode: counter pill hides, stroke & layers preserved.
        const infiniteSettings = PaperSettings(
          layoutMode: CanvasLayoutMode.infinite,
          pattern: PaperPattern.grid,
        );
        emitPage(
          currentState.page.copyWith(
            backgrounds: [infiniteSettings.toBackground()],
            extra: infiniteSettings.applyToExtra(currentState.page.extra),
          ),
        );
        await tester.pumpAndSettle();

        expect(PaperSettings.isPagedMode(currentState.page), isFalse);
        expect(find.byKey(const Key('paged-page-counter-pill')), findsNothing);
        expect(currentState.page.layers.single.content, hasLength(1));
        expect(currentState.page.layers.single.content.single, stroke);

        // Switch back to Paged mode: counter pill reappears, stroke preserved.
        const pagedSettings = PaperSettings(
          layoutMode: CanvasLayoutMode.paged,
          pattern: PaperPattern.grid,
        );
        emitPage(
          currentState.page.copyWith(
            backgrounds: [pagedSettings.toBackground()],
            areas: PaperSettings.ensureInitialPagedAreas(
              currentState.page.areas,
            ),
            extra: pagedSettings.applyToExtra(currentState.page.extra),
          ),
        );
        await tester.pumpAndSettle();

        expect(PaperSettings.isPagedMode(currentState.page), isTrue);
        expect(
          find.byKey(const Key('paged-page-counter-pill')),
          findsOneWidget,
        );
        expect(currentState.page.layers.single.content, hasLength(1));
        expect(currentState.page.layers.single.content.single, stroke);
        expect(
          currentState.page.areas.first.position,
          const math.Point<double>(0, 0),
        );
      },
    );

    test('DocumentBloc.isInBounds allows Page 1, Page 2, Page 3 and rejects gaps and desk', () async {
      final page1 = PaperSettings.ensureInitialPagedAreas(const []).single;
      final page2 = PaperSettings.createNextPagedArea([page1]);
      final page3 = PaperSettings.createNextPagedArea([page1, page2]);
      final pagedPage = createPagedDocumentPage(areas: [page1, page2, page3]);
      final doc = DocumentDefaults.createDocument(name: 'Multi Page');
      final realTransform = TransformCubit(1.0);
      final realController = EditorController(
        settingsCubit,
        realTransform,
        const CameraViewport.unbaked(),
      );
      final realBloc = DocumentBloc(
        fileSystem,
        realController,
        windowCubit,
        doc,
        AssetLocation.local(''),
        null,
        pagedPage,
        'Page 1',
      );
      addTearDown(() async {
        await realBloc.close();
        await realController.close();
        await realTransform.close();
      });

      // Inside Page 1, Page 2, and Page 3.
      expect(realBloc.isInBounds(const Offset(100, 100)), isTrue);
      expect(realBloc.isInBounds(Offset(400, page2.position.y + 200)), isTrue);
      expect(realBloc.isInBounds(Offset(400, page3.position.y + 500)), isTrue);

      // In the vertical 48px gap between Page 1 and Page 2, and between Page 2 and Page 3.
      expect(
        realBloc.isInBounds(const Offset(400, kPagedA4Height + 24)),
        isFalse,
      );
      expect(
        realBloc.isInBounds(
          Offset(400, page2.position.y + kPagedA4Height + 24),
        ),
        isFalse,
      );

      // On the desk outside horizontal page bounds and below Page 3.
      expect(realBloc.isInBounds(const Offset(-20, 200)), isFalse);
      expect(
        realBloc.isInBounds(const Offset(kPagedA4Width + 20, 200)),
        isFalse,
      );
      expect(
        realBloc.isInBounds(
          Offset(400, page3.position.y + kPagedA4Height + 100),
        ),
        isFalse,
      );
    });

    testWidgets(
      '1-finger panning across Page 1 -> Page 2 -> Page 3 stays on Page 2/3 without snapping back',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final page1 = PaperSettings.ensureInitialPagedAreas(const []).single;
        final page2 = PaperSettings.createNextPagedArea([page1]);
        final page3 = PaperSettings.createNextPagedArea([page1, page2]);
        emitPage(createPagedDocumentPage(areas: [page1, page2, page3]));

        // Start near Page 2 with Page 1 pinned as currentArea (saved doc case).
        expect(currentState.currentArea?.name, 'Page 1');
        transformCubit.teleport(Offset(0, page2.position.y), 1.0);

        await tester.pumpWidget(buildPagedHarness());
        await tester.pumpAndSettle();

        // 1-finger touch drag upward by 400 lp to pan further down toward Page 3.
        final gesture = await tester.startGesture(
          const Offset(640, 600),
          kind: PointerDeviceKind.touch,
        );
        await tester.pump();
        await gesture.moveBy(const Offset(0, -200));
        await tester.pump();
        await gesture.moveBy(const Offset(0, -200));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();

        // Camera must remain down in Page 2/3 range — never snapped back to Page 1!
        expect(transformCubit.state.position.dy, greaterThan(page2.position.y));
      },
    );

    testWidgets(
      'pinch-zoom-out near bottom does NOT trigger pull-up indicator or page creation',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // Start right at the bottom edge of Page 1 (overscroll == 0).
        transformCubit.teleport(const Offset(0, 323), 1.0);

        await tester.pumpWidget(buildPagedHarness());
        await tester.pumpAndSettle();

        // Two-finger pinch-zoom-out near the bottom of Page 1.
        final finger1 = await tester.startGesture(
          const Offset(440, 400),
          kind: PointerDeviceKind.touch,
        );
        final finger2 = await tester.startGesture(
          const Offset(840, 400),
          kind: PointerDeviceKind.touch,
        );
        await tester.pump();

        // Pinch fingers inward (scale < 1.0) while also drifting slightly up.
        await finger1.moveBy(const Offset(120, -60));
        await finger2.moveBy(const Offset(-120, -60));
        await tester.pump();
        await finger1.moveBy(const Offset(60, -60));
        await finger2.moveBy(const Offset(-60, -60));
        await tester.pump();

        expect(find.byKey(const Key('paged-pull-up-indicator')), findsNothing);

        await finger1.up();
        await finger2.up();
        await tester.pumpAndSettle();

        expect(dispatchedEvents.whereType<AreasCreated>(), isEmpty);
        expect(currentState.page.areas, hasLength(1));
      },
    );

    testWidgets(
      'pull-up on Page 2 appends exactly one Page 3 at y = maxBottom + 48',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final page1 = PaperSettings.ensureInitialPagedAreas(const []).single;
        final page2 = PaperSettings.createNextPagedArea([page1]);
        emitPage(createPagedDocumentPage(areas: [page1, page2]));

        // Position camera at exact bottom edge of Page 2:
        // page2 bottom = 1171 + 1123 = 2294; viewport height = 800 -> y = 1494.
        final page2Bottom = page2.position.y + kPagedA4Height;
        transformCubit.teleport(Offset(0, page2Bottom - 800), 1.0);

        await tester.pumpWidget(buildPagedHarness());
        await tester.pumpAndSettle();

        final gesture = await tester.startGesture(
          const Offset(640, 600),
          kind: PointerDeviceKind.touch,
        );
        await tester.pump();
        await gesture.moveBy(const Offset(0, -60));
        await tester.pump();
        await gesture.moveBy(const Offset(0, -80));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();

        final areaEvents = dispatchedEvents.whereType<AreasCreated>().toList();
        expect(areaEvents, hasLength(1));
        final addedArea = areaEvents.single.areas.single.area!;
        expect(addedArea.name, 'Page 3');
        expect(addedArea.position.y, page2Bottom + kPagedVerticalGap);
        expect(currentState.page.areas, hasLength(3));
      },
    );

    test('rapid applyPaperSettingsToDocumentBloc calls do not dispatch duplicate Page 1 AreasCreated', () {
      // Simulate an infinite page with no areas yet and a bloc whose
      // sequential AreasCreated has not updated state.page.areas yet.
      final emptyBloc = _MockDocumentBloc();
      final emptyDispatched = <DocumentEvent>[];
      final emptyPage = const DocumentPage(areas: []);
      final emptyState = DocumentLoadSuccess(
        DocumentDefaults.createDocument(name: 'Rapid Settings'),
        page: emptyPage,
        pageName: 'Page 1',
        fileSystem: fileSystem,
        windowCubit: windowCubit,
      );
      when(() => emptyBloc.state).thenReturn(emptyState);
      when(() => emptyBloc.add(any())).thenAnswer((invocation) {
        emptyDispatched.add(
          invocation.positionalArguments.first as DocumentEvent,
        );
      });

      // Simulate rapid slider & swatch updates while AreasCreated is still in flight.
      for (final cellSize in [24.0, 32.0, 40.0, 48.0, 56.0]) {
        applyPaperSettingsToDocumentBloc(
          emptyBloc,
          PaperSettings(
            layoutMode: CanvasLayoutMode.paged,
            pattern: PaperPattern.grid,
            cellSize: cellSize,
          ),
        );
      }

      final createdEvents = emptyDispatched.whereType<AreasCreated>().toList();
      expect(createdEvents, hasLength(1));
      expect(createdEvents.single.areas, hasLength(1));
      expect(createdEvents.single.areas.single.area?.name, 'Page 1');
    });
  });
}
