import 'dart:async';
import 'dart:convert';

import 'package:butterfly/theme_tokens.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Semantic color tags for subject folders in the Library sidebar.
///
/// Every tag resolves strictly through [NoteColors] and Material palette tokens
/// with zero raw hex literals.
enum FolderColorTag {
  blue,
  red,
  amber,
  green,
  purple,
  slate;

  static FolderColorTag? fromName(String? name) {
    if (name == null || name.isEmpty) return null;
    for (final tag in values) {
      if (tag.name == name) return tag;
    }
    return null;
  }

  /// Resolves this tag to a theme-appropriate semantic color.
  Color resolveColor(NoteColors colors, Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    return switch (this) {
      FolderColorTag.blue => colors.accent,
      FolderColorTag.red =>
        isDark ? NoteColors.inkRedDark : NoteColors.inkRedLight,
      FolderColorTag.amber =>
        isDark ? Colors.amber.shade300 : Colors.amber.shade700,
      FolderColorTag.green =>
        isDark ? Colors.green.shade300 : Colors.green.shade600,
      FolderColorTag.purple =>
        isDark ? Colors.purple.shade300 : Colors.purple.shade500,
      FolderColorTag.slate => colors.textSecondary,
    };
  }

  /// Localized display label for color picker dialogs.
  String displayLabel({required bool isRu}) => switch (this) {
    FolderColorTag.blue => isRu ? 'Синий' : 'Blue',
    FolderColorTag.red => isRu ? 'Красный' : 'Red',
    FolderColorTag.amber => isRu ? 'Янтарный' : 'Amber',
    FolderColorTag.green => isRu ? 'Зелёный' : 'Green',
    FolderColorTag.purple => isRu ? 'Фиолетовый' : 'Purple',
    FolderColorTag.slate => isRu ? 'Серый' : 'Slate',
  };
}

/// Singleton store mapping normalized folder paths to [FolderColorTag]s,
/// persisted in [SharedPreferences] under [storageKey] with a safe in-memory
/// fallback for tests.
class FolderMetaStore extends ValueNotifier<Map<String, FolderColorTag>> {
  static const String storageKey = 'vulture_folder_colors';

  static final FolderMetaStore instance = FolderMetaStore._();

  bool _loaded = false;
  Future<void>? _loading;
  int _mutationGeneration = 0;

  FolderMetaStore._() : super(const {});

  /// Exposes this store as a [ValueNotifier] for explicit listeners.
  ValueNotifier<Map<String, FolderColorTag>> get colorsNotifier => this;

  /// Canonicalizes a folder path by converting separators and stripping
  /// leading/trailing slashes so `/Math`, `Math`, and `/Math/` share one key.
  static String normalizePath(String path) =>
      path.replaceAll('\\', '/').replaceAll(RegExp(r'^/+|/+$'), '');

  /// Returns the assigned [FolderColorTag] for [path], or `null` if unset.
  FolderColorTag? tagFor(String path) {
    final key = normalizePath(path);
    if (key.isEmpty) return null;
    return value[key];
  }

  /// Returns the assigned [FolderColorTag] for [path], falling back to
  /// [fallback] when no custom tag has been chosen.
  FolderColorTag colorFor(
    String path, {
    FolderColorTag fallback = FolderColorTag.blue,
  }) => tagFor(path) ?? fallback;

  /// Loads persisted folder colors once from [SharedPreferences], falling back
  /// cleanly in environments where platform channels are unavailable.
  Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    return _loading ??= _loadInternal();
  }

  Future<void> _loadInternal() async {
    final generation = _mutationGeneration;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(storageKey);
      final parsed = <String, FolderColorTag>{};
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          for (final entry in decoded.entries) {
            final key = normalizePath(entry.key);
            final tag = FolderColorTag.fromName(entry.value?.toString());
            if (key.isNotEmpty && tag != null) {
              parsed[key] = tag;
            }
          }
        }
      }
      _loaded = true;
      final merged = generation == _mutationGeneration
          ? parsed
          : <String, FolderColorTag>{...parsed, ...value};
      if (!mapEquals(merged, value)) {
        value = Map.unmodifiable(merged);
      }
    } catch (_) {
      // Safe fallback when SharedPreferences is unavailable (e.g. widget tests).
      _loaded = true;
    } finally {
      _loading = null;
    }
  }

  /// Assigns [tag] to [path] and persists the updated map.
  Future<void> setColor(String path, FolderColorTag tag) async {
    final key = normalizePath(path);
    if (key.isEmpty) return;
    if (value[key] == tag && _loaded) return;
    final next = Map<String, FolderColorTag>.from(value)..[key] = tag;
    _mutationGeneration++;
    _loaded = true;
    value = Map.unmodifiable(next);
    await _persist(next);
  }

  /// Migrates metadata from [oldPath] (and any nested subfolder paths) to
  /// [newPath] and persists the updated map.
  Future<void> renamePath(String oldPath, String newPath) async {
    final oldKey = normalizePath(oldPath);
    final newKey = normalizePath(newPath);
    if (oldKey.isEmpty || newKey.isEmpty || oldKey == newKey) return;

    final next = Map<String, FolderColorTag>.from(value);
    var changed = false;

    final exact = next.remove(oldKey);
    if (exact != null) {
      next[newKey] = exact;
      changed = true;
    }

    final prefix = '$oldKey/';
    final nestedKeys = next.keys.where((k) => k.startsWith(prefix)).toList();
    for (final key in nestedKeys) {
      final tag = next.remove(key)!;
      next['$newKey/${key.substring(prefix.length)}'] = tag;
      changed = true;
    }

    if (!changed) return;
    _mutationGeneration++;
    _loaded = true;
    value = Map.unmodifiable(next);
    await _persist(next);
  }

  /// Removes metadata for [path] (and any nested subfolder paths) and persists.
  Future<void> removePath(String path) async {
    final target = normalizePath(path);
    if (target.isEmpty) return;

    final next = Map<String, FolderColorTag>.from(value);
    var changed = next.remove(target) != null;

    final prefix = '$target/';
    final nestedKeys = next.keys.where((k) => k.startsWith(prefix)).toList();
    for (final key in nestedKeys) {
      next.remove(key);
      changed = true;
    }

    if (!changed) return;
    _mutationGeneration++;
    _loaded = true;
    value = Map.unmodifiable(next);
    await _persist(next);
  }

  /// Resets in-memory state between tests without requiring SharedPreferences.
  @visibleForTesting
  void resetForTest() {
    _mutationGeneration++;
    _loaded = false;
    _loading = null;
    value = const {};
  }

  Future<void> _persist(Map<String, FolderColorTag> map) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode({
        for (final entry in map.entries) entry.key: entry.value.name,
      });
      await prefs.setString(storageKey, encoded);
    } catch (_) {
      // Ignore persistence errors in environments without SharedPreferences.
    }
  }
}
