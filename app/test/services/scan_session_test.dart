import 'dart:typed_data';

import 'package:butterfly/dialogs/import/scan_dialog.dart';
import 'package:butterfly/services/scan_session.dart';
import 'package:butterfly/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

Uint8List _createSyntheticSheetPng({int width = 240, int height = 320}) {
  final image = img.Image(width: width, height: height, numChannels: 3);
  // Dark desk background
  img.fill(image, color: img.ColorRgb8(40, 42, 48));
  // Bright white paper sheet inset by 24 px
  img.fillRect(
    image,
    x1: 24,
    y1: 24,
    x2: width - 25,
    y2: height - 25,
    color: img.ColorRgb8(242, 240, 234),
  );
  // Dark "handwriting" horizontal bars inside the sheet
  for (var row = 60; row < height - 60; row += 36) {
    img.fillRect(
      image,
      x1: 48,
      y1: row,
      x2: width - 48,
      y2: row + 6,
      color: img.ColorRgb8(28, 30, 36),
    );
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  group('Scan pipeline (scan_session.dart)', () {
    test('snapQuadAxes snaps edges within 3° and leaves 10° tilt intact', () {
      // ~1.5° tilt on top edge (dy = 0.02 over dx = 0.8 => 1.43°)
      const nearLevel = ScanQuad(
        topLeft: Offset(0.10, 0.10),
        topRight: Offset(0.90, 0.12),
        bottomRight: Offset(0.90, 0.90),
        bottomLeft: Offset(0.10, 0.90),
      );
      final snapped = snapQuadAxes(nearLevel);
      expect(snapped.topLeft.dy, closeTo(snapped.topRight.dy, 1e-6));

      // ~11° tilt on top edge (dy = 0.16 over dx = 0.8)
      const tilted = ScanQuad(
        topLeft: Offset(0.10, 0.10),
        topRight: Offset(0.90, 0.26),
        bottomRight: Offset(0.90, 0.90),
        bottomLeft: Offset(0.10, 0.90),
      );
      final unchanged = snapQuadAxes(tilted);
      expect(unchanged.topLeft.dy, closeTo(0.10, 1e-6));
      expect(unchanged.topRight.dy, closeTo(0.26, 1e-6));
    });

    test(
      'snapCornerToGradient nudges handle onto high-contrast paper edge',
      () {
        final raw = _createSyntheticSheetPng(width: 200, height: 200);
        final decoded = img.decodeImage(raw)!;
        // Paper starts at x=24, y=24 => normalized (0.1206, 0.1206)
        final nudged = snapCornerToGradient(decoded, const Offset(0.10, 0.10));
        expect(nudged.dx, closeTo(24 / 199, 0.02));
        expect(nudged.dy, closeTo(24 / 199, 0.02));
      },
    );

    test('processScannedPage runs all 4 modes, keeps rawBytes immutable, caps long side & matches formats', () {
      final raw = _createSyntheticSheetPng(width: 240, height: 320);
      final rawCopy = Uint8List.fromList(raw);
      const quad = ScanQuad(
        topLeft: Offset(0.10, 0.08),
        topRight: Offset(0.90, 0.08),
        bottomRight: Offset(0.90, 0.92),
        bottomLeft: Offset(0.10, 0.92),
      );

      for (final mode in ScanCleanMode.values) {
        final res = processScannedPage(
          rawBytes: raw,
          quad: quad,
          mode: mode,
          maxLongSide: 180,
        );
        // Raw bytes strictly untouched
        expect(raw, orderedEquals(rawCopy));
        expect(res.width <= 180 && res.height <= 180, isTrue);

        if (mode == ScanCleanMode.ink) {
          expect(res.fileExtension, 'png');
          // PNG magic bytes
          expect(res.encodedBytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
        } else {
          expect(res.fileExtension, 'jpg');
          // JPEG SOI magic bytes
          expect(res.encodedBytes.sublist(0, 2), [0xFF, 0xD8]);
        }

        // Deterministic rerun produces identical bytes
        final rerun = processScannedPage(
          rawBytes: raw,
          quad: quad,
          mode: mode,
          maxLongSide: 180,
        );
        expect(rerun.encodedBytes, orderedEquals(res.encodedBytes));

        // extra['scan'] schema roundtrip
        final json = res.toScanExtraJson();
        expect(json['v'], 1);
        expect(json['mode'], mode.wireName);
        expect(json['long_side'], 180);
        expect(ScanQuad.fromJsonList(json['quad']), isNotNull);
      }
    });
  });

  group('ScanDialog widget', () {
    testWidgets(
      'camera unavailable shows OS permission guidance & working file import into review',
      (tester) async {
        final sample = _createSyntheticSheetPng(width: 120, height: 160);
        List<ScannedPageResult>? inserted;

        await tester.pumpWidget(
          MaterialApp(
            theme: getThemeData('Classic', false),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      inserted = await showScanDialog(
                        context,
                        forceCameraUnavailable: true,
                        pickImageFiles: () async => [
                          (bytes: sample, name: 'sheet1.png'),
                        ],
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('scan-camera-fallback-text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('scan-fallback-import-button')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('scan-fallback-import-button')));
        await tester.pumpAndSettle();

        // Now on Review stage
        expect(find.byKey(const Key('scan-review-row-0')), findsOneWidget);
        expect(find.byKey(const Key('scan-total-size')), findsOneWidget);

        // Switch mode from paper -> ink (reversible PNG)
        await tester.tap(find.byKey(const Key('scan-mode-0-ink')));
        await tester.pumpAndSettle();

        // Rotate 90 degrees
        await tester.tap(find.byKey(const Key('scan-rotate-0')));
        await tester.pumpAndSettle();

        // Insert
        await tester.tap(find.byKey(const Key('scan-insert-button')));
        await tester.pumpAndSettle();

        expect(inserted, isNotNull);
        expect(inserted, hasLength(1));
        expect(inserted!.single.mode, ScanCleanMode.ink);
        expect(inserted!.single.fileExtension, 'png');
      },
    );
  });
}
