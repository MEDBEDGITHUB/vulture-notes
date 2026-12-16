import 'dart:math';
import 'dart:ui' show Offset;

const kScribbleMinLength = 120.0;
const kScribbleMinLengthToDiagonalRatio = 4.0;
const kScribbleMinReversals = 4;
const kScribbleMinStep = 10.0;
const kScribbleMinLegSpan = 12.0;
const kScribbleMinLegSpanRatio = 0.18;
const kScribbleMinBacktrackRatio = 0.45;
const kScribbleMaxDiagonal = 160.0;

const kCircleLassoMinDiagonal = 72.0;
const kCircleLassoMinCloseDistance = 12.0;
const kCircleLassoCloseDiagonalRatio = 0.16;
const kCircleLassoMinSweepRadians = 300.0 * pi / 180.0;
const kCircleLassoMaxAbsSweepRadians = 450.0 * pi / 180.0;
const kCircleLassoMinWindingConsistency = 0.82;
const kCircleLassoMinAreaToDiagonalSqRatio = 0.18;

enum PenGestureType { none, scribble, circleLasso }

class _StrokeMetrics {
  final double width;
  final double height;
  final double diagonal;
  final double pathLength;

  const _StrokeMetrics({
    required this.width,
    required this.height,
    required this.diagonal,
    required this.pathLength,
  });
}

_StrokeMetrics? _computeStrokeMetrics(List<Offset> points) {
  if (points.length < 2) return null;
  var minX = double.infinity;
  var maxX = double.negativeInfinity;
  var minY = double.infinity;
  var maxY = double.negativeInfinity;
  var pathLength = 0.0;

  for (var i = 0; i < points.length; i++) {
    final point = points[i];
    if (!point.dx.isFinite || !point.dy.isFinite) return null;
    if (point.dx < minX) minX = point.dx;
    if (point.dx > maxX) maxX = point.dx;
    if (point.dy < minY) minY = point.dy;
    if (point.dy > maxY) maxY = point.dy;
    if (i > 0) {
      pathLength += (point - points[i - 1]).distance;
    }
  }

  final width = maxX - minX;
  final height = maxY - minY;
  final diagonal = sqrt(width * width + height * height);
  return _StrokeMetrics(
    width: width,
    height: height,
    diagonal: diagonal,
    pathLength: pathLength,
  );
}

({int reversals, double posTravel, double negTravel}) _analyzeAxisMotion(
  List<Offset> points, {
  required bool useXAxis,
  required double minLegSpan,
}) {
  var reversals = 0;
  var posTravel = 0.0;
  var negTravel = 0.0;
  var direction = 0;
  var extreme = useXAxis ? points.first.dx : points.first.dy;
  var legStart = extreme;
  var anchor = points.first;

  for (var i = 1; i < points.length; i++) {
    final step = points[i] - anchor;
    if (step.distance < kScribbleMinStep && i != points.length - 1) continue;
    final prevAnchor = anchor;
    anchor = points[i];

    final coord = useXAxis ? points[i].dx : points[i].dy;
    final prevCoord = useXAxis ? prevAnchor.dx : prevAnchor.dy;
    final delta = coord - prevCoord;
    if (delta > 0) {
      posTravel += delta;
    } else if (delta < 0) {
      negTravel += -delta;
    }

    if (direction == 0) {
      final displacement = coord - legStart;
      if (displacement.abs() >= minLegSpan) {
        direction = displacement > 0 ? 1 : -1;
        extreme = coord;
      }
      continue;
    }

    if (direction > 0) {
      if (coord > extreme) {
        extreme = coord;
      } else if (extreme - coord >= minLegSpan) {
        reversals++;
        direction = -1;
        legStart = extreme;
        extreme = coord;
      }
    } else {
      if (coord < extreme) {
        extreme = coord;
      } else if (coord - extreme >= minLegSpan) {
        reversals++;
        direction = 1;
        legStart = extreme;
        extreme = coord;
      }
    }
  }

  return (reversals: reversals, posTravel: posTravel, negTravel: negTravel);
}

bool _passesAxisScribble(
  List<Offset> points, {
  required bool useXAxis,
  required double axisSpan,
}) {
  final minLegSpan = max(
    kScribbleMinLegSpan,
    axisSpan * kScribbleMinLegSpanRatio,
  );
  final motion = _analyzeAxisMotion(
    points,
    useXAxis: useXAxis,
    minLegSpan: minLegSpan,
  );
  if (motion.reversals < kScribbleMinReversals) return false;
  final maxTravel = max(motion.posTravel, motion.negTravel);
  if (maxTravel <= 0) return false;
  final minTravel = min(motion.posTravel, motion.negTravel);
  return (minTravel / maxTravel) >= kScribbleMinBacktrackRatio;
}

