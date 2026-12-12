import 'dart:async';

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/helpers/color.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/models/viewport.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/app_bar.dart';
import 'package:butterfly/views/edit.dart';
import 'package:butterfly/views/pen_only_toggle.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockDocumentBloc extends Mock implements DocumentBloc {}

class _MockSettingsCubit extends Mock implements SettingsCubit {}

class _MockWindowCubit extends Mock implements WindowCubit {}

class _MockFileSystem extends Mock implements ButterflyFileSystem {}

void main() {
  setUpAll(() {
    registerFallbackValue(const ToolsChanged([]));
  });

  group('Notewise Editor — Top Bar & Centered Floating Pill Toolbar', () {
    late _MockDocumentBloc bloc;
    late _MockSettingsCubit settingsCubit;
    late _MockWindowCubit windowCubit;
    late TransformCubit transformCubit;
    late EditorController controller;
    late _MockFileSystem fileSystem;
    late List<DocumentEvent> dispatchedEvents;

    setUp(() {
      bloc = _MockDocumentBloc();
      settingsCubit = _MockSettingsCubit();
      windowCubit = _MockWindowCubit();
      transformCubit = TransformCubit(1.0);
      fileSystem = _MockFileSystem();
      dispatchedEvents = [];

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

      final doc = DocumentDefaults.createDocument(name: 'Organic Chemistry');
      var currentState = DocumentLoadSuccess(
        doc,
        page: DocumentPage(),
        pageName: 'Page 1',
        fileSystem: fileSystem,
        windowCubit: windowCubit,
      );
      final stateController = StreamController<DocumentState>.broadcast();
      addTearDown(stateController.close);

      when(() => bloc.state).thenAnswer((_) => currentState);
      when(() => bloc.stream).thenAnswer((_) => stateController.stream);
      when(() => bloc.canSendUndo).thenReturn(true);
      when(() => bloc.canSendRedo).thenReturn(false);
      when(() => bloc.editorController).thenReturn(controller);
      when(() => bloc.add(any())).thenAnswer((invocation) {
        final event = invocation.positionalArguments.first as DocumentEvent;
        dispatchedEvents.add(event);
        if (event is ToolsChanged) {
          final byId = {
            for (final tool in event.tools)
              if (tool.id != null) tool.id!: tool,
          };
          final nextTools = [
            for (final tool in currentState.info.tools) byId[tool.id] ?? tool,
          ];
          currentState = currentState.copyWith(
            info: currentState.info.copyWith(tools: nextTools),
          );
          stateController.add(currentState);
        } else if (event is ToolCreated) {
          final nextTools = [...currentState.info.tools, event.tool];
          currentState = currentState.copyWith(
            info: currentState.info.copyWith(tools: nextTools),
          );
          stateController.add(currentState);
        }
      });
    });

    tearDown(() async {
      await controller.close();
      await transformCubit.close();
    });

    Widget buildEditorHarness({
      ThemeMode themeMode = ThemeMode.light,
      bool readingMode = false,
      bool agentPanelOpen = false,
      VoidCallback? onToggleReadingMode,
      VoidCallback? onToggleAgentPanel,
      SettingsCubit? settingsCubitOverride,
    }) {
      final viewportKey = GlobalKey();
      final searchController = SearchController();
      addTearDown(searchController.dispose);
      final activeSettingsCubit = settingsCubitOverride ?? settingsCubit;

      return MaterialApp(
        themeMode: themeMode,
        theme: getThemeData('Classic', false),
        darkTheme: getThemeData('Classic', true),
        localizationsDelegates: const [
          ...AppLocalizations.localizationsDelegates,
          LeapLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: MultiBlocProvider(
          providers: [
            BlocProvider<DocumentBloc>.value(value: bloc),
            BlocProvider<SettingsCubit>.value(value: activeSettingsCubit),
            BlocProvider<WindowCubit>.value(value: windowCubit),
            BlocProvider<ToolCubit>.value(value: controller.toolCubit),
            BlocProvider<EditorInputCubit>.value(value: controller.inputCubit),
            BlocProvider<DocumentSaveCubit>.value(value: controller.saveCubit),
            BlocProvider<EditorViewCubit>.value(value: controller.viewCubit),
          ],
          child: RepositoryProvider<EditorController>.value(
            value: controller,
            child: Scaffold(
              appBar: PadAppBar(
                viewportKey: viewportKey,
                size: ToolbarSize.medium,
                searchController: searchController,
                direction: TextDirection.ltr,
                agentPanelOpen: agentPanelOpen,
                onToggleAgentPanel: onToggleAgentPanel ?? () {},
                readingMode: readingMode,
                onToggleReadingMode: onToggleReadingMode ?? () {},
              ),
              body: const Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: EdgeInsets.only(top: kSpace2),
                  child: EditToolbar(isMobile: false),
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets(
      'thin top bar renders Back, title, Undo, Redo, PenOnlyToggle, Agent Panel, and ... menu with Reading Mode',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var readingToggled = false;
        var agentToggled = false;

        await tester.pumpWidget(
          buildEditorHarness(
            onToggleReadingMode: () => readingToggled = true,
            onToggleAgentPanel: () => agentToggled = true,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('notewise-back-button')), findsOneWidget);
        expect(find.text('Organic Chemistry'), findsOneWidget);
        expect(find.byKey(const Key('notewise-undo-button')), findsOneWidget);
        expect(find.byKey(const Key('notewise-redo-button')), findsOneWidget);
        expect(find.byType(PenOnlyToggle), findsOneWidget);
        expect(find.byKey(const Key('agent-panel-toggle')), findsOneWidget);
        expect(find.byKey(const Key('notewise-overflow-menu')), findsOneWidget);

        // Reading mode is inside the ... overflow menu, not cluttering the top bar.
        expect(find.byKey(const Key('reading-mode-toggle')), findsNothing);

        await tester.tap(find.byKey(const Key('agent-panel-toggle')));
        await tester.pump();
        expect(agentToggled, isTrue);

        // Open ... overflow menu and tap Reading mode.
        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('notewise-overflow-menu')),
            matching: find.byType(IconButton),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('reading-mode-toggle')), findsOneWidget);
        await tester.tap(find.byKey(const Key('reading-mode-toggle')));
        await tester.pumpAndSettle();
        expect(readingToggled, isTrue);
      },
    );

    testWidgets(
      'centered floating pill shows all 7 tools, 3 color dots + palette, 3 width dots, and re-tapping active Pen toggles settings popover',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await controller.toolCubit.changeTool(
          controller,
          bloc,
          index: 0,
          allowBake: false,
        );

        await tester.pumpWidget(buildEditorHarness());
        await tester.pumpAndSettle();

        // All 7 core tools present.
        expect(find.byKey(const Key('pill-tool-pen')), findsOneWidget);
        expect(find.byKey(const Key('pill-tool-highlighter')), findsOneWidget);
        expect(find.byKey(const Key('pill-tool-eraser')), findsOneWidget);
        expect(find.byKey(const Key('pill-tool-select')), findsOneWidget);
        expect(find.byKey(const Key('pill-tool-shape')), findsOneWidget);
        expect(find.byKey(const Key('pill-tool-text')), findsOneWidget);
        expect(find.byKey(const Key('pill-tool-stamp')), findsOneWidget);

        // 3 quick color dots + palette button.
        expect(find.byKey(const Key('pill-color-dot-0')), findsOneWidget);
        expect(find.byKey(const Key('pill-color-dot-1')), findsOneWidget);
        expect(find.byKey(const Key('pill-color-dot-2')), findsOneWidget);
        expect(
          find.byKey(const Key('pill-color-palette-button')),
          findsOneWidget,
        );

        // 3 quick width dots (1.5, 3.0, 6.0).
        expect(find.byKey(const Key('pill-width-dot-0')), findsOneWidget);
        expect(find.byKey(const Key('pill-width-dot-1')), findsOneWidget);
        expect(find.byKey(const Key('pill-width-dot-2')), findsOneWidget);

        // Popover starts closed; re-tapping active Pen opens it directly beneath pill.
        expect(find.byKey(const Key('notewise-tool-popover')), findsNothing);
        await tester.tap(find.byKey(const Key('pill-tool-pen')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('notewise-tool-popover')), findsOneWidget);
        expect(
          find.byKey(const Key('popover-stroke-width-slider')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('popover-smoothing-slider')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('popover-thinning-slider')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('popover-streamline-slider')),
          findsOneWidget,
        );

        final pillRect = tester.getRect(
          find.byKey(const Key('notewise-pill-toolbar')),
        );
        final popoverRect = tester.getRect(
          find.byKey(const Key('notewise-tool-popover')),
        );
        expect(popoverRect.top, greaterThanOrEqualTo(pillRect.bottom));

        // Re-tapping active Pen again closes the popover.
        await tester.tap(find.byKey(const Key('pill-tool-pen')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('notewise-tool-popover')), findsNothing);
      },
    );

    testWidgets(
      'switching width preset and quick color dot updates active pen tool',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await controller.toolCubit.changeTool(
          controller,
          bloc,
          index: 0,
          allowBake: false,
        );

        await tester.pumpWidget(buildEditorHarness());
        await tester.pumpAndSettle();

        // Tap 6.0 width preset dot (index 2).
        await tester.tap(find.byKey(const Key('pill-width-dot-2')));
        await tester.pump();

        final widthEvents = dispatchedEvents.whereType<ToolsChanged>().toList();
        expect(widthEvents, hasLength(1));
        final updatedWidthPen = widthEvents.single.tools.single as PenTool;
        expect(updatedWidthPen.property.strokeWidth, 6.0);

        // Tap accent blue quick color dot (index 1).
        await tester.tap(find.byKey(const Key('pill-color-dot-1')));
        await tester.pump();

        final colorEvents = dispatchedEvents.whereType<ToolsChanged>().toList();
        expect(colorEvents, hasLength(2));
        final updatedColorPen = colorEvents.last.tools.single as PenTool;
        expect(
          updatedColorPen.property.paint.previewColor,
          srgbFromColor(NoteColors.light.accent),
        );
      },
    );

    testWidgets(
      'light and dark themes apply exact classic Notewise surface & border tokens',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        for (final entry in [
          (ThemeMode.light, NoteColors.light),
          (ThemeMode.dark, NoteColors.dark),
        ]) {
          await tester.pumpWidget(buildEditorHarness(themeMode: entry.$1));
          await tester.pumpAndSettle();

          final topBar = tester.widget<DecoratedBox>(
            find.byKey(const Key('notewise-top-bar')),
          );
          final topBarDeco = topBar.decoration as BoxDecoration;
          expect(topBarDeco.color, entry.$2.surface);
          expect(
            topBarDeco.border,
            Border(bottom: BorderSide(color: entry.$2.border)),
          );

          final pill = tester.widget<DecoratedBox>(
            find.byKey(const Key('edit-toolbar-surface')),
          );
          expect(pill.decoration, notewisePillDecoration(entry.$2));
        }
      },
    );

    testWidgets(
      're-tapping active Pen opens popover with width presets, sliders, and color picker',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await controller.toolCubit.changeTool(
          controller,
          bloc,
          index: 0,
          allowBake: false,
        );

        await tester.pumpWidget(buildEditorHarness());
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('pill-tool-pen')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('notewise-tool-popover')), findsOneWidget);
        expect(find.byKey(const Key('popover-width-preset-0')), findsOneWidget);
        expect(find.byKey(const Key('popover-width-preset-1')), findsOneWidget);
        expect(find.byKey(const Key('popover-width-preset-2')), findsOneWidget);
        expect(find.byKey(const Key('popover-color-dot-0')), findsOneWidget);
        expect(find.byKey(const Key('popover-color-dot-1')), findsOneWidget);
        expect(find.byKey(const Key('popover-color-dot-2')), findsOneWidget);
        expect(
          find.byKey(const Key('popover-color-palette-button')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('popover-width-preset-2')));
        await tester.pumpAndSettle();

        final widthEvents = dispatchedEvents.whereType<ToolsChanged>().toList();
        expect(widthEvents, isNotEmpty);
        expect(
          (widthEvents.last.tools.single as PenTool).property.strokeWidth,
          6.0,
        );

        await tester.tap(find.byKey(const Key('popover-color-dot-1')));
        await tester.pumpAndSettle();

        final colorEvents = dispatchedEvents.whereType<ToolsChanged>().toList();
        expect(
          (colorEvents.last.tools.single as PenTool)
              .property
              .paint
              .previewColor,
          srgbFromColor(NoteColors.light.accent),
        );
      },
    );

    testWidgets(
      're-tapping active Eraser opens settings popover and switches eraser mode',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(buildEditorHarness());
        await tester.pumpAndSettle();

        // First tap activates Eraser tool; second tap opens Eraser popover.
        await tester.tap(find.byKey(const Key('pill-tool-eraser')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('notewise-tool-popover')), findsNothing);

        await tester.tap(find.byKey(const Key('pill-tool-eraser')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('notewise-tool-popover')), findsOneWidget);
        expect(
          find.byKey(const Key('popover-eraser-mode-path')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('popover-eraser-mode-stroke')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('popover-eraser-elements-toggle')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('popover-eraser-width-slider')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('popover-eraser-mode-stroke')));
        await tester.pumpAndSettle();

        final updatedEraser =
            dispatchedEvents.whereType<ToolsChanged>().last.tools.single
                as EraserTool;
        expect(updatedEraser.mode, EraserMode.stroke);

        await tester.tap(
          find.byKey(const Key('popover-eraser-elements-toggle')),
        );
        await tester.pumpAndSettle();

        final toggledElements =
            dispatchedEvents.whereType<ToolsChanged>().last.tools.single
                as EraserTool;
        expect(toggledElements.eraseElements, isTrue);
      },
    );

    testWidgets(
      're-tapping active Shape opens settings popover with all shapes and fill/stroke toggle',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(buildEditorHarness());
        await tester.pumpAndSettle();

        // First tap activates Shape tool; second tap opens Shape popover.
        await tester.tap(find.byKey(const Key('pill-tool-shape')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('notewise-tool-popover')), findsNothing);

        await tester.tap(find.byKey(const Key('pill-tool-shape')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('notewise-tool-popover')), findsOneWidget);
        expect(find.byKey(const Key('popover-shape-line')), findsOneWidget);
        expect(
          find.byKey(const Key('popover-shape-rectangle')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('popover-shape-circle')), findsOneWidget);
        expect(find.byKey(const Key('popover-shape-triangle')), findsOneWidget);
        expect(
          find.byKey(const Key('popover-shape-fill-toggle')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('popover-shape-width-slider')),
          findsOneWidget,
        );

        // Select Circle shape.
        await tester.tap(find.byKey(const Key('popover-shape-circle')));
        await tester.pumpAndSettle();
        final circleShape =
            dispatchedEvents.whereType<ToolsChanged>().last.tools.single
                as ShapeTool;
        expect(circleShape.property.shape, isA<CircleShape>());

        // Toggle Fill ON.
        await tester.tap(find.byKey(const Key('popover-shape-fill-toggle')));
        await tester.pumpAndSettle();
        final filledCircle =
            dispatchedEvents.whereType<ToolsChanged>().last.tools.single
                as ShapeTool;
        expect(
          (filledCircle.property.shape as CircleShape).fillPaint.previewColor.a,
          greaterThan(0),
        );

        // Select Line shape (fill toggle hides because Line has no fill).
        await tester.tap(find.byKey(const Key('popover-shape-line')));
        await tester.pumpAndSettle();
        final lineShape =
            dispatchedEvents.whereType<ToolsChanged>().last.tools.single
                as ShapeTool;
        expect(lineShape.property.shape, isA<LineShape>());
        expect(
          find.byKey(const Key('popover-shape-fill-toggle')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'eraser popover displays P0 gesture toggles synced live with SettingsCubit',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues({});
        final realSettings = SettingsCubit(
          await SharedPreferences.getInstance(),
        );
        addTearDown(realSettings.close);

        await tester.pumpWidget(
          buildEditorHarness(settingsCubitOverride: realSettings),
        );
        await tester.pumpAndSettle();

        // First tap selects Eraser; second tap opens Eraser settings popover.
        await tester.tap(find.byKey(const Key('pill-tool-eraser')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('pill-tool-eraser')));
        await tester.pumpAndSettle();

        final scribbleFinder = find.byKey(
          const Key('popover-eraser-gesture-scribble'),
        );
        final scribbleAllFinder = find.byKey(
          const Key('popover-eraser-gesture-scribble-all'),
        );
        final circleLassoFinder = find.byKey(
          const Key('popover-eraser-gesture-circle-lasso'),
        );

        expect(find.text('Жесты'), findsOneWidget);
        expect(scribbleFinder, findsOneWidget);
        expect(scribbleAllFinder, findsOneWidget);
        expect(circleLassoFinder, findsOneWidget);

        Switch switchIn(Finder parent) => tester.widget<Switch>(
          find.descendant(of: parent, matching: find.byType(Switch)),
        );

        // Initial defaults from ButterflySettings: scribble=true, all=false, circle=true.
        expect(realSettings.state.scribbleToErase, isTrue);
        expect(realSettings.state.scribbleEraseAllElements, isFalse);
        expect(realSettings.state.circleToLasso, isTrue);
        expect(switchIn(scribbleFinder).value, isTrue);
        expect(switchIn(scribbleAllFinder).value, isFalse);
        expect(switchIn(scribbleAllFinder).onChanged, isNotNull);
        expect(switchIn(circleLassoFinder).value, isTrue);

        // Tap "Зачёркивание стирает всё" -> updates SettingsCubit live.
        await tester.ensureVisible(scribbleAllFinder);
        await tester.pumpAndSettle();
        await tester.tap(scribbleAllFinder);
        await tester.pumpAndSettle();
        expect(realSettings.state.scribbleEraseAllElements, isTrue);
        expect(switchIn(scribbleAllFinder).value, isTrue);

        // Tap "Круг для выделения" -> updates SettingsCubit live.
        await tester.ensureVisible(circleLassoFinder);
        await tester.pumpAndSettle();
        await tester.tap(circleLassoFinder);
        await tester.pumpAndSettle();
        expect(realSettings.state.circleToLasso, isFalse);
        expect(switchIn(circleLassoFinder).value, isFalse);

        // Tap "Зачёркивание для стирания" -> disables scribble + disables sub-toggle.
        await tester.ensureVisible(scribbleFinder);
        await tester.pumpAndSettle();
        await tester.tap(scribbleFinder);
        await tester.pumpAndSettle();
        expect(realSettings.state.scribbleToErase, isFalse);
        expect(switchIn(scribbleFinder).value, isFalse);
        expect(switchIn(scribbleAllFinder).onChanged, isNull);

        // Tapping disabled sub-toggle does not mutate state.
        await tester.tap(scribbleAllFinder);
        await tester.pumpAndSettle();
        expect(realSettings.state.scribbleEraseAllElements, isTrue);

        // External SettingsCubit change (e.g. from Settings -> Inputs) updates popover live.
        await realSettings.changeCircleToLasso(true);
        await tester.pumpAndSettle();
        expect(switchIn(circleLassoFinder).value, isTrue);
      },
    );

    testWidgets(
      'eraser popover with gesture toggles scrolls cleanly with zero overflow on compact screens',
      (tester) async {
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues({});
        final realSettings = SettingsCubit(
          await SharedPreferences.getInstance(),
        );
        addTearDown(realSettings.close);

        for (final size in const [Size(360, 480), Size(640, 360)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            buildEditorHarness(settingsCubitOverride: realSettings),
          );
          await tester.pumpAndSettle();

          // Open Eraser popover if not already open.
          if (find
              .byKey(const Key('notewise-tool-popover'))
              .evaluate()
              .isEmpty) {
            await tester.tap(find.byKey(const Key('pill-tool-eraser')));
            await tester.pumpAndSettle();
            if (find
                .byKey(const Key('notewise-tool-popover'))
                .evaluate()
                .isEmpty) {
              await tester.tap(find.byKey(const Key('pill-tool-eraser')));
              await tester.pumpAndSettle();
            }
          }

          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const Key('notewise-tool-popover-scroll')),
            findsOneWidget,
          );

          final circleLassoFinder = find.byKey(
            const Key('popover-eraser-gesture-circle-lasso'),
          );
          await tester.ensureVisible(circleLassoFinder);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final before = realSettings.state.circleToLasso;
          await tester.tap(circleLassoFinder);
          await tester.pumpAndSettle();
          expect(realSettings.state.circleToLasso, !before);
          expect(tester.takeException(), isNull);
        }
      },
    );
  });
}
