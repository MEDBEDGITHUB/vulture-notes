import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Identifiers for every tool that can be shown in the Notewise floating pill.
///
/// The first 7 values ([coreTools]) are enabled by default; the remaining 6
/// study / extra tools ([extraTools]) are opt-in via the `+` customize sheet.
enum PillToolId {
  pen,
  highlighter,
  eraser,
  select,
  shape,
  text,
  stamp,
  tape,
  spacer,
  zoombox,
  ruler,
  laser,
  audio,
}

/// Manages which [PillToolId] items appear in the floating editor pill.
///
/// Persists the enabled set in [SharedPreferences] under [prefsKey] and
/// guarantees that at least one tool always remains enabled.
class PillToolsConfigStore extends ChangeNotifier {
  static const String prefsKey = 'vulture_pill_tools';

  static const List<PillToolId> coreTools = [
    PillToolId.pen,
    PillToolId.highlighter,
    PillToolId.eraser,
    PillToolId.select,
    PillToolId.shape,
    PillToolId.text,
    PillToolId.stamp,
  ];

  static const List<PillToolId> extraTools = [
    PillToolId.tape,
    PillToolId.spacer,
    PillToolId.zoombox,
    PillToolId.ruler,
    PillToolId.laser,
    PillToolId.audio,
  ];

  static final PillToolsConfigStore instance = PillToolsConfigStore._();

  PillToolsConfigStore._();

  Set<PillToolId> _enabled = Set<PillToolId>.from(coreTools);
  bool _loaded = false;

  /// Unmodifiable set of currently enabled tools.
  Set<PillToolId> get enabledTools => Set<PillToolId>.unmodifiable(_enabled);

  /// Currently enabled tools in canonical [PillToolId.values] order.
  List<PillToolId> get orderedEnabledTools => [
    for (final id in PillToolId.values)
      if (_enabled.contains(id)) id,
  ];

  bool isEnabled(PillToolId id) => _enabled.contains(id);

  /// Loads persisted configuration once from [SharedPreferences].
  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawList = prefs.getStringList(prefsKey);
      List<String>? names = rawList;
      if (names == null) {
        final rawJson = prefs.getString(prefsKey);
        if (rawJson != null && rawJson.isNotEmpty) {
          final decoded = jsonDecode(rawJson);
          if (decoded is List) {
            names = decoded.whereType<String>().toList();
          }
        }
      }
      if (names == null || names.isEmpty) return;
      final byName = {for (final id in PillToolId.values) id.name: id};
      final parsed = <PillToolId>{
        for (final name in names)
          if (byName[name] != null) byName[name]!,
      };
      if (parsed.isEmpty) return;
      _enabled = parsed;
      notifyListeners();
    } catch (_) {
      // Safe fallback when SharedPreferences is unavailable (e.g. unit tests).
    }
  }

  /// Enables or disables [id]. Returns `false` if disabling [id] would leave
  /// zero tools enabled.
  Future<bool> setEnabled(PillToolId id, bool enabled) async {
    if (!enabled && _enabled.length <= 1 && _enabled.contains(id)) {
      return false;
    }
    final changed = enabled ? _enabled.add(id) : _enabled.remove(id);
    if (!changed) return true;
    notifyListeners();
    await _persist();
    return true;
  }

  /// Toggles [id]. Returns `false` if disabling it was blocked because it is
  /// the last remaining enabled tool.
  Future<bool> toggle(PillToolId id) => setEnabled(id, !isEnabled(id));

  /// Restores the default set ([coreTools]).
  Future<void> resetToDefaults() async {
    _enabled = Set<PillToolId>.from(coreTools);
    notifyListeners();
    await _persist();
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        prefsKey,
        orderedEnabledTools.map((id) => id.name).toList(growable: false),
      );
    } catch (_) {
      // Safe in-memory fallback when SharedPreferences is unavailable.
    }
  }

  /// Resets in-memory state for deterministic widget/unit tests.
  @visibleForTesting
  void resetForTest({Iterable<PillToolId>? initial}) {
    _loaded = false;
    final next = initial != null
        ? Set<PillToolId>.from(initial)
        : Set<PillToolId>.from(coreTools);
    _enabled = next.isEmpty ? Set<PillToolId>.from(coreTools) : next;
    notifyListeners();
  }
}
