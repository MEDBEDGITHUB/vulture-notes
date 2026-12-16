import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Default maximum output long side in pixels (per SCANNER.md §4).
const int kDefaultScanLongSide = 2400;

/// Supported output resolution caps.
const List<int> kScanLongSideOptions = [1600, 2400, 3200];

/// Vertical spacing between stacked scanned sheets inserted onto a page.
const double kScanStackGap = 16.0;

/// Reversible per-page cleaning modes (per SCANNER.md §4).
enum ScanCleanMode {
  photo('photo'),
  paper('paper'),
  ink('ink'),
  pencil('pencil');

  final String wireName;
  const ScanCleanMode(this.wireName);

  static ScanCleanMode fromWireName(String? name) {
    for (final mode in values) {
      if (mode.wireName == name) return mode;
    }
    return ScanCleanMode.paper;
  }
}

/// Four normalized `0..1` corners in clockwise order:
/// `[topLeft, topRight, bottomRight, bottomLeft]`.
@immutable
class ScanQuad {
  final Offset topLeft;
  final Offset topRight;
  final Offset bottomRight;
  final Offset bottomLeft;

  const ScanQuad({
    required this.topLeft,
    required this.topRight,
    required this.bottomRight,
    required this.bottomLeft,
  });

  static const ScanQuad defaultMargin = ScanQuad(
    topLeft: Offset(0.05, 0.05),
    topRight: Offset(0.95, 0.05),
    bottomRight: Offset(0.95, 0.95),
    bottomLeft: Offset(0.05, 0.95),
  );

  static const ScanQuad full = ScanQuad(
    topLeft: Offset(0.0, 0.0),
    topRight: Offset(1.0, 0.0),
    bottomRight: Offset(1.0, 1.0),
    bottomLeft: Offset(0.0, 1.0),
  );

  List<Offset> get corners => [topLeft, topRight, bottomRight, bottomLeft];

  ScanQuad withCorner(int index, Offset point) {
    final clamped = Offset(point.dx.clamp(0.0, 1.0), point.dy.clamp(0.0, 1.0));
    return switch (index) {
      0 => ScanQuad(
        topLeft: clamped,
        topRight: topRight,
        bottomRight: bottomRight,
        bottomLeft: bottomLeft,
      ),
      1 => ScanQuad(
        topLeft: topLeft,
        topRight: clamped,
        bottomRight: bottomRight,
        bottomLeft: bottomLeft,
      ),
      2 => ScanQuad(
        topLeft: topLeft,
        topRight: topRight,
        bottomRight: clamped,
        bottomLeft: bottomLeft,
      ),
      _ => ScanQuad(
        topLeft: topLeft,
        topRight: topRight,
        bottomRight: bottomRight,
        bottomLeft: clamped,
      ),
    };
  }

  /// Rotates the normalized quad 90° clockwise along with the image.
  ScanQuad rotated90Cw() {
    Offset rot(Offset p) => Offset(1.0 - p.dy, p.dx);
    // After rotating image 90° CW: old bottomLeft becomes topLeft, etc.
    return ScanQuad(
      topLeft: rot(bottomLeft),
      topRight: rot(topLeft),
      bottomRight: rot(topRight),
      bottomLeft: rot(bottomRight),
    );
  }

  List<List<double>> toJsonList() => [
    [_round4(topLeft.dx), _round4(topLeft.dy)],
    [_round4(topRight.dx), _round4(topRight.dy)],
    [_round4(bottomRight.dx), _round4(bottomRight.dy)],
    [_round4(bottomLeft.dx), _round4(bottomLeft.dy)],
  ];

  static ScanQuad? fromJsonList(Object? raw) {
    if (raw is! List || raw.length != 4) return null;
    final pts = <Offset>[];
    for (final entry in raw) {
      if (entry is! List || entry.length < 2) return null;
      final x = (entry[0] as num?)?.toDouble();
      final y = (entry[1] as num?)?.toDouble();
      if (x == null || y == null) return null;
      pts.add(Offset(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0)));
    }
    return ScanQuad(
      topLeft: pts[0],
      topRight: pts[1],
      bottomRight: pts[2],
      bottomLeft: pts[3],
    );
  }

  static double _round4(double v) => (v * 10000).round() / 10000;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ScanQuad &&
        other.topLeft == topLeft &&
        other.topRight == topRight &&
        other.bottomRight == bottomRight &&
        other.bottomLeft == bottomLeft;
  }

  @override
  int get hashCode => Object.hash(topLeft, topRight, bottomRight, bottomLeft);
}

