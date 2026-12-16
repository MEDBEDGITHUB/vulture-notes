import 'dart:math';

import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/agent_panel/agent_panel.dart';
import 'package:butterfly/views/agent_panel/agent_panel_source.dart';
import 'package:butterfly/views/agent_panel/notebook_agent_source.dart';
import 'package:butterfly/views/sources/sources_hub.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:butterfly_api/butterfly_text.dart' as txt;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

TextElement _textElement(String id, String text, {double y = 40}) {
  return TextElement(
    id: id,
    position: Point(40, y),
    area: txt.TextArea(
      paragraph: txt.TextParagraph(
        textSpans: [txt.InlineSpan.text(text: text)],
      ),
    ),
  );
}

NoteData _createSampleNotebook() {
  final page1 = DocumentPage(
    layers: [
      DocumentLayer(
        id: 'l1',
        content: [
          ImageElement(
            id: 'img-1',
            source: 'assets/worksheet_chem.jpg',
            position: const Point(20, 20),
            width: 400,
            height: 300,
            extra: const {
              'ocr': 'Benzene stabilization energy is 150 kJ/mol',
              'fileName': 'worksheet_chem.jpg',
            },
          ),
          ImageElement(
            id: 'img-2',
            source: 'assets/diagram_ring.png',
            position: const Point(20, 340),
            width: 300,
            height: 200,
          ),
          _textElement('txt-1', 'Electrochemical cell anode oxidation notes'),
        ],
      ),
    ],
  );

  final page2 = DocumentPage(
    layers: [
      DocumentLayer(
        id: 'l2',
        content: [
          ImageElement(
            id: 'img-3',
            source: 'assets/lab_photo.jpg',
            position: const Point(20, 20),
            width: 500,
            height: 350,
          ),
          PdfElement(
            id: 'pdf-1',
            source: 'assets/lecture04.pdf',
            position: const Point(20, 400),
            width: 600,
            height: 800,
          ),
        ],
      ),
    ],
  );

  var data = DocumentDefaults.createDocument(name: 'Chemistry');
  for (final existing in List<String>.from(data.getPages(true))) {
    data = data.removePage(existing);
  }
  data = data.setPage(page1, 'Chemistry 1').$1;
  data = data.setPage(page2, 'Chemistry 2').$1;
  return data;
}

class _StubBackend implements AgentLlmBackend {
  bool called = false;

  @override
  Future<List<AgentAnswer>> answer({
    required String query,
    required List<NotebookPassage> passages,
    required int totalPages,
  }) async {
    called = true;
    return [
      AgentAnswer(
        id: 'backend-1',
        text: 'Backend summary for $query',
        source: AgentSource(
          pageNumber: passages.first.pageNumber,
          quote: passages.first.text,
          pageName: passages.first.pageName,
        ),
      ),
    ];
  }
}

