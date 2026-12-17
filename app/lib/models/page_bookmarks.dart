import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter/foundation.dart';
import 'package:lw_file_system/lw_file_system.dart';

/// A single bookmarked page entry persisted inside a `.bfly` note archive.
@immutable
class PageBookmark {
  final int pageIndex;
  final String label;
  final DateTime createdAt;

  const PageBookmark({
    required this.pageIndex,
    this.label = '',
    required this.createdAt,
  });

  PageBookmark copyWith({int? pageIndex, String? label, DateTime? createdAt}) {
    return PageBookmark(
      pageIndex: pageIndex ?? this.pageIndex,
      label: label ?? this.label,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'pageIndex': pageIndex,
    'label': label,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  static PageBookmark? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final indexRaw = raw['pageIndex'];
    final pageIndex = indexRaw is int
        ? indexRaw
        : (indexRaw is num ? indexRaw.toInt() : null);
    if (pageIndex == null || pageIndex < 0) return null;

    final labelRaw = raw['label'];
    final label = labelRaw is String ? labelRaw : '';

    final createdRaw = raw['createdAt'];
    final createdAt = createdRaw is String
        ? (DateTime.tryParse(createdRaw)?.toUtc() ??
              DateTime.fromMillisecondsSinceEpoch(0, isUtc: true))
        : DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

    return PageBookmark(
      pageIndex: pageIndex,
      label: label,
      createdAt: createdAt,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PageBookmark &&
        other.pageIndex == pageIndex &&
        other.label == label &&
        other.createdAt == createdAt;
  }

  @override
  int get hashCode => Object.hash(pageIndex, label, createdAt);
}

/// Reads and writes per-page bookmarks stored inside a `.bfly` archive at
/// [assetName] (`'vulture_bookmarks.json'`) without changing `butterfly_api`.
class NoteBookmarksStore {
  static const String assetName = 'vulture_bookmarks.json';
  static const int schemaVersion = 1;

  /// Monotonically incremented whenever bookmarks change so UI widgets
  /// (`PagedModePageCounterPill`, `PagedManagerSheet`, `BookmarksView`)
  /// can listen and rebuild reactively.
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  const NoteBookmarksStore._();

  /// Reads all valid [PageBookmark] entries from [data], sorted by
  /// [PageBookmark.pageIndex]. Returns an empty list if absent or malformed.
  static List<PageBookmark> readBookmarks(NoteDisplay<dynamic> data) {
    try {
      final rawBytes = data.getAsset(assetName);
      if (rawBytes == null || rawBytes.isEmpty) return const [];
      final decoded = jsonDecode(utf8.decode(rawBytes));
      if (decoded is! Map) return const [];
      final pagesRaw = decoded['pages'];
      if (pagesRaw is! List) return const [];

      final byIndex = <int, PageBookmark>{};
      for (final item in pagesRaw) {
        final bookmark = PageBookmark.fromJson(item);
        if (bookmark != null) {
          byIndex[bookmark.pageIndex] = bookmark;
        }
      }
      final result = byIndex.values.toList()
        ..sort((a, b) => a.pageIndex.compareTo(b.pageIndex));
      return result;
    } catch (_) {
      return const [];
    }
  }

  /// Returns `true` if 0-based [pageIndex] is currently bookmarked in [data].
  static bool isPageBookmarked(NoteDisplay<dynamic> data, int pageIndex) {
    if (pageIndex < 0) return false;
    return readBookmarks(data).any((b) => b.pageIndex == pageIndex);
  }

  /// Encodes [bookmarks] into the v1 JSON schema payload bytes.
  static Uint8List encodeBookmarks(List<PageBookmark> bookmarks) {
    final sorted = _normalizeBookmarks(bookmarks);
    final payload = <String, dynamic>{
      'v': schemaVersion,
      'pages': sorted.map((b) => b.toJson()).toList(growable: false),
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(payload)));
  }

  /// Returns a new [NoteData] with [bookmarks] persisted at [assetName] via
  /// [NoteData.setAsset].
  static NoteData writeBookmarks(NoteData data, List<PageBookmark> bookmarks) {
    final bytes = encodeBookmarks(bookmarks);
    return data.setAsset(assetName, bytes);
  }

  /// Toggles the bookmark on 0-based [pageIndex] inside [data]'s
  /// `'vulture_bookmarks.json'` asset in-place so the change travels with
  /// [data] on save/export without requiring new `DocumentBloc` events.
  ///
  /// Returns the new bookmarked state (`true` if bookmarked, `false` if
  /// removed). Also notifies [changes].
  static bool togglePageBookmark(
    NoteData data,
    int pageIndex, {
    String? label,
  }) {
    if (pageIndex < 0) return false;
    final current = readBookmarks(data);
    final existingIndex = current.indexWhere((b) => b.pageIndex == pageIndex);
    final List<PageBookmark> next;
    final bool nowBookmarked;
    if (existingIndex >= 0) {
      next = List<PageBookmark>.from(current)..removeAt(existingIndex);
      nowBookmarked = false;
    } else {
      next = [
        ...current,
        PageBookmark(
          pageIndex: pageIndex,
          label: label?.trim() ?? '',
          createdAt: DateTime.now().toUtc(),
        ),
      ];
      nowBookmarked = true;
    }
    _writeInPlace(data, next);
    return nowBookmarked;
  }

  /// Toggles the bookmark on 0-based [pageIndex] for [bloc]'s currently loaded
  /// document and marks the document dirty / schedules autosave.
  ///
  /// Returns the new bookmarked state, or `false` if no document is loaded.
  static bool toggleOnBloc(DocumentBloc bloc, int pageIndex, {String? label}) {
    final current = bloc.state;
    if (current is! DocumentLoadSuccess) return false;
    final nowBookmarked = togglePageBookmark(
      current.data,
      pageIndex,
      label: label,
    );
    _markBlocDirty(bloc);
    return nowBookmarked;
  }

  /// Removes the bookmark at [pageIndex] in-place if present. Returns `true`
  /// if a bookmark was removed.
  static bool removePageBookmark(NoteData data, int pageIndex) {
    final current = readBookmarks(data);
    final next = current.where((b) => b.pageIndex != pageIndex).toList();
    if (next.length == current.length) return false;
    _writeInPlace(data, next);
    return true;
  }

  /// Shifts bookmarks after inserting a page immediately after [afterIndex].
  static void remapOnInsertAfter(NoteData data, int afterIndex) {
    final current = readBookmarks(data);
    if (current.isEmpty) return;
    var changed = false;
    final next = <PageBookmark>[];
    for (final bookmark in current) {
      if (bookmark.pageIndex > afterIndex) {
        changed = true;
        next.add(bookmark.copyWith(pageIndex: bookmark.pageIndex + 1));
      } else {
        next.add(bookmark);
      }
    }
    if (changed) {
      _writeInPlace(data, next);
    }
  }

  /// Updates bookmarks when page at [deletedIndex] is removed.
  static void remapOnDelete(NoteData data, int deletedIndex) {
    final current = readBookmarks(data);
    if (current.isEmpty) return;
    var changed = false;
    final next = <PageBookmark>[];
    for (final bookmark in current) {
      if (bookmark.pageIndex == deletedIndex) {
        changed = true;
        continue;
      }
      if (bookmark.pageIndex > deletedIndex) {
        changed = true;
        next.add(bookmark.copyWith(pageIndex: bookmark.pageIndex - 1));
      } else {
        next.add(bookmark);
      }
    }
    if (changed) {
      _writeInPlace(data, next);
    }
  }

  /// Updates bookmarks when page at [oldIndex] is reordered to [newIndex].
  static void remapOnReorder(NoteData data, int oldIndex, int newIndex) {
    if (oldIndex == newIndex) return;
    final current = readBookmarks(data);
    if (current.isEmpty) return;
    var changed = false;
    final next = <PageBookmark>[];
    for (final bookmark in current) {
      var idx = bookmark.pageIndex;
      if (idx == oldIndex) {
        idx = newIndex;
      } else if (oldIndex < newIndex && idx > oldIndex && idx <= newIndex) {
        idx -= 1;
      } else if (oldIndex > newIndex && idx >= newIndex && idx < oldIndex) {
        idx += 1;
      }
      if (idx != bookmark.pageIndex) changed = true;
      next.add(bookmark.copyWith(pageIndex: idx));
    }
    if (changed) {
      _writeInPlace(data, next);
    }
  }

  static List<PageBookmark> _normalizeBookmarks(List<PageBookmark> bookmarks) {
    final byIndex = <int, PageBookmark>{};
    for (final b in bookmarks) {
      if (b.pageIndex >= 0) {
        byIndex[b.pageIndex] = b;
      }
    }
    final sorted = byIndex.values.toList()
      ..sort((a, b) => a.pageIndex.compareTo(b.pageIndex));
    return sorted;
  }

  static void _writeInPlace(NoteData data, List<PageBookmark> bookmarks) {
    final bytes = encodeBookmarks(bookmarks);
    data.archive.addFile(ArchiveFile.bytes(assetName, bytes));
    // Keep ArchiveState overrides consistent if setAsset/removeAsset was
    // previously invoked on this NoteData instance.
    if (data.state.added.containsKey(assetName)) {
      try {
        data.state.added[assetName] = bytes;
      } catch (_) {
        // Ignore if map is unmodifiable.
      }
    }
    if (data.state.removed.contains(assetName)) {
      try {
        data.state.removed.remove(assetName);
      } catch (_) {
        // Ignore if set is unmodifiable.
      }
    }
    changes.value++;
  }

  static void _markBlocDirty(DocumentBloc bloc) {
    try {
      bloc.editorController.markDocumentChanged(bloc);
    } catch (_) {
      // Safe fallback when DocumentBloc is mocked in isolated widget tests.
    }
  }
}

/// Lightweight cross-screen handoff so Library «Закладки» can open a note and
/// instruct the editor (`main.dart`) to jump immediately to [pageIndex]
/// without modifying router definitions (`routes.dart`).
class PendingPageJump {
  static String? _targetNotePath;
  static int? _targetPageIndex;

