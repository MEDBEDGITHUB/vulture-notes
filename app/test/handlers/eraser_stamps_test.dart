import 'dart:math';

import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/models/eraser_filter.dart';
import 'package:butterfly/renderers/renderer.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockContext extends Mock implements EventContext {}

class _MockBloc extends Mock implements DocumentBloc {}

class _MockController extends Mock implements EditorController {}

void main() {
  setUpAll(() {
    registerFallbackValue(Offset.zero);
    registerFallbackValue(ElementsRemoved(const []));
    registerFallbackValue(ElementsChanged(const {}));
  });

  group('EraserFilter.matches', () {
    final pen = PenElement(
      id: 'pen-1',
      points: const [PathPoint(0, 0), PathPoint(40, 0)],
    );
    final polygon = PolygonElement(
      id: 'poly-1',
      points: const [
        PolygonPoint(0, 0),
        PolygonPoint(20, 20),
        PolygonPoint(0, 20),
      ],
    );
    final stamp = SvgElement(
      id: 'stamp-1',
      source: 'assets/stamps/chemistry/benzene.svg',
      width: 64,
      height: 64,
    );
    final shape = ShapeElement(
      id: 'shape-1',
      firstPosition: const Point(0, 0),
      secondPosition: const Point(80, 40),
    );
    final image = ImageElement(
      id: 'img-1',
      source: 'image.png',
      width: 100,
      height: 100,
    );
    final markdown = MarkdownElement(id: 'md-1', text: 'Hello');

    test(
      'default filter erases ink, stamps, and shapes but preserves other',
      () {
        const filter = EraserFilter();
        expect(filter.matches(pen), isTrue);
        expect(filter.matches(polygon), isTrue);
        expect(filter.matches(stamp), isTrue);
        expect(filter.matches(shape), isTrue);
        expect(filter.matches(image), isFalse);
        expect(filter.matches(markdown), isFalse);
      },
    );

    test('eraseElements legacy flag matches other elements', () {
      const filter = EraserFilter();
      expect(filter.matches(image, eraseElements: true), isTrue);
      expect(filter.matches(markdown, eraseElements: true), isTrue);
    });

    test('individual toggles isolate each category cleanly', () {
      const stampsOnly = EraserFilter(
        eraseInk: false,
        eraseStamps: true,
        eraseShapes: false,
        eraseOther: false,
      );
      expect(stampsOnly.matches(stamp), isTrue);
      expect(stampsOnly.matches(pen), isFalse);
      expect(stampsOnly.matches(polygon), isFalse);
      expect(stampsOnly.matches(shape), isFalse);
      expect(stampsOnly.matches(image), isFalse);
      expect(stampsOnly.matches(markdown), isFalse);
    });
  });

  group('EraserHandler granular filtering', () {
    late _MockContext context;
    late _MockBloc bloc;
    late TransformCubit transform;
    late EditorViewCubit view;
    late List<DocumentEvent> events;
    late Set<Renderer<PadElement>> rayHit;

    setUp(() {
      context = _MockContext();
      bloc = _MockBloc();
      final controller = _MockController();
      transform = TransformCubit(1);
      view = EditorViewCubit();
      events = [];
      rayHit = {};

      when(() => context.getEditorController()).thenReturn(controller);
      when(() => controller.transformCubit).thenReturn(transform);
      when(() => controller.viewCubit).thenReturn(view);
      when(() => context.getDocumentBloc()).thenReturn(bloc);
      when(() => context.getPage()).thenReturn(const DocumentPage());
      when(() => context.getState()).thenReturn(null);
      when(() => context.refreshForegrounds()).thenAnswer((_) async {});
      when(() => context.refresh()).thenAnswer((_) async {});
      when(() => bloc.add(any())).thenAnswer((invocation) {
        events.add(invocation.positionalArguments.single as DocumentEvent);
      });
      when(
        () => bloc.rayCast(
          any(),
          any(),
          useCollection: any(named: 'useCollection'),
          useLayer: any(named: 'useLayer'),
          hitElementMode: any(named: 'hitElementMode'),
        ),
      ).thenAnswer((_) async => rayHit);
    });

    tearDown(() async {
      await transform.close();
      await view.close();
    });

    Future<void> swipeEraser(EraserHandler handler) async {
      await handler.onPointerDown(
        const PointerDownEvent(position: Offset(10, 10)),
        context,
      );
      await handler.onPointerUp(
        const PointerUpEvent(position: Offset(10, 10)),
        context,
      );
    }

    for (final mode in EraserMode.values) {
      group('in ${mode.name} mode', () {
        test('erases SvgElement stamps when eraseStamps is true and preserves when false', () async {
          final stamp = SvgElement(
            id: 'chem-benzene',
            source: 'stamps/benzene.svg',
            width: 80,
            height: 80,
          );
          rayHit = {Renderer.fromInstance(stamp)};

          final filterController = EraserFilterController(
            const EraserFilter(eraseStamps: true),
          );
          final handler = EraserHandler(
            EraserTool(mode: mode, strokeWidth: 20),
            filterController: filterController,
          );
          addTearDown(() => handler.dispose(bloc));

          await swipeEraser(handler);
          if (mode == EraserMode.path) {
            expect(events, hasLength(1));
            final removed = events.single as ElementsRemoved;
            expect(removed.elements, ['chem-benzene']);
          } else {
            expect(events, hasLength(1));
            final changed = events.single as ElementsChanged;
            expect(changed.elements['chem-benzene'], isEmpty);
          }

          events.clear();
          filterController.setEraseStamps(false);
          await swipeEraser(handler);
          expect(events, isEmpty);
        });

        test(
          'respects eraseInk, eraseShapes, and eraseOther independently',
          () async {
            final pen = PenElement(
              id: 'pen-1',
              points: const [PathPoint(0, 10), PathPoint(20, 10)],
            );
            final shape = ShapeElement(
              id: 'shape-1',
              firstPosition: const Point(0, 0),
              secondPosition: const Point(40, 40),
            );
            final image = ImageElement(
              id: 'img-1',
              source: 'photo.png',
              width: 50,
              height: 50,
            );
            final text = MarkdownElement(id: 'md-1', text: 'Note');

            rayHit = {
              Renderer.fromInstance(pen),
              Renderer.fromInstance(shape),
              Renderer.fromInstance(image),
              Renderer.fromInstance(text),
            };

            final filterController = EraserFilterController(
              const EraserFilter(
                eraseInk: false,
                eraseStamps: false,
                eraseShapes: true,
                eraseOther: false,
              ),
            );
            final handler = EraserHandler(
              EraserTool(mode: mode, strokeWidth: 25),
              filterController: filterController,
            );
            addTearDown(() => handler.dispose(bloc));

            // Only shape should be erased.
            await swipeEraser(handler);
            expect(events, hasLength(1));
            if (mode == EraserMode.path) {
              expect((events.single as ElementsRemoved).elements, ['shape-1']);
            } else {
              final changed = (events.single as ElementsChanged).elements;
              expect(changed.keys, ['shape-1']);
              expect(changed['shape-1'], isEmpty);
            }

            // Now enable only eraseOther -> image & text erased, pen & shape kept.
            events.clear();
            filterController.update(
              const EraserFilter(
                eraseInk: false,
                eraseStamps: false,
                eraseShapes: false,
                eraseOther: true,
              ),
            );
            await swipeEraser(handler);
            expect(events, hasLength(1));
            if (mode == EraserMode.path) {
              expect(
                (events.single as ElementsRemoved).elements,
                unorderedEquals(['img-1', 'md-1']),
              );
            } else {
              final changed = (events.single as ElementsChanged).elements;
              expect(changed.keys, unorderedEquals(['img-1', 'md-1']));
              expect(changed['img-1'], isEmpty);
              expect(changed['md-1'], isEmpty);
            }

            // Now enable only eraseInk -> only pen erased.
            events.clear();
            filterController.update(
              const EraserFilter(
                eraseInk: true,
                eraseStamps: false,
                eraseShapes: false,
                eraseOther: false,
              ),
            );
            await swipeEraser(handler);
            expect(events, hasLength(1));
            if (mode == EraserMode.path) {
              expect((events.single as ElementsRemoved).elements, ['pen-1']);
            } else {
              final changed = (events.single as ElementsChanged).elements;
              expect(changed.keys, ['pen-1']);
            }
          },
        );
      });
    }
  });
}
