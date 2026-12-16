import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/models/viewport.dart';
import 'package:butterfly/renderers/renderer.dart';
import 'package:butterfly/services/asset.dart';
import 'package:butterfly/services/llm_backend.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/agent_panel/agent_panel.dart';
import 'package:butterfly/views/agent_panel/notebook_agent_source.dart';
import 'package:butterfly/views/main.dart';
import 'package:butterfly/views/sources/sources_hub.dart';
import 'package:butterfly/views/toolbar/quick_labels_bar.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:butterfly_api/butterfly_text.dart' as txt;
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

NamedItem<ButterflyComponent> _svgStamp(
  String name, {
  required double width,
  required double height,
}) {
  final svg =
      '<svg xmlns="http://www.w3.org/2000/svg" width="$width" height="$height" viewBox="0 0 $width $height">'
      '<line x1="2" y1="${height / 2}" x2="${width - 2}" y2="${height / 2}" stroke="#111827" stroke-width="2"/>'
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
_createStampHarness({required StampHandler handler}) {
  final context = _MockContext();
  final controller = _MockController();
  final bloc = _MockBloc();
  final state = _MockState();
  final transform = TransformCubit(1)..teleport(Offset.zero, 1, 0);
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

TextElement _makeTextElement(
  String? id,
  String content, {
  double x = 100,
  double y = 120,
}) {
  return TextElement(
    id: id,
    position: Point(x, y),
    area: txt.TextArea(
      paragraph: txt.TextParagraph(
        textSpans: [txt.InlineSpan.text(text: content)],
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(Offset.zero);
    registerFallbackValue(const ElementsCreated([]));
    registerFallbackValue(_MockBloc());
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StampSnapController.instance.resetForTest(enabled: true);
    PendingQuickLabelController.instance.resetForTest();
    LlmSettingsStore.instance.resetForTest();
  });

  tearDown(() {
    StampSnapController.instance.resetForTest(enabled: true);
    PendingQuickLabelController.instance.resetForTest();
    LlmSettingsStore.instance.resetForTest();
  });

  group('Quick Labels tap-to-place', () {
    testWidgets(
      'toggle chip arms pendingLabel without immediate insert, then StampHandler places TextElement at exact stylus tap point (snapped & unsnapped)',
      (tester) async {
        TextElement? immediateCreated;

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            theme: getThemeData('Classic', false),
            localizationsDelegates: const [
              ...AppLocalizations.localizationsDelegates,
              LeapLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: QuickLabelsBar(
                onLabelCreated: (el) => immediateCreated = el,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final toggle = find.byKey(const Key('quick-labels-tap-mode-toggle'));
        expect(toggle, findsOneWidget);
        expect(find.text('Tap to place'), findsOneWidget);
        expect(PendingQuickLabelController.instance.isTapToPlaceEnabled, false);

        // Enable Tap-to-place mode.
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(PendingQuickLabelController.instance.isTapToPlaceEnabled, true);

        // Tap 'α' chip -> arms pendingLabel instead of immediate insert.
        await tester.tap(find.byKey(const Key('quick-label-stereometry-α')));
        await tester.pumpAndSettle();
        expect(immediateCreated, isNull);
        expect(PendingQuickLabelController.instance.pendingLabel.value, 'α');

        // Tap canvas with StampHandler (no SVG stamp selected) with 8px snap ON.
        StampSnapController.instance.resetForTest(enabled: true);
        final handler = StampHandler(StampTool(component: null));
        final h = _createStampHarness(handler: handler);
        addTearDown(() {
          handler.dispose(h.bloc);
          h.assets.dispose();
          h.transform.close();
        });

        await handler.onTapUp(
          TapUpDetails(localPosition: const Offset(133, 219), kind: .stylus),
          h.context,
        );

        expect(h.events, hasLength(1));
        final snappedText =
            (h.events.single as ElementsCreated).elements.single as TextElement;
        expect(snappedText.area.paragraph.text, 'α');
        expect(snappedText.position.x, closeTo(136, 0.01));
        expect(snappedText.position.y, closeTo(216, 0.01));
        expect(PendingQuickLabelController.instance.pendingLabel.value, isNull);

        // Arm '–COOH' and place with 8px snap OFF -> exact unsnapped point.
        StampSnapController.instance.resetForTest(enabled: false);
        await tester.tap(find.byKey(const Key('quick-label-chemistry-–COOH')));
        await tester.pumpAndSettle();
        expect(
          PendingQuickLabelController.instance.pendingLabel.value,
          '–COOH',
        );

        await handler.onTapUp(
          TapUpDetails(localPosition: const Offset(133, 219), kind: .stylus),
          h.context,
        );

        expect(h.events, hasLength(2));
        final exactText =
            (h.events.last as ElementsCreated).elements.single as TextElement;
        expect(exactText.area.paragraph.text, '–COOH');
        expect(exactText.position.x, closeTo(133, 0.01));
        expect(exactText.position.y, closeTo(219, 0.01));
        expect(PendingQuickLabelController.instance.pendingLabel.value, isNull);
      },
    );

    testWidgets('toggle chip localizes to Russian (Тап на холст)', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: getThemeData('Classic', false),
          home: Scaffold(
            body: Builder(
              builder: (context) => Localizations.override(
                context: context,
                locale: const Locale('ru'),
                child: const QuickLabelsBar(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('quick-labels-tap-mode-toggle')),
        findsOneWidget,
      );
      expect(find.text('Тап на холст'), findsOneWidget);
    });
  });

  group('15°/30° Stamp rotation snapping', () {
    test('isChemistryBondStamp identifies chemistry bond names cleanly', () {
      expect(isChemistryBondStamp('bond-single-00'), isTrue);
      expect(isChemistryBondStamp('bond-double-30'), isTrue);
      expect(isChemistryBondStamp('Chemistry.bfly/bond-triple-00'), isTrue);
      expect(isChemistryBondStamp('bond_wedge'), isTrue);
      expect(isChemistryBondStamp('ring-benzene'), isFalse);
      expect(isChemistryBondStamp('flask'), isFalse);
      expect(isChemistryBondStamp('arrow-right'), isFalse);
      expect(isChemistryBondStamp(null), isFalse);
      expect(isChemistryBondStamp(''), isFalse);
    });

    test('dragged chemistry bond snaps rotation to 30° and non-bond snaps to 15° when snap is enabled', () async {
      StampSnapController.instance.resetForTest(enabled: true);

      // Chemistry bond stamp -> 30° snap.
      final bondHandler = StampHandler(
        StampTool(
          component: _svgStamp('bond-single-00', width: 80, height: 20),
        ),
      );
      final bondH = _createStampHarness(handler: bondHandler);
      addTearDown(() {
        bondHandler.dispose(bondH.bloc);
        bondH.assets.dispose();
        bondH.transform.close();
      });

      await bondHandler.preparePaste(bondH.context);
      bondHandler.onScaleStart(
        ScaleStartDetails(localFocalPoint: const Offset(100, 100)),
        bondH.context,
      );
      bondHandler.onScaleUpdate(
        ScaleUpdateDetails(
          localFocalPoint: const Offset(220, 130),
          rotation: 0.49, // ~28.07° -> snaps to 30°
        ),
        bondH.context,
      );
      final placedBond =
          bondHandler.getTransformed(bondH.controller).single as SvgElement;
      expect(placedBond.rotation, closeTo(30.0, 0.01));

      // Regular non-bond stamp -> 15° snap.
      final ringHandler = StampHandler(
        StampTool(component: _svgStamp('ring-benzene', width: 80, height: 80)),
      );
      final ringH = _createStampHarness(handler: ringHandler);
      addTearDown(() {
        ringHandler.dispose(ringH.bloc);
        ringH.assets.dispose();
        ringH.transform.close();
      });

      await ringHandler.preparePaste(ringH.context);
      ringHandler.onScaleStart(
        ScaleStartDetails(localFocalPoint: const Offset(100, 100)),
        ringH.context,
      );
      ringHandler.onScaleUpdate(
        ScaleUpdateDetails(
          localFocalPoint: const Offset(220, 220),
          rotation: 0.24, // ~13.75° -> snaps to 15°
        ),
        ringH.context,
      );
      final placedRing =
          ringHandler.getTransformed(ringH.controller).single as SvgElement;
      expect(placedRing.rotation, closeTo(15.0, 0.01));

      // With snap disabled -> exact unsnapped angle preserved.
      StampSnapController.instance.resetForTest(enabled: false);
      ringHandler.onScaleStart(
        ScaleStartDetails(localFocalPoint: const Offset(100, 100)),
        ringH.context,
      );
      ringHandler.onScaleUpdate(
        ScaleUpdateDetails(
          localFocalPoint: const Offset(220, 220),
          rotation: 0.24,
        ),
        ringH.context,
      );
      final unsnappedRing =
          ringHandler.getTransformed(ringH.controller).single as SvgElement;
      expect(unsnappedRing.rotation, closeTo(0.24 * 180 / pi, 0.01));
    });

    test(
      'setRotationRadians applies snapped 30°/15° angle on tap placement',
      () async {
        StampSnapController.instance.resetForTest(enabled: true);
        final handler = StampHandler(
          StampTool(
            component: _svgStamp('bond-double-00', width: 80, height: 24),
          ),
        );
        final h = _createStampHarness(handler: handler);
        addTearDown(() {
          handler.dispose(h.bloc);
          h.assets.dispose();
          h.transform.close();
        });

        handler.setRotationRadians(1.0); // ~57.3° -> snaps to 60°
        await handler.onTapUp(
          TapUpDetails(localPosition: const Offset(160, 160), kind: .stylus),
          h.context,
        );

        final placed =
            (h.events.single as ElementsCreated).elements.single as SvgElement;
        expect(placed.rotation, closeTo(60.0, 0.01));
      },
    );
  });

  group('Sources Hub jump + select', () {
    test('findMatchingSourceRenderer matches by elementId first and falls back to kind + bounds', () {
      final textEl = _makeTextElement('txt-1', 'Notes', x: 50, y: 80);
      final imgEl = ImageElement(
        id: null,
        source: 'assets/photo.png',
        position: const Point(300, 400),
        width: 200,
        height: 150,
      );
      final renderers = <Renderer<PadElement>>[
        Renderer.fromInstance(textEl),
        Renderer.fromInstance(imgEl),
      ];

      final byId = SourceItem(
        id: 'txt-1',
        elementId: 'txt-1',
        elementIndex: 0,
        kind: SourceKind.text,
        pageNumber: 1,
        pageRealName: '0.',
        pageTitle: 'Page 1',
        label: 'Notes',
        sizeLabel: '5 chars',
        bounds: const Rect.fromLTWH(50, 80, 200, 40),
      );
      expect(findMatchingSourceRenderer(renderers, byId)?.element, textEl);

      final byBounds = SourceItem(
        id: '0.:1',
        elementId: null,
        elementIndex: 1,
        kind: SourceKind.image,
        pageNumber: 1,
        pageRealName: '0.',
        pageTitle: 'Page 1',
        label: 'photo.png',
        sizeLabel: '200×150',
        bounds: const Rect.fromLTWH(300, 400, 200, 150),
      );
      expect(findMatchingSourceRenderer(renderers, byBounds)?.element, imgEl);
    });

    testWidgets(
      'selectSourceItemOnCanvas pans camera, activates temporary SelectHandler, selects matching element, and returns on clear',
      (tester) async {
        final settingsCubit = _MockSettingsCubit();
        final windowCubit = _MockWindowCubit();
        final fileSystem = _MockFileSystem();
        when(() => settingsCubit.state).thenReturn(const ButterflySettings());
        when(() => settingsCubit.stream)
            .thenAnswer((_) => const Stream.empty());
        when(() => fileSystem.settingsCubit).thenReturn(settingsCubit);
        when(() => windowCubit.state)
            .thenReturn(WindowState(fullScreen: false));
        when(() => windowCubit.stream).thenAnswer((_) => const Stream.empty());

        final targetImg = ImageElement(
          id: 'img-target',
          source: 'assets/diagram.png',
          position: const Point(600, 480),
          width: 300,
          height: 200,
        );
        final page1 = DocumentPage(
          layers: [
            DocumentLayer(
              id: 'l1',
              content: [
                _makeTextElement('txt-1', 'Intro', x: 20, y: 20),
                targetImg,
              ],
            ),
          ],
        );
        var doc = DocumentDefaults.createDocument(name: 'Chemistry');
        for (final existing in List<String>.from(doc.getPages(true))) {
          doc = doc.removePage(existing);
        }
        final (updatedDoc, page1RealName) = doc.setPage(page1, 'Page 1');
        doc = updatedDoc;

        final transformCubit = TransformCubit(1.0);
        final assetService = AssetService();
        final renderers = page1.layers
            .expand(
              (layer) => layer.content.map(
                (el) => Renderer.fromInstance(el, layer.id),
              ),
            )
            .toList();
        for (final r in renderers) {
          await r.setup(transformCubit, doc, assetService, page1);
        }

        final controller = EditorController(
          settingsCubit,
          transformCubit,
          CameraViewport.unbaked(
            viewportSize: const Size(800, 600),
            unbakedElements: renderers,
            visibleElements: renderers,
            visibleUnbakedElements: renderers,
          ),
        );
        controller.rendererCubit.enableDirectRendering();

        final bloc = DocumentBloc(
          fileSystem,
          controller,
          windowCubit,
          doc,
          const AssetLocation(path: '', remote: ''),
          assetService,
          page1,
          page1RealName,
          false,
        );
        try {
          late BuildContext testContext;
          await tester.pumpWidget(
            MaterialApp(
              theme: getThemeData('Classic', false),
              home: Scaffold(
                body: Builder(
                  builder: (context) {
                    testContext = context;
                    return const SizedBox.expand();
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final sources = extractNotebookSources(
            doc,
            currentPage: page1,
            currentPageName: page1RealName,
          );
          final targetSource = sources.firstWhere(
            (item) => item.elementId == 'img-target',
          );

          final matched = await tester.runAsync(
            () => selectSourceItemOnCanvas(
              context: testContext,
              bloc: bloc,
              editorController: controller,
              item: targetSource,
            ),
          );
          await tester.pump();

          expect(matched, isNotNull);
          expect(matched!.element.id, 'img-target');

          // Camera should center on targetImg bounds (center = 750, 580; viewport = 800x600 => pos = 350, 280).
          expect(transformCubit.state.position.dx, closeTo(350, 1.0));
          expect(transformCubit.state.position.dy, closeTo(280, 1.0));

          // Temporary SelectHandler is active with removeAfterClick and holds the matched renderer.
          final tempHandler = controller.toolCubit.state.temporaryHandler;
          expect(tempHandler, isA<SelectHandler>());
          expect(
            controller.toolCubit.state.temporaryState,
            TemporaryState.removeAfterClick,
          );
          final selectHandler = tempHandler as SelectHandler;
          expect(selectHandler.selectedElements, hasLength(1));
          expect(
            selectHandler.selectedElements.single.element.id,
            'img-target',
          );

          // Clearing selection returns to the previous tool (returnOnClear: true).
          await tester.runAsync(() async {
            selectHandler.clearSelection(bloc);
          });
          expect(controller.toolCubit.state.temporaryHandler, isNull);
        } finally {
          controller.rendererCubit.cancelDelayedBake();
          await tester.pump(const Duration(milliseconds: 200));
          await tester.runAsync(bloc.close);
        }
      },
    );

    testWidgets(
      'selectSourceItemOnCanvas switches Butterfly page and selects target element on page 2',
      (tester) async {
        final settingsCubit = _MockSettingsCubit();
        final windowCubit = _MockWindowCubit();
        final fileSystem = _MockFileSystem();
        when(() => settingsCubit.state).thenReturn(const ButterflySettings());
        when(() => settingsCubit.stream)
            .thenAnswer((_) => const Stream.empty());
        when(() => fileSystem.settingsCubit).thenReturn(settingsCubit);
        when(() => windowCubit.state)
            .thenReturn(WindowState(fullScreen: false));
        when(() => windowCubit.stream).thenAnswer((_) => const Stream.empty());

        final page1 = DocumentPage(
          layers: [
            DocumentLayer(
              id: 'l1',
              content: [_makeTextElement('p1-txt', 'Page 1 note')],
            ),
          ],
        );
        final page2Target = _makeTextElement(
          'p2-txt',
          'Benzene ring summary',
          x: 420,
          y: 360,
        );
        final page2 = DocumentPage(
          layers: [
            DocumentLayer(id: 'l2', content: [page2Target]),
          ],
        );

        var doc = DocumentDefaults.createDocument(name: 'Organic');
        for (final existing in List<String>.from(doc.getPages(true))) {
          doc = doc.removePage(existing);
        }
        final (doc1, page1Name) = doc.setPage(page1, 'Page 1');
        final (doc2, page2Name) = doc1.setPage(page2, 'Page 2');
        doc = doc2;

        final transformCubit = TransformCubit(1.0);
        final assetService = AssetService();
        final renderers = page1.layers
            .expand(
              (layer) => layer.content.map(
                (el) => Renderer.fromInstance(el, layer.id),
              ),
            )
            .toList();
        for (final r in renderers) {
          await r.setup(transformCubit, doc, assetService, page1);
        }

        late final EditorController controller;
        late final DocumentBloc bloc;
        await tester.runAsync(() async {
          controller = EditorController(
            settingsCubit,
            transformCubit,
            CameraViewport.unbaked(
              viewportSize: const Size(800, 600),
              unbakedElements: renderers,
              visibleElements: renderers,
              visibleUnbakedElements: renderers,
            ),
          );
          controller.rendererCubit.enableDirectRendering();

          bloc = DocumentBloc(
            fileSystem,
            controller,
            windowCubit,
            doc,
            const AssetLocation(path: '', remote: ''),
            assetService,
            page1,
            page1Name,
            false,
          );
        });
        try {
          late BuildContext testContext;
          await tester.pumpWidget(
            MaterialApp(
              theme: getThemeData('Classic', false),
              home: Scaffold(
                body: Builder(
                  builder: (context) {
                    testContext = context;
                    return const SizedBox.expand();
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final sources = extractNotebookSources(
            doc,
            currentPage: page1,
            currentPageName: page1Name,
          );
          final page2Item = sources.firstWhere(
            (item) => item.elementId == 'p2-txt',
          );
          expect(page2Item.pageRealName, page2Name);

          final matched = await tester.runAsync(
            () => selectSourceItemOnCanvas(
              context: testContext,
              bloc: bloc,
              editorController: controller,
              item: page2Item,
            ),
          );
          await tester.pump();

          expect((bloc.state as DocumentLoadSuccess).pageName, page2Name);
          expect(matched, isNotNull);
          expect(matched!.element.id, 'p2-txt');
          final selectHandler =
              controller.toolCubit.state.temporaryHandler as SelectHandler?;
          expect(selectHandler, isNotNull);
          expect(selectHandler!.selectedElements.single.element.id, 'p2-txt');
        } finally {
          controller.rendererCubit.cancelDelayedBake();
          await tester.pump(const Duration(milliseconds: 200));
          await tester.runAsync(bloc.close);
        }
      },
    );
  });

  group('Reader LLM backend & settings wiring', () {
    testWidgets(
      'AgentPanelHost opens LLM settings dialog and NotebookAgentSource uses live HttpAgentLlmBackend',
      (tester) async {
        final doc = DocumentDefaults.createDocument(name: 'Physics');
        final source = NotebookAgentSource(
          documentProvider: () => doc,
          llmBackend: HttpAgentLlmBackend(),
        );
        addTearDown(source.dispose);

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            theme: getThemeData('Classic', false),
            home: Scaffold(
              body: Builder(
                builder: (context) => AgentPanelHost(
                  isOpen: true,
                  source: source,
                  onCollapse: () {},
                  onAsk: (q) => unawaited(source.ask(q)),
                  onOpenSettings: () =>
                      unawaited(showLlmSettingsDialog(context)),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final settingsBtn = find.byKey(const Key('agent-panel-llm-settings'));
        expect(settingsBtn, findsOneWidget);
        await tester.tap(settingsBtn);
        await tester.pumpAndSettle();

        expect(find.byType(Dialog), findsOneWidget);
      },
    );
  });
}
