import 'package:butterfly/cubits/editor_session.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/helpers/color.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/services/document_state.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_leap/material_leap.dart';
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

    test('white paper in dark UI defaults to dark ink (#111827) and dark paper uses light ink (#F3F4F6)', () {
      // White paper always resolves to dark ink (#111827), independent of UI theme.
      expect(
        getDefaultColor(SRGBColor.white),
        srgbFromColor(const Color(0xFF111827)),
      );
      // Transparent / uncolored paper also falls back to dark ink (#111827).
      expect(
        getDefaultColor(SRGBColor.transparent),
        srgbFromColor(const Color(0xFF111827)),
      );

      final whitePage = DocumentDefaults.createPage();
      expect(
        getDefaultInkForPage(whitePage),
        srgbFromColor(const Color(0xFF111827)),
      );

      // Updating a light-ink pen for white paper switches it back to dark ink.
      final lightInkPen = PenTool(
        id: 'pen-dark-ui',
        property: DocumentDefaults.createBallpointPenProperty(
          srgbFromColor(NoteColors.dark.ink),
        ),
      );
      final updatedPen =
          updateToolDefaultColor(lightInkPen, SRGBColor.white) as PenTool;
      expect(
        updatedPen.property.paint.previewColor,
        srgbFromColor(const Color(0xFF111827)),
      );

      // Dark paper page uses light ink (#F3F4F6).
      final darkPage = DocumentPage(
        backgrounds: [
          Background.texture(texture: PatternTemplate.plainDark.create()),
        ],
      );
      expect(
        getDefaultInkForPage(darkPage),
        srgbFromColor(const Color(0xFFF3F4F6)),
      );
      final darkDoc = DocumentDefaults.createDocument(
        name: 'Dark Paper Note',
        page: darkPage,
      );
      final darkDocPen = darkDoc.getInfo()!.tools.first as PenTool;
      expect(
        darkDocPen.property.paint.previewColor,
        srgbFromColor(const Color(0xFFF3F4F6)),
      );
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
