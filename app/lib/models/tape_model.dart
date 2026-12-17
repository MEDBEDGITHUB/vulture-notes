import 'dart:math' as math;

import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/helpers/color.dart';
import 'package:butterfly/helpers/point.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';

/// Key stored inside `ShapeElement.extra` to mark a standard `RectangleShape`
/// as an interactive Study Tape cover strip without modifying `.bfly` schemas.
const String kTapeExtraKey = 'vulture_tape';

/// Key stored inside `PenElement.extra` linking a stroke to an audio recording
/// timestamp (`{'recId': String, 'ms': int}`).
const String kStrokeAudioExtraKey = 'audio';

/// Default world-space height for a newly dragged horizontal tape strip.
const double kDefaultTapeHeight = 28.0;

/// Minimum world-space width for a newly created tape strip.
const double kMinTapeWidth = 48.0;

/// Minimum world-space height for a newly created tape strip.
const double kMinTapeHeight = 20.0;

/// Returns `true` when [element] is a Study Tape stored as a `ShapeElement`
/// with a [RectangleShape] and `extra['vulture_tape']` metadata.
bool isTapeElement(PadElement element) {
  if (element is! ShapeElement) return false;
  if (element.property.shape is! RectangleShape) return false;
  return element.extra[kTapeExtraKey] is Map;
}

/// Returns `true` when [element] is a Study Tape currently in the revealed
/// (translucent) state.
bool isTapeRevealed(PadElement element) {
  if (!isTapeElement(element)) return false;
  final meta = element.extra[kTapeExtraKey];
  if (meta is! Map) return false;
  return meta['revealed'] == true;
}

/// Computes the normalized world-space bounding box of [element].
Rect tapeElementBounds(ShapeElement element) => Rect.fromPoints(
  element.firstPosition.toOffset(),
  element.secondPosition.toOffset(),
);

/// Computes a crisp horizontal/rectangular strip bounds from a user drag
/// between [start] and [end], guaranteeing sensible minimum width and height.
Rect computeTapeRect({
  required Offset start,
  required Offset end,
  double height = kDefaultTapeHeight,
}) {
  final minHeight = math.max(height, kMinTapeHeight);
  final rawWidth = (end.dx - start.dx).abs();
  final rawHeight = (end.dy - start.dy).abs();

  final double left;
  final double right;
  if (rawWidth >= kMinTapeWidth) {
    left = math.min(start.dx, end.dx);
    right = math.max(start.dx, end.dx);
  } else {
    final centerX = (start.dx + end.dx) / 2;
    left = centerX - kMinTapeWidth / 2;
    right = centerX + kMinTapeWidth / 2;
  }

  final double top;
  final double bottom;
  if (rawHeight >= minHeight) {
    top = math.min(start.dy, end.dy);
    bottom = math.max(start.dy, end.dy);
  } else {
    final centerY = (start.dy + end.dy) / 2;
    top = centerY - minHeight / 2;
    bottom = centerY + minHeight / 2;
  }

  return Rect.fromLTRB(left, top, right, bottom);
}

SRGBColor _srgbFromArgbInt(int argb) {
  final alpha = (argb >> 24) & 0xFF;
  return SRGBColor.from(
    a: alpha == 0 ? 255 : alpha,
    r: (argb >> 16) & 0xFF,
    g: (argb >> 8) & 0xFF,
    b: argb & 0xFF,
  );
}

/// Creates a standard `.bfly`-native [ShapeElement] representing a hidden Study
/// Tape cover strip.
ShapeElement createTapeElement({
  required Offset start,
  required Offset end,
  double height = kDefaultTapeHeight,
  int? color,
  String collection = '',
}) {
  final rect = computeTapeRect(start: start, end: end, height: height);
  final baseColor = color != null
      ? _srgbFromArgbInt(color)
      : srgbFromColor(NoteColors.light.accent);

  return ShapeElement(
    id: createUniqueId(),
    collection: collection,
    firstPosition: rect.topLeft.toPoint(),
    secondPosition: rect.bottomRight.toPoint(),
    property: ShapeProperty(
      strokeWidth: 1.5,
      paint: ElementPaint.solid(color: baseColor),
      shape: RectangleShape(
        fillPaint: ElementPaint.solid(color: baseColor),
        topLeftCornerRadius: 12,
        topRightCornerRadius: 12,
        bottomLeftCornerRadius: 12,
        bottomRightCornerRadius: 12,
      ),
    ),
    extra: <String, dynamic>{
      kTapeExtraKey: <String, dynamic>{'v': 1, 'revealed': false},
    },
  );
}