/// Returns true when [points] (in screen/logical pixels) form a scribble-to-erase gesture.
bool isScribbleGesture(List<Offset> points) {
  final metrics = _computeStrokeMetrics(points);
  if (metrics == null) return false;
  if (metrics.pathLength < kScribbleMinLength) return false;
  if (metrics.diagonal <= 0 || metrics.diagonal > kScribbleMaxDiagonal) {
    return false;
  }
  if (metrics.pathLength <
      kScribbleMinLengthToDiagonalRatio * metrics.diagonal) {
    return false;
  }

  if ((metrics.width - metrics.height).abs() < 1e-6) {
    return _passesAxisScribble(
          points,
          useXAxis: true,
          axisSpan: metrics.width,
        ) ||
        _passesAxisScribble(points, useXAxis: false, axisSpan: metrics.height);
  }
  final useX = metrics.width > metrics.height;
  return _passesAxisScribble(
    points,
    useXAxis: useX,
    axisSpan: useX ? metrics.width : metrics.height,
  );
}

/// Returns true when [points] (in screen/logical pixels) form a circle-to-lasso gesture.
bool isCircleLassoGesture(List<Offset> points) {
  if (points.length < 3) return false;
  final metrics = _computeStrokeMetrics(points);
  if (metrics == null) return false;
  if (metrics.diagonal < kCircleLassoMinDiagonal) return false;

  final closeThreshold = max(
    kCircleLassoMinCloseDistance,
    kCircleLassoCloseDiagonalRatio * metrics.diagonal,
  );
  if ((points.last - points.first).distance > closeThreshold) {
    return false;
  }

  // Arc-length weighted centroid resists uneven sampling or end-of-stroke pauses.
  var sumX = 0.0;
  var sumY = 0.0;
  var totalLength = 0.0;
  var signedArea2 = 0.0;
  for (var i = 1; i < points.length; i++) {
    final a = points[i - 1];
    final b = points[i];
    final len = (b - a).distance;
    if (len > 0) {
      sumX += (a.dx + b.dx) * 0.5 * len;
      sumY += (a.dy + b.dy) * 0.5 * len;
      totalLength += len;
    }
    signedArea2 += a.dx * b.dy - b.dx * a.dy;
  }
  // Close the polygon for area check.
  signedArea2 +=
      points.last.dx * points.first.dy - points.first.dx * points.last.dy;

  if (totalLength <= 0) return false;
  final area = signedArea2.abs() * 0.5;
  if (area <
      kCircleLassoMinAreaToDiagonalSqRatio *
          metrics.diagonal *
          metrics.diagonal) {
    return false;
  }

  final centroid = Offset(sumX / totalLength, sumY / totalLength);
  var signedAngle = 0.0;
  var absAngle = 0.0;
  for (var i = 1; i < points.length; i++) {
    final v1 = points[i - 1] - centroid;
    final v2 = points[i] - centroid;
    if (v1.distanceSquared < 1e-6 || v2.distanceSquared < 1e-6) continue;
    final cross = v1.dx * v2.dy - v1.dy * v2.dx;
    final dot = v1.dx * v2.dx + v1.dy * v2.dy;
    final delta = atan2(cross, dot);
    signedAngle += delta;
    absAngle += delta.abs();
  }

  if (absAngle <= 0 || absAngle > kCircleLassoMaxAbsSweepRadians) return false;
  if (signedAngle.abs() < kCircleLassoMinSweepRadians) return false;
  if (signedAngle.abs() < absAngle * kCircleLassoMinWindingConsistency) {
    return false;
  }
  return true;
}

/// Detects whether [points] represent a scribble-to-erase or circle-to-lasso gesture.
PenGestureType detectPenGesture(
  List<Offset> points, {
  bool scribbleToErase = true,
  bool circleToLasso = true,
}) {
  if (scribbleToErase && isScribbleGesture(points)) {
    return PenGestureType.scribble;
  }
  if (circleToLasso && isCircleLassoGesture(points)) {
    return PenGestureType.circleLasso;
  }
  return PenGestureType.none;
}

/// Samples points along [points] so consecutive samples are at most [spacing] apart.
List<Offset> sampleGesturePath(
  List<Offset> points,
  double spacing, {
  int maxSamples = 128,
}) {
  if (points.isEmpty) return const [];
  if (points.length == 1 || spacing <= 0 || !spacing.isFinite) {
    return List<Offset>.of(points);
  }
  var totalLength = 0.0;
  for (var i = 1; i < points.length; i++) {
    totalLength += (points[i] - points[i - 1]).distance;
  }
  final effectiveSpacing = totalLength > 0 && maxSamples > 1
      ? max(spacing, totalLength / (maxSamples - 1))
      : spacing;

  final samples = <Offset>[points.first];
  for (var i = 1; i < points.length; i++) {
    final start = points[i - 1];
    final end = points[i];
    final distance = (end - start).distance;
    if (distance <= 0) continue;
    final steps = max(1, (distance / effectiveSpacing).ceil());
    for (var s = 1; s <= steps; s++) {
      final t = s / steps;
      samples.add(
        Offset(
          start.dx + (end.dx - start.dx) * t,
          start.dy + (end.dy - start.dy) * t,
        ),
      );
    }
  }
  return samples;
}
