import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/dialogs/packs/bundled.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/models/viewport.dart';
import 'package:butterfly/renderers/renderer.dart';
import 'package:butterfly/services/asset.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/edit.dart';
import 'package:butterfly/views/main.dart';
import 'package:butterfly/views/toolbar/components.dart';
import 'package:butterfly/views/toolbar/quick_labels_bar.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockContext extends Mock implements EventContext {}

class _MockController extends Mock implements EditorController {}

class _MockBloc extends Mock implements DocumentBloc {}

class _MockState extends Mock implements DocumentLoadSuccess {}

class _MockSettingsCubit extends Mock implements SettingsCubit {}

class _MockWindowCubit extends Mock implements WindowCubit {}

class _MockFileSystem extends Mock implements ButterflyFileSystem {}

class _MockPackFileSystem extends Mock implements PackFileSystem {}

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
  _MockContext context,
  _MockController controller,
  _MockBloc bloc,
  _MockState state,
  TransformCubit transform,
  AssetService assets,
  NoteData document,
  DocumentPage page,
  List<DocumentEvent> events,
})
_createStampHarness({
  required StampHandler handler,
  Offset translation = Offset.zero,
  double scale = 1,
  bool inBounds = true,
  String collection = '',
}) {
  final context = _MockContext();
  final controller = _MockController();
  final bloc = _MockBloc();
  final state = _MockState();
  final transform = TransformCubit(1)..teleport(translation, scale, 0);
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
  when(() => state.currentCollection).thenReturn(collection);
  when(() => context.getCameraTransform()).thenReturn(transform.state);
  when(() => context.getToolState())
      .thenReturn(ToolRuntimeState(handler: handler));
  when(() => context.viewportSize).thenReturn(const Size(800, 600));
  when(() => context.getDocumentBloc()).thenReturn(bloc);
  when(() => bloc.isInBounds(any())).thenReturn(inBounds);
  when(() => bloc.add(any())).thenAnswer((invocation) {
    events.add(invocation.positionalArguments.first as DocumentEvent);
  });
  when(() => context.isShiftPressed).thenReturn(false);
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
    registerFallbackValue(const ToolsChanged([]));
    registerFallbackValue(_MockBloc());
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StampSnapController.instance.resetForTest(enabled: true);
    PendingQuickLabelController.instance.resetForTest();
    PinnedStampsStore.resetForTest();
  });

  tearDown(() {
    StampSnapController.instance.resetForTest(enabled: true);
    PendingQuickLabelController.instance.resetForTest();
    PinnedStampsStore.resetForTest();
    clearBundledPackCache();
  });

  group('Floating stamps selection & real DocumentBloc wiring', () {
    late _MockSettingsCubit settingsCubit;
    late _MockWindowCubit windowCubit;
    late _MockFileSystem fileSystem;
    late _MockPackFileSystem packFileSystem;

    setUp(() {
      settingsCubit = _MockSettingsCubit();
      windowCubit = _MockWindowCubit();
      fileSystem = _MockFileSystem();
      packFileSystem = _MockPackFileSystem();

      when(() => settingsCubit.state)
          .thenReturn(const ButterflySettings(autosave: false));
      when(() => settingsCubit.stream).thenAnswer((_) => const Stream.empty());
      when(() => fileSystem.settingsCubit).thenReturn(settingsCubit);
      when(() => fileSystem.buildPackSystem()).thenReturn(packFileSystem);
      when(() => packFileSystem.getFiles()).thenAnswer((_) async => []);
      when(() => windowCubit.state).thenReturn(WindowState(fullScreen: false));
      when(() => windowCubit.stream).thenAnswer((_) => const Stream.empty());
    });

    test('switching from Pen to Stamp B via applyFloatingStampSelection installs Stamp B immediately (no race with async ToolsChanged)', () async {
      final stampA = _svgStamp('stamp-a', width: 64, height: 64);
      final stampB = _svgStamp('stamp-b', width: 120, height: 120);
      var doc = DocumentDefaults.createDocument(name: 'Chem');
      final existingInfo = doc.getInfo()!;
      final existingTools = existingInfo.tools;
      final stampIdx = existingTools.indexWhere((t) => t is StampTool);
      final updatedTools = List<Tool>.from(existingTools);
      updatedTools[stampIdx] = (updatedTools[stampIdx] as StampTool).copyWith(
        component: stampA,
      );
      doc = doc.setInfo(existingInfo.copyWith(tools: updatedTools));

      final transform = TransformCubit(1.0);
      final controller = EditorController(
        settingsCubit,
        transform,
        const CameraViewport.unbaked(viewportSize: Size(800, 600)),
      );
      final bloc = DocumentBloc(
        fileSystem,
        controller,
        windowCubit,
        doc,
        const AssetLocation(path: '', remote: ''),
      );
      addTearDown(() async {
        controller.rendererCubit.cancelDelayedBake();
        await bloc.close();
        await controller.close();
        await transform.close();
      });

      await controller.init(bloc);
      expect(controller.toolCubit.state.handler, isA<PenHandler>());

      // Arm a quick label and simulate tape mode active before tapping Stamp B.
      PendingQuickLabelController.instance.setTapToPlaceMode(true);
      PendingQuickLabelController.instance.arm('α');
      var tapeExited = false;

      final existingStamp =
          (bloc.state as DocumentLoadSuccess).info.tools[stampIdx] as StampTool;
      await applyFloatingStampSelection(
        bloc: bloc,
        cubit: controller,
        updated: existingStamp.copyWith(component: stampB),
        onExitTapeMode: () => tapeExited = true,
      );

      expect(tapeExited, isTrue);
      expect(PendingQuickLabelController.instance.hasPendingLabel, isFalse);
      expect(controller.toolCubit.state.index, stampIdx);
      expect(controller.toolCubit.state.handler, isA<StampHandler>());
      final activeStamp =
          (controller.toolCubit.state.handler as StampHandler).data;
      expect(activeStamp.component?.name, 'stamp-b');

      // After bloc processes ToolsChanged, the document tool and handler remain on stamp-b.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final docStamp =
          (bloc.state as DocumentLoadSuccess).info.tools[stampIdx] as StampTool;
      expect(docStamp.component?.name, 'stamp-b');
      expect(
        (controller.toolCubit.state.handler as StampHandler)
            .data
            .component
            ?.name,
        'stamp-b',
      );
    });

    test('applyFloatingStampSelection creates and activates StampTool when document has no StampTool yet', () async {
      final stamp = _svgStamp('ring-benzene', width: 120, height: 120);
      var doc = DocumentDefaults.createDocument(name: 'NoStamp');
      final existingInfo = doc.getInfo()!;
      final toolsWithoutStamp = existingInfo.tools
          .where((t) => t is! StampTool)
          .toList();
      doc = doc.setInfo(existingInfo.copyWith(tools: toolsWithoutStamp));

      final transform = TransformCubit(1.0);
      final controller = EditorController(
        settingsCubit,
        transform,
        const CameraViewport.unbaked(viewportSize: Size(800, 600)),
      );
      final bloc = DocumentBloc(
        fileSystem,
        controller,
        windowCubit,
        doc,
        const AssetLocation(path: '', remote: ''),
      );
      addTearDown(() async {
        controller.rendererCubit.cancelDelayedBake();
        await bloc.close();
        await controller.close();
        await transform.close();
      });

      await controller.init(bloc);
      expect(controller.toolCubit.state.handler, isA<PenHandler>());

      await applyFloatingStampSelection(
        bloc: bloc,
        cubit: controller,
        updated: StampTool(component: stamp),
      );

      expect(controller.toolCubit.state.handler, isA<StampHandler>());
      expect(
        (controller.toolCubit.state.handler as StampHandler)
            .data
            .component
            ?.name,
        'ring-benzene',
      );
      expect(controller.toolCubit.state.index, toolsWithoutStamp.length);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      final toolsAfter = (bloc.state as DocumentLoadSuccess).info.tools;
      expect(toolsAfter.last, isA<StampTool>());
      expect((toolsAfter.last as StampTool).component?.name, 'ring-benzene');
    });

    test('applyFloatingStampSelection clears temporaryHandler even when index is already StampTool', () async {
      final stamp = _svgStamp('cube-isometric', width: 200, height: 200);
      final doc = DocumentDefaults.createDocument(name: 'TempHandler');
      final stampIdx = doc.getInfo()!.tools.indexWhere((t) => t is StampTool);

      final transform = TransformCubit(1.0);
      final controller = EditorController(
        settingsCubit,
        transform,
        const CameraViewport.unbaked(viewportSize: Size(800, 600)),
      );
      final bloc = DocumentBloc(
        fileSystem,
        controller,
        windowCubit,
        doc,
        const AssetLocation(path: '', remote: ''),
      );
      addTearDown(() async {
        controller.rendererCubit.cancelDelayedBake();
        await bloc.close();
        await controller.close();
        await transform.close();
      });

      await controller.init(bloc);
      await controller.toolCubit.changeTool(controller, bloc, index: stampIdx);
      controller.toolCubit.changeTemporaryHandlerMove(controller.rendererCubit);
      expect(controller.toolCubit.state.temporaryHandler, isA<HandHandler>());

      await applyFloatingStampSelection(
        bloc: bloc,
        cubit: controller,
        updated: StampTool(component: stamp),
      );

      expect(controller.toolCubit.state.temporaryHandler, isNull);
      expect(controller.toolCubit.getHandler(), isA<StampHandler>());
      expect(
        (controller.toolCubit.getHandler() as StampHandler)
            .data
            .component
            ?.name,
        'cube-isometric',
      );
    });
  });

  group('StampHandler placement, jitter, hover, rotation & collection', () {
    test('tiny stylus tap jitter (< 16 logical px) places full-size centered stamp instead of microscopic dot', () async {
      StampSnapController.instance.resetForTest(enabled: true);
      final stamp = _svgStamp('ring-benzene', width: 120, height: 120);
      final handler = StampHandler(StampTool(component: stamp));
      final h = _createStampHarness(handler: handler);
      addTearDown(() {
        handler.dispose(h.bloc);
        h.assets.dispose();
        h.transform.close();
      });

      await handler.preparePaste(h.context);
      handler.onPointerDown(
        const PointerDownEvent(
          pointer: 1,
          kind: .stylus,
          position: Offset(200, 200),
        ),
        h.context,
      );
      handler.onScaleStart(
        ScaleStartDetails(localFocalPoint: const Offset(206, 204)),
        h.context,
      );
      handler.onScaleUpdate(
        ScaleUpdateDetails(localFocalPoint: const Offset(210, 206)),
        h.context,
      );
      await handler.onScaleEnd(ScaleEndDetails(), h.context);

      expect(h.events, hasLength(1));
      final placed =
          (h.events.single as ElementsCreated).elements.single as SvgElement;
      // Full native 120x120 size, NOT 10x10!
      expect(placed.width, closeTo(120, 0.01));
      expect(placed.height, closeTo(120, 0.01));
      final placedCenter = Offset(
        placed.position.x + placed.width / 2,
        placed.position.y + placed.height / 2,
      );
      // Snapped to 8px near (205, 205) -> (208, 208).
      expect(placedCenter.dx % 8, closeTo(0, 0.001));
      expect(placedCenter.dy % 8, closeTo(0, 0.001));
      expect((placedCenter - const Offset(205, 205)).distance, lessThan(8));
    });

    test('hover preview does not overwrite lastPlacedStampCenter and onPointerExit clears hover ghost', () async {
      StampSnapController.instance.resetForTest(enabled: false);
      StampSnapController.instance.lastPlacedStampCenter = const Offset(
        100,
        100,
      );
      final stamp = _svgStamp('flask', width: 80, height: 60);
      final handler = StampHandler(StampTool(component: stamp));
      final h = _createStampHarness(handler: handler);
      addTearDown(() {
        handler.dispose(h.bloc);
        h.assets.dispose();
        h.transform.close();
      });

      await handler.preparePaste(h.context);
      handler.onPointerHover(
        const PointerHoverEvent(position: Offset(420, 310)),
        h.context,
      );

      final hoverForegrounds = handler.createForegrounds(
        h.controller,
        h.document,
        h.page,
        DocumentInfo(),
      );
      expect(hoverForegrounds, hasLength(1));
      // Hovering must NOT mutate lastPlacedStampCenter!
      expect(
        StampSnapController.instance.lastPlacedStampCenter,
        const Offset(100, 100),
      );

      // Exiting the canvas clears the hover ghost completely.
      handler.onPointerExit(
        const PointerExitEvent(position: Offset(420, 310)),
        h.context,
      );
      final afterExit = handler.createForegrounds(
        h.controller,
        h.document,
        h.page,
        DocumentInfo(),
      );
      expect(afterExit, isEmpty);
    });

    test(
      'onScaleEnd resets drag rotation and clears armed pending quick label',
      () async {
        StampSnapController.instance.resetForTest(enabled: true);
        final stamp = _svgStamp('bond-single-00', width: 80, height: 24);
        final handler = StampHandler(StampTool(component: stamp));
        final h = _createStampHarness(handler: handler);
        addTearDown(() {
          handler.dispose(h.bloc);
          h.assets.dispose();
          h.transform.close();
        });

        await handler.preparePaste(h.context);
        handler.onScaleStart(
          ScaleStartDetails(localFocalPoint: const Offset(100, 100)),
          h.context,
        );
        handler.onScaleUpdate(
          ScaleUpdateDetails(
            localFocalPoint: const Offset(220, 140),
            rotation: 0.52, // ~30 deg
          ),
          h.context,
        );
        expect(handler.rotationRadians, greaterThan(0));
        await handler.onScaleEnd(ScaleEndDetails(), h.context);
        expect(handler.rotationRadians, 0.0);

        // Now arm a quick label and finish placement via slight drag (onScaleEnd).
        PendingQuickLabelController.instance.setTapToPlaceMode(true);
        PendingQuickLabelController.instance.arm('β');
        handler.onScaleStart(
          ScaleStartDetails(localFocalPoint: const Offset(150, 150)),
          h.context,
        );
        handler.onScaleUpdate(
          ScaleUpdateDetails(localFocalPoint: const Offset(154, 152)),
          h.context,
        );
        await handler.onScaleEnd(ScaleEndDetails(), h.context);

        expect(PendingQuickLabelController.instance.hasPendingLabel, isFalse);
        final placedText =
            (h.events.last as ElementsCreated).elements.single as TextElement;
        expect(placedText.area.paragraph.text, 'β');
      },
    );

    test('out-of-bounds tap preserves pending quick label; re-selecting same stamp or disposing StampHandler clears it', () async {
      final stamp = _svgStamp('ring-benzene', width: 120, height: 120);
      final handler = StampHandler(StampTool(component: stamp));
      final h = _createStampHarness(handler: handler, inBounds: false);
      addTearDown(() {
        h.assets.dispose();
        h.transform.close();
      });

      PendingQuickLabelController.instance.setTapToPlaceMode(true);
      PendingQuickLabelController.instance.arm('γ');

      // Tap outside page bounds -> nothing placed, label remains armed.
      await handler.onTapUp(
        TapUpDetails(localPosition: const Offset(10, 10), kind: .stylus),
        h.context,
      );
      expect(h.events, isEmpty);
      expect(PendingQuickLabelController.instance.label, 'γ');

      // Re-selecting the SAME stamp still clears the pending quick label!
      handler.data = StampTool(component: stamp);
      expect(PendingQuickLabelController.instance.hasPendingLabel, isFalse);

      // Disposing StampHandler (switching tools) also clears pending quick label.
      PendingQuickLabelController.instance.arm('90°');
      handler.dispose(h.bloc);
      expect(PendingQuickLabelController.instance.hasPendingLabel, isFalse);
    });

    test('placed stamp inherits active collection and produces valid hit bounds for Eraser & Select', () async {
      StampSnapController.instance.resetForTest(enabled: false);
      final stamp = _svgStamp('cube-isometric', width: 200, height: 200);
      final handler = StampHandler(StampTool(component: stamp));
      final h = _createStampHarness(handler: handler, collection: 'diagrams');
      addTearDown(() {
        handler.dispose(h.bloc);
        h.assets.dispose();
        h.transform.close();
      });

      await handler.onTapUp(
        TapUpDetails(localPosition: const Offset(300, 250), kind: .stylus),
        h.context,
      );

      final placed =
          (h.events.single as ElementsCreated).elements.single as SvgElement;
      expect(placed.collection, 'diagrams');
      expect(placed.id, isNotNull);

      final renderer = Renderer.fromInstance(placed) as SvgRenderer;
      addTearDown(renderer.dispose);
      expect(renderer.rect.center.dx, closeTo(300, 0.01));
      expect(renderer.rect.center.dy, closeTo(250, 0.01));
      expect(
        renderer.getHitCalculator().hitPolygon([
          const Offset(295, 245),
          const Offset(305, 245),
          const Offset(305, 255),
          const Offset(295, 255),
        ]),
        isTrue,
      );
    });
  });

  group('showStampPickerPopover Quick Labels & FloatingStampsPanel UX', () {
    late _MockSettingsCubit settingsCubit;
    late _MockWindowCubit windowCubit;
    late _MockFileSystem fileSystem;
    late _MockPackFileSystem packFileSystem;

    setUp(() {
      settingsCubit = _MockSettingsCubit();
      windowCubit = _MockWindowCubit();
      fileSystem = _MockFileSystem();
      packFileSystem = _MockPackFileSystem();

      when(() => settingsCubit.state)
          .thenReturn(const ButterflySettings(autosave: false));
      when(() => settingsCubit.stream).thenAnswer((_) => const Stream.empty());
      when(() => fileSystem.settingsCubit).thenReturn(settingsCubit);
      when(() => fileSystem.buildPackSystem()).thenReturn(packFileSystem);
      when(() => packFileSystem.getFiles()).thenAnswer((_) async => []);
      when(() => windowCubit.state).thenReturn(WindowState(fullScreen: false));
      when(() => windowCubit.stream).thenAnswer((_) => const Stream.empty());
    });

    testWidgets(
      'Quick Labels inside showStampPickerPopover work in both instant-insert and tap-to-place modes and close the dialog',
      (tester) async {
        final doc = DocumentDefaults.createDocument(name: 'LabelsDialog');
        final transform = TransformCubit(1.0);
        final controller = EditorController(
          settingsCubit,
          transform,
          const CameraViewport.unbaked(viewportSize: Size(800, 600)),
        );
        final bloc = DocumentBloc(
          fileSystem,
          controller,
          windowCubit,
          doc,
          const AssetLocation(path: '', remote: ''),
        );
        addTearDown(() async {
          controller.rendererCubit.cancelDelayedBake();
          await bloc.close();
          await controller.close();
          await transform.close();
        });
        await controller.init(bloc);
        await tester.runAsync(
          () => loadBundledPacks(brightness: Brightness.light),
        );

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            theme: getThemeData('Classic', false),
            localizationsDelegates: const [
              ...AppLocalizations.localizationsDelegates,
              LeapLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: MultiRepositoryProvider(
              providers: [
                RepositoryProvider<ButterflyFileSystem>.value(
                  value: fileSystem,
                ),
                RepositoryProvider<EditorController>.value(value: controller),
              ],
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<DocumentBloc>.value(value: bloc),
                  BlocProvider<SettingsCubit>.value(value: settingsCubit),
                  BlocProvider<WindowCubit>.value(value: windowCubit),
                  BlocProvider<ToolCubit>.value(value: controller.toolCubit),
                  BlocProvider<DocumentSaveCubit>.value(
                    value: controller.saveCubit,
                  ),
                ],
                child: const Scaffold(
                  body: Center(child: EditToolbar(isMobile: false)),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Open StampPickerPopover via pill, switch to Labels tab, tap 'α' (instant-insert).
        await tester.tap(find.byKey(const Key('pill-tool-stamp')));
        await tester.pumpAndSettle();
        expect(find.byType(StampPickerPopover), findsOneWidget);

        await tester.tap(find.byKey(const Key('stamp-tab-quick-labels')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('quick-label-stereometry-α')));
        await tester.pumpAndSettle();

        // Dialog closes AND DocumentBloc received the TextElement!
        expect(find.byType(StampPickerPopover), findsNothing);
        final insertedElements = (bloc.state as DocumentLoadSuccess)
            .page
            .content
            .whereType<TextElement>()
            .toList();
        expect(insertedElements, hasLength(1));
        expect(insertedElements.single.area.paragraph.text, 'α');

        // 2. Switch to Pen tool, then reopen StampPickerPopover, enable Tap-to-place, and arm '–OH'.
        await tester.tap(find.byKey(const Key('pill-tool-pen')));
        await tester.pumpAndSettle();
        expect(controller.toolCubit.state.handler, isA<PenHandler>());

        await tester.tap(find.byKey(const Key('pill-tool-stamp')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('stamp-tab-quick-labels')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('quick-labels-tap-mode-toggle')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('quick-label-chemistry-–OH')));
        await tester.pumpAndSettle();

        expect(find.byType(StampPickerPopover), findsNothing);
        expect(PendingQuickLabelController.instance.label, '–OH');
        expect(controller.toolCubit.state.handler, isA<StampHandler>());

        // 3. Switching to Pen in EditToolbar clears pending quick label.
        await tester.tap(find.byKey(const Key('pill-tool-pen')));
        await tester.pumpAndSettle();
        expect(PendingQuickLabelController.instance.hasPendingLabel, isFalse);
      },
    );

    testWidgets(
      'switching pack tabs clears search query and Android padded IconButtons do not overflow compact FloatingStampsPanel',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.runAsync(
          () => loadBundledPacks(brightness: Brightness.light),
        );

        await tester.pumpWidget(
          RepositoryProvider<ButterflyFileSystem>.value(
            value: fileSystem,
            child: MaterialApp(
              locale: const Locale('en'),
              theme: getThemeData(
                'Classic',
                false,
              ).copyWith(materialTapTargetSize: MaterialTapTargetSize.padded),
              localizationsDelegates: const [
                ...AppLocalizations.localizationsDelegates,
                LeapLocalizations.delegate,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: FloatingStampsPanel(
                  currentTool: StampTool(),
                  onSelected: (_) {},
                  onClose: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Filter Chemistry pack by 'benzene'.
        await tester.enterText(
          find.byKey(const Key('floating-stamps-search')),
          'benzene',
        );
        await tester.pumpAndSettle();
        expect(find.text('Ring Benzene'), findsOneWidget);

        // Switch to Stereometry -> search must clear automatically so Stereometry items are visible!
        final stereoTab = find.text('Stereometry');
        await tester.ensureVisible(stereoTab);
        await tester.pumpAndSettle();
        await tester.tap(stereoTab);
        await tester.pumpAndSettle();
        expect(find.text('Cube Isometric'), findsOneWidget);

        // Resize down to minWidth (170px) with Android padded tap targets -> zero overflow!
        await tester.drag(
          find.byKey(const Key('floating-stamps-resize-handle')),
          const Offset(-300, -300),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Switch to Mini-Strip (48px) -> zero overflow!
        await tester.tap(
          find.byKey(const Key('floating-stamps-ministrip-toggle')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'QuickLabelsBar anchors instant-insert label to visible canvas center when lastPlacedStampCenter is off-screen',
      (tester) async {
        StampSnapController.instance.resetForTest(enabled: false);
        // Simulate a stamp placed way down on Page 3 (off-screen).
        StampSnapController.instance.lastPlacedStampCenter = const Offset(
          300,
          3500,
        );

        final doc = DocumentDefaults.createDocument(name: 'OffscreenAnchor');
        final transform = TransformCubit(1.0)..teleport(Offset.zero, 1.0, 0.0);
        final controller = EditorController(
          settingsCubit,
          transform,
          const CameraViewport.unbaked(viewportSize: Size(800, 600)),
        );
        final bloc = DocumentBloc(
          fileSystem,
          controller,
          windowCubit,
          doc,
          const AssetLocation(path: '', remote: ''),
        );
        addTearDown(() async {
          controller.rendererCubit.cancelDelayedBake();
          await bloc.close();
          await controller.close();
          await transform.close();
        });

        TextElement? created;
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            theme: getThemeData('Classic', false),
            home: Scaffold(
              body: QuickLabelsBar(
                documentBloc: bloc,
                editorController: controller,
                onLabelCreated: (el) => created = el,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('quick-label-stereometry-A')));
        await tester.pumpAndSettle();

        expect(created, isNotNull);
        // Visible canvas center for 800x600 at origin is (400, 300), NOT (300, 3500)!
        expect(created!.position.x, closeTo(400, 0.01));
        expect(created!.position.y, closeTo(300, 0.01));
      },
    );
  });
}