/// Snaps horizontal edges (top/bottom) and vertical edges (left/right) of [quad]
/// to exact screen axes when their tilt is within [thresholdDegrees] (default 3°).
ScanQuad snapQuadAxes(ScanQuad quad, {double thresholdDegrees = 3.0}) {
  final tanLimit = math.tan(thresholdDegrees * math.pi / 180.0);
  var tl = quad.topLeft;
  var tr = quad.topRight;
  var br = quad.bottomRight;
  var bl = quad.bottomLeft;

  // Top edge horizontal snap
  final topDx = (tr.dx - tl.dx).abs();
  final topDy = (tr.dy - tl.dy).abs();
  if (topDx > 1e-4 && topDy / topDx <= tanLimit) {
    final avgY = (tl.dy + tr.dy) / 2;
    tl = Offset(tl.dx, avgY);
    tr = Offset(tr.dx, avgY);
  }

  // Bottom edge horizontal snap
  final botDx = (br.dx - bl.dx).abs();
  final botDy = (br.dy - bl.dy).abs();
  if (botDx > 1e-4 && botDy / botDx <= tanLimit) {
    final avgY = (bl.dy + br.dy) / 2;
    bl = Offset(bl.dx, avgY);
    br = Offset(br.dx, avgY);
  }

  // Left edge vertical snap
  final leftDx = (bl.dx - tl.dx).abs();
  final leftDy = (bl.dy - tl.dy).abs();
  if (leftDy > 1e-4 && leftDx / leftDy <= tanLimit) {
    final avgX = (tl.dx + bl.dx) / 2;
    tl = Offset(avgX, tl.dy);
    bl = Offset(avgX, bl.dy);
  }

  // Right edge vertical snap
  final rightDx = (br.dx - tr.dx).abs();
  final rightDy = (br.dy - tr.dy).abs();
  if (rightDy > 1e-4 && rightDx / rightDy <= tanLimit) {
    final avgX = (tr.dx + br.dx) / 2;
    tr = Offset(avgX, tr.dy);
    br = Offset(avgX, br.dy);
  }

  return ScanQuad(topLeft: tl, topRight: tr, bottomRight: br, bottomLeft: bl);
}

/// Nudges a normalized corner point toward the strongest local corner/edge
/// luminance gradient inside the 2D neighborhood around [normalizedPoint]
/// in [image] (SCANNER.md §4).
Offset snapCornerToGradient(
  img.Image image,
  Offset normalizedPoint, {
  int searchRadiusPx = 14,
  double minGradient = 24.0,
}) {
  final w = image.width;
  final h = image.height;
  if (w < 4 || h < 4) return normalizedPoint;

  final cx = (normalizedPoint.dx.clamp(0.0, 1.0) * (w - 1)).round();
  final cy = (normalizedPoint.dy.clamp(0.0, 1.0) * (h - 1)).round();
  final minX = math.max(1, cx - searchRadiusPx);
  final maxX = math.min(w - 2, cx + searchRadiusPx);
  final minY = math.max(1, cy - searchRadiusPx);
  final maxY = math.min(h - 2, cy + searchRadiusPx);

  double lumaAt(int x, int y) {
    final p = image.getPixel(x, y);
    return 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
  }

  // First look for a true 2D corner (strong gradient along BOTH X and Y).
  var bestX = cx;
  var bestY = cy;
  var bestCornerScore = minGradient;
  for (var y = minY; y <= maxY; y++) {
    for (var x = minX; x <= maxX; x++) {
      final gx = (lumaAt(x + 1, y) - lumaAt(x - 1, y)).abs();
      final gy = (lumaAt(x, y + 1) - lumaAt(x, y - 1)).abs();
      final cornerScore = math.min(gx, gy);
      if (cornerScore > bestCornerScore) {
        bestCornerScore = cornerScore;
        bestX = x;
        bestY = y;
      }
    }
  }
  if (bestCornerScore > minGradient) {
    return Offset(
      (bestX / (w - 1)).clamp(0.0, 1.0),
      (bestY / (h - 1)).clamp(0.0, 1.0),
    );
  }

  // Fall back to strongest 1D edge along row and column near handle.
  var bestGradX = minGradient;
  for (var x = minX; x <= maxX; x++) {
    final gx = (lumaAt(x + 1, cy) - lumaAt(x - 1, cy)).abs();
    if (gx > bestGradX) {
      bestGradX = gx;
      bestX = x;
    }
  }
  var bestGradY = minGradient;
  for (var y = minY; y <= maxY; y++) {
    final gy = (lumaAt(cx, y + 1) - lumaAt(cx, y - 1)).abs();
    if (gy > bestGradY) {
      bestGradY = gy;
      bestY = y;
    }
  }

  return Offset(
    (bestX / (w - 1)).clamp(0.0, 1.0),
    (bestY / (h - 1)).clamp(0.0, 1.0),
  );
}

