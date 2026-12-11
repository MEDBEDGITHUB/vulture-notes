import 'dart:async';

import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Granular category filter controlling which element types the eraser removes.
@immutable
class EraserFilter {
  final bool eraseInk;
  final bool eraseStamps;
  final bool eraseShapes;
  final bool eraseOther;

  const EraserFilter({
    this.eraseInk = true,
    this.eraseStamps = true,
    this.eraseShapes = true,
    this.eraseOther = false,
  });

  /// Returns whether [element] should be erased under this filter.
  ///
  /// When [eraseElements] is true (the legacy `EraserTool.eraseElements`
  /// flag), non-stroke "other" elements (images, text, markdown, pdf, tables,
  /// textures) are also matched.
  bool matches(PadElement element, {bool eraseElements = false}) =>
      switch (element) {
        PenElement() || PolygonElement() => eraseInk,
        SvgElement() => eraseStamps,
        ShapeElement() => eraseShapes,
        ImageElement() ||
        TextElement() ||
        MarkdownElement() ||
        PdfElement() ||
        TableElement() ||
        TextureElement() => eraseOther || eraseElements,
      };

  EraserFilter copyWith({
    bool? eraseInk,
    bool? eraseStamps,
    bool? eraseShapes,
    bool? eraseOther,
  }) => EraserFilter(
    eraseInk: eraseInk ?? this.eraseInk,
    eraseStamps: eraseStamps ?? this.eraseStamps,
    eraseShapes: eraseShapes ?? this.eraseShapes,
    eraseOther: eraseOther ?? this.eraseOther,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EraserFilter &&
          eraseInk == other.eraseInk &&
          eraseStamps == other.eraseStamps &&
          eraseShapes == other.eraseShapes &&
          eraseOther == other.eraseOther;

  @override
  int get hashCode =>
      Object.hash(eraseInk, eraseStamps, eraseShapes, eraseOther);

  @override
  String toString() =>
      'EraserFilter(ink: $eraseInk, stamps: $eraseStamps, '
      'shapes: $eraseShapes, other: $eraseOther)';
}

/// Manages the active [EraserFilter] with optional [SharedPreferences]
/// persistence and safe in-memory fallback for tests.
class EraserFilterController extends ValueNotifier<EraserFilter> {
  static const String _keyInk = 'vulture_eraser_filter_ink';
  static const String _keyStamps = 'vulture_eraser_filter_stamps';
  static const String _keyShapes = 'vulture_eraser_filter_shapes';
  static const String _keyOther = 'vulture_eraser_filter_other';

  static final EraserFilterController instance = EraserFilterController();

  bool _loaded = false;
  Future<void>? _loading;

  EraserFilterController([super.value = const EraserFilter()]);

  /// Loads persisted filter preferences once if [SharedPreferences] is
  /// available, falling back silently to the current value in unit tests.
  Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    return _loading ??= _loadInternal();
  }

  Future<void> _loadInternal() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final next = EraserFilter(
        eraseInk: prefs.getBool(_keyInk) ?? value.eraseInk,
        eraseStamps: prefs.getBool(_keyStamps) ?? value.eraseStamps,
        eraseShapes: prefs.getBool(_keyShapes) ?? value.eraseShapes,
        eraseOther: prefs.getBool(_keyOther) ?? value.eraseOther,
      );
      _loaded = true;
      if (next != value) {
        value = next;
      }
    } catch (_) {
      // Safe fallback when SharedPreferences is unavailable (e.g. unit tests).
      _loaded = true;
    } finally {
      _loading = null;
    }
  }

  void update(EraserFilter next) {
    if (value == next) return;
    value = next;
    _loaded = true;
    unawaited(_persist(next));
  }

  void setEraseInk(bool enabled) => update(value.copyWith(eraseInk: enabled));

  void setEraseStamps(bool enabled) =>
      update(value.copyWith(eraseStamps: enabled));

  void setEraseShapes(bool enabled) =>
      update(value.copyWith(eraseShapes: enabled));

  void setEraseOther(bool enabled) =>
      update(value.copyWith(eraseOther: enabled));

  void reset() {
    _loaded = false;
    value = const EraserFilter();
  }

  Future<void> _persist(EraserFilter filter) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await Future.wait([
        prefs.setBool(_keyInk, filter.eraseInk),
        prefs.setBool(_keyStamps, filter.eraseStamps),
        prefs.setBool(_keyShapes, filter.eraseShapes),
        prefs.setBool(_keyOther, filter.eraseOther),
      ]);
    } catch (_) {
      // Ignore persistence errors in environments without SharedPreferences.
    }
  }
}
