import 'package:butterfly/cubits/editor_session.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/helpers/color.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/services/document_state.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

class _MockDocumentStateService extends Mock implements DocumentStateService {}

void main() {
  group('Classic Notewise ballpoint pen defaults', () {
    test('new document defaults to ballpoint PenTool at index 0 with exact ink parameters', () {
      final doc = DocumentDefaults.createDocument(name: 'Chemistry Notes');
      final tools = doc.getInfo()!.tools;

      expect(tools, isNotEmpty);
      expect(tools.first, isA<PenTool>());
      expect(DocumentDefaults.isHighlighterTool(tools.first), isFalse);

      final pen = tools.first as PenTool;
      expect(pen.property.strokeWidth, 3.0);
      expect(pen.property.thinning, 0.15);
      expect(pen.property.smoothing, 0.6);
      expect(pen.property.streamline, 0.4);
      expect(
        pen.property.paint.previewColor,
        srgbFromColor(NoteColors.light.ink),
      );
      expect(
        pen.property.paint.previewColor,
        srgbFromColor(const Color(0xFF111827)),
      );
    });

    test('createTools populates all 7 Notewise pill tools in order', () {
      final tools = DocumentDefaults.createTools();

      expect(tools.length, 7);
      expect(tools[0], isA<PenTool>());
      expect(DocumentDefaults.isHighlighterTool(tools[0]), isFalse);
      expect(tools[1], isA<PenTool>());
      expect(DocumentDefaults.isHighlighterTool(tools[1]), isTrue);
      expect(tools[2], isA<EraserTool>());
      expect(tools[3], isA<SelectTool>());
      expect(tools[4], isA<ShapeTool>());
      expect(tools[5], isA<LabelTool>());
      expect(tools[6], isA<StampTool>());
    });

    test('dark background uses dark Notewise ink (#F3F4F6) and keeps highlighter translucent', () {
      final darkBg = srgbFromColor(NoteColors.dark.surface);
      final tools = DocumentDefaults.createTools(darkBg);
      final pen = tools[0] as PenTool;
      final highlighter = tools[1] as PenTool;

      expect(
        pen.property.paint.previewColor,
        srgbFromColor(NoteColors.dark.ink),
      );
      expect(
        pen.property.paint.previewColor,
        srgbFromColor(const Color(0xFFF3F4F6)),
      );
      expect(highlighter.property.paint.previewColor.a, lessThan(200));
    });

    test('kToolbarStrokeWidthPresets exposes [1.5, 3.0, 6.0]', () {
      expect(kToolbarStrokeWidthPresets, const [1.5, 3.0, 6.0]);
    });

    test('EditorSessionCubit.resolveToolIndex selects ballpoint PenTool even if SelectTool is first', () async {
      final service = _MockDocumentStateService();
      final transformCubit = TransformCubit(1.0);
      addTearDown(transformCubit.close);

      final sessionCubit = EditorSessionCubit(
        service: service,
        transformCubit: transformCubit,
        initialState: const PersistedDocumentState(),
      );
      addTearDown(sessionCubit.close);

      final legacyInfo = DocumentInfo(
        tools: [
          SelectTool(id: 'select-1', mode: SelectMode.lasso),
          PenTool(
            id: 'hl-1',
            combinePaths: true,
            property: DocumentDefaults.createHighlighterProperty(),
          ),
          PenTool(
            id: 'pen-1',
            property: DocumentDefaults.createBallpointPenProperty(),
          ),
          EraserTool(id: 'eraser-1'),
        ],
      );

      expect(sessionCubit.resolveToolIndex(legacyInfo), 2);
    });
  });
}
