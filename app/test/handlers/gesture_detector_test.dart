import 'dart:math';

import 'package:butterfly/handlers/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

List<Offset> _circlePoints({
  required Offset center,
  required double radius,
  required double sweepRadians,
  int steps = 48,
  double startAngle = 0,
}) => [
  for (var i = 0; i <= steps; i++)
    Offset(
      center.dx + radius * cos(startAngle + sweepRadians * i / steps),
      center.dy + radius * sin(startAngle + sweepRadians * i / steps),
    ),
];

List<Offset> _spiralPoints({
  required Offset center,
  double startRadius = 6,
  double endRadius = 38,
  double turns = 3.0,
  int steps = 120,
}) => [
  for (var i = 0; i <= steps; i++)
    Offset(
      center.dx +
          (startRadius + (endRadius - startRadius) * (i / steps)) *
              cos(2 * pi * turns * i / steps),
      center.dy +
          (startRadius + (endRadius - startRadius) * (i / steps)) *
              sin(2 * pi * turns * i / steps),
    ),
];

List<Offset> _interpolatePath(List<Offset> vertices, double stepSize) {
  final result = <Offset>[vertices.first];
  for (var i = 1; i < vertices.length; i++) {
    final start = vertices[i - 1];
    final end = vertices[i];
    final dist = (end - start).distance;
    final steps = max(1, (dist / stepSize).ceil());
    for (var s = 1; s <= steps; s++) {
      final t = s / steps;
      result.add(
        Offset(
          start.dx + (end.dx - start.dx) * t,
          start.dy + (end.dy - start.dy) * t,
        ),
      );
    }
  }
  return result;
}

