import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/api/stylus_button.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/models/viewport.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/edit.dart';
import 'package:butterfly/views/view.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

class _MockDocumentBloc extends Mock implements DocumentBloc {}

class _MockSettingsCubit extends Mock implements SettingsCubit {}

class _MockWindowCubit extends Mock implements WindowCubit {}

class _MockFileSystem extends Mock implements ButterflyFileSystem {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(const ToolsChanged([]));
    registerFallbackValue(ToolCreated(EraserTool()));
  });

  group('ToolCubit.togglePenEraser', () {
    late _MockDocumentBloc bloc;
    late _MockSettingsCubit settingsCubit;
    late _MockWindowCubit windowCubit;
    late TransformCubit transformCubit;
    late EditorController controller;
    late _MockFileSystem fileSystem;
    late List<DocumentEvent> dispatchedEvents;

    DocumentLoadSuccess buildLoadedState(List<Tool> tools) {
      final doc = DocumentDefaults.createDocument(name: 'Stylus Test');
      final info = doc.getInfo()!.copyWith(tools: tools);
      final updatedDoc = doc.setInfo(info);
      return DocumentLoadSuccess(
        updatedDoc,
        page: DocumentPage(),
        pageName: 'Page 1',
        fileSystem: fileSystem,
        windowCubit: windowCubit,
      );
    }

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
      when(() => bloc.isClosed).thenReturn(false);
      when(() => bloc.stream).thenAnswer((_) => const Stream.empty());
      when(() => bloc.add(any())).thenAnswer((invocation) {
        dispatchedEvents.add(
          invocation.positionalArguments.first as DocumentEvent,
        );
      });

      controller = EditorController(
        settingsCubit,
        transformCubit,
        const CameraViewport.unbaked(),
      );
      when(() => bloc.editorController).thenReturn(controller);
    });

    tearDown(() async {
      await controller.close();
      await transformCubit.close();
    });

    test('toggles Pen -> Eraser -> Pen restoring exact previous Pen', () async {
      final loaded = buildLoadedState(DocumentDefaults.createTools());
      when(() => bloc.state).thenReturn(loaded);

      await controller.init(bloc);
      expect(controller.toolCubit.state.index, 0);
      expect(controller.toolCubit.getTool(loaded.info), isA<PenTool>());

      await controller.togglePenEraser(allowBake: false);
      expect(controller.toolCubit.state.index, 2);
      expect(controller.toolCubit.getTool(loaded.info), isA<EraserTool>());

      await controller.togglePenEraser(allowBake: false);
      expect(controller.toolCubit.state.index, 0);
      expect(controller.toolCubit.getTool(loaded.info), isA<PenTool>());
      expect(
        DocumentDefaults.isHighlighterTool(
          controller.toolCubit.getTool(loaded.info)!,
        ),
        isFalse,
      );
    });

    test(
      'toggles Highlighter -> Eraser -> Highlighter restoring exact tool',
      () async {
        final loaded = buildLoadedState(DocumentDefaults.createTools());
        when(() => bloc.state).thenReturn(loaded);

        await controller.init(bloc);
        await controller.toolCubit.changeTool(
          controller,
          bloc,
          index: 1,
          allowBake: false,
        );
        expect(controller.toolCubit.state.index, 1);
        expect(
          DocumentDefaults.isHighlighterTool(
            controller.toolCubit.getTool(loaded.info)!,
          ),
          isTrue,
        );

        await controller.togglePenEraser(allowBake: false);
        expect(controller.toolCubit.state.index, 2);
        expect(controller.toolCubit.getTool(loaded.info), isA<EraserTool>());

        await controller.togglePenEraser(allowBake: false);
        expect(controller.toolCubit.state.index, 1);
        expect(
          DocumentDefaults.isHighlighterTool(
            controller.toolCubit.getTool(loaded.info)!,
          ),
          isTrue,
        );
      },
    );

    test(
      'falls back to first PenTool when starting on Eraser with no history',
      () async {
        final loaded = buildLoadedState(DocumentDefaults.createTools());
        when(() => bloc.state).thenReturn(loaded);

        await controller.toolCubit.changeTool(
          controller,
          bloc,
          index: 2,
          allowBake: false,
        );
        expect(controller.toolCubit.getTool(loaded.info), isA<EraserTool>());

        await controller.toolCubit.togglePenEraser(
          controller,
          bloc,
          allowBake: false,
        );
        expect(controller.toolCubit.state.index, 0);
        expect(controller.toolCubit.getTool(loaded.info), isA<PenTool>());
      },
    );

    test('creates and selects an EraserTool if document has none', () async {
      final penOnlyTools = <Tool>[
        PenTool(
          id: 'pen-1',
          property: DocumentDefaults.createBallpointPenProperty(),
        ),
      ];
      final loaded = buildLoadedState(penOnlyTools);
      when(() => bloc.state).thenReturn(loaded);

      await controller.init(bloc);
      expect(controller.toolCubit.state.index, 0);

      await controller.togglePenEraser(allowBake: false);
      expect(
        dispatchedEvents.whereType<ToolCreated>().map((e) => e.tool),
        contains(isA<EraserTool>()),
      );
      expect(controller.toolCubit.state.handler.data, isA<EraserTool>());

      await controller.togglePenEraser(allowBake: false);
      expect(controller.toolCubit.state.index, 0);
      expect(controller.toolCubit.state.handler.data, isA<PenTool>());
    });
  });

  group('StylusButtonService', () {
    test('hover barrel button rising edge toggles once per press for all '
        'stylus button masks and ignores held frames', () {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      var triggers = 0;
      final service = StylusButtonService(
        channel: const MethodChannel('test/stylus/hover'),
        clock: () => now,
      );
      final unsubscribe = service.addListener(() => triggers++);
      addTearDown(unsubscribe);

      for (final buttonMask in [
        kPrimaryStylusButton,
        kSecondaryStylusButton,
        kFallbackSecondaryStylusButton,
      ]) {
        final before = triggers;

        // Baseline hover with no button pressed does not trigger.
        expect(
          service.handlePointerHover(
            const PointerHoverEvent(kind: PointerDeviceKind.stylus, buttons: 0),
          ),
          isFalse,
        );
        expect(triggers, before);

        // Rising edge 0 -> buttonMask triggers once.
        expect(
          service.handlePointerHover(
            PointerHoverEvent(
              kind: PointerDeviceKind.stylus,
              buttons: buttonMask,
            ),
          ),
          isTrue,
        );
        expect(triggers, before + 1);

        // Holding across multiple hover frames (even past debounce) must NOT re-trigger.
        now = now.add(const Duration(milliseconds: 250));
        expect(
          service.handlePointerHover(
            PointerHoverEvent(
              kind: PointerDeviceKind.stylus,
              buttons: buttonMask,
            ),
          ),
          isFalse,
        );
        now = now.add(const Duration(milliseconds: 250));
        expect(
          service.handlePointerHover(
            PointerHoverEvent(
              kind: PointerDeviceKind.stylus,
              buttons: buttonMask,
            ),
          ),
          isFalse,
        );
        expect(triggers, before + 1);

        // Release (buttons == 0) resets edge state without triggering.
        expect(
          service.handlePointerHover(
            const PointerHoverEvent(kind: PointerDeviceKind.stylus, buttons: 0),
          ),
          isFalse,
        );
        expect(triggers, before + 1);

        // Pressing again after debounce triggers again.
        now = now.add(const Duration(milliseconds: 200));
        expect(
          service.handlePointerHover(
            PointerHoverEvent(
              kind: PointerDeviceKind.stylus,
              buttons: buttonMask,
            ),
          ),
          isTrue,
        );
        expect(triggers, before + 2);

        // Release and advance clock for next mask.
        service.handlePointerHover(
          const PointerHoverEvent(kind: PointerDeviceKind.stylus, buttons: 0),
        );
        now = now.add(const Duration(milliseconds: 250));
      }

      // Non-stylus mouse hover with secondary button must not trigger.
      final beforeMouse = triggers;
      expect(
        service.handlePointerHover(
          const PointerHoverEvent(
            kind: PointerDeviceKind.mouse,
            buttons: kPrimaryStylusButton,
          ),
        ),
        isFalse,
      );
      expect(triggers, beforeMouse);
    });

    test('MethodChannel stylusButtonPressed invokes callback and debounces rapid duplicates', () async {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      var triggers = 0;
      const channel = MethodChannel('test/stylus/channel');
      final service = StylusButtonService(channel: channel, clock: () => now);
      final unsubscribe = service.addListener(() => triggers++);
      addTearDown(unsubscribe);

      Future<void> sendNativeStylusPress() async {
        final encoded = const StandardMethodCodec().encodeMethodCall(
          const MethodCall(kStylusButtonPressedMethod, {'source': 'key'}),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(channel.name, encoded, (_) {});
      }

      await sendNativeStylusPress();
      expect(triggers, 1);

      // Duplicate within 180ms is ignored.
      now = now.add(const Duration(milliseconds: 100));
      await sendNativeStylusPress();
      expect(triggers, 1);

      // Hover rising edge within the same 180ms window is also debounced.
      expect(
        service.handlePointerHover(
          const PointerHoverEvent(
            kind: PointerDeviceKind.stylus,
            buttons: kPrimaryStylusButton,
          ),
        ),
        isFalse,
      );
      expect(triggers, 1);

      // After >= 180ms, next press triggers cleanly.
      now = now.add(const Duration(milliseconds: 100));
      await sendNativeStylusPress();
      expect(triggers, 2);
    });
  });

  group('Widget integration — stylus button updates active tool cleanly', () {
    late _MockDocumentBloc bloc;
    late _MockSettingsCubit settingsCubit;
    late _MockWindowCubit windowCubit;
    late TransformCubit transformCubit;
    late EditorController controller;
    late _MockFileSystem fileSystem;

    setUp(() {
      StylusButtonService.instance.reset();
      bloc = _MockDocumentBloc();
      settingsCubit = _MockSettingsCubit();
      windowCubit = _MockWindowCubit();
      transformCubit = TransformCubit(1.0);
      fileSystem = _MockFileSystem();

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

      final doc = DocumentDefaults.createDocument(name: 'Stylus Widget Note');
      final loadedState = DocumentLoadSuccess(
        doc,
        page: DocumentPage(),
        pageName: 'Page 1',
        fileSystem: fileSystem,
        windowCubit: windowCubit,
      );
      when(() => bloc.isClosed).thenReturn(false);
      when(() => bloc.state).thenReturn(loadedState);
      when(() => bloc.stream).thenAnswer((_) => const Stream.empty());
      when(() => bloc.editorController).thenReturn(controller);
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
      when(() => bloc.refreshForegrounds()).thenAnswer((_) async {});
      when(() => bloc.delayedRefreshForegrounds()).thenAnswer((_) async {});
    });

    tearDown(() async {
      StylusButtonService.instance.reset();
      await controller.close();
      await transformCubit.close();
    });

    testWidgets(
      'stylus hover barrel button on viewport and native MethodChannel toggle Pen <-> Eraser',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await controller.init(bloc);
        expect(controller.toolCubit.state.index, 0);

        final unsubscribe = StylusButtonService.instance.addListener(() {
          controller.togglePenEraser(allowBake: false);
        });
        addTearDown(unsubscribe);

        await tester.pumpWidget(
          MaterialApp(
            theme: getThemeData('Classic', false),
            localizationsDelegates: const [
              ...AppLocalizations.localizationsDelegates,
              LeapLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: MultiBlocProvider(
              providers: [
                BlocProvider<DocumentBloc>.value(value: bloc),
                BlocProvider<SettingsCubit>.value(value: settingsCubit),
                BlocProvider<WindowCubit>.value(value: windowCubit),
                BlocProvider<TransformCubit>.value(value: transformCubit),
                BlocProvider<RendererCubit>.value(
                  value: controller.rendererCubit,
                ),
                BlocProvider<ToolCubit>.value(value: controller.toolCubit),
                BlocProvider<EditorInputCubit>.value(
                  value: controller.inputCubit,
                ),
                BlocProvider<DocumentSaveCubit>.value(
                  value: controller.saveCubit,
                ),
                BlocProvider<EditorViewCubit>.value(
                  value: controller.viewCubit,
                ),
              ],
              child: RepositoryProvider<EditorController>.value(
                value: controller,
                child: const Scaffold(
                  body: Stack(
                    children: [
                      MainViewViewport(),
                      Align(
                        alignment: Alignment.topCenter,
                        child: EditToolbar(isMobile: false),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // 1. Stylus hover barrel button rising edge on viewport switches Pen -> Eraser.
        final stylus = await tester.createGesture(
          kind: PointerDeviceKind.stylus,
        );
        await stylus.addPointer(location: const Offset(640, 400));
        await tester.pump();

        await stylus.moveTo(const Offset(650, 400));
        await tester.pump();
        expect(controller.toolCubit.state.index, 0);

        // Simulate hover with primary stylus barrel button pressed.
        tester.binding.handlePointerEvent(
          const PointerHoverEvent(
            position: Offset(655, 400),
            kind: PointerDeviceKind.stylus,
            buttons: kPrimaryStylusButton,
          ),
        );
        await tester.pump();
        expect(controller.toolCubit.state.index, 2);
        expect(controller.toolCubit.state.handler.data, isA<EraserTool>());

        // Holding barrel button across another hover frame does NOT re-toggle.
        tester.binding.handlePointerEvent(
          const PointerHoverEvent(
            position: Offset(660, 400),
            kind: PointerDeviceKind.stylus,
            buttons: kPrimaryStylusButton,
          ),
        );
        await tester.pump();
        expect(controller.toolCubit.state.index, 2);

        // Release barrel button.
        tester.binding.handlePointerEvent(
          const PointerHoverEvent(
            position: Offset(665, 400),
            kind: PointerDeviceKind.stylus,
            buttons: 0,
          ),
        );
        await tester.pump();

        // 2. Native MethodChannel stylusButtonPressed switches Eraser -> Pen.
        StylusButtonService.instance.reset();
        final encoded = const StandardMethodCodec().encodeMethodCall(
          const MethodCall(kStylusButtonPressedMethod, {'source': 'key'}),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(kStylusButtonChannelName, encoded, (_) {});
        await tester.pump();
        expect(controller.toolCubit.state.index, 0);
        expect(controller.toolCubit.state.handler.data, isA<PenTool>());

        await stylus.removePointer();
        await tester.pump(const Duration(milliseconds: 100));
      },
    );
  });
}
