import 'dart:convert';
import 'dart:io';

import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/services/audio_service.dart';
import 'package:butterfly/services/audio_transcription.dart';
import 'package:butterfly/services/llm_backend.dart';
import 'package:butterfly/services/wakelock_service.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/agent_panel/notebook_agent_source.dart';
import 'package:butterfly/views/audio/audio_bar.dart';
import 'package:butterfly/views/sources/sources_hub.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHttpClient extends http.BaseClient {
  final Future<http.Response> Function(http.BaseRequest request, String body)
  onRequest;
  final List<http.BaseRequest> capturedRequests = [];
  final List<String> capturedBodies = [];

  _FakeHttpClient(this.onRequest);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    capturedRequests.add(request);
    final bytes = await request.finalize().toBytes();
    final body = utf8.decode(bytes, allowMalformed: true);
    capturedBodies.add(body);
    final response = await onRequest(request, body);
    return http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode(response.body)),
      response.statusCode,
      headers: response.headers,
      request: request,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    WakelockService.instance.resetForTest();
    AudioSessionController.instance.resetForTest();
    LlmSettingsStore.instance.resetForTest();
  });

  tearDown(() {
    WakelockService.instance.resetForTest();
    AudioSessionController.instance.resetForTest();
    LlmSettingsStore.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(WakelockService.channelName),
          null,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(AudioSessionController.channelName),
          null,
        );
  });

  group('WakelockService', () {
    test('defaults preference to true and persists toggle cleanly', () async {
      SharedPreferences.setMockInitialValues({});
      final platformCalls = <bool>[];
      WakelockService.instance.debugPlatformHandler = (enabled) async {
        platformCalls.add(enabled);
      };

      expect(await WakelockService.instance.isPreferenceEnabled(), isTrue);
      expect(WakelockService.instance.isScreenAwake, isFalse);

      // Opening a note engages wakelock because preference defaults to true.
      await WakelockService.instance.applyForActiveNote();
      expect(WakelockService.instance.isScreenAwake, isTrue);
      expect(platformCalls, [true]);

      // Toggling preference off while in note immediately releases wakelock.
      await WakelockService.instance.setPreferenceEnabled(false);
      expect(WakelockService.instance.preferenceEnabled, isFalse);
      expect(WakelockService.instance.isScreenAwake, isFalse);
      expect(platformCalls, [true, false]);

      // Closing note keeps wakelock off.
      await WakelockService.instance.setScreenAwake(false);
      expect(WakelockService.instance.isNoteActive, isFalse);

      // Toggling preference back to true while in library must NOT turn screen awake on!
      platformCalls.clear();
      await WakelockService.instance.setPreferenceEnabled(true);
      expect(WakelockService.instance.preferenceEnabled, isTrue);
      expect(WakelockService.instance.isScreenAwake, isFalse);
      expect(platformCalls, isEmpty);

      // Fresh reload from SharedPreferences preserves saved value.
      WakelockService.instance.resetForTest();
      expect(await WakelockService.instance.isPreferenceEnabled(), isTrue);
    });

    test(
      'invokes MethodChannel safely and tolerates MissingPluginException',
      () async {
        final channelCalls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel(WakelockService.channelName),
              (call) async {
                channelCalls.add(call);
                return true;
              },
            );

        await WakelockService.instance.setScreenAwake(true);
        await WakelockService.instance.setScreenAwake(false);

        expect(channelCalls.length, 2);
        expect(channelCalls[0].method, 'setEnabled');
        expect((channelCalls[0].arguments as Map)['enabled'], isTrue);
        expect((channelCalls[1].arguments as Map)['enabled'], isFalse);

        // Clear handler -> MissingPluginException must be swallowed cleanly.
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel(WakelockService.channelName),
              null,
            );
        await expectLater(
          WakelockService.instance.setScreenAwake(true),
          completes,
        );
      },
    );
  });

  group('NoteAudioStore (.bfly round-trip)', () {
    test('persists vulture_audio.json and .m4a bytes across export/reload', () {
      var data = DocumentDefaults.createDocument(name: 'Physics Lecture');
      final meta = AudioRecordingMeta(
        id: 'lec01',
        assetName: NoteAudioStore.assetNameForId('lec01'),
        title: 'Лекция 1: Термодинамика',
        createdAt: DateTime.utc(2026, 12, 16, 10, 0),
        durationMs: 125000,
        markers: const [
          AudioMarker(id: 'm1', positionMs: 15000, label: 'Первое начало'),
          AudioMarker(id: 'm2', positionMs: 80000, label: 'Энтропия'),
        ],
        transcript: const [
          TranscriptSegment(
            startMs: 0,
            endMs: 12000,
            text: 'Сегодня разберем законы термодинамики и энтропию.',
          ),
          TranscriptSegment(
            startMs: 12000,
            endMs: 25000,
            text: 'Внутренняя энергия идеального газа зависит от температуры.',
          ),
        ],
      );
      final fakeM4a = Uint8List.fromList([0, 0, 0, 24, 102, 116, 121, 112]);

      data = NoteAudioStore.upsertRecording(data, meta, audioBytes: fakeM4a);

      // Export to .bfly zip bytes and reload fresh NoteData.
      final exported = data.exportAsBytes();
      final reloaded = NoteData.fromData(exported);

      final recordings = NoteAudioStore.readRecordings(reloaded);
      expect(recordings, [meta]);
      expect(NoteAudioStore.readAudioBytes(reloaded, meta.assetName), fakeM4a);

      // Delete removes both manifest entry and binary asset.
      final afterDelete = NoteAudioStore.deleteRecording(reloaded, 'lec01');
      expect(NoteAudioStore.readRecordings(afterDelete), isEmpty);
      expect(
        NoteAudioStore.readAudioBytes(afterDelete, meta.assetName),
        isNull,
      );
    });

    test(
      'handles missing/corrupt vulture_audio.json and formats timestamps',
      () {
        var data = DocumentDefaults.createDocument(name: 'Corrupt');
        expect(NoteAudioStore.readRecordings(data), isEmpty);

        data = data.setAsset(
          NoteAudioStore.manifestAssetName,
          Uint8List.fromList(utf8.encode('{not valid json')),
        );
        expect(NoteAudioStore.readRecordings(data), isEmpty);

        expect(NoteAudioStore.formatTimestamp(0), '00:00');
        expect(NoteAudioStore.formatTimestamp(65000), '01:05');
        expect(NoteAudioStore.formatTimestamp(3661000), '1:01:01');
      },
    );
  });

  group('AudioSessionController', () {
    test('recording, stroke tags, markers, playback, seek & rate cycle', () async {
      final calls = <(String, Map<String, Object?>?)>[];
      final tempFile = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}vulture_test_rec.m4a',
      );
      await tempFile.writeAsBytes([1, 2, 3, 4, 5]);
      addTearDown(() async {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      });

      AudioSessionController.instance.debugDisableTicker = true;
      AudioSessionController.instance.debugMethodCallHandler =
          (method, args) async {
            calls.add((method, args));
            switch (method) {
              case 'startRecording':
              case 'pauseRecording':
              case 'resumeRecording':
              case 'pauseAudio':
              case 'resumeAudio':
              case 'stopAudio':
              case 'seekAudio':
              case 'setPlaybackRate':
                return true;
              case 'stopRecording':
                return <String, Object?>{
                  'path': tempFile.path,
                  'durationMs': 45000,
                };
              case 'playAudio':
                return <String, Object?>{'durationMs': 45000};
              case 'getPositionMs':
                return <String, Object?>{
                  'positionMs': 12000,
                  'durationMs': 45000,
                  'isPlaying': true,
                };
              default:
                return null;
            }
          };

      expect(AudioSessionController.instance.currentStrokeAudioTag(), isNull);

      final recId = await AudioSessionController.instance.startRecording(
        recordingId: 'rec42',
        title: 'Биохимия',
      );
      expect(recId, 'rec42');
      expect(AudioSessionController.instance.isRecording, isTrue);

      final tag = AudioSessionController.instance.currentStrokeAudioTag();
      expect(tag, isNotNull);
      expect(tag!['recId'], 'rec42');
      expect(tag['ms'], isA<int>());

      final marker = AudioSessionController.instance.addMarker(
        label: 'Формула',
      );
      expect(marker, isNotNull);
      expect(marker!.label, 'Формула');
      expect(AudioSessionController.instance.liveMarkers.length, 1);

      await AudioSessionController.instance.pauseRecording();
      expect(AudioSessionController.instance.isRecordingPaused, isTrue);
      await AudioSessionController.instance.resumeRecording();
      expect(AudioSessionController.instance.isRecordingPaused, isFalse);

      final stopped = await AudioSessionController.instance.stopRecording();
      expect(stopped, isNotNull);
      expect(stopped!.meta.id, 'rec42');
      expect(stopped.meta.durationMs, 45000);
      expect(stopped.meta.markers.length, 1);
      expect(stopped.audioBytes, Uint8List.fromList([1, 2, 3, 4, 5]));
      expect(AudioSessionController.instance.isRecording, isFalse);
      expect(AudioSessionController.instance.currentStrokeAudioTag(), isNull);

      // Playback + seek + rate cycling + stroke-to-audio jump
      var assetLoads = 0;
      await AudioSessionController.instance.jumpToAudioTag(
        const {'recId': 'rec42', 'ms': 20000},
        loadAsset: (assetName) async {
          assetLoads++;
          expect(assetName, 'audio/rec_rec42.m4a');
          return Uint8List.fromList([9, 8, 7]);
        },
      );
      expect(assetLoads, 1);
      expect(AudioSessionController.instance.isPlaying, isTrue);
      expect(AudioSessionController.instance.positionMs, 20000);

      // Second jump on the same active recording seeks directly without reload.
      await AudioSessionController.instance.jumpToAudioTag(
        const {'recId': 'rec42', 'ms': 31000},
        loadAsset: (_) async {
          assetLoads++;
          return Uint8List.fromList([9, 8, 7]);
        },
      );
      expect(assetLoads, 1);
      expect(AudioSessionController.instance.positionMs, 31000);

      await AudioSessionController.instance.seekBy(-15000);
      expect(AudioSessionController.instance.positionMs, 16000);
      await AudioSessionController.instance.seekBy(15000);
      expect(AudioSessionController.instance.positionMs, 31000);

      expect(AudioSessionController.instance.playbackRate, 1.0);
      await AudioSessionController.instance.cyclePlaybackRate();
      expect(AudioSessionController.instance.playbackRate, 1.5);
      await AudioSessionController.instance.cyclePlaybackRate();
      expect(AudioSessionController.instance.playbackRate, 2.0);
      await AudioSessionController.instance.cyclePlaybackRate();
      expect(AudioSessionController.instance.playbackRate, 1.0);

      await AudioSessionController.instance.stopPlayback();
      expect(AudioSessionController.instance.isPlaying, isFalse);
    });
  });

  group('AudioTranscriptionService (Hybrid)', () {
    test('uses native iOS SFSpeechRecognizer first when supported', () async {
      var httpCalled = false;
      final fakeClient = _FakeHttpClient((req, body) async {
        httpCalled = true;
        return http.Response('{}', 200);
      });

      final service = AudioTranscriptionService(
        nativeTranscriber: (filePath, {locale = 'ru-RU'}) async {
          return const NativeTranscriptionResult(
            supported: true,
            segments: [
              TranscriptSegment(
                startMs: 0,
                endMs: 4200,
                text: 'Уравнение Шрёдингера в стационарной форме',
              ),
            ],
          );
        },
        configProvider: () => const LlmConfig(
          provider: LlmProvider.openaiCompatible,
          apiKey: 'sk-unused',
        ),
        httpClient: fakeClient,
      );

      final result = await service.transcribe(
        audioBytes: Uint8List.fromList([1, 2, 3]),
        locale: 'ru-RU',
      );
      expect(result.isSuccess, isTrue);
      expect(result.source, TranscriptionSource.nativeIos);
      expect(result.segments.single.text, contains('Шрёдингера'));
      expect(httpCalled, isFalse);
    });

    test(
      'falls back to OpenAI Whisper multipart when native is unsupported',
      () async {
        final fakeClient = _FakeHttpClient((request, body) async {
          expect(
            request.url.toString(),
            'https://api.openai.com/v1/audio/transcriptions',
          );
          expect(request.headers['Authorization'], 'Bearer sk-whisper-test');
          expect(body, contains('name="model"'));
          expect(body, contains('whisper-1'));
          expect(body, contains('name="response_format"'));
          expect(body, contains('verbose_json'));
          expect(body, contains('name="language"'));
          expect(body, contains('ru'));

          return http.Response(
            jsonEncode({
              'segments': [
                {
                  'start': 0.0,
                  'end': 3.5,
                  'text': 'Интеграл по замкнутому контуру.',
                },
                {'start': 3.5, 'end': 8.2, 'text': 'Теорема Коши о вычетах.'},
              ],
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = AudioTranscriptionService(
          nativeTranscriber: (_, {locale = 'ru-RU'}) async =>
              const NativeTranscriptionResult.unsupported('android_fallback'),
          configProvider: () => const LlmConfig(
            provider: LlmProvider.openaiCompatible,
            apiKey: 'sk-whisper-test',
          ),
          httpClient: fakeClient,
        );

        final result = await service.transcribe(
          audioBytes: Uint8List.fromList([10, 20, 30, 40]),
          fileName: 'math.m4a',
          locale: 'ru-RU',
        );
        expect(result.isSuccess, isTrue);
        expect(result.source, TranscriptionSource.openaiWhisper);
        expect(result.segments.length, 2);
        expect(result.segments[0].startMs, 0);
        expect(result.segments[0].endMs, 3500);
        expect(result.segments[1].startMs, 3500);
        expect(result.segments[1].endMs, 8200);
      },
    );

    test(
      'falls back to Gemini inline audio/mp4 base64 when configured',
      () async {
        final sampleBytes = Uint8List.fromList([5, 6, 7, 8]);
        final fakeClient = _FakeHttpClient((request, body) async {
          expect(request.url.path, contains(':generateContent'));
          expect(request.url.queryParameters['key'], 'AIza-gemini-key');
          final decoded = jsonDecode(body) as Map<String, dynamic>;
          final parts =
              ((decoded['contents'] as List).first as Map)['parts'] as List;
          final inlineData = (parts.first as Map)['inline_data'] as Map;
          expect(inlineData['mime_type'], 'audio/mp4');
          expect(inlineData['data'], base64Encode(sampleBytes));

          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {
                        'text': '```json\n{"segments":[{"startMs":1000,"endMs":6000,"text":"Цикл Кребса в митохондриях"}]}\n```',
                      },
                    ],
                  },
                },
              ],
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = AudioTranscriptionService(
          nativeTranscriber: (_, {locale = 'ru-RU'}) async =>
              const NativeTranscriptionResult.unsupported('unavailable'),
          configProvider: () => const LlmConfig(
            provider: LlmProvider.gemini,
            apiKey: 'AIza-gemini-key',
          ),
          httpClient: fakeClient,
        );

        final result = await service.transcribe(
          audioBytes: sampleBytes,
          locale: 'ru-RU',
        );
        expect(result.isSuccess, isTrue);
        expect(result.source, TranscriptionSource.gemini);
        expect(result.segments.single.startMs, 1000);
        expect(result.segments.single.endMs, 6000);
        expect(result.segments.single.text, 'Цикл Кребса в митохондриях');
      },
    );

    test(
      'returns helpful error when native unsupported and no BYOK configured',
      () async {
        final service = AudioTranscriptionService(
          nativeTranscriber: (_, {locale = 'ru-RU'}) async =>
              const NativeTranscriptionResult.unsupported('android'),
          configProvider: () => LlmConfig.offline,
        );

        final result = await service.transcribe(
          audioBytes: Uint8List.fromList([1, 2, 3]),
        );
        expect(result.isSuccess, isFalse);
        expect(result.errorMessage, isNotNull);
        expect(result.errorMessage, contains('OpenAI'));
      },
    );
  });

  group('AudioBar Widget', () {
    testWidgets(
      'renders controls, cycles speed, transcribes, and leaves zero pending timers',
      (tester) async {
        AudioSessionController.instance.debugMethodCallHandler =
            (method, args) async {
              switch (method) {
                case 'playAudio':
                  return <String, Object?>{'durationMs': 90000};
                case 'getPositionMs':
                  return <String, Object?>{
                    'positionMs': 5000,
                    'durationMs': 90000,
                    'isPlaying': true,
                  };
                default:
                  return true;
              }
            };

        final initialRec = AudioRecordingMeta(
          id: 'r1',
          assetName: NoteAudioStore.assetNameForId('r1'),
          title: 'Лекция по органике',
          createdAt: DateTime.utc(2026, 12, 16, 12, 0),
          durationMs: 90000,
          markers: const [
            AudioMarker(id: 'm1', positionMs: 30000, label: 'Реакция Вюрца'),
          ],
        );
        var recordings = [initialRec];
        var closed = false;

        final transcriptionService = AudioTranscriptionService(
          nativeTranscriber: (_, {locale = 'ru-RU'}) async =>
              const NativeTranscriptionResult(
                supported: true,
                segments: [
                  TranscriptSegment(
                    startMs: 10000,
                    endMs: 25000,
                    text: 'Синтез алканов по реакции Вюрца.',
                  ),
                ],
              ),
        );

        await tester.pumpWidget(
          StatefulBuilder(
            builder: (context, setState) {
              return MaterialApp(
                theme: getThemeData('Classic', false),
                home: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: 680,
                      child: AudioBar(
                        recordings: recordings,
                        transcriptionService: transcriptionService,
                        initiallyExpanded: true,
                        loadAudioBytes: (_) async =>
                            Uint8List.fromList([1, 2, 3, 4]),
                        onSaveRecording: (meta, bytes) async {
                          setState(() {
                            recordings = [meta];
                          });
                        },
                        onClose: () => closed = true,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('audio-bar-root')), findsOneWidget);
        expect(find.text('1x'), findsOneWidget);
        expect(find.text('Лекция по органике'), findsOneWidget);
        expect(find.textContaining('Реакция Вюрца'), findsOneWidget);

        // Speed pill cycles 1x -> 1.5x -> 2x
        await tester.tap(find.byKey(const Key('audio-bar-speed')));
        await tester.pump();
        expect(find.text('1.5x'), findsOneWidget);

        // Transcribe button populates transcript segments
        await tester.tap(find.byKey(const Key('audio-bar-transcribe')));
        await tester.pumpAndSettle();
        expect(find.text('Синтез алканов по реакции Вюрца.'), findsOneWidget);

        // Start playback by tapping transcript segment, then stop cleanly so
        // FakeAsync verifies ZERO pending timers on widget teardown!
        await tester.tap(find.byKey(const Key('audio-transcript-seg-0')));
        await tester.pump();
        expect(AudioSessionController.instance.isPlaying, isTrue);
        expect(AudioSessionController.instance.positionMs, 10000);

        await AudioSessionController.instance.stopAll();
        await tester.pump();

        await tester.tap(find.byKey(const Key('audio-bar-close')));
        await tester.pump();
        expect(closed, isTrue);
      },
    );

    testWidgets(
      'adds, renames, and deletes live markers during recording and persists them into .bfly on stop',
      (tester) async {
        AudioSessionController.instance.debugDisableTicker = true;
        AudioSessionController.instance.debugMethodCallHandler =
            (method, args) async {
              if (method == 'stopRecording') {
                return <String, Object?>{
                  'bytes': Uint8List.fromList([11, 22, 33, 44]),
                  'durationMs': 42000,
                };
              }
              return true;
            };

        var docData = DocumentDefaults.createDocument(name: 'Live Markers');
        var recordings = NoteAudioStore.readRecordings(docData);

        await tester.pumpWidget(
          StatefulBuilder(
            builder: (context, setState) {
              return MaterialApp(
                theme: getThemeData('Classic', false),
                home: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: 680,
                      child: AudioBar(
                        recordings: recordings,
                        loadAudioBytes: (asset) async =>
                            NoteAudioStore.readAudioBytes(docData, asset),
                        onSaveRecording: (meta, bytes) async {
                          docData = NoteAudioStore.upsertRecording(
                            docData,
                            meta,
                            audioBytes: bytes,
                          );
                          setState(() {
                            recordings = NoteAudioStore.readRecordings(docData);
                          });
                        },
                        onClose: () {},
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
        await tester.pump();

        // Start recording
        await tester.tap(find.byKey(const Key('audio-bar-record')));
        await tester.pumpAndSettle();
        expect(AudioSessionController.instance.isRecording, isTrue);

        // Advance recording position to 14s and tap "+ Метка"
        AudioSessionController.instance.setTestState(positionMs: 14000);
        await tester.pump();
        await tester.tap(find.byKey(const Key('audio-bar-add-marker')));
        await tester.pumpAndSettle();

        // Compact marker strip + count badge + inline confirmation appear immediately (drawer still closed!)
        expect(find.byKey(const Key('audio-bar-drawer')), findsNothing);
        expect(find.byKey(const Key('audio-bar-marker-strip')), findsOneWidget);
        expect(find.byKey(const Key('audio-bar-marker-count')), findsOneWidget);
        expect(
          find.byKey(const Key('audio-bar-marker-feedback')),
          findsOneWidget,
        );
        expect(find.text('Метка 1'), findsOneWidget);

        // Add a second marker at 28s
        AudioSessionController.instance.setTestState(positionMs: 28000);
        await tester.pump();
        await tester.tap(find.byKey(const Key('audio-bar-add-marker')));
        await tester.pumpAndSettle();
        expect(AudioSessionController.instance.liveMarkers.length, 2);

        final firstMarker = AudioSessionController.instance.liveMarkers.first;
        final secondMarker = AudioSessionController.instance.liveMarkers.last;

        // Tap first live marker pill to rename it while recording continues
        await tester.tap(
          find.byKey(Key('audio-strip-marker-${firstMarker.id}')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('audio-marker-edit-dialog')),
          findsOneWidget,
        );
        expect(AudioSessionController.instance.isRecording, isTrue);

        await tester.tap(find.byKey(const Key('audio-marker-preset-Формула')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('audio-marker-save-btn')));
        await tester.pumpAndSettle();
        expect(find.text('Формула'), findsOneWidget);

        // Delete second live marker while recording continues
        await tester.tap(
          find.byKey(Key('audio-strip-marker-${secondMarker.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('audio-marker-delete-btn')));
        await tester.pumpAndSettle();
        expect(AudioSessionController.instance.liveMarkers.length, 1);
        expect(AudioSessionController.instance.isRecording, isTrue);

        // Stop recording -> persists into .bfly and survives export/reload
        await tester.tap(find.byKey(const Key('audio-bar-stop-record')));
        await tester.pumpAndSettle();
        expect(AudioSessionController.instance.isRecording, isFalse);

        final reloaded = NoteData.fromData(docData.exportAsBytes());
        final savedRecs = NoteAudioStore.readRecordings(reloaded);
        expect(savedRecs.length, 1);
        expect(savedRecs.single.markers.length, 1);
        expect(savedRecs.single.markers.single.label, 'Формула');
        expect(savedRecs.single.markers.single.positionMs, 14000);

        // After stopping, scrubber with marker tick dot is visible immediately
        expect(find.byKey(const Key('audio-bar-scrubber')), findsOneWidget);
        expect(
          find.byKey(
            Key('audio-scrubber-tick-${savedRecs.single.markers.single.id}'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'adds markers during playback, seeks on marker tap from stopped/paused states, and renames/deletes saved markers',
      (tester) async {
        AudioSessionController.instance.debugDisableTicker = true;
        final seekCalls = <int>[];
        AudioSessionController.instance.debugMethodCallHandler =
            (method, args) async {
              switch (method) {
                case 'playAudio':
                  return <String, Object?>{'durationMs': 120000};
                case 'seekAudio':
                  seekCalls.add(args?['positionMs'] as int? ?? -1);
                  return true;
                default:
                  return true;
              }
            };

        var recordings = [
          AudioRecordingMeta(
            id: 'lec_play',
            assetName: NoteAudioStore.assetNameForId('lec_play'),
            title: 'Матанализ',
            createdAt: DateTime.utc(2026, 12, 17, 9, 0),
            durationMs: 120000,
            markers: const [
              AudioMarker(id: 'm_late', positionMs: 65000, label: 'Интеграл'),
            ],
          ),
        ];
        final savedHistory = <AudioRecordingMeta>[];

        await tester.pumpWidget(
          StatefulBuilder(
            builder: (context, setState) {
              return MaterialApp(
                theme: getThemeData('Classic', false),
                home: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: 680,
                      child: AudioBar(
                        recordings: recordings,
                        loadAudioBytes: (_) async =>
                            Uint8List.fromList([5, 6, 7, 8]),
                        onSaveRecording: (meta, bytes) async {
                          savedHistory.add(meta);
                          setState(() {
                            recordings = [meta];
                          });
                        },
                        onClose: () {},
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
        await tester.pump();

        // 1. From STOPPED state, tapping marker chip loads recording & starts playback at exact positionMs!
        expect(AudioSessionController.instance.isPlaying, isFalse);
        await tester.tap(find.byKey(const Key('audio-strip-marker-m_late')));
        await tester.pumpAndSettle();
        expect(AudioSessionController.instance.isPlaying, isTrue);
        expect(AudioSessionController.instance.positionMs, 65000);

        // 2. Seek back to 15s while playing and tap "+ Метка" -> inserts sorted BEFORE 65s & persists immediately!
        await AudioSessionController.instance.seekTo(15000);
        await tester.pump();
        await tester.tap(find.byKey(const Key('audio-bar-add-marker')));
        await tester.pumpAndSettle();

        expect(savedHistory, isNotEmpty);
        expect(recordings.single.markers.length, 2);
        expect(recordings.single.markers[0].positionMs, 15000);
        expect(recordings.single.markers[1].positionMs, 65000);
        final addedMarker = recordings.single.markers.first;

        // 3. Pause playback, then tap the 65s marker -> seeks to 65000 and resumes playback!
        await AudioSessionController.instance.pausePlayback();
        await tester.pump();
        expect(AudioSessionController.instance.isPlaybackPaused, isTrue);

        await tester.tap(find.byKey(const Key('audio-strip-marker-m_late')));
        await tester.pumpAndSettle();
        expect(AudioSessionController.instance.isPlaying, isTrue);
        expect(AudioSessionController.instance.isPlaybackPaused, isFalse);
        expect(AudioSessionController.instance.positionMs, 65000);
        expect(seekCalls, contains(65000));

        // 4. Rename the newly added marker via edit pencil icon -> persists via onSaveRecording
        await tester.tap(
          find.byKey(Key('audio-strip-marker-edit-${addedMarker.id}')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('audio-marker-rename-input')),
          'Предел функции',
        );
        await tester.tap(find.byKey(const Key('audio-marker-save-btn')));
        await tester.pumpAndSettle();
        expect(recordings.single.markers.first.label, 'Предел функции');
        expect(find.text('Предел функции'), findsOneWidget);

        // 5. Delete the renamed marker via long-press dialog -> persists via onSaveRecording
        await tester.longPress(
          find.byKey(Key('audio-strip-marker-${addedMarker.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('audio-marker-delete-btn')));
        await tester.pumpAndSettle();
        expect(recordings.single.markers.length, 1);
        expect(recordings.single.markers.single.id, 'm_late');

        await AudioSessionController.instance.stopAll();
        await tester.pump();
      },
    );

    testWidgets(
      'renders scrubber, marker ticks, and marker strip cleanly without overflow on narrow (360px) and tablet (720px) viewports',
      (tester) async {
        final rec = AudioRecordingMeta(
          id: 'r_layout',
          assetName: NoteAudioStore.assetNameForId('r_layout'),
          title: 'Физика: Квантовая механика',
          createdAt: DateTime.utc(2026, 12, 17, 11, 0),
          durationMs: 240000,
          markers: const [
            AudioMarker(id: 'mk_a', positionMs: 12000, label: 'Постулаты Бора'),
            AudioMarker(
              id: 'mk_b',
              positionMs: 95000,
              label: 'Соотношение неопределённостей Гейзенберга',
            ),
            AudioMarker(id: 'mk_c', positionMs: 185000, label: 'К экзамену'),
          ],
        );

        for (final viewportWidth in [360.0, 720.0]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: getThemeData('Classic', false),
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: viewportWidth,
                    child: AudioBar(
                      recordings: [rec],
                      loadAudioBytes: (_) async =>
                          Uint8List.fromList([1, 2, 3]),
                      onSaveRecording: (_, _) async {},
                      onClose: () {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('audio-bar-scrubber')), findsOneWidget);
          expect(
            find.byKey(const Key('audio-bar-marker-strip')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('audio-scrubber-tick-mk_a')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('audio-scrubber-tick-mk_b')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('audio-scrubber-tick-mk_c')),
            findsOneWidget,
          );
        }
      },
    );
  });

  group('Sources Hub & AI Reader Audio Indexing', () {
    testWidgets(
      'indexes lecture recordings, markers, and transcripts in SourcesHub and NotebookAgentSource',
      (tester) async {
        var data = DocumentDefaults.createDocument(name: 'Chemistry Audio');
        final rec = AudioRecordingMeta(
          id: 'chem_lec',
          assetName: NoteAudioStore.assetNameForId('chem_lec'),
          title: 'Лекция: Катализ',
          createdAt: DateTime.utc(2026, 12, 16, 14, 0),
          durationMs: 180000,
          markers: const [
            AudioMarker(
              id: 'mk1',
              positionMs: 45000,
              label: 'Энергия активации',
            ),
          ],
          transcript: const [
            TranscriptSegment(
              startMs: 60000,
              endMs: 75000,
              text: 'Катализатор снижает энергию активации реакции Аррениуса.',
            ),
          ],
        );
        data = NoteAudioStore.upsertRecording(
          data,
          rec,
          audioBytes: Uint8List.fromList([0, 1, 2, 3]),
        );

        // 1. SourcesHub indexing + filtering by transcript keyword
        final sources = extractNotebookSources(data);
        final audioSources = sources
            .where((s) => s.kind == SourceKind.audio)
            .toList();
        expect(audioSources.length, 1);
        expect(audioSources.single.audioRecordingId, 'chem_lec');
        expect(audioSources.single.matchesQuery('Аррениуса'), isTrue);
        expect(audioSources.single.matchesQuery('Энергия активации'), isTrue);

        SourceItem? tapped;
        await tester.pumpWidget(
          MaterialApp(
            theme: getThemeData('Classic', false),
            home: Scaffold(
              body: SizedBox(
                width: 360,
                child: SourcesHubView.fromNoteData(
                  data: data,
                  onSelectSource: (item) => tapped = item,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Лекция: Катализ'), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('sources-hub-search-field')),
          'Аррениуса',
        );
        await tester.pumpAndSettle();
        expect(find.text('Лекция: Катализ'), findsOneWidget);

        await tester.tap(find.text('Лекция: Катализ'));
        await tester.pumpAndSettle();
        expect(tapped?.kind, SourceKind.audio);
        expect(tapped?.audioRecordingId, 'chem_lec');
        expect(tapped?.audioPositionMs, 0);

        // Tapping a marker pill under the audio source jumps straight to that marker timestamp
        final markerChip = find.byKey(
          const Key('source-audio-marker-chem_lec-mk1'),
        );
        expect(markerChip, findsOneWidget);
        expect(find.text('00:45'), findsOneWidget);
        await tester.tap(markerChip);
        await tester.pumpAndSettle();
        expect(tapped?.kind, SourceKind.audio);
        expect(tapped?.audioRecordingId, 'chem_lec');
        expect(tapped?.audioPositionMs, 45000);

        // 2. NotebookAgentSource (AI Reader) index check
        final index = indexNotebookDocument(data);
        expect(
          index.passages.any(
            (p) =>
                p.elementId == 'audio:chem_lec@60000' &&
                p.text.contains('Аррениуса'),
          ),
          isTrue,
        );
        expect(
          index.passages.any(
            (p) =>
                p.elementId == 'audio:chem_lec@45000' &&
                p.text.contains('Энергия активации'),
          ),
          isTrue,
        );
      },
    );

    test(
      'NotebookAgentSource.ask() cites audio transcript timestamps',
      () async {
        var data = DocumentDefaults.createDocument(name: 'Chemistry Audio');
        final rec = AudioRecordingMeta(
          id: 'chem_lec',
          assetName: NoteAudioStore.assetNameForId('chem_lec'),
          title: 'Лекция: Катализ',
          createdAt: DateTime.utc(2026, 12, 16, 14, 0),
          durationMs: 180000,
          markers: const [
            AudioMarker(
              id: 'mk1',
              positionMs: 45000,
              label: 'Энергия активации',
            ),
          ],
          transcript: const [
            TranscriptSegment(
              startMs: 60000,
              endMs: 75000,
              text: 'Катализатор снижает энергию активации реакции Аррениуса.',
            ),
          ],
        );
        data = NoteAudioStore.upsertRecording(
          data,
          rec,
          audioBytes: Uint8List.fromList([0, 1, 2, 3]),
        );

        final agentSource = NotebookAgentSource(documentProvider: () => data);
        addTearDown(agentSource.dispose);
        await agentSource.ask('Аррениуса');
        expect(agentSource.state.value.answers, isNotEmpty);
        final answer = agentSource.state.value.answers.first;
        expect(answer.hasValidSource, isTrue);
        expect(answer.source!.elementId, 'audio:chem_lec@60000');
        expect(answer.source!.quote, contains('Аррениуса'));
      },
    );
  });
}
