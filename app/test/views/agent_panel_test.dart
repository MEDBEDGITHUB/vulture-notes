import 'package:butterfly/theme.dart';
import 'package:butterfly/views/agent_panel/agent_panel.dart';
import 'package:butterfly/views/agent_panel/agent_panel_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Widget buildHarness({
    required AgentPanelSource source,
    required ValueNotifier<bool> isOpen,
    ThemeMode themeMode = ThemeMode.light,
    ValueChanged<AgentAnswer>? onInsert,
    ValueChanged<AgentAnswer>? onDismiss,
    Size viewportSize = const Size(1200, 800),
  }) {
    return MaterialApp(
      themeMode: themeMode,
      theme: getThemeData('Classic', false),
      darkTheme: getThemeData('Classic', true),
      home: MediaQuery(
        data: MediaQueryData(size: viewportSize),
        child: Scaffold(
          body: SizedBox(
            width: viewportSize.width,
            height: viewportSize.height,
            child: ValueListenableBuilder<bool>(
              valueListenable: isOpen,
              builder: (context, open, _) => AgentPanelHost(
                isOpen: open,
                source: source,
                onCollapse: () => isOpen.value = false,
                onInsert: onInsert,
                onDismiss: onDismiss,
                child: LayoutBuilder(
                  builder: (context, constraints) => Container(
                    key: const Key('test-canvas'),
                    color: NoteColors.of(context).canvasBg,
                    alignment: Alignment.center,
                    child: Text(
                      'canvas:${constraints.maxWidth.toInt()}',
                      key: const Key('test-canvas-width'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  group('AgentPanel', () {
    testWidgets(
      'opens at 360 px on the right, reflows canvas without overlap, and collapses cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final source = StubAgentPanelSource();
        final isOpen = ValueNotifier<bool>(false);
        addTearDown(source.dispose);
        addTearDown(isOpen.dispose);

        await tester.pumpWidget(buildHarness(source: source, isOpen: isOpen));

        // Closed: canvas spans the full 1200 px width and panel is absent.
        expect(find.byType(AgentPanel), findsNothing);
        expect(
          tester.getSize(find.byKey(const Key('test-canvas'))).width,
          1200,
        );
        expect(find.text('canvas:1200'), findsOneWidget);

        // Open: panel takes 360 px on the right and canvas reflows to 840 px.
        isOpen.value = true;
        await tester.pumpAndSettle();

        expect(find.byType(AgentPanel), findsOneWidget);
        final canvasRect = tester.getRect(find.byKey(const Key('test-canvas')));
        final panelRect = tester.getRect(find.byType(AgentPanel));

        expect(panelRect.width, kAgentPanelWidth);
        expect(canvasRect.width, 1200 - kAgentPanelWidth);
        expect(find.text('canvas:840'), findsOneWidget);
        // Panel sits beside the canvas with zero overlap.
        expect(canvasRect.right, panelRect.left);
        expect(panelRect.right, 1200);

        // Collapse via the header collapse button.
        await tester.tap(find.byKey(const Key('agent-panel-collapse')));
        await tester.pumpAndSettle();

        expect(find.byType(AgentPanel), findsNothing);
        expect(
          tester.getSize(find.byKey(const Key('test-canvas'))).width,
          1200,
        );
        expect(find.text('canvas:1200'), findsOneWidget);
      },
    );

    testWidgets('uses NoteColors tokens in both light and dark themes', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final source = StubAgentPanelSource();
      final isOpen = ValueNotifier<bool>(true);
      addTearDown(source.dispose);
      addTearDown(isOpen.dispose);

      for (final entry in [
        (ThemeMode.light, NoteColors.light),
        (ThemeMode.dark, NoteColors.dark),
      ]) {
        await tester.pumpWidget(
          buildHarness(source: source, isOpen: isOpen, themeMode: entry.$1),
        );
        await tester.pumpAndSettle();

        final panelSurface = tester.widget<DecoratedBox>(
          find.byKey(const Key('agent-panel-surface')),
        );
        final panelDecoration = panelSurface.decoration as BoxDecoration;
        expect(panelDecoration.color, entry.$2.surface);
        expect(
          panelDecoration.border,
          Border(left: BorderSide(color: entry.$2.border)),
        );
        expect(panelDecoration.gradient, isNull);
        expect(panelDecoration.boxShadow, isNull);

        final suggestionContainer = tester.widget<Container>(
          find.byKey(const Key('agent-panel-suggestion-card')),
        );
        final suggestionDecoration =
            suggestionContainer.decoration! as BoxDecoration;
        expect(suggestionDecoration.color, entry.$2.surfaceSunken);
        expect(suggestionDecoration.border, Border.all(color: entry.$2.border));

        final insertButton = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Insert'),
        );
        expect(
          insertButton.style?.backgroundColor?.resolve({}),
          entry.$2.accent,
        );

        final firstSource = tester.widget<Text>(
          find.text(
            StubAgentPanelSource.defaultAnswers.first.source!.formatted,
          ),
        );
        expect(firstSource.style?.color, entry.$2.accent);
      }
    });

    testWidgets(
      'header has only title and collapse button; stub renders 3 sourced answers with Insert/Dismiss',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final source = StubAgentPanelSource();
        final isOpen = ValueNotifier<bool>(true);
        addTearDown(source.dispose);
        addTearDown(isOpen.dispose);

        AgentAnswer? inserted;
        AgentAnswer? dismissed;

        await tester.pumpWidget(
          buildHarness(
            source: source,
            isOpen: isOpen,
            onInsert: (answer) => inserted = answer,
            onDismiss: (answer) => dismissed = answer,
          ),
        );
        await tester.pumpAndSettle();

        // Header: title + collapse button, nothing else.
        expect(find.text('Reader'), findsOneWidget);
        expect(find.byKey(const Key('agent-panel-collapse')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AgentPanel),
            matching: find.byType(IconButton),
          ),
          findsOneWidget,
        );

        // All 3 fixed stub answers and their formatted source lines are shown.
        expect(StubAgentPanelSource.defaultAnswers.length, 3);
        for (final answer in StubAgentPanelSource.defaultAnswers) {
          expect(find.text(answer.text), findsOneWidget);
          expect(find.text(answer.source!.formatted), findsOneWidget);
        }

        // Suggestion card actions: Insert and Dismiss.
        expect(
          find.byKey(const Key('agent-panel-suggestion-card')),
          findsOneWidget,
        );
        expect(find.text('Insert'), findsOneWidget);
        expect(find.text('Dismiss'), findsOneWidget);

        await tester.tap(find.text('Insert'));
        await tester.pump();
        expect(inserted?.id, 'stub-2');

        await tester.tap(find.text('Dismiss'));
        await tester.pumpAndSettle();
        expect(dismissed?.id, 'stub-2');
        expect(
          find.byKey(const Key('agent-panel-suggestion-card')),
          findsNothing,
        );
      },
    );

    testWidgets('widget refuses to render answers without a valid source', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final source = StubAgentPanelSource(
        initialState: const AgentPanelState.ready([
          AgentAnswer(
            id: 'valid',
            text: 'Valid sourced answer.',
            source: AgentSource(pageNumber: 7, quote: 'Measured at 298 K.'),
          ),
          AgentAnswer(
            id: 'no-source',
            text: 'Unsourced hallucination that must not render.',
          ),
          AgentAnswer(
            id: 'empty-quote',
            text: 'Answer with blank quote must not render.',
            source: AgentSource(pageNumber: 3, quote: '   '),
          ),
          AgentAnswer(
            id: 'bad-page',
            text: 'Answer with page 0 must not render.',
            source: AgentSource(pageNumber: 0, quote: 'Some quote.'),
          ),
        ]),
      );
      final isOpen = ValueNotifier<bool>(true);
      addTearDown(source.dispose);
      addTearDown(isOpen.dispose);

      await tester.pumpWidget(buildHarness(source: source, isOpen: isOpen));
      await tester.pumpAndSettle();

      expect(find.text('Valid sourced answer.'), findsOneWidget);
      expect(find.text('page 7 · "Measured at 298 K."'), findsOneWidget);
      expect(
        find.text('Unsourced hallucination that must not render.'),
        findsNothing,
      );
      expect(
        find.text('Answer with blank quote must not render.'),
        findsNothing,
      );
      expect(find.text('Answer with page 0 must not render.'), findsNothing);

      // If only sourceless answers remain, none render and empty state shows.
      source.updateState(
        const AgentPanelState.ready([
          AgentAnswer(id: 'only-sourceless', text: 'Must never appear.'),
        ]),
      );
      await tester.pumpAndSettle();

      expect(find.text('Must never appear.'), findsNothing);
      expect(find.byKey(const Key('agent-panel-empty-state')), findsOneWidget);
    });

    testWidgets(
      'shows single reading status line without any spinner while loading',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final source = StubAgentPanelSource(
          initialState: const AgentPanelState.loading(pageCount: 14),
        );
        final isOpen = ValueNotifier<bool>(true);
        addTearDown(source.dispose);
        addTearDown(isOpen.dispose);

        await tester.pumpWidget(buildHarness(source: source, isOpen: isOpen));
        await tester.pump();

        expect(find.text('reading 14 pages'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(find.byType(ProgressIndicator), findsNothing);
      },
    );

    testWidgets(
      'shows single-line empty state with no illustrations or icons',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final source = StubAgentPanelSource(
          initialState: const AgentPanelState.empty(),
        );
        final isOpen = ValueNotifier<bool>(true);
        addTearDown(source.dispose);
        addTearDown(isOpen.dispose);

        await tester.pumpWidget(buildHarness(source: source, isOpen: isOpen));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('agent-panel-empty-state')),
          findsOneWidget,
        );
        expect(
          find.text('Reads your notebook and answers with page sources.'),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(AgentPanel),
            matching: find.byType(Image),
          ),
          findsNothing,
        );
      },
    );
  });
}
