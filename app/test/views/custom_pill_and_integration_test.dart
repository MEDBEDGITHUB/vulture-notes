import 'dart:async';

import 'package:butterfly/actions/shortcuts.dart';
import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/models/page_bookmarks.dart';
import 'package:butterfly/models/paper_settings.dart';
import 'package:butterfly/models/pill_tools_config.dart';
import 'package:butterfly/models/viewport.dart';
import 'package:butterfly/services/audio_service.dart';
import 'package:butterfly/services/font.dart';
import 'package:butterfly/services/wakelock_service.dart';
import 'package:butterfly/settings/home.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/app_bar.dart';
import 'package:butterfly/views/audio/audio_bar.dart';
import 'package:butterfly/views/edit.dart';
import 'package:butterfly/views/main.dart';
import 'package:butterfly/views/toolbar/tape_overlay.dart';
import 'package:butterfly/views/toolbar/zoombox_panel.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:lw_sysapi/lw_sysapi.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mocks.dart';

class _MockDocumentBloc extends Mock implements DocumentBloc {}

class _MockSettingsCubit extends Mock implements SettingsCubit {}

class _MockWindowCubit extends Mock implements WindowCubit {}

class _MockFileSystem extends Mock implements ButterflyFileSystem {}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    registerFallbackValue(const ToolsChanged([]));
    registerFallbackValue(AssetLocation.empty);
    SharedPreferences.setMockInitialValues({});
    await keybinder.ready;
    FlutterSecureStorage.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async => false,
        );
  });

  group('PillToolsConfigStore', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      PillToolsConfigStore.instance.resetForTest();
    });

    tearDown(() {
      PillToolsConfigStore.instance.resetForTest();
    });

    test('defaults to core 7 enabled and extra 6 disabled', () {
      final store = PillToolsConfigStore.instance;
      expect(store.enabledTools, PillToolsConfigStore.coreTools.toSet());
      for (final extra in PillToolsConfigStore.extraTools) {
        expect(store.isEnabled(extra), isFalse);
      }
    });

    test(
      'persists changes in SharedPreferences and restores on reload',
      () async {
        final store = PillToolsConfigStore.instance;
        expect(await store.setEnabled(PillToolId.tape, true), isTrue);
        expect(await store.setEnabled(PillToolId.audio, true), isTrue);
        expect(await store.setEnabled(PillToolId.stamp, false), isTrue);

        final prefs = await SharedPreferences.getInstance();
        final saved = prefs.getStringList(PillToolsConfigStore.prefsKey);
        expect(saved, isNotNull);
        expect(saved, containsAll(['pen', 'tape', 'audio']));
        expect(saved, isNot(contains('stamp')));

        // Reload from SharedPreferences.
        store.resetForTest();
        await store.ensureLoaded();
        expect(store.isEnabled(PillToolId.tape), isTrue);
        expect(store.isEnabled(PillToolId.audio), isTrue);
        expect(store.isEnabled(PillToolId.stamp), isFalse);
      },
    );

    test('prevents disabling the last remaining tool', () async {
      final store = PillToolsConfigStore.instance;
      store.resetForTest(initial: const [PillToolId.pen]);
      expect(await store.setEnabled(PillToolId.pen, false), isFalse);
      expect(store.enabledTools, {PillToolId.pen});
    });

    test('resetToDefaults restores core 7', () async {
      final store = PillToolsConfigStore.instance;
      await store.setEnabled(PillToolId.zoombox, true);
      await store.setEnabled(PillToolId.pen, false);
      await store.resetToDefaults();
      expect(store.enabledTools, PillToolsConfigStore.coreTools.toSet());
    });
  });

  group('EditToolbar + Customize Sheet & Extra Tool Wiring', () {
    late _MockDocumentBloc bloc;
    late _MockSettingsCubit settingsCubit;
    late _MockWindowCubit windowCubit;
    late TransformCubit transformCubit;
    late EditorController controller;
    late _MockFileSystem fileSystem;
    late List<DocumentEvent> dispatchedEvents;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      PillToolsConfigStore.instance.resetForTest();
      PenPresetsController.instance.resetForTest();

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

      final doc = DocumentDefaults.createDocument(name: 'Study Notes');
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
      PillToolsConfigStore.instance.resetForTest();
      await controller.close();
      await transformCubit.close();
    });

    Widget buildToolbarApp({
      double width = 1000,
      bool isTapeModeActive = false,
      VoidCallback? onToggleTapeMode,
      VoidCallback? onExitTapeMode,
      bool isZoomboxOpen = false,
      VoidCallback? onToggleZoombox,
      bool isAudioBarOpen = false,
      VoidCallback? onToggleAudioBar,
    }) {
      return MultiRepositoryProvider(
        providers: [
          RepositoryProvider<EditorController>.value(value: controller),
          RepositoryProvider<ButterflyFileSystem>.value(value: fileSystem),
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider<DocumentBloc>.value(value: bloc),
            BlocProvider<SettingsCubit>.value(value: settingsCubit),
            BlocProvider<WindowCubit>.value(value: windowCubit),
            BlocProvider<ToolCubit>.value(value: controller.toolCubit),
            BlocProvider<DocumentSaveCubit>.value(value: controller.saveCubit),
          ],
          child: MaterialApp(
            locale: const Locale('ru'),
            theme: getThemeData('Classic', false),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              LeapLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: width,
                  child: EditToolbar(
                    isMobile: false,
                    isTapeModeActive: isTapeModeActive,
                    onToggleTapeMode: onToggleTapeMode,
                    onExitTapeMode: onExitTapeMode,
                    isZoomboxOpen: isZoomboxOpen,
                    onToggleZoombox: onToggleZoombox,
                    isAudioBarOpen: isAudioBarOpen,
                    onToggleAudioBar: onToggleAudioBar,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets(
      '+ button opens «Настройка панели», toggles extra tools, and resets',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(buildToolbarApp());
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('pill-customize-button')), findsOneWidget);
        expect(find.byKey(const Key('pill-tool-tape')), findsNothing);
        expect(find.byKey(const Key('pill-tool-audio')), findsNothing);

        await tester.tap(find.byKey(const Key('pill-customize-button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('pill-customize-sheet')), findsOneWidget);
        expect(find.text('Настройка панели'), findsOneWidget);
        expect(find.text('Основные'), findsOneWidget);
        expect(find.text('Учёба и дополнительно'), findsOneWidget);

        // Scroll and enable Tape + Audio
        await tester.ensureVisible(
          find.byKey(const Key('pill-customize-switch-tape')),
        );
        await tester.tap(find.byKey(const Key('pill-customize-switch-tape')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('pill-customize-switch-audio')),
        );
        await tester.tap(find.byKey(const Key('pill-customize-switch-audio')));
        await tester.pumpAndSettle();

        expect(
          PillToolsConfigStore.instance.isEnabled(PillToolId.tape),
          isTrue,
        );
        expect(
          PillToolsConfigStore.instance.isEnabled(PillToolId.audio),
          isTrue,
        );

        // Close sheet and confirm new tools appear in pill.
        await tester.tap(find.byKey(const Key('pill-customize-close')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('pill-tool-tape')), findsOneWidget);
        expect(find.byKey(const Key('pill-tool-audio')), findsOneWidget);

        // Re-open sheet and tap «Сбросить».
        await tester.tap(find.byKey(const Key('pill-customize-button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('pill-customize-reset')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('pill-customize-close')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('pill-tool-tape')), findsNothing);
        expect(find.byKey(const Key('pill-tool-audio')), findsNothing);
        expect(find.byKey(const Key('pill-tool-pen')), findsOneWidget);
      },
    );

    testWidgets(
      'extra tools invoke callbacks and create/select Spacer, Ruler, Laser tools',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        PillToolsConfigStore.instance.resetForTest(initial: PillToolId.values);

        var tapeToggled = 0;
        var tapeExited = 0;
        var zoomboxToggled = 0;
        var audioToggled = 0;

        await tester.pumpWidget(
          buildToolbarApp(
            width: 1200,
            isTapeModeActive: true,
            onToggleTapeMode: () => tapeToggled++,
            onExitTapeMode: () => tapeExited++,
            onToggleZoombox: () => zoomboxToggled++,
            onToggleAudioBar: () => audioToggled++,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('pill-tool-tape')));
        await tester.pump();
        expect(tapeToggled, 1);

        await tester.tap(find.byKey(const Key('pill-tool-zoombox')));
        await tester.pump();
        expect(zoomboxToggled, 1);

        await tester.tap(find.byKey(const Key('pill-tool-audio')));
        await tester.pump();
        expect(audioToggled, 1);

        // Selecting Spacer creates SpacerTool and exits Tape mode.
        await tester.tap(find.byKey(const Key('pill-tool-spacer')));
        await tester.pumpAndSettle();
        expect(tapeExited, greaterThanOrEqualTo(1));
        expect(
          dispatchedEvents.whereType<ToolCreated>().any(
            (e) => e.tool is SpacerTool,
          ),
          isTrue,
        );
        expect(controller.toolCubit.state.handler, isA<SpacerHandler>());

        // Selecting Laser creates LaserTool.
        await tester.tap(find.byKey(const Key('pill-tool-laser')));
        await tester.pumpAndSettle();
        expect(
          dispatchedEvents.whereType<ToolCreated>().any(
            (e) => e.tool is LaserTool,
          ),
          isTrue,
        );
        expect(controller.toolCubit.state.handler, isA<LaserHandler>());

        // Selecting Ruler creates RulerTool and toggles RulerHandler.
        await tester.tap(find.byKey(const Key('pill-tool-ruler')));
        await tester.pumpAndSettle();
        expect(
          dispatchedEvents.whereType<ToolCreated>().any(
            (e) => e.tool is RulerTool,
          ),
          isTrue,
        );
        expect(
          controller.toolCubit.state.toggleableHandlers.values.any(
            (h) => h is RulerHandler,
          ),
          isTrue,
        );
      },
    );
  });

  group('Keep Screen Awake UI (Settings & Overflow Menu)', () {
    late List<bool> platformAwakeCalls;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      platformAwakeCalls = [];
      WakelockService.instance.resetForTest();
      WakelockService.instance.debugPlatformHandler = (enabled) async {
        platformAwakeCalls.add(enabled);
      };
    });

    tearDown(() {
      WakelockService.instance.resetForTest();
    });

    testWidgets(
      'SettingsPage renders Keep screen awake row and persists toggle',
      (tester) async {
        final settingsCubit = _MockSettingsCubit();
        when(() => settingsCubit.state).thenReturn(const ButterflySettings());
        when(() => settingsCubit.stream)
            .thenAnswer((_) => const Stream.empty());

        await tester.pumpWidget(
          BlocProvider<SettingsCubit>.value(
            value: settingsCubit,
            child: MaterialApp(
              locale: const Locale('ru'),
              theme: getThemeData('Classic', false),
              localizationsDelegates: const [
                AppLocalizations.delegate,
                LeapLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              home: const SettingsPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('settings-row-keep-screen-awake')),
          findsOneWidget,
        );
        expect(find.text('Не гасить экран в заметке'), findsOneWidget);
        expect(WakelockService.instance.preferenceEnabled, isTrue);

        await tester.tap(
          find.byKey(const Key('settings-switch-keep-screen-awake')),
        );
        await tester.pumpAndSettle();

        expect(WakelockService.instance.preferenceEnabled, isFalse);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(WakelockService.prefsKey), isFalse);
      },
    );

    testWidgets(
      'MainPopupMenu places «Не гасить экран» strictly below Full Screen',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final settingsCubit = _MockSettingsCubit();
        final windowCubit = _MockWindowCubit();
        final transformCubit = TransformCubit(1.0);
        addTearDown(transformCubit.close);
        when(() => settingsCubit.state).thenReturn(const ButterflySettings());
        when(() => settingsCubit.stream)
            .thenAnswer((_) => const Stream.empty());
        when(() => windowCubit.state)
            .thenReturn(WindowState(fullScreen: false));
        when(() => windowCubit.stream).thenAnswer((_) => const Stream.empty());
        final controller = EditorController(
          settingsCubit,
          transformCubit,
          const CameraViewport.unbaked(),
        );
        addTearDown(controller.close);

        await tester.pumpWidget(
          MultiRepositoryProvider(
            providers: [
              RepositoryProvider<EditorController>.value(value: controller),
            ],
            child: MultiBlocProvider(
              providers: [
                BlocProvider<SettingsCubit>.value(value: settingsCubit),
                BlocProvider<WindowCubit>.value(value: windowCubit),
                BlocProvider<EditorInputCubit>.value(
                  value: controller.inputCubit,
                ),
                BlocProvider<DocumentSaveCubit>.value(
                  value: controller.saveCubit,
                ),
              ],
              child: MaterialApp(
                locale: const Locale('ru'),
                theme: getThemeData('Classic', false),
                localizationsDelegates: const [
                  AppLocalizations.delegate,
                  LeapLocalizations.delegate,
                  ...GlobalMaterialLocalizations.delegates,
                ],
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(
                  body: Align(
                    alignment: Alignment.topRight,
                    child: MainPopupMenu(
                      key: const Key('notewise-overflow-menu'),
                      viewportKey: GlobalKey(),
                      isLarge: true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('notewise-overflow-menu')),
            matching: find.byType(IconButton),
          ),
        );
        await tester.pumpAndSettle();

        final awakeItem = find.byKey(const Key('overflow-keep-screen-awake'));
        final fullScreenText = find.text(
          LeapLocalizations.of(tester.element(awakeItem)).fullScreen,
        );
        expect(awakeItem, findsOneWidget);
        expect(fullScreenText, findsOneWidget);
        expect(
          tester.getRect(awakeItem).top,
          greaterThan(tester.getRect(fullScreenText).top),
        );

        await tester.tap(awakeItem);
        await tester.pumpAndSettle();
        expect(WakelockService.instance.preferenceEnabled, isFalse);
      },
    );
  });

  group('ProjectPage Full Editor Integration', () {
    late MockSettingsCubit settingsCubit;
    late MockButterflyFileSystem fileSystem;
    late WindowCubit windowCubit;
    late List<bool> wakelockCalls;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      PillToolsConfigStore.instance.resetForTest(initial: PillToolId.values);
      WakelockService.instance.resetForTest();
      wakelockCalls = [];
      WakelockService.instance.debugPlatformHandler = (enabled) async {
        wakelockCalls.add(enabled);
      };
      PendingPageJump.clear();
      AudioSessionController.instance.resetForTest();

      settingsCubit = MockSettingsCubit();
      fileSystem = MockButterflyFileSystem(settingsCubit: settingsCubit);
      windowCubit = WindowCubit(fullScreen: false);
      when(() => settingsCubit.state)
          .thenReturn(const ButterflySettings(defaultTemplate: 'default'));
      when(() => settingsCubit.stream).thenAnswer((_) => const Stream.empty());
      when(() => settingsCubit.getRemote(any())).thenReturn(null);
      when(() => settingsCubit.addRecentHistory(any()))
          .thenAnswer((_) async {});
    });

    tearDown(() async {
      PillToolsConfigStore.instance.resetForTest();
      WakelockService.instance.resetForTest();
      PendingPageJump.clear();
      AudioSessionController.instance.resetForTest();
      await windowCubit.close();
    });

    NoteData createTwoPagePagedNote() {
      final firstArea = PaperSettings.createNextPagedArea(const []);
      final secondArea = PaperSettings.createNextPagedArea([firstArea]);
      final page = DocumentPage(
        backgrounds: const [],
        areas: [firstArea, secondArea],
        extra: const {kPaperLayoutModeExtraKey: kPaperLayoutModePagedValue},
      );
      return DocumentDefaults.createDocument(name: 'Paged Study', page: page);
    }

    Widget buildProjectHost({
      required NoteData doc,
      String path = 'study/paged.bfly',
      bool showProject = true,
    }) {
      fileSystem.buildTemplateSystem().updateFile('default', doc);
      return MultiRepositoryProvider(
        providers: [
          RepositoryProvider<ButterflyFileSystem>.value(value: fileSystem),
          RepositoryProvider<FontService>(
            create: (context) => FontService(fileSystem),
          ),
          RepositoryProvider<ClipboardManager>.value(
            value: UnsupportedClipboardManager(),
          ),
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsCubit>.value(value: settingsCubit),
            BlocProvider<WindowCubit>.value(value: windowCubit),
          ],
          child: MaterialApp(
            locale: const Locale('ru'),
            theme: getThemeData('Classic', false),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              LeapLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: showProject
                ? ProjectPage(data: doc, location: AssetLocation.local(path))
                : const Scaffold(body: Text('Library')),
          ),
        ),
      );
    }

    Future<void> pumpUntilEditorReady(WidgetTester tester) async {
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1)),
        );
        if (find.byType(EditToolbar).evaluate().isNotEmpty) {
          await tester.pumpAndSettle();
          return;
        }
      }
      fail('Timed out waiting for ProjectPage editor to load');
    }

    testWidgets(
      'applies wakelock on open, clears on dispose, consumes PendingPageJump, and toggles bookmark pill + overlays',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final doc = createTwoPagePagedNote();
        PendingPageJump.setTarget('study/paged.bfly', 1);

        await tester.pumpWidget(buildProjectHost(doc: doc));
        await pumpUntilEditorReady(tester);

        // 1. Keep screen awake enabled while note is open.
        expect(wakelockCalls, isNotEmpty);
        expect(wakelockCalls.last, isTrue);

        // 2. PendingPageJump landed on page 2 / 2 and was consumed.
        expect(PendingPageJump.peekFor('study/paged.bfly'), isNull);
        expect(
          find.byKey(const Key('paged-page-counter-label')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Text>(find.byKey(const Key('paged-page-counter-label')))
              .data,
          '2 / 2',
        );

        // 3. 1-tap bookmark toggle on page 2 (0-based index 1).
        final bookmarkButton = find.byKey(const Key('paged-bookmark-toggle'));
        expect(bookmarkButton, findsOneWidget);
        await tester.tap(bookmarkButton);
        await tester.pumpAndSettle();

        final bloc = BlocProvider.of<DocumentBloc>(
          tester.element(find.byType(EditToolbar)),
        );
        final loaded = bloc.state as DocumentLoadSuccess;
        expect(NoteBookmarksStore.isPageBookmarked(loaded.data, 1), isTrue);

        // 4. Tape overlay mounts ONLY when Tape mode is active and exits on Pen tap.
        expect(find.byType(TapeInteractionOverlay), findsNothing);
        await tester.tap(find.byKey(const Key('pill-tool-tape')));
        await tester.pumpAndSettle();
        expect(find.byType(TapeInteractionOverlay), findsOneWidget);

        await tester.tap(find.byKey(const Key('pill-tool-pen')));
        await tester.pumpAndSettle();
        expect(find.byType(TapeInteractionOverlay), findsNothing);

        // 5. Zoombox overlay + docked panel mount on toggle and close cleanly.
        expect(find.byType(ZoomboxFocusFrameOverlay), findsNothing);
        expect(find.byType(ZoomboxDockedPanel), findsNothing);
        await tester.tap(find.byKey(const Key('pill-tool-zoombox')));
        await tester.pumpAndSettle();
        expect(find.byType(ZoomboxFocusFrameOverlay), findsOneWidget);
        expect(find.byType(ZoomboxDockedPanel), findsOneWidget);

        await tester.tap(find.byKey(const Key('pill-tool-zoombox')));
        await tester.pumpAndSettle();
        expect(find.byType(ZoomboxFocusFrameOverlay), findsNothing);
        expect(find.byType(ZoomboxDockedPanel), findsNothing);

        // 6. AudioBar mounts when Audio tool is toggled ON and hides on toggle OFF.
        expect(find.byType(AudioBar), findsNothing);
        await tester.tap(find.byKey(const Key('pill-tool-audio')));
        await tester.pumpAndSettle();
        expect(find.byType(AudioBar), findsOneWidget);

        await tester.tap(find.byKey(const Key('pill-tool-audio')));
        await tester.pumpAndSettle();
        expect(find.byType(AudioBar), findsNothing);

        // 7. Disposing ProjectPage clears wakelock so Library sleeps normally.
        await tester.pumpWidget(buildProjectHost(doc: doc, showProject: false));
        await tester.pumpAndSettle();
        expect(wakelockCalls.last, isFalse);
      },
    );
  });
}