  const PendingPageJump._();

  /// Normalizes note paths so `'/Lecture1.bfly'` and `'Lecture1.bfly'` match.
  static String normalizePath(String path) {
    var normalized = path.trim().replaceAll('\\', '/');
    while (normalized.startsWith('/')) {
      normalized = normalized.substring(1);
    }
    return normalized;
  }

  /// Arms a one-shot jump to 0-based [pageIndex] when [notePath] opens.
  static void setTarget(String notePath, int pageIndex) {
    if (pageIndex < 0) return;
    final normalized = normalizePath(notePath);
    if (normalized.isEmpty) return;
    _targetNotePath = normalized;
    _targetPageIndex = pageIndex;
  }

  /// Consumes and returns the pending 0-based page index if it matches
  /// [notePath]; otherwise returns `null` without clearing unrelated targets.
  static int? consumeFor(String notePath) {
    final armedPath = _targetNotePath;
    final armedIndex = _targetPageIndex;
    if (armedPath == null || armedIndex == null) return null;
    if (normalizePath(notePath) != armedPath) return null;
    _targetNotePath = null;
    _targetPageIndex = null;
    return armedIndex;
  }

  /// Inspects the pending page index for [notePath] without consuming it.
  static int? peekFor(String notePath) {
    final armedPath = _targetNotePath;
    if (armedPath == null) return null;
    if (normalizePath(notePath) != armedPath) return null;
    return _targetPageIndex;
  }

