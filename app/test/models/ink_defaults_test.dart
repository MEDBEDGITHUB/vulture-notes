import 'package:archive/archive.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/helpers/color.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/renderers/renderer.dart';
import 'package:butterfly/services/asset.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/views/toolbar/view.dart';
import 'package:butterfly/visualizer/icon.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:dart_leap/dart_leap.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Ballpoint ink defaults', () {
    test('createTools provides a ballpoint pen (not highlighter/marker)', () {
      final tools = DocumentDefaults.createTools();
      final pen = tools.whereType<PenTool>().single;

      expect(pen.combinePaths, isFalse);
      expect(pen.displayIcon, DisplayIcons.pen.name);
      expect(pen.property.strokeWidth, DocumentDefaults.kDefaultPenStrokeWidth);
      expect(pen.property.strokeWidth, 3.0);
      expect(pen.property.thinning, DocumentDefaults.kDefaultPenThinning);
      expect(pen.property.thinning, 0.15);
      expect(pen.property.smoothing, DocumentDefaults.kDefaultPenSmoothing);
      expect(pen.property.smoothing, 0.6);
      expect(pen.property.streamline, DocumentDefaults.kDefaultPenStreamline);
      expect(pen.property.streamline, 0.4);
      expect(pen.property.paint.previewColor, kDefaultInkColorLight);
      expect(pen.property.paint.previewColor.a, 255);
      expect(pen.property.fillPaint.previewColor.a, 0);
    });

    test('createToolPresets pen matches ballpoint defaults', () {
      final preset = DocumentDefaults.createToolPresets()['pen'];
      expect(preset, isA<PenTool>());
      final pen = preset! as PenTool;
      expect(pen.combinePaths, isFalse);
      expect(pen.displayIcon, DisplayIcons.pen.name);
      expect(pen.property, DocumentDefaults.defaultBallpointProperty);
    });

    test(
      'default ink color adapts to dark backgrounds and keeps custom colors',
      () {
        final darkTools = DocumentDefaults.createTools(SRGBColor.black);
        final darkPen = darkTools.whereType<PenTool>().single;
        expect(darkPen.property.paint.previewColor, kDefaultInkColorDark);
        expect(darkPen.property.paint.previewColor.a, 255);

        const customBlue = SRGBColor(0xFF1E88E5);
        final customPen = DocumentDefaults.createDefaultPenTool().copyWith(
          property: DocumentDefaults.defaultBallpointProperty.copyWith(
            paint: const ElementPaint.solid(color: customBlue),
          ),
        );
        final updated =
            updateToolDefaultColor(customPen, SRGBColor.black) as PenTool;
        expect(updated.property.paint.previewColor, customBlue);
      },
    );

    test('defaultToolIndex selects the ballpoint PenTool on new documents', () {
      final info = DocumentDefaults.createInfo();
      final defaultIndex = DocumentDefaults.defaultToolIndex(info);
      expect(info.tools[defaultIndex], isA<PenTool>());

      final withoutPen = DocumentInfo(tools: [SelectTool(), EraserTool()]);
      expect(DocumentDefaults.defaultToolIndex(withoutPen), 0);
    });

    test('toolbar stroke-width presets are thin/medium/thick and distinct', () {
      expect(kToolbarStrokeWidthPresets, const [1.5, 3.0, 6.0]);
      expect(
        kToolbarStrokeWidthPresets[1],
        DocumentDefaults.kDefaultPenStrokeWidth,
      );
      expect(formatStrokeWidthPreset(1.5), '1.5');
      expect(formatStrokeWidthPreset(3.0), '3');
      expect(formatStrokeWidthPreset(6.0), '6');
      for (var i = 1; i < kToolbarStrokeWidthPresets.length; i++) {
        expect(
          kToolbarStrokeWidthPresets[i] - kToolbarStrokeWidthPresets[i - 1],
          greaterThanOrEqualTo(1.0),
        );
      }
    });

    test(
      'PenRenderer respects stylus pressure and thin/medium/thick bounds',
      () async {
        final constantPoints = const [
          PathPoint(10, 50, 1.0),
          PathPoint(50, 50, 1.0),
          PathPoint(90, 50, 1.0),
        ];
        final stylusPoints = const [
          PathPoint(10, 50, 0.2),
          PathPoint(50, 50, 0.6),
          PathPoint(90, 50, 0.9),
        ];

        final constantRenderer = PenRenderer(
          PenElement(
            id: 'const',
            property: DocumentDefaults.defaultBallpointProperty,
            points: constantPoints,
          ),
        );
        final stylusRenderer = PenRenderer(
          PenElement(
            id: 'stylus',
            property: DocumentDefaults.defaultBallpointProperty,
            points: stylusPoints,
          ),
        );
        expect(constantRenderer.shouldSimulatePressure(), isTrue);
        expect(stylusRenderer.shouldSimulatePressure(), isFalse);

        final doc = NoteData(Archive());
        final page = const DocumentPage();
        final transform = TransformCubit(1.0);
        final assets = AssetService();
        addTearDown(() async {
          await transform.close();
          assets.dispose();
        });

        final heights = <double>[];
        for (final width in kToolbarStrokeWidthPresets) {
          final renderer = PenRenderer(
            PenElement(
              id: 'w-$width',
              property: DocumentDefaults.defaultBallpointProperty.copyWith(
                strokeWidth: width,
              ),
              points: constantPoints,
            ),
          );
          await renderer.setup(transform, doc, assets, page);
          heights.add(renderer.expandedRect.height);
          renderer.dispose();
        }
        expect(heights[0], lessThan(heights[1]));
        expect(heights[1], lessThan(heights[2]));
      },
    );
  });
}
