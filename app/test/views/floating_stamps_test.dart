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