  /// Clears any pending jump target (useful in tests and teardown).
  static void clear() {
    _targetNotePath = null;
    _targetPageIndex = null;
  }
}

/// A flattened bookmark item across the local notes library.
@immutable
class GlobalBookmarkEntry {
  final String notePath;
  final String noteName;
  final int pageIndex;
  final String label;
  final DateTime createdAt;
  final String remote;

  const GlobalBookmarkEntry({
    required this.notePath,
    required this.noteName,
    required this.pageIndex,
    this.label = '',
    required this.createdAt,
    this.remote = '',
  });

  AssetLocation get location => AssetLocation(path: notePath, remote: remote);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is GlobalBookmarkEntry &&
        other.notePath == notePath &&
        other.noteName == noteName &&
        other.pageIndex == pageIndex &&
        other.label == label &&
        other.createdAt == createdAt &&
        other.remote == remote;
  }

  @override
  int get hashCode =>
      Object.hash(notePath, noteName, pageIndex, label, createdAt, remote);
}

/// Scans local `.bfly` notes for embedded `vulture_bookmarks.json` assets.
class GlobalBookmarksIndex {
  /// Injectable test override for [loadAll].
  @visibleForTesting
  static Future<List<GlobalBookmarkEntry>> Function(ButterflyFileSystem fs)?
  debugLoaderOverride;

  /// Injectable test override for [removeBookmark].
  @visibleForTesting
  static Future<bool> Function(
    ButterflyFileSystem fs,
    GlobalBookmarkEntry entry,
  )?
  debugRemoverOverride;

  const GlobalBookmarksIndex._();

  @visibleForTesting
  static void resetForTest() {
    debugLoaderOverride = null;
    debugRemoverOverride = null;
  }