/// Output produced by [processScannedPage] for a single scanned sheet.
@immutable
class ScannedPageResult {
  final Uint8List encodedBytes;
  final int width;
  final int height;
  final String fileExtension;
  final ScanCleanMode mode;
  final ScanQuad quad;
  final int maxLongSide;
  final String? ocrText;

  const ScannedPageResult({
    required this.encodedBytes,
    required this.width,
    required this.height,
    required this.fileExtension,
    required this.mode,
    required this.quad,
    required this.maxLongSide,
    this.ocrText,
  });

  int get byteSize => encodedBytes.length;

  ScannedPageResult copyWithOcr(String? ocr) {
    final normalized = ocr?.trim();
    return ScannedPageResult(
      encodedBytes: encodedBytes,
      width: width,
      height: height,
      fileExtension: fileExtension,
      mode: mode,
      quad: quad,
      maxLongSide: maxLongSide,
      ocrText: (normalized != null && normalized.isNotEmpty)
          ? normalized
          : null,
    );
  }

  /// Metadata stored in `ImageElement.extra['scan']` per SCANNER.md §6.
  Map<String, dynamic> toScanExtraJson() => {
    'v': 1,
    'quad': quad.toJsonList(),
    'mode': mode.wireName,
    'long_side': maxLongSide,
  };
}

/// Mutable draft for one page inside an active multi-page scan session.
///
/// [rawBytes] is strictly immutable for the lifetime of the draft so re-crop,
/// rotation, and mode switching are always lossless & reversible.
class ScannedPageDraft {
  final String id;
  final Uint8List rawBytes;
  final String? sourceName;
  ScanQuad quad;
  ScanCleanMode mode;
  int quarterTurns;
  int maxLongSide;
  ScannedPageResult? cachedResult;

  ScannedPageDraft({
    required this.id,
    required this.rawBytes,
    this.sourceName,
    this.quad = ScanQuad.defaultMargin,
    this.mode = ScanCleanMode.paper,
    this.quarterTurns = 0,
    this.maxLongSide = kDefaultScanLongSide,
    this.cachedResult,
  });

  ScannedPageResult ensureProcessed() {
    final existing = cachedResult;
    if (existing != null) return existing;
    final processed = processScannedPage(
      rawBytes: rawBytes,
      quad: quad,
      mode: mode,
      maxLongSide: maxLongSide,
      quarterTurns: quarterTurns,
    );
    cachedResult = processed;
    return processed;
  }

  void invalidate() {
    cachedResult = null;
  }
}