/// Returns a copy of tape [element] with its `revealed` state set to [revealed].
ShapeElement copyTapeWithRevealed(ShapeElement element, bool revealed) {
  final nextExtra = Map<String, dynamic>.from(element.extra);
  final existingMeta = element.extra[kTapeExtraKey];
  final nextMeta = existingMeta is Map
      ? Map<String, dynamic>.from(existingMeta)
      : <String, dynamic>{};
  nextMeta['v'] = nextMeta['v'] ?? 1;
  nextMeta['revealed'] = revealed;
  nextExtra[kTapeExtraKey] = nextMeta;
  return element.copyWith(extra: nextExtra);
}

/// Lists all Study Tape elements on [page] in paint order.
List<ShapeElement> listTapesOnPage(DocumentPage page) => [
  for (final layer in page.layers)
    for (final element in layer.content)
      if (isTapeElement(element)) element as ShapeElement,
];

bool _hitTestTape(
  ShapeElement element,
  Offset worldPosition,
  double tolerance,
) {
  final rect = tapeElementBounds(element);
  final radians = -element.rotation * math.pi / 180;
  final testPoint = radians == 0
      ? worldPosition
      : worldPosition.rotate(rect.center, radians);
  return rect.inflate(tolerance).contains(testPoint);
}

/// Returns the flattened index in `state.page.content` of the topmost visible
/// Study Tape covering [worldPosition], or `null` if none matches.
int? findTapeIndexAt(
  DocumentState state,
  Offset worldPosition, {
  double tolerance = 4.0,
}) {
  if (state is! DocumentLoaded) return null;
  final invisibleLayers = state is DocumentLoadSuccess
      ? state.invisibleLayers
      : const <String>{};
  final entries = <(int index, ShapeElement tape)>[];
  var flatIndex = 0;
  for (final layer in state.page.layers) {
    final visible = !invisibleLayers.contains(layer.id);
    for (final element in layer.content) {
      if (visible && isTapeElement(element)) {
        entries.add((flatIndex, element as ShapeElement));
      }
      flatIndex++;
    }
  }
  for (var i = entries.length - 1; i >= 0; i--) {
    final (index, tape) = entries[i];
    if (_hitTestTape(tape, worldPosition, tolerance)) {
      return index;
    }
  }
  return null;
}

/// Returns `true` if the current page in [state] contains at least one tape.
bool hasAnyTapes(DocumentState state) {
  if (state is! DocumentLoaded) return false;
  return state.page.content.any(isTapeElement);
}

/// Returns `true` if the current page in [state] has at least one tape and
/// every tape is currently revealed.
bool areAllTapesRevealed(DocumentState state) {
  if (state is! DocumentLoaded) return false;
  var found = false;
  for (final element in state.page.content) {
    if (isTapeElement(element)) {
      found = true;
      if (!isTapeRevealed(element)) return false;
    }
  }
  return found;
}

/// Toggles the `revealed` state of the topmost tape at [worldPosition].
/// Returns `true` if a tape was found and toggled.
bool toggleTapeAt(DocumentBloc bloc, Offset worldPosition) {
  final state = bloc.state;
  if (state is! DocumentLoadSuccess) return false;
  final index = findTapeIndexAt(state, worldPosition);
  if (index == null) return false;
  final content = state.page.content;
  if (index < 0 || index >= content.length) return false;
  final element = content[index];
  if (element is! ShapeElement) return false;
  final id = element.id;
  if (id == null) return false;
  final updated = copyTapeWithRevealed(element, !isTapeRevealed(element));
  bloc.add(
    ElementsChanged({
      id: [updated],
    }, pageName: state.pageName),
  );
  return true;
}