  /// Scans all `.bfly` notes in [fs] (recursively across folders) and returns
  /// every bookmarked page, newest first. Corrupted, encrypted, or empty notes
  /// are skipped silently without throwing.
  static Future<List<GlobalBookmarkEntry>> loadAll(
    ButterflyFileSystem fs, {
    ExternalStorage? remote,
  }) async {
    final override = debugLoaderOverride;
    if (override != null) {
      return override(fs);
    }

    final results = <GlobalBookmarkEntry>[];
    final visitedDirs = <String>{};

    DocumentFileSystem documentSystem;
    try {
      documentSystem = fs.buildDocumentSystem(remote);
    } catch (_) {
      return const [];
    }

    Future<void> scanDirectory(String dirPath) async {
      final normalizedDir = PendingPageJump.normalizePath(dirPath);
      if (!visitedDirs.add(normalizedDir)) return;

      FileSystemEntity<NoteFile>? entity;
      try {
        entity = await documentSystem.getAsset(
          dirPath,
          listLevel: noListLevel,
          readData: false,
        );
      } catch (_) {
        return;
      }

      if (entity is! FileSystemDirectory<NoteFile>) return;

      for (final child in entity.assets) {
        if (child is FileSystemDirectory<NoteFile>) {
          await scanDirectory(child.pathWithoutLeadingSlash);
          continue;
        }
        if (child is! FileSystemFile<NoteFile>) continue;
        final ext = child.fileExtension.toLowerCase();
        if (ext != 'bfly' && ext != 'tbfly') continue;

        await _scanNoteFile(
          documentSystem: documentSystem,
          file: child,
          remoteId: remote?.identifier ?? '',
          out: results,
        );
      }
    }

    await scanDirectory('');

    results.sort((a, b) {
      final byDate = b.createdAt.compareTo(a.createdAt);
      if (byDate != 0) return byDate;
      final byName = a.noteName.toLowerCase().compareTo(
        b.noteName.toLowerCase(),
      );
      if (byName != 0) return byName;
      return a.pageIndex.compareTo(b.pageIndex);
    });
    return results;
  }

  static Future<void> _scanNoteFile({
    required DocumentFileSystem documentSystem,
    required FileSystemFile<NoteFile> file,
    required String remoteId,
    required List<GlobalBookmarkEntry> out,
  }) async {
    try {
      var noteFile = file.data;
      if (noteFile == null) {
        final loaded = await documentSystem.readAsset(file.path);
        if (loaded is FileSystemFile<NoteFile>) {
          noteFile = loaded.data;
        }
      }
      if (noteFile == null || noteFile.data.isEmpty || noteFile.isEncrypted()) {
        return;
      }

      final display = noteFile.display() ?? noteFile.load();
      if (display == null) return;

      final bookmarks = NoteBookmarksStore.readBookmarks(display);
      if (bookmarks.isEmpty) return;

      final metaName = display.name?.trim();
      final noteName = (metaName != null && metaName.isNotEmpty)
          ? metaName
          : file.fileNameWithoutExtension;

      for (final bookmark in bookmarks) {
        out.add(
          GlobalBookmarkEntry(
            notePath: file.path,
            noteName: noteName,
            pageIndex: bookmark.pageIndex,
            label: bookmark.label,
            createdAt: bookmark.createdAt,
            remote: remoteId,
          ),
        );
      }
    } catch (_) {
      // Skip corrupted or unreadable notes gracefully.
    }
  }

  /// Removes a bookmark directly from the note's `.bfly` archive on disk.
  static Future<bool> removeBookmark(
    ButterflyFileSystem fs,
    GlobalBookmarkEntry entry, {
    ExternalStorage? remote,
  }) async {
    final override = debugRemoverOverride;
    if (override != null) {
      final removed = await override(fs, entry);
      if (removed) NoteBookmarksStore.changes.value++;
      return removed;
    }

    try {
      final documentSystem = fs.buildDocumentSystem(remote);
      final loaded = await documentSystem.readAsset(entry.notePath);
      if (loaded is! FileSystemFile<NoteFile>) return false;
      final noteFile = loaded.data;
      if (noteFile == null || noteFile.data.isEmpty || noteFile.isEncrypted()) {
        return false;
      }
      final noteData = noteFile.load();
      if (noteData == null) return false;

      final current = NoteBookmarksStore.readBookmarks(noteData);
      final next = current
          .where((b) => b.pageIndex != entry.pageIndex)
          .toList(growable: false);
      if (next.length == current.length) return false;

      final updatedData = NoteBookmarksStore.writeBookmarks(noteData, next);
      await documentSystem.updateFile(
        entry.notePath,
        NoteFile(updatedData.exportAsBytes()),
      );
      NoteBookmarksStore.changes.value++;
      return true;
    } catch (_) {
      return false;
    }
  }
}
