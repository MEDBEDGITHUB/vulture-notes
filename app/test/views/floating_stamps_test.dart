import 'dart:async';

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/models/viewport.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/edit.dart';
import 'package:butterfly/views/toolbar/components.dart';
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

class _MockPackFileSystem extends Mock implements PackFileSystem {}

void main() {
  setUpAll(() {
    registerFallbackValue(const ToolsChanged([]));
  });

  group('Detachable & Draggable FloatingStampsPanel', () {
    late _MockDocumentBloc bloc;
    late _MockSettingsCubit settingsCubit;
    late _MockWindowCubit windowCubit;
    late TransformCubit transformCubit;
    late EditorController controller;
    late _MockFileSystem fileSystem;
    late _MockPackFileSystem packFileSystem;
    late List<DocumentEvent> dispatchedEvents;
    late DocumentLoadSuccess currentState;
    late StreamController<DocumentState> stateController;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      PinnedStampsStore.resetForTest();
      bloc = _MockDocumentBloc();
      settingsCubit = _MockSettingsCubit();
      windowCubit = _MockWindowCubit();
      transformCubit = TransformCubit(1.0);
      fileSystem = _MockFileSystem();
      packFileSystem = _MockPackFileSystem();
      dispatchedEvents = [];
      stateController = StreamController<DocumentState>.broadcast();

      when(() => settingsCubit.state).thenReturn(const ButterflySettings());
      when(() => settingsCubit.stream).thenAnswer((_) => const Stream.empty());
      when(() => fileSystem.settingsCubit).thenReturn(settingsCubit);
      when(() => fileSystem.buildPackSystem()).thenReturn(packFileSystem);
      when(() => packFileSystem.getFiles()).thenAnswer((_) async => []);
      when(() => windowCubit.state).thenReturn(WindowState(fullScreen: false));
      when(() => windowCubit.stream).thenAnswer((_) => const Stream.empty());

      controller = EditorController(
        settingsCubit,
        transformCubit,
        const CameraViewport.unbaked(),
      );

      final doc = DocumentDefaults.createDocument(name: 'Organic Chemistry');
      currentState = DocumentLoadSuccess(
        doc,
        page: DocumentPage(),
        pageName: 'Page 1',
        fileSystem: fileSystem,
        windowCubit: windowCubit,
      );

      when(() => bloc.state).thenAnswer((_) => currentState);
      when(() => bloc.stream).thenAnswer((_) => stateController.stream);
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
      await stateController.close();
      await controller.close();
      await transformCubit.close();
    });

    Widget buildHostApp({ThemeMode themeMode = ThemeMode.light}) {
      return MaterialApp(
        themeMode: themeMode,
        theme: getThemeData('Classic', false),
        darkTheme: getThemeData('Classic', true),
        localizationsDelegates: const [
          ...AppLocalizations.localizationsDelegates,
          LeapLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: MultiRepositoryProvider(
          providers: [
            RepositoryProvider<ButterflyFileSystem>.value(value: fileSystem),
            RepositoryProvider<EditorController>.value(value: controller),
          ],
          child: MultiBlocProvider(
            providers: [
              BlocProvider<DocumentBloc>.value(value: bloc),
              BlocProvider<SettingsCubit>.value(value: settingsCubit),
              BlocProvider<WindowCubit>.value(value: windowCubit),
              BlocProvider<ToolCubit>.value(value: controller.toolCubit),
              BlocProvider<EditorInputCubit>.value(
                value: controller.inputCubit,
              ),
              BlocProvider<DocumentSaveCubit>.value(
                value: controller.saveCubit,
              ),
              BlocProvider<EditorViewCubit>.value(value: controller.viewCubit),
            ],
            child: _FloatingStampsHost(bloc: bloc),
          ),
        ),
      );
    }

    testWidgets(
      'StampPickerPopover has Pin/Detach button; tapping it mounts FloatingStampsPanel and rapid Chemistry stamping keeps panel open',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(buildHostApp());
        await tester.pumpAndSettle();

        // Tap Stamp in the floating pill -> opens StampPickerPopover.
        await tester.tap(find.byKey(const Key('pill-tool-stamp')));
        await tester.pumpAndSettle();

        expect(find.byType(StampPickerPopover), findsOneWidget);
        expect(
          find.byKey(const Key('stamp-picker-pin-button')),
          findsOneWidget,
        );
        expect(find.byType(FloatingStampsPanel), findsNothing);

        // Tap Pin/Detach -> closes modal popover and mounts FloatingStampsPanel.
        await tester.tap(find.byKey(const Key('stamp-picker-pin-button')));
        await tester.pumpAndSettle();

        expect(find.byType(StampPickerPopover), findsNothing);
        expect(find.byType(FloatingStampsPanel), findsOneWidget);
        expect(find.byKey(const Key('floating-stamps-panel')), findsOneWidget);
        expect(find.text('Chemistry'), findsOneWidget);

        // Tap first Chemistry stamp ("Arrow Curved").
        await tester.tap(find.text('Arrow Curved'));
        await tester.pumpAndSettle();

        // Panel stays open!
        expect(find.byType(FloatingStampsPanel), findsOneWidget);
        final firstStamp =
            dispatchedEvents.whereType<ToolsChanged>().last.tools.single
                as StampTool;
        expect(firstStamp.component?.name, 'arrow-curved');

        // Tap second Chemistry stamp ("Arrow Equilibrium") without reopening.
        await tester.tap(find.text('Arrow Equilibrium'));
        await tester.pumpAndSettle();

        expect(find.byType(FloatingStampsPanel), findsOneWidget);
        final secondStamp =
            dispatchedEvents.whereType<ToolsChanged>().last.tools.single
                as StampTool;
        expect(secondStamp.component?.name, 'arrow-equilibrium');

        // Selected stamp tile is highlighted with NoteColors.accentSoft + accent border.
        final selectedTileBox = tester.widget<DecoratedBox>(
          find
              .ancestor(
                of: find.text('Arrow Equilibrium'),
                matching: find.byType(DecoratedBox),
              )
              .first,
        );
        final decoration = selectedTileBox.decoration as BoxDecoration;
        expect(decoration.color, NoteColors.light.accentSoft);
        expect(
          decoration.border,
          Border.all(color: NoteColors.light.accent, width: 1.5),
        );
      },
    );

    testWidgets(
      'dragging FloatingStampsPanel header moves position smoothly (clamped in viewport) and close button dismisses it',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(buildHostApp());
        await tester.pumpAndSettle();

        // Open stamp picker and pin it.
        await tester.tap(find.byKey(const Key('pill-tool-stamp')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('stamp-picker-pin-button')));
        await tester.pumpAndSettle();

        final panelFinder = find.byKey(const Key('floating-stamps-panel'));
        final handleFinder = find.byKey(
          const Key('floating-stamps-drag-handle'),
        );
        expect(panelFinder, findsOneWidget);
        expect(handleFinder, findsOneWidget);

        final beforeRect = tester.getRect(panelFinder);

        // Drag header down-right by (200, 120).
        await tester.drag(handleFinder, const Offset(200, 120));
        await tester.pumpAndSettle();

        final afterRect = tester.getRect(panelFinder);
        expect(afterRect.left, greaterThan(beforeRect.left + 150));
        expect(afterRect.top, greaterThan(beforeRect.top + 80));

        // Drag far off-screen to verify viewport clamping.
        await tester.drag(handleFinder, const Offset(2000, 2000));
        await tester.pumpAndSettle();
        final clampedRect = tester.getRect(panelFinder);
        expect(clampedRect.right, lessThanOrEqualTo(1280));
        expect(clampedRect.bottom, lessThanOrEqualTo(800));

        // Tap close button -> dismisses FloatingStampsPanel.
        await tester.tap(find.byKey(const Key('floating-stamps-close-button')));
        await tester.pumpAndSettle();
        expect(find.byType(FloatingStampsPanel), findsNothing);
      },
    );

    testWidgets(
      'compact default size is 200x280 and dragging resize handle resizes within [170..360] x [200..480]',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(buildHostApp());
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('pill-tool-stamp')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('stamp-picker-pin-button')));
        await tester.pumpAndSettle();

        final panelFinder = find.byKey(const Key('floating-stamps-panel'));
        final resizeFinder = find.byKey(
          const Key('floating-stamps-resize-handle'),
        );
        expect(panelFinder, findsOneWidget);
        expect(resizeFinder, findsOneWidget);

        // Compact default size: 200x280.
        final initialSize = tester.getSize(panelFinder);
        expect(initialSize.width, closeTo(200.0, 0.5));
        expect(initialSize.height, closeTo(280.0, 0.5));

        // Grow panel by dragging bottom-right handle.
        await tester.drag(resizeFinder, const Offset(80, 100));
        await tester.pumpAndSettle();
        final grownSize = tester.getSize(panelFinder);
        expect(grownSize.width, greaterThan(240.0));
        expect(grownSize.width, lessThanOrEqualTo(360.0));
        expect(grownSize.height, greaterThan(340.0));
        expect(grownSize.height, lessThanOrEqualTo(480.0));

        // Drag far beyond max bounds -> clamps to 360x480.
        await tester.drag(resizeFinder, const Offset(500, 500));
        await tester.pumpAndSettle();
        final maxSize = tester.getSize(panelFinder);
        expect(maxSize.width, closeTo(360.0, 0.5));
        expect(maxSize.height, closeTo(480.0, 0.5));

        // Drag far below min bounds -> clamps to 170x200.
        await tester.drag(resizeFinder, const Offset(-500, -500));
        await tester.pumpAndSettle();
        final minSize = tester.getSize(panelFinder);
        expect(minSize.width, closeTo(170.0, 0.5));
        expect(minSize.height, closeTo(200.0, 0.5));
      },
    );

    testWidgets(
      'pinning and unpinning a Chemistry stamp shows it in Закреплённые strip and persists across rebuilds',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(buildHostApp());
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('pill-tool-stamp')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('stamp-picker-pin-button')));
        await tester.pumpAndSettle();

        // Initially no pinned stamps strip.
        expect(find.byKey(const Key('pinned-stamps-strip')), findsNothing);
        expect(find.text('Закреплённые'), findsNothing);

        // Pin "arrow-curved" via its star button.
        final pinToggle = find.byKey(
          const Key('stamp-pin-toggle-arrow-curved'),
        );
        expect(pinToggle, findsOneWidget);
        await tester.tap(pinToggle);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('pinned-stamps-strip')), findsOneWidget);
        expect(find.text('Закреплённые'), findsOneWidget);
        expect(
          find.byKey(const Key('pinned-stamp-chip-arrow-curved')),
          findsOneWidget,
        );

        // Verify persisted in SharedPreferences.
        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getStringList(PinnedStampsStore.prefsKey),
          contains(endsWith('/arrow-curved')),
        );

        // Close and reopen FloatingStampsPanel (simulating rebuild) -> still pinned!
        await tester.tap(find.byKey(const Key('floating-stamps-close-button')));
        await tester.pumpAndSettle();
        expect(find.byType(FloatingStampsPanel), findsNothing);

        await tester.tap(find.byKey(const Key('pill-tool-stamp')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('stamp-picker-pin-button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('pinned-stamps-strip')), findsOneWidget);
        expect(
          find.byKey(const Key('pinned-stamp-chip-arrow-curved')),
          findsOneWidget,
        );

        // Tapping pinned chip selects that stamp in 1 tap.
        await tester.tap(
          find.byKey(const Key('pinned-stamp-chip-arrow-curved')),
        );
        await tester.pumpAndSettle();
        final selectedStamp =
            dispatchedEvents.whereType<ToolsChanged>().last.tools.single
                as StampTool;
        expect(selectedStamp.component?.name, 'arrow-curved');

        // Unpin via star toggle -> strip disappears.
        await tester.tap(
          find.byKey(const Key('stamp-pin-toggle-arrow-curved')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pinned-stamps-strip')), findsNothing);
        expect(find.text('Закреплённые'), findsNothing);
      },
    );

    testWidgets(
      'toggling Mini-Strip mode hides text labels and search bar and renders compact icon-only strip with 1-tap selection',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(buildHostApp());
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('pill-tool-stamp')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('stamp-picker-pin-button')));
        await tester.pumpAndSettle();

        // Pin two Chemistry stamps so Mini-Strip showcases pinned stamps.
        await tester.tap(
          find.byKey(const Key('stamp-pin-toggle-arrow-curved')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('stamp-pin-toggle-arrow-equilibrium')),
        );
        await tester.pumpAndSettle();

        // Toggle Mini-Strip mode on.
        await tester.tap(
          find.byKey(const Key('floating-stamps-ministrip-toggle')),
        );
        await tester.pumpAndSettle();

        // Search bar, pack label, and text labels are hidden.
        expect(find.byKey(const Key('floating-stamps-search')), findsNothing);
        expect(find.text('Chemistry'), findsNothing);
        expect(find.text('Arrow Curved'), findsNothing);
        expect(find.text('Закреплённые'), findsNothing);

        // Panel is now a slim icon-only strip (48px wide).
        final stripSize = tester.getSize(
          find.byKey(const Key('floating-stamps-panel')),
        );
        expect(stripSize.width, closeTo(FloatingStampsPanel.miniStripWidth, 1));

        // 1-tap selection works directly from Mini-Strip.
        final miniChip = find.byKey(
          const Key('mini-strip-stamp-arrow-equilibrium'),
        );
        expect(miniChip, findsOneWidget);
        await tester.tap(miniChip);
        await tester.pumpAndSettle();

        final selectedStamp =
            dispatchedEvents.whereType<ToolsChanged>().last.tools.single
                as StampTool;
        expect(selectedStamp.component?.name, 'arrow-equilibrium');

        // Toggle Mini-Strip mode off -> restores full panel with search bar.
        await tester.tap(
          find.byKey(const Key('floating-stamps-ministrip-toggle')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('floating-stamps-search')), findsOneWidget);
        expect(find.text('Arrow Curved'), findsOneWidget);
      },
    );

    testWidgets(
      'StampPickerPopover, FloatingStampsPanel, pinned strip, and Mini-Strip support both Chemistry and Stereometry packs',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(buildHostApp());
        await tester.pumpAndSettle();

        // 1. Open StampPickerPopover and verify both pack tabs appear.
        await tester.tap(find.byKey(const Key('pill-tool-stamp')));
        await tester.pumpAndSettle();
        expect(find.byType(StampPickerPopover), findsOneWidget);
        expect(find.text('Chemistry'), findsOneWidget);
        expect(find.text('Stereometry'), findsOneWidget);

        // 2. Pin/Detach into FloatingStampsPanel and verify both pack tabs.
        await tester.tap(find.byKey(const Key('stamp-picker-pin-button')));
        await tester.pumpAndSettle();
        expect(find.byType(FloatingStampsPanel), findsOneWidget);
        expect(find.text('Chemistry'), findsOneWidget);
        expect(find.text('Stereometry'), findsOneWidget);

        // 3. Pin a Chemistry stamp, then switch to Stereometry and pin a figure.
        await tester.tap(
          find.byKey(const Key('stamp-pin-toggle-arrow-curved')),
        );
        await tester.pumpAndSettle();

        final stereoTab = find.text('Stereometry');
        await tester.ensureVisible(stereoTab);
        await tester.pumpAndSettle();
        await tester.tap(stereoTab);
        await tester.pumpAndSettle();
        final cubePin = find.byKey(
          const Key('stamp-pin-toggle-cube-isometric'),
        );
        await tester.ensureVisible(cubePin);
        await tester.pumpAndSettle();
        expect(cubePin, findsOneWidget);
        await tester.tap(cubePin);
        await tester.pumpAndSettle();

        // Both cross-pack stamps appear in the shared pinned strip.
        final pinnedStrip = find.byKey(const Key('pinned-stamps-strip'));
        expect(pinnedStrip, findsOneWidget);
        expect(
          find.descendant(
            of: pinnedStrip,
            matching: find.byKey(const Key('pinned-stamp-chip-arrow-curved')),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: pinnedStrip,
            matching: find.byKey(const Key('pinned-stamp-chip-cube-isometric')),
          ),
          findsOneWidget,
        );

        // 4. Mini-Strip displays both cross-pack pinned stamps and selects Stereometry in 1 tap.
        await tester.tap(
          find.byKey(const Key('floating-stamps-ministrip-toggle')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('mini-strip-stamp-arrow-curved')),
          findsOneWidget,
        );
        final stereoMiniChip = find.byKey(
          const Key('mini-strip-stamp-cube-isometric'),
        );
        expect(stereoMiniChip, findsOneWidget);
        await tester.tap(stereoMiniChip);
        await tester.pumpAndSettle();

        final selectedStamp =
            dispatchedEvents.whereType<ToolsChanged>().last.tools.single
                as StampTool;
        expect(selectedStamp.component?.name, 'cube-isometric');
        expect(selectedStamp.component?.item.elements, isNotEmpty);
      },
    );
  });
}

class _FloatingStampsHost extends StatefulWidget {
  final DocumentBloc bloc;

  const _FloatingStampsHost({required this.bloc});

  @override
  State<_FloatingStampsHost> createState() => _FloatingStampsHostState();
}

class _FloatingStampsHostState extends State<_FloatingStampsHost> {
  bool _floatingOpen = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: EditToolbar(
                isMobile: false,
                onPinStamps: () => setState(() => _floatingOpen = true),
              ),
            ),
          ),
          if (_floatingOpen)
            Positioned.fill(
              child: BlocBuilder<DocumentBloc, DocumentState>(
                builder: (context, state) {
                  if (state is! DocumentLoadSuccess) {
                    return const SizedBox.shrink();
                  }
                  final stampTool =
                      state.info.tools.whereType<StampTool>().firstOrNull ??
                      StampTool(id: createUniqueId());
                  return FloatingStampsPanel(
                    currentTool: stampTool,
                    onClose: () => setState(() => _floatingOpen = false),
                    onSelected: (updated) {
                      widget.bloc.add(ToolsChanged([updated]));
                    },
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