/// Toggles a specific Study Tape by its element [tapeId].
/// Returns `true` if found and toggled.
bool toggleTapeById(DocumentBloc bloc, String tapeId) {
  final state = bloc.state;
  if (state is! DocumentLoadSuccess) return false;
  for (final element in state.page.content) {
    if (element is ShapeElement &&
        element.id == tapeId &&
        isTapeElement(element)) {
      final updated = copyTapeWithRevealed(element, !isTapeRevealed(element));
      bloc.add(
        ElementsChanged({
          tapeId: [updated],
        }, pageName: state.pageName),
      );
      return true;
    }
  }
  return false;
}

/// Sets the `revealed` state of every Study Tape on the active page in one
/// atomic [ElementsChanged] event.
void setAllTapesRevealed(DocumentBloc bloc, bool revealed) {
  final state = bloc.state;
  if (state is! DocumentLoadSuccess) return;
  final updates = <String, List<PadElement>>{};
  for (final element in state.page.content) {
    if (element is ShapeElement &&
        isTapeElement(element) &&
        element.id != null &&
        isTapeRevealed(element) != revealed) {
      updates[element.id!] = [copyTapeWithRevealed(element, revealed)];
    }
  }
  if (updates.isEmpty) return;
  bloc.add(ElementsChanged(updates, pageName: state.pageName));
}

double _distanceToSegmentSquared(Offset p, Offset a, Offset b) {
  final ab = b - a;
  final lenSq = ab.distanceSquared;
  if (lenSq == 0) return (p - a).distanceSquared;
  final t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / lenSq).clamp(
    0.0,
    1.0,
  );
  final proj = Offset(a.dx + ab.dx * t, a.dy + ab.dy * t);
  return (p - proj).distanceSquared;
}

double _distanceToPenStroke(PenElement element, Offset worldPosition) {
  final pts = element.points;
  if (pts.isEmpty) return double.infinity;
  if (pts.length == 1) {
    return (worldPosition - Offset(pts.first.x, pts.first.y)).distance;
  }
  var bestSq = double.infinity;
  for (var i = 0; i < pts.length - 1; i++) {
    final a = Offset(pts[i].x, pts[i].y);
    final b = Offset(pts[i + 1].x, pts[i + 1].y);
    final distSq = _distanceToSegmentSquared(worldPosition, a, b);
    if (distSq < bestSq) bestSq = distSq;
  }
  return math.sqrt(bestSq);
}

/// Finds the audio tag (`{'recId': ..., 'ms': ...}`) attached to the closest
/// visible [PenElement] within [tolerance] world units of [worldPosition].
Map<String, dynamic>? findAudioTagAt(
  DocumentState state,
  Offset worldPosition, {
  double tolerance = 18,
}) {
  if (state is! DocumentLoaded) return null;
  final invisibleLayers = state is DocumentLoadSuccess
      ? state.invisibleLayers
      : const <String>{};

  Map<String, dynamic>? bestTag;
  var bestDistance = double.infinity;

  for (final layer in state.page.layers) {
    if (invisibleLayers.contains(layer.id)) continue;
    for (final element in layer.content) {
      if (element is! PenElement) continue;
      final rawAudio = element.extra[kStrokeAudioExtraKey];
      if (rawAudio is! Map) continue;
      final recId = rawAudio['recId'];
      final ms = rawAudio['ms'];
      if (recId is! String || recId.isEmpty || ms is! num) continue;

      final effectiveTolerance = math.max(
        tolerance,
        element.property.strokeWidth / 2,
      );
      final dist = _distanceToPenStroke(element, worldPosition);
      if (dist <= effectiveTolerance && dist <= bestDistance) {
        bestDistance = dist;
        bestTag = Map<String, dynamic>.from(rawAudio);
      }
    }
  }
  return bestTag;
}