void main() {
  group('SourcesHubView', () {
    testWidgets('renders exact empty copy when notebook has no sources', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: getThemeData('Classic', false),
          home: Scaffold(
            body: SourcesHubView(items: const [], onSelectSource: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(kSourcesHubEmptyText), findsOneWidget);
    });

    testWidgets(
      'lists 3 images + 1 PDF + text with page numbers, filters by filename & OCR, and selects on click',
      (tester) async {
        final doc = _createSampleNotebook();
        SourceItem? selected;

        await tester.pumpWidget(
          MaterialApp(
            theme: getThemeData('Classic', false),
            home: Scaffold(
              body: SizedBox(
                width: 360,
                child: SourcesHubView.fromNoteData(
                  data: doc,
                  onSelectSource: (item) => selected = item,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('worksheet_chem.jpg'), findsOneWidget);
        expect(find.textContaining('diagram_ring.png'), findsOneWidget);
        expect(find.textContaining('lab_photo.jpg'), findsOneWidget);
        expect(find.textContaining('lecture04.pdf'), findsOneWidget);

        // Search by OCR text inside extra['ocr']
        final searchField = find.byType(TextField);
        await tester.enterText(searchField, '150 kJ/mol');
        await tester.pumpAndSettle();

        expect(find.textContaining('worksheet_chem.jpg'), findsOneWidget);
        expect(find.textContaining('lecture04.pdf'), findsNothing);

        // Clicking row jumps/selects item
        await tester.tap(find.textContaining('worksheet_chem.jpg'));
        await tester.pumpAndSettle();
        expect(selected, isNotNull);
        expect(selected!.elementId, 'img-1');
        expect(selected!.pageNumber, 1);
      },
    );
  });

  group('NotebookAgentSource & Live AgentPanel', () {
    test('ask() indexes text & OCR, emits reading status, and returns cited answers', () async {
      final doc = _createSampleNotebook();
      final source = NotebookAgentSource(documentProvider: () => doc);
      addTearDown(source.dispose);

      final states = <AgentPanelState>[];
      source.state.addListener(() => states.add(source.state.value));

      await source.ask('benzene');

      expect(
        states.any(
          (s) => s.isLoading && s.readingStatusLine == 'reading 2 pages',
        ),
        isTrue,
      );
      final finalState = source.state.value;
      expect(finalState.isLoading, isFalse);
      expect(finalState.answers, isNotEmpty);
      expect(finalState.answers.first.hasValidSource, isTrue);
      expect(finalState.answers.first.source!.pageNumber, 1);
      expect(finalState.answers.first.source!.quote, contains('Benzene'));
    });

    test('optional AgentLlmBackend hook is invoked when attached', () async {
      final doc = _createSampleNotebook();
      final backend = _StubBackend();
      final source = NotebookAgentSource(
        documentProvider: () => doc,
        llmBackend: backend,
      );
      addTearDown(source.dispose);

      await source.ask('oxidation');
      expect(backend.called, isTrue);
      expect(
        source.state.value.answers.single.text,
        'Backend summary for oxidation',
      );
    });

    testWidgets(
      'AgentPanel supports Reader/Sources toggle, query input, clickable source citation, and Insert callback',
      (tester) async {
        final doc = _createSampleNotebook();
        final source = NotebookAgentSource(documentProvider: () => doc);
        addTearDown(source.dispose);

        AgentSource? tappedSource;
        AgentAnswer? insertedAnswer;

        await tester.pumpWidget(
          MaterialApp(
            theme: getThemeData('Classic', false),
            home: Scaffold(
              body: AgentPanelHost(
                isOpen: true,
                source: source,
                onCollapse: () {},
                onAsk: (q) => source.ask(q),
                onSourceTap: (s) => tappedSource = s,
                onInsert: (a) => insertedAnswer = a,
                sourcesView: SourcesHubView.fromNoteData(
                  data: doc,
                  onSelectSource: (_) {},
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Sources tab and back to Reader
        await tester.tap(find.byKey(const Key('agent-panel-tab-sources')));
        await tester.pumpAndSettle();
        expect(find.textContaining('lecture04.pdf'), findsOneWidget);

        await tester.tap(find.byKey(const Key('agent-panel-tab-reader')));
        await tester.pumpAndSettle();

        // Ask a real question against the notebook
        await tester.enterText(
          find.byKey(const Key('agent-panel-query-input')),
          'oxidation',
        );
        await tester.tap(find.byKey(const Key('agent-panel-query-submit')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('agent-panel-answers-list')),
          findsOneWidget,
        );
        final firstAnswer = source.state.value.answers.first;

        // Tap clickable citation
        await tester.tap(
          find.byKey(Key('agent-source-link-${firstAnswer.id}')),
        );
        await tester.pumpAndSettle();
        expect(tappedSource?.pageNumber, 1);

        // Tap Insert on suggestion card
        await tester.tap(find.text('Insert').first);
        await tester.pumpAndSettle();
        expect(insertedAnswer?.id, firstAnswer.id);
      },
    );
  });
}