void main() {
  group('scribble-to-erase detector', () {
    test('detects horizontal zigzag as scribble (yes)', () {
      const zigzag = [
        Offset(0, 0),
        Offset(50, 4),
        Offset(0, 12),
        Offset(50, 20),
        Offset(0, 28),
        Offset(50, 36),
      ];
      expect(isScribbleGesture(zigzag), isTrue);
      expect(isCircleLassoGesture(zigzag), isFalse);
      expect(detectPenGesture(zigzag), PenGestureType.scribble);
    });

    test('detects spiral as scribble (yes)', () {
      final spiral = _spiralPoints(center: const Offset(100, 100));
      expect(isScribbleGesture(spiral), isTrue);
      expect(isCircleLassoGesture(spiral), isFalse);
      expect(detectPenGesture(spiral), PenGestureType.scribble);
    });

    test('rejects single circle as scribble (no)', () {
      final circle = _circlePoints(
        center: const Offset(100, 100),
        radius: 30,
        sweepRadians: 2 * pi,
      );
      expect(isScribbleGesture(circle), isFalse);
    });

    test('rejects straight line as scribble and circle (no)', () {
      final line = [for (var i = 0; i <= 20; i++) Offset(i * 5.0, 20)];
      expect(isScribbleGesture(line), isFalse);
      expect(isCircleLassoGesture(line), isFalse);
      expect(detectPenGesture(line), PenGestureType.none);
    });

    test('rejects letter S as scribble and circle (no)', () {
      const letterS = [
        Offset(40, 0),
        Offset(20, 0),
        Offset(4, 10),
        Offset(10, 24),
        Offset(32, 32),
        Offset(40, 46),
        Offset(24, 58),
        Offset(4, 58),
      ];
      expect(isScribbleGesture(letterS), isFalse);
      expect(isCircleLassoGesture(letterS), isFalse);
    });

    test('rejects letter Z as scribble and circle (no)', () {
      const letterZ = [
        Offset(0, 0),
        Offset(45, 0),
        Offset(0, 45),
        Offset(45, 45),
      ];
      expect(isScribbleGesture(letterZ), isFalse);
      expect(isCircleLassoGesture(letterZ), isFalse);
    });

    test('detects dense high-frequency zigzag with <4px samples', () {
      final denseZigzag = _interpolatePath(const [
        Offset(0, 0),
        Offset(48, 2),
        Offset(0, 10),
        Offset(48, 18),
        Offset(0, 26),
        Offset(48, 34),
      ], 1.5);
      expect(isScribbleGesture(denseZigzag), isTrue);
    });

    test('detects vertical zigzag as scribble', () {
      const verticalZigzag = [
        Offset(0, 0),
        Offset(4, 50),
        Offset(12, 0),
        Offset(20, 50),
        Offset(28, 0),
        Offset(36, 50),
      ];
      expect(isScribbleGesture(verticalZigzag), isTrue);
    });

    test('rejects oversized scribble with diagonal > 160 px', () {
      const oversized = [
        Offset(0, 0),
        Offset(180, 0),
        Offset(0, 20),
        Offset(180, 40),
        Offset(0, 60),
        Offset(180, 80),
      ];
      expect(isScribbleGesture(oversized), isFalse);
    });

    test('rejects short scribble with path length < 60 px', () {
      const tiny = [
        Offset(0, 0),
        Offset(8, 0),
        Offset(0, 2),
        Offset(8, 4),
        Offset(0, 6),
        Offset(8, 8),
      ];
      expect(isScribbleGesture(tiny), isFalse);
    });
    test(
      'rejects cursive handwriting word advancing rightward as scribble',
      () {
        // Simulates cursive Russian "оно" / "еще" moving left-to-right with small loops.
        final cursiveWord = _interpolatePath(const [
          Offset(0, 12),
          Offset(10, 4),
          Offset(18, 12),
          Offset(10, 20),
          Offset(24, 14),
          Offset(34, 4),
          Offset(42, 18),
          Offset(54, 6),
          Offset(64, 16),
          Offset(56, 22),
          Offset(72, 12),
          Offset(82, 4),
          Offset(90, 14),
          Offset(82, 22),
          Offset(98, 14),
        ], 2.0);
        expect(isScribbleGesture(cursiveWord), isFalse);
        expect(isCircleLassoGesture(cursiveWord), isFalse);
      },
    );

    test('rejects Russian cursive letter ш/м as scribble', () {
      final letterSh = _interpolatePath(const [
        Offset(0, 0),
        Offset(4, 22),
        Offset(12, 22),
        Offset(16, 0),
        Offset(20, 22),
        Offset(28, 22),
        Offset(32, 0),
        Offset(36, 22),
        Offset(44, 22),
      ], 2.0);
      expect(isScribbleGesture(letterSh), isFalse);
      expect(isCircleLassoGesture(letterSh), isFalse);
    });
  });

  group('circle-to-lasso detector', () {
    test('detects closed 90px circle as lasso (yes)', () {
      final circle90 = _circlePoints(
        center: const Offset(100, 100),
        radius: 45, // 90 px diameter -> diagonal ~127 px >= 72 px
        sweepRadians: 2 * pi,
      );
      expect(isCircleLassoGesture(circle90), isTrue);
      expect(isScribbleGesture(circle90), isFalse);
      expect(detectPenGesture(circle90), PenGestureType.circleLasso);
    });

    test('rejects letter-sized 30px-44px closed loop (e.g. letter o or 0)', () {
      final letterO = _circlePoints(
        center: const Offset(50, 50),
        radius: 18, // 36 px diameter -> diagonal ~51 px < 72 px
        sweepRadians: 2 * pi,
      );
      expect(isCircleLassoGesture(letterO), isFalse);
      expect(detectPenGesture(letterO), PenGestureType.none);
    });

    test('rejects open 300 degree arc (no)', () {
      final openArc = _circlePoints(
        center: const Offset(100, 100),
        radius: 30,
        sweepRadians: 300 * pi / 180,
      );
      expect(isCircleLassoGesture(openArc), isFalse);
      expect(isScribbleGesture(openArc), isFalse);
      expect(detectPenGesture(openArc), PenGestureType.none);
    });

    test('detects counterclockwise closed circle', () {
      final ccwCircle = _circlePoints(
        center: const Offset(80, 80),
        radius: 40,
        sweepRadians: -2 * pi,
      );
      expect(isCircleLassoGesture(ccwCircle), isTrue);
    });

    test('rejects tiny closed circle with diagonal < 24 px', () {
      final tinyCircle = _circlePoints(
        center: const Offset(50, 50),
        radius: 6, // diagonal ~17 px < 24 px
        sweepRadians: 2 * pi,
      );
      expect(isCircleLassoGesture(tinyCircle), isFalse);
    });

    test('rejects degenerate back-and-forth line', () {
      const lineBackAndForth = [Offset(0, 0), Offset(60, 0), Offset(0, 0)];
      expect(isCircleLassoGesture(lineBackAndForth), isFalse);
    });

    test('rejects figure-eight due to inconsistent winding', () {
      final topLoop = _circlePoints(
        center: const Offset(100, 70),
        radius: 30,
        sweepRadians: 2 * pi,
        startAngle: pi / 2,
      );
      final bottomLoop = _circlePoints(
        center: const Offset(100, 130),
        radius: 30,
        sweepRadians: -2 * pi,
        startAngle: -pi / 2,
      );
      final figureEight = [...topLoop, ...bottomLoop.skip(1)];
      expect(isCircleLassoGesture(figureEight), isFalse);
    });
  });
}
