import 'dart:convert';
import 'dart:math';

import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/dialogs/import/scan_dialog.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/services/llm_backend.dart';
import 'package:butterfly/services/ocr_service.dart';
import 'package:butterfly/services/scan_session.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/agent_panel/agent_panel.dart';
import 'package:butterfly/views/agent_panel/agent_panel_source.dart';
import 'package:butterfly/views/agent_panel/notebook_agent_source.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingDocumentBloc extends Mock implements DocumentBloc {
  final List<DocumentEvent> recordedEvents = [];

  @override
  void add(DocumentEvent event) {
    recordedEvents.add(event);
  }
}

class _MockDocumentLoadSuccess extends Mock implements DocumentLoadSuccess {}

Uint8List _syntheticScanPng({int width = 120, int height = 160}) {
  final image = img.Image(width: width, height: height, numChannels: 3);
  img.fill(image, color: img.ColorRgb8(244, 242, 236));
  img.fillRect(
    image,
    x1: 16,
    y1: 30,
    x2: width - 16,
    y2: 38,
    color: img.ColorRgb8(24, 26, 30),
  );
  return Uint8List.fromList(img.encodePng(image));
}

List<NotebookPassage> _samplePassages() => const [
  NotebookPassage(
    pageNumber: 1,
    pageName: 'Chem 1',
    areaName: 'Page 1',
    elementId: 'el-1',
    bounds: Rect.fromLTWH(20, 40, 300, 60),
    text: 'Benzene stabilization energy is 150 kJ/mol relative to Kekule.',
    sourceLabel: 'Text',
  ),
  NotebookPassage(
    pageNumber: 2,
    pageName: 'Chem 2',
    areaName: 'Page 2',
    elementId: 'el-2',
    bounds: Rect.fromLTWH(20, 120, 400, 200),
    text: 'Prepared 0.1 M phosphate buffer at pH 7.2 for titration run B.',
    sourceLabel: 'OCR',
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    LlmSettingsStore.instance.resetForTest();
    OcrService.instance.resetForTest();
  });

  tearDown(() {
    LlmSettingsStore.instance.resetForTest();
    OcrService.instance.resetForTest();
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(OcrService.channelName),
          null,
        );
  });

  group('LlmConfig & LlmSettingsStore', () {
    test('isConfigured validates provider-specific requirements', () {
      expect(LlmConfig.offline.isConfigured, isFalse);

      expect(
        const LlmConfig(provider: LlmProvider.gemini, apiKey: '').isConfigured,
        isFalse,
      );
      expect(
        const LlmConfig(
          provider: LlmProvider.gemini,
          apiKey: 'AIza-test-key',
        ).isConfigured,
        isTrue,
      );

      // Default OpenAI endpoint requires an API key
      expect(
        const LlmConfig(
          provider: LlmProvider.openaiCompatible,
          apiKey: '',
        ).isConfigured,
        isFalse,
      );
      expect(
        const LlmConfig(
          provider: LlmProvider.openaiCompatible,
          apiKey: 'sk-test',
        ).isConfigured,
        isTrue,
      );
      // Local OpenAI-compatible server can omit API key
      expect(
        const LlmConfig(
          provider: LlmProvider.openaiCompatible,
          baseUrl: 'http://localhost:1234',
          model: 'qwen2.5',
        ).isConfigured,
        isTrue,
      );

      // Ollama requires only baseUrl + model (defaults cover both)
      expect(
        const LlmConfig(provider: LlmProvider.ollama).isConfigured,
        isTrue,
      );
    });

    test(
      'LlmSettingsStore persists to SharedPreferences and reloads',
      () async {
        SharedPreferences.setMockInitialValues({});
        const saved = LlmConfig(
          provider: LlmProvider.openaiCompatible,
          apiKey: 'sk-roundtrip',
          baseUrl: 'https://openrouter.ai/api/v1',
          model: 'openai/gpt-4o-mini',
        );

        await LlmSettingsStore.instance.save(saved);
        expect(LlmSettingsStore.instance.current, saved);

        // Simulate fresh launch while SharedPreferences keeps stored value
        LlmSettingsStore.instance.resetForTest();
        expect(LlmSettingsStore.instance.current, LlmConfig.offline);

        final reloaded = await LlmSettingsStore.instance.ensureLoaded();
        expect(reloaded, saved);
        expect(LlmSettingsStore.instance.current, saved);
      },
    );
  });

  group('HttpAgentLlmBackend', () {
    test(
      'returns empty list without HTTP call when provider is none',
      () async {
        var httpCalled = false;
        final backend = HttpAgentLlmBackend(
          configProvider: () => LlmConfig.offline,
          httpPost:
              (uri, {required headers, required body, required timeout}) async {
                httpCalled = true;
                return const LlmHttpResponse(statusCode: 200, body: '{}');
              },
        );

        final answers = await backend.answer(
          query: 'benzene',
          passages: _samplePassages(),
          totalPages: 2,
        );
        expect(answers, isEmpty);
        expect(httpCalled, isFalse);
      },
    );

    test(
      'Gemini generateContent formats page passages & parses strict cited JSON',
      () async {
        Uri? capturedUri;
        String? capturedBody;

        final backend = HttpAgentLlmBackend(
          configProvider: () => const LlmConfig(
            provider: LlmProvider.gemini,
            apiKey: 'gemini-secret',
            model: 'gemini-2.5-flash',
          ),
          httpPost:
              (uri, {required headers, required body, required timeout}) async {
                capturedUri = uri;
                capturedBody = body;
                final modelJson = jsonEncode({
                  'answers': [
                    {
                      'text': 'Benzene is stabilized by 150 kJ/mol.',
                      'page': 1,
                      'quote': 'Benzene stabilization energy is 150 kJ/mol',
                      'suggestion': 'Benzene stabilization: 150 kJ/mol.',
                    },
                    {
                      // Sourceless answer must be filtered out strictly
                      'text': 'Hallucinated answer without quote',
                      'page': 1,
                      'quote': '   ',
                    },
                    {
                      // Invalid page 0 must be filtered out
                      'text': 'Invalid page answer',
                      'page': 0,
                      'quote': 'Some quote',
                    },
                  ],
                });
                return LlmHttpResponse(
                  statusCode: 200,
                  body: jsonEncode({
                    'candidates': [
                      {
                        'content': {
                          'parts': [
                            {'text': modelJson},
                          ],
                        },
                      },
                    ],
                  }),
                );
              },
        );

        final answers = await backend.answer(
          query: 'What is benzene stabilization energy?',
          passages: _samplePassages(),
          totalPages: 2,
        );

        expect(
          capturedUri.toString(),
          contains('/v1beta/models/gemini-2.5-flash:generateContent'),
        );
        expect(capturedUri!.queryParameters['key'], 'gemini-secret');
        expect(capturedBody, contains('[Page 1 | Text]'));
        expect(capturedBody, contains('[Page 2 | OCR]'));

        expect(answers, hasLength(1));
        final first = answers.single;
        expect(first.hasValidSource, isTrue);
        expect(first.text, 'Benzene is stabilized by 150 kJ/mol.');
        expect(first.source!.pageNumber, 1);
        expect(first.source!.pageName, 'Chem 1');
        expect(first.source!.elementId, 'el-1');
        expect(first.source!.quote, contains('150 kJ/mol'));
        expect(first.suggestion, 'Benzene stabilization: 150 kJ/mol.');
      },
    );

    test('OpenAI-compatible calls /v1/chat/completions with Bearer auth & strips markdown code fences', () async {
      Uri? capturedUri;
      Map<String, String>? capturedHeaders;

      final backend = HttpAgentLlmBackend(
        configProvider: () => const LlmConfig(
          provider: LlmProvider.openaiCompatible,
          apiKey: 'sk-openai-123',
          baseUrl: 'https://api.openai.com',
          model: 'gpt-4o-mini',
        ),
        httpPost:
            (uri, {required headers, required body, required timeout}) async {
              capturedUri = uri;
              capturedHeaders = headers;
              return LlmHttpResponse(
                statusCode: 200,
                body: jsonEncode({
                  'choices': [
                    {
                      'message': {
                        'content': '```json\n{"answers":[{"text":"Run B used pH 7.2 buffer.","page":2,"quote":"0.1 M phosphate buffer at pH 7.2"}]}\n```',
                      },
                    },
                  ],
                }),
              );
            },
      );

      final answers = await backend.answer(
        query: 'buffer pH',
        passages: _samplePassages(),
        totalPages: 2,
      );

      expect(
        capturedUri.toString(),
        'https://api.openai.com/v1/chat/completions',
      );
      expect(capturedHeaders?['Authorization'], 'Bearer sk-openai-123');
      expect(answers, hasLength(1));
      expect(answers.single.source!.pageNumber, 2);
      expect(answers.single.source!.elementId, 'el-2');
    });

    test('Ollama calls /api/chat & parses cited text lines while dropping uncited prose', () async {
      Uri? capturedUri;
      Map<String, dynamic>? decodedBody;

      final backend = HttpAgentLlmBackend(
        configProvider: () => const LlmConfig(
          provider: LlmProvider.ollama,
          baseUrl: 'http://localhost:11434/',
          model: 'llama3.2',
        ),
        httpPost:
            (uri, {required headers, required body, required timeout}) async {
              capturedUri = uri;
              decodedBody = jsonDecode(body) as Map<String, dynamic>;
              return LlmHttpResponse(
                statusCode: 200,
                body: jsonEncode({
                  'message': {
                    'content':
                        '- Titration run B used phosphate buffer (page 2 · "0.1 M phosphate buffer at pH 7.2")\n'
                        '- This uncited sentence must never be emitted.',
                  },
                }),
              );
            },
      );

      final answers = await backend.answer(
        query: 'buffer',
        passages: _samplePassages(),
        totalPages: 2,
      );

      expect(capturedUri.toString(), 'http://localhost:11434/api/chat');
      expect(decodedBody?['stream'], isFalse);
      expect(decodedBody?['model'], 'llama3.2');
      expect(answers, hasLength(1));
      expect(answers.single.hasValidSource, isTrue);
      expect(answers.single.source!.pageNumber, 2);
    });

    test('never emits sourceless answers even for malformed or out-of-range responses', () {
      final parsed = HttpAgentLlmBackend.parseCitedAnswers(
        rawContent: jsonEncode({
          'answers': [
            {'text': 'No source at all'},
            {'text': 'Out of range page', 'page': 99, 'quote': 'something'},
            {'text': 'Negative page', 'page': -1, 'quote': 'something'},
            {'text': 'Empty quote', 'page': 1, 'quote': ''},
          ],
        }),
        passages: _samplePassages(),
        totalPages: 2,
      );
      expect(parsed, isEmpty);

      final plainProse = HttpAgentLlmBackend.parseCitedAnswers(
        rawContent: 'Here is a generic answer without any page citation.',
        passages: _samplePassages(),
        totalPages: 2,
      );
      expect(plainProse, isEmpty);
    });

    test(
      'HTTP errors return empty so NotebookAgentSource falls back offline',
      () async {
        var doc = DocumentDefaults.createDocument(name: 'Fallback');
        final existing = List<String>.from(doc.getPages(true));
        for (final p in existing) {
          doc = doc.removePage(p);
        }
        doc = doc
            .setPage(
              DocumentPage(
                layers: [
                  DocumentLayer(
                    id: 'l1',
                    content: [
                      ImageElement(
                        id: 'scan-ocr-1',
                        source: 'scan_1.jpg',
                        position: const Point(0, 0),
                        width: 400,
                        height: 300,
                        extra: const {
                          'ocr': 'Titration endpoint reached at pH 7.2',
                        },
                      ),
                    ],
                  ),
                ],
              ),
              'Page 1',
            )
            .$1;

        final failingBackend = HttpAgentLlmBackend(
          configProvider: () =>
              const LlmConfig(provider: LlmProvider.gemini, apiKey: 'key'),
          httpPost:
              (uri, {required headers, required body, required timeout}) async {
                return const LlmHttpResponse(
                  statusCode: 500,
                  body: 'Server error',
                );
              },
        );

        final source = NotebookAgentSource(
          documentProvider: () => doc,
          llmBackend: failingBackend,
        );
        addTearDown(source.dispose);

        await source.ask('titration');
        expect(source.state.value.answers, isNotEmpty);
        expect(
          source.state.value.answers.first.source!.quote,
          contains('pH 7.2'),
        );
      },
    );
  });

  group('LLM settings dialog & AgentPanel gear button', () {
    testWidgets(
      'AgentPanel renders gear button only when onOpenSettings is provided and opens settings dialog',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final source = StubAgentPanelSource();
        addTearDown(source.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: getThemeData('Classic', false),
            home: Scaffold(
              body: Builder(
                builder: (context) => AgentPanelHost(
                  isOpen: true,
                  source: source,
                  onCollapse: () {},
                  onOpenSettings: () => showLlmSettingsDialog(context),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('agent-panel-llm-settings')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('agent-panel-llm-settings')));
        await tester.pumpAndSettle();

        // Switch from Offline to Gemini and fill in API key
        await tester.tap(find.byKey(const Key('llm-provider-gemini')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('llm-base-url-input')), findsOneWidget);
        expect(find.byKey(const Key('llm-model-input')), findsOneWidget);
        expect(find.byKey(const Key('llm-api-key-input')), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('llm-api-key-input')),
          'AIza-user-key',
        );
        await tester.tap(find.byKey(const Key('llm-settings-save')));
        await tester.pumpAndSettle();

        expect(LlmSettingsStore.instance.current.provider, LlmProvider.gemini);
        expect(LlmSettingsStore.instance.current.apiKey, 'AIza-user-key');
        expect(
          LlmSettingsStore.instance.current.effectiveModel,
          'gemini-2.5-flash',
        );
      },
    );
  });

  group('OcrService & Scanner OCR integration', () {
    test('returns null cleanly on empty bytes, non-iOS platforms, and MissingPluginException on iOS', () async {
      expect(await OcrService.instance.recognizeText(Uint8List(0)), isNull);

      final bytes = _syntheticScanPng();
      // Unsupported platform returns null immediately without channel call
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(await OcrService.instance.recognizeText(bytes), isNull);

      // On iOS with MissingPluginException -> caught and returns null
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel(OcrService.channelName),
            (_) async => throw MissingPluginException('not registered'),
          );
      expect(await OcrService.instance.recognizeText(bytes), isNull);
    });

    test(
      'invokes MethodChannel ru.tgrk.vulturenotes/ocr recognizeText on iOS',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        final sample = _syntheticScanPng();
        String? calledMethod;
        Uint8List? receivedBytes;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel(OcrService.channelName),
              (call) async {
                calledMethod = call.method;
                receivedBytes = call.arguments as Uint8List?;
                return '  Привет, мир!\nBenzene ring  ';
              },
            );

        final text = await OcrService.instance.recognizeText(sample);
        expect(calledMethod, 'recognizeText');
        expect(receivedBytes, orderedEquals(sample));
        expect(text, 'Привет, мир!\nBenzene ring');
      },
    );

    test('debugRecognizerOverride handles success, errors, and timeouts gracefully', () async {
      final sample = _syntheticScanPng();

      OcrService.instance.debugRecognizerOverride = (_) async => '  Line 1  ';
      expect(await OcrService.instance.recognizeText(sample), 'Line 1');

      OcrService.instance.debugRecognizerOverride = (_) async =>
          throw StateError('Vision error');
      expect(await OcrService.instance.recognizeText(sample), isNull);

      OcrService.instance.debugRecognizerOverride = (_) =>
          Future<String?>.delayed(
            const Duration(milliseconds: 200),
            () => 'late',
          );
      expect(
        await OcrService.instance.recognizeText(
          sample,
          timeout: const Duration(milliseconds: 20),
        ),
        isNull,
      );
    });

    test('ScannedPageResult.copyWithOcr and insertScannedPagesIntoDocument store extra[ocr]', () {
      final raw = _syntheticScanPng();
      final base = processScannedPage(
        rawBytes: raw,
        quad: ScanQuad.full,
        mode: ScanCleanMode.paper,
      );
      expect(base.ocrText, isNull);

      final withOcr = base.copyWithOcr('  Закон сохранения энергии  ');
      expect(withOcr.ocrText, 'Закон сохранения энергии');
      expect(withOcr.copyWithOcr('   ').ocrText, isNull);

      final bloc = _RecordingDocumentBloc();
      final state = _MockDocumentLoadSuccess();
      final emptyPage = DocumentPage();
      when(() => bloc.state).thenReturn(state);
      when(() => state.page).thenReturn(emptyPage);
      when(() => state.pageName).thenReturn('Physics');
      when(() => state.currentLayer).thenReturn('default');
      when(() => state.currentCollection).thenReturn('');

      final elements = insertScannedPagesIntoDocument(bloc, [
        withOcr,
        base,
      ], position: const Offset(10, 20));

      expect(elements, hasLength(2));
      expect(elements[0].extra['scan'], isA<Map<String, dynamic>>());
      expect(elements[0].extra['ocr'], 'Закон сохранения энергии');
      expect(elements[1].extra['scan'], isA<Map<String, dynamic>>());
      expect(elements[1].extra.containsKey('ocr'), isFalse);

      // Inserted OCR element is immediately discoverable by indexNotebookDocument
      var doc = DocumentDefaults.createDocument(name: 'Physics');
      for (final p in List<String>.from(doc.getPages(true))) {
        doc = doc.removePage(p);
      }
      doc = doc
          .setPage(
            DocumentPage(
              layers: [DocumentLayer(id: 'l1', content: elements)],
            ),
            'Physics',
          )
          .$1;
      final index = indexNotebookDocument(doc);
      expect(
        index.passages.any(
          (p) =>
              p.sourceLabel == 'OCR' &&
              p.text.contains('Закон сохранения энергии'),
        ),
        isTrue,
      );
    });

    testWidgets(
      'ScanDialog Review screen runs OCR on Insert by default and respects OCR toggle',
      (tester) async {
        final sample = _syntheticScanPng();
        var ocrCalls = 0;
        OcrService.instance.debugRecognizerOverride = (_) async {
          ocrCalls++;
          return 'Scanned worksheet formula E = mc^2';
        };

        List<ScannedPageResult>? insertedWithOcr;
        List<ScannedPageResult>? insertedWithoutOcr;

        await tester.pumpWidget(
          MaterialApp(
            theme: getThemeData('Classic', false),
            home: Builder(
              builder: (context) => Scaffold(
                body: Column(
                  children: [
                    ElevatedButton(
                      onPressed: () async {
                        insertedWithOcr = await showScanDialog(
                          context,
                          forceCameraUnavailable: true,
                          initialPages: [
                            ScannedPageDraft(id: 'p1', rawBytes: sample),
                          ],
                        );
                      },
                      child: const Text('Open1'),
                    ),
                    ElevatedButton(
                      onPressed: () async {
                        insertedWithoutOcr = await showScanDialog(
                          context,
                          forceCameraUnavailable: true,
                          initialPages: [
                            ScannedPageDraft(id: 'p2', rawBytes: sample),
                          ],
                        );
                      },
                      child: const Text('Open2'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        // First flow: OCR default ON
        await tester.tap(find.text('Open1'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('scan-ocr-toggle')), findsOneWidget);
        expect(find.text('OCR: On'), findsOneWidget);

        await tester.tap(find.byKey(const Key('scan-insert-button')));
        await tester.pumpAndSettle();

        expect(ocrCalls, 1);
        expect(
          insertedWithOcr?.single.ocrText,
          'Scanned worksheet formula E = mc^2',
        );

        // Second flow: Toggle OCR OFF before inserting
        await tester.tap(find.text('Open2'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('scan-ocr-toggle')));
        await tester.pumpAndSettle();
        expect(find.text('OCR: Off'), findsOneWidget);

        await tester.tap(find.byKey(const Key('scan-insert-button')));
        await tester.pumpAndSettle();

        expect(ocrCalls, 1);
        expect(insertedWithoutOcr?.single.ocrText, isNull);
      },
    );
  });
}