/// Runs the on-device document scan pipeline on immutable [rawBytes]:
/// decode + EXIF orient → optional rotation → perspective `copyRectify` capped
/// at [maxLongSide] → reversible clean mode → encode (`JPEG q88` for
/// photo/paper/pencil, lossless `PNG` for bilevel ink).
ScannedPageResult processScannedPage({
  required Uint8List rawBytes,
  required ScanQuad quad,
  required ScanCleanMode mode,
  int maxLongSide = kDefaultScanLongSide,
  int quarterTurns = 0,
}) {
  final decoded = img.decodeImage(rawBytes);
  if (decoded == null) {
    throw const FormatException('Could not decode scanned image bytes.');
  }

  var src = img.bakeOrientation(decoded);
  final turns = ((quarterTurns % 4) + 4) % 4;
  if (turns != 0) {
    src = img.copyRotate(src, angle: turns * 90);
  }

  final sw = (src.width - 1).toDouble();
  final sh = (src.height - 1).toDouble();
  final tl = Offset(quad.topLeft.dx * sw, quad.topLeft.dy * sh);
  final tr = Offset(quad.topRight.dx * sw, quad.topRight.dy * sh);
  final br = Offset(quad.bottomRight.dx * sw, quad.bottomRight.dy * sh);
  final bl = Offset(quad.bottomLeft.dx * sw, quad.bottomLeft.dy * sh);

  final estWidth = math.max((tr - tl).distance, (br - bl).distance);
  final estHeight = math.max((bl - tl).distance, (br - tr).distance);
  var outW = math.max(16, estWidth.round());
  var outH = math.max(16, estHeight.round());

  final longSide = math.max(outW, outH);
  if (longSide > maxLongSide && maxLongSide > 0) {
    final scale = maxLongSide / longSide;
    outW = math.max(16, (outW * scale).round());
    outH = math.max(16, (outH * scale).round());
  }

  final target = img.Image(width: outW, height: outH, numChannels: 3);
  final rectified = img.copyRectify(
    src,
    topLeft: img.Point(tl.dx, tl.dy),
    topRight: img.Point(tr.dx, tr.dy),
    bottomLeft: img.Point(bl.dx, bl.dy),
    bottomRight: img.Point(br.dx, br.dy),
    interpolation: img.Interpolation.linear,
    toImage: target,
  );

  final cleaned = switch (mode) {
    ScanCleanMode.photo => rectified,
    ScanCleanMode.paper => _cleanPaper(rectified),
    ScanCleanMode.ink => _cleanInkSauvola(rectified),
    ScanCleanMode.pencil => _cleanPencil(rectified),
  };

  final Uint8List encoded;
  final String ext;
  if (mode == ScanCleanMode.ink) {
    encoded = Uint8List.fromList(img.encodePng(cleaned));
    ext = 'png';
  } else {
    encoded = Uint8List.fromList(img.encodeJpg(cleaned, quality: 88));
    ext = 'jpg';
  }

  return ScannedPageResult(
    encodedBytes: encoded,
    width: cleaned.width,
    height: cleaned.height,
    fileExtension: ext,
    mode: mode,
    quad: quad,
    maxLongSide: maxLongSide,
  );
}

/// `paper`: grayscale + deterministic 2nd/98th percentile white balance + mild contrast.
img.Image _cleanPaper(img.Image src) {
  final luma = _computeLumaArray(src);
  final (p2, p98) = _percentiles2And98(luma);
  final span = math.max(1.0, (p98 - p2).toDouble());
  final out = img.Image(width: src.width, height: src.height, numChannels: 3);

  var idx = 0;
  for (var y = 0; y < src.height; y++) {
    for (var x = 0; x < src.width; x++) {
      final norm = ((luma[idx++] - p2) / span).clamp(0.0, 1.0);
      // Mild S-curve contrast boost keeping paper bright and text crisp.
      final boosted = ((norm - 0.5) * 1.15 + 0.5).clamp(0.0, 1.0);
      final v = (boosted * 255.0).round();
      out.setPixelRgb(x, y, v, v, v);
    }
  }
  return out;
}

/// `pencil`: grayscale + 2nd/98th percentile contrast stretch with NO threshold
/// so faint graphite strokes are preserved.
img.Image _cleanPencil(img.Image src) {
  final luma = _computeLumaArray(src);
  final (p2, p98) = _percentiles2And98(luma);
  final span = math.max(1.0, (p98 - p2).toDouble());
  final out = img.Image(width: src.width, height: src.height, numChannels: 3);

  var idx = 0;
  for (var y = 0; y < src.height; y++) {
    for (var x = 0; x < src.width; x++) {
      final norm = ((luma[idx++] - p2) / span).clamp(0.0, 1.0);
      // Gentle gamma < 1 slightly darkens mid-tones (faint pencil) without clipping.
      final v = (math.pow(norm, 1.15) * 255.0).round().clamp(0, 255);
      out.setPixelRgb(x, y, v, v, v);
    }
  }
  return out;
}

