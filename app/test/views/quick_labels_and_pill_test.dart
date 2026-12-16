import 'dart:async';

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/models/viewport.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/edit.dart';
import 'package:butterfly/views/toolbar/components.dart';
import 'package:butterfly/views/toolbar/quick_labels_bar.dart';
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
    registerFallbackValue(const ElementsCreated([]));
  });

  group('QuickLabelsBar & Stamp Snap Toggle', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      StampSnapController.instance.resetForTest(enabled: true);
    });

    tearDown(() {
      StampSnapController.instance.resetForTest(enabled: true);
    });

    testWidgets('QuickLabelsBar inserts editable TextElement snapped to 8 px', (
      tester,
    ) async {
      TextElement? created;
      StampSnapController.instance.lastPlacedStampCenter = const Offset(
        104,
        200,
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
          home: Scaffold(
            body: QuickLabelsBar(onLabelCreated: (el) => created = el),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('quick-labels-bar')), findsOneWidget);
      await tester.tap(find.byKey(const Key('quick-label-stereometry-α')));
      await tester.pumpAndSettle();

      expect(created, isNotNull);
      expect(created!.area.paragraph.text, 'α');
      expect(created!.position.x % 8, closeTo(0, 0.001));
      expect(created!.position.y % 8, closeTo(0, 0.001));

      await tester.tap(find.byKey(const Key('quick-label-chemistry-–COOH')));
      await tester.pumpAndSettle();
      expect(created!.area.paragraph.text, '–COOH');
    });

    testWidgets('StampPickerPopover exposes Labels tab and Snap 8px toggle', (
      tester,
    ) async {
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
            body: Center(
              child: StampPickerPopover(
                currentTool: StampTool(),
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      final snapToggle = find.byKey(const Key('stamp-snap-toggle'));
      expect(snapToggle, findsOneWidget);
      expect(StampSnapController.instance.snapEnabled.value, isTrue);

      await tester.tap(snapToggle);
      await tester.pump();
      expect(StampSnapController.instance.snapEnabled.value, isFalse);

      await tester.tap(find.byKey(const Key('stamp-tab-quick-labels')));
      await tester.pump();
      expect(find.byKey(const Key('quick-labels-bar')), findsOneWidget);
    });
  });

  group('EditToolbar Multi-Pen Slots & Adaptive Compact Pill', () {
    late _MockDocumentBloc bloc;
    late _MockSettingsCubit settingsCubit;
    late _MockWindowCubit windowCubit;
    late TransformCubit transformCubit;
    late EditorController controller;
    late _MockFileSystem fileSystem;
    late List<DocumentEvent> events;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      PenPresetsController.instance.resetForTest();

      bloc = _MockDocumentBloc();
      settingsCubit = _MockSettingsCubit();
      windowCubit = _MockWindowCubit();
      transformCubit = TransformCubit(1.0);
      fileSystem = _MockFileSystem();
      events = [];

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

      final doc = DocumentDefaults.createDocument(name: 'Physics');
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
        events.add(event);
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
        }
      });
    });

    Widget buildToolbarApp({required double width}) {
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
            theme: getThemeData('Classic', false),
            localizationsDelegates: const [
              ...AppLocalizations.localizationsDelegates,
              LeapLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: const EditToolbar(isMobile: false),
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets(
      'wide width (>= 520 px) shows 3 customizable pen slots; tap applies & long-press saves',
      (tester) async {
        await tester.pumpWidget(buildToolbarApp(width: 900));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('pill-pen-slot-0')), findsOneWidget);
        expect(find.byKey(const Key('pill-pen-slot-1')), findsOneWidget);
        expect(find.byKey(const Key('pill-pen-slot-2')), findsOneWidget);
        expect(
          find.byKey(const Key('pill-compact-style-button')),
          findsNothing,
        );

        // Tap slot 1 (blue 2.2 px) while Pen is active — both DocumentBloc AND
        // active PenHandler must immediately reflect the new blue color & width.
        await tester.tap(find.byKey(const Key('pill-pen-slot-1')));
        await tester.pumpAndSettle();
        final changed =
            events.whereType<ToolsChanged>().last.tools.single as PenTool;
        expect(changed.property.strokeWidth, closeTo(2.2, 0.01));
        final handlerPen = controller.toolCubit.state.handler.data as PenTool;
        expect(handlerPen.property.strokeWidth, closeTo(2.2, 0.01));
        expect(
          handlerPen.property.paint.previewColor,
          changed.property.paint.previewColor,
        );

        // Tap red color dot while Pen is active — active PenHandler must update immediately.
        await tester.tap(find.byKey(const Key('pill-color-dot-2')));
        await tester.pumpAndSettle();
        final redTool =
            events.whereType<ToolsChanged>().last.tools.single as PenTool;
        final redHandlerPen =
            controller.toolCubit.state.handler.data as PenTool;
        expect(
          redHandlerPen.property.paint.previewColor,
          redTool.property.paint.previewColor,
        );

        // Change width to 6.0 and long-press slot 2 to save
        await tester.tap(find.byKey(const Key('pill-width-dot-2')));
        await tester.pumpAndSettle();
        await tester.longPress(find.byKey(const Key('pill-pen-slot-2')));
        await tester.pumpAndSettle();

        expect(
          PenPresetsController.instance.slots.value[2].strokeWidth,
          closeTo(6.0, 0.01),
        );
      },
    );

    testWidgets(
      'narrow width (< 520 px) switches to compact style button with zero overflow',
      (tester) async {
        await tester.pumpWidget(buildToolbarApp(width: 420));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('pill-compact-style-button')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('pill-pen-slot-0')), findsNothing);
        expect(find.byKey(const Key('pill-color-dot-0')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