/// `ink`: Sauvola adaptive threshold (using O(W*H) integral images) +
/// connected-component despeckle removing isolated dark dots below 6 px.
img.Image _cleanInkSauvola(img.Image src) {
  final w = src.width;
  final h = src.height;
  final luma = _computeLumaArray(src);

  final stride = w + 1;
  final sum = Float64List(stride * (h + 1));
  final sqSum = Float64List(stride * (h + 1));

  for (var y = 0; y < h; y++) {
    var rowSum = 0.0;
    var rowSq = 0.0;
    final rowOffset = (y + 1) * stride;
    final prevOffset = y * stride;
    final lumaRow = y * w;
    for (var x = 0; x < w; x++) {
      final v = luma[lumaRow + x].toDouble();
      rowSum += v;
      rowSq += v * v;
      sum[rowOffset + x + 1] = sum[prevOffset + x + 1] + rowSum;
      sqSum[rowOffset + x + 1] = sqSum[prevOffset + x + 1] + rowSq;
    }
  }

  final radius = math.max(7, math.min(18, (math.min(w, h) / 48).round()));
  const k = 0.28;
  const rDynamic = 128.0;
  final binary = Uint8List(w * h); // 1 = dark ink, 0 = white paper

  for (var y = 0; y < h; y++) {
    final y0 = math.max(0, y - radius);
    final y1 = math.min(h - 1, y + radius);
    final r0 = y0 * stride;
    final r1 = (y1 + 1) * stride;
    for (var x = 0; x < w; x++) {
      final x0 = math.max(0, x - radius);
      final x1 = math.min(w - 1, x + radius);
      final count = (x1 - x0 + 1) * (y1 - y0 + 1);
      final s =
          sum[r1 + x1 + 1] - sum[r0 + x1 + 1] - sum[r1 + x0] + sum[r0 + x0];
      final s2 =
          sqSum[r1 + x1 + 1] -
          sqSum[r0 + x1 + 1] -
          sqSum[r1 + x0] +
          sqSum[r0 + x0];
      final mean = s / count;
      final variance = math.max(0.0, (s2 / count) - mean * mean);
      final stdDev = math.sqrt(variance);
      final threshold = mean * (1.0 + k * ((stdDev / rDynamic) - 1.0));
      final idx = y * w + x;
      binary[idx] = luma[idx] < threshold ? 1 : 0;
    }
  }

  _despeckleBelow(binary, w, h, minPixels: 6);

  final out = img.Image(width: w, height: h, numChannels: 3);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      final v = binary[row + x] == 1 ? 0 : 255;
      out.setPixelRgb(x, y, v, v, v);
    }
  }
  return out;
}

void _despeckleBelow(Uint8List binary, int w, int h, {required int minPixels}) {
  final visited = Uint8List(w * h);
  final queue = <int>[];
  final component = <int>[];

  for (var i = 0; i < binary.length; i++) {
    if (binary[i] == 0 || visited[i] == 1) continue;
    queue.clear();
    component.clear();
    queue.add(i);
    visited[i] = 1;
    var head = 0;
    while (head < queue.length) {
      final cur = queue[head++];
      component.add(cur);
      final cx = cur % w;
      final cy = cur ~/ w;
      if (cx > 0) {
        final n = cur - 1;
        if (binary[n] == 1 && visited[n] == 0) {
          visited[n] = 1;
          queue.add(n);
        }
      }
      if (cx + 1 < w) {
        final n = cur + 1;
        if (binary[n] == 1 && visited[n] == 0) {
          visited[n] = 1;
          queue.add(n);
        }
      }
      if (cy > 0) {
        final n = cur - w;
        if (binary[n] == 1 && visited[n] == 0) {
          visited[n] = 1;
          queue.add(n);
        }
      }
      if (cy + 1 < h) {
        final n = cur + w;
        if (binary[n] == 1 && visited[n] == 0) {
          visited[n] = 1;
          queue.add(n);
        }
      }
    }
    if (component.length < minPixels) {
      for (final idx in component) {
        binary[idx] = 0;
      }
    }
  }
}

Uint8List _computeLumaArray(img.Image src) {
  final w = src.width;
  final h = src.height;
  final out = Uint8List(w * h);
  var idx = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = src.getPixel(x, y);
      out[idx++] = (0.299 * p.r + 0.587 * p.g + 0.114 * p.b).round().clamp(
        0,
        255,
      );
    }
  }
  return out;
}

(int, int) _percentiles2And98(Uint8List luma) {
  final hist = List<int>.filled(256, 0);
  for (final v in luma) {
    hist[v]++;
  }
  final total = luma.length;
  final lowTarget = (total * 0.02).floor();
  final highTarget = (total * 0.98).ceil();
  var acc = 0;
  var p2 = 0;
  var p98 = 255;
  var foundLow = false;
  for (var i = 0; i < 256; i++) {
    acc += hist[i];
    if (!foundLow && acc >= lowTarget) {
      p2 = i;
      foundLow = true;
    }
    if (acc >= highTarget) {
      p98 = i;
      break;
    }
  }
  if (p98 <= p2) {
    return (0, 255);
  }
  return (p2, p98);
}

/// Formats byte sizes compactly for the Review screen total-size indicator.
String formatScanBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb >= 100 ? 0 : 1)} KB';
  final mb = kb / 1024;
  return '${mb.toStringAsFixed(2)} MB';
}
