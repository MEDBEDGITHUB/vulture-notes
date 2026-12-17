import 'dart:async';

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/api/open.dart';
import 'package:butterfly/models/page_bookmarks.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Displays all bookmarked pages aggregated across the user's `.bfly` notes.
///
/// Tapping any bookmark arms [PendingPageJump] for that note + 0-based page
/// index and opens the note using the standard [openFile] navigation flow.
class BookmarksView extends StatefulWidget {
  final bool isMobile;
  final ExternalStorage? remote;
  final String searchQuery;
  final Future<void> Function(GlobalBookmarkEntry entry)? onOpenEntry;

  const BookmarksView({
    super.key,
    this.isMobile = false,
    this.remote,
    this.searchQuery = '',
    this.onOpenEntry,
  });

  @override
  State<BookmarksView> createState() => _BookmarksViewState();
}

class _BookmarksViewState extends State<BookmarksView> {
  List<GlobalBookmarkEntry> _entries = const [];
  bool _loading = true;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    NoteBookmarksStore.changes.addListener(_onBookmarksChanged);
    unawaited(_loadBookmarks());
  }

  @override
  void didUpdateWidget(covariant BookmarksView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.remote?.identifier != widget.remote?.identifier) {
      unawaited(_loadBookmarks());
    }
  }

  @override
  void dispose() {
    NoteBookmarksStore.changes.removeListener(_onBookmarksChanged);
    super.dispose();
  }

  void _onBookmarksChanged() {
    if (!mounted) return;
    unawaited(_loadBookmarks(showSpinner: false));
  }

  Future<void> _loadBookmarks({bool showSpinner = true}) async {
    final generation = ++_loadGeneration;
    if (showSpinner && mounted) {
      setState(() => _loading = true);
    }
    try {
      final fs = context.read<ButterflyFileSystem>();
      final loaded = await GlobalBookmarksIndex.loadAll(
        fs,
        remote: widget.remote,
      );
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _entries = loaded;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _entries = const [];
        _loading = false;
      });
    }
  }

  Future<void> _openEntry(GlobalBookmarkEntry entry) async {
    PendingPageJump.setTarget(entry.notePath, entry.pageIndex);
    final customOpen = widget.onOpenEntry;
    if (customOpen != null) {
      await customOpen(entry);
      return;
    }
    await openFile(context, false, entry.location);
    if (mounted) {
      unawaited(_loadBookmarks(showSpinner: false));
    }
  }

  Future<void> _removeEntry(GlobalBookmarkEntry entry) async {
    final fs = context.read<ButterflyFileSystem>();
    final removed = await GlobalBookmarksIndex.removeBookmark(
      fs,
      entry,
      remote: widget.remote,
    );
    if (!mounted) return;
    if (removed) {
      setState(() {
        _entries = _entries
            .where(
              (item) =>
                  !(item.notePath == entry.notePath &&
                      item.pageIndex == entry.pageIndex &&
                      item.remote == entry.remote),
            )
            .toList(growable: false);
      });
    }
  }

  List<GlobalBookmarkEntry> _filteredEntries() {
    final query = widget.searchQuery.trim().toLowerCase();
    if (query.isEmpty) return _entries;
    return _entries
        .where((entry) {
          final pageLabel = '${entry.pageIndex + 1}';
          return entry.noteName.toLowerCase().contains(query) ||
              entry.label.toLowerCase().contains(query) ||
              entry.notePath.toLowerCase().contains(query) ||
              pageLabel == query;
        })
        .toList(growable: false);
  }

  String _folderSubtitle(String notePath) {
    final normalized = PendingPageJump.normalizePath(notePath);
    final slash = normalized.lastIndexOf('/');
    if (slash <= 0) return '';
    return normalized.substring(0, slash);
  }

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final isRu = Localizations.maybeLocaleOf(context)?.languageCode == 'ru';

    if (_loading) {
      return Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            color: noteColors.accent,
          ),
        ),
      );
    }

    if (_entries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(kSpace6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Column(
              key: const Key('bookmarks-empty-state'),
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: noteColors.accentSoft,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: PhosphorIcon(
                    PhosphorIconsLight.bookmarkSimple,
                    size: 24,
                    color: noteColors.accent,
                  ),
                ),
                const SizedBox(height: kSpace3),
                Text(
                  isRu ? 'Закладок пока нет' : 'No bookmarks yet',
                  textAlign: TextAlign.center,
                  style: TextTheme.of(context).titleMedium?.copyWith(
                    color: noteColors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: kSpace2),
                Text(
                  isRu
                      ? 'Откройте заметку и нажмите на значок закладки у счётчика страниц или в менеджере страниц.'
                      : 'Open a note and tap the bookmark flag on the page counter or in Page Manager.',
                  textAlign: TextAlign.center,
                  style: TextTheme.of(context).bodyMedium
                      ?.copyWith(color: noteColors.textSecondary),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final filtered = _filteredEntries();
    if (filtered.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(kSpace6),
          child: Text(
            key: const Key('bookmarks-search-empty'),
            isRu ? 'По запросу закладок не найдено' : 'No matching bookmarks',
            textAlign: TextAlign.center,
            style: TextTheme.of(context).bodyMedium
                ?.copyWith(color: noteColors.textSecondary),
          ),
        ),
      );
    }

    final horizontalPadding = widget.isMobile ? kSpace4 : kSpace6;
    return ListView.separated(
      key: const Key('bookmarks-list'),
      padding: EdgeInsets.symmetric(
        horizontal: horizontalPadding,
        vertical: kSpace2,
      ),
      itemCount: filtered.length,
      separatorBuilder: (_, _) => const SizedBox(height: kSpace2),
      itemBuilder: (context, index) {
        final entry = filtered[index];
        final folder = _folderSubtitle(entry.notePath);
        final pageText = isRu
            ? 'Стр. ${entry.pageIndex + 1}'
            : 'Page ${entry.pageIndex + 1}';

        return _BookmarkCard(
          key: Key('bookmark-card-$index'),
          index: index,
          entry: entry,
          pageText: pageText,
          folder: folder,
          isRu: isRu,
          onTap: () => unawaited(_openEntry(entry)),
          onRemove: () => unawaited(_removeEntry(entry)),
        );
      },
    );
  }
}

class _BookmarkCard extends StatelessWidget {
  final int index;
  final GlobalBookmarkEntry entry;
  final String pageText;
  final String folder;
  final bool isRu;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const _BookmarkCard({
    super.key,
    required this.index,
    required this.entry,
    required this.pageText,
    required this.folder,
    required this.isRu,
    required this.onTap,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final label = entry.label.trim();

    return Container(
      decoration: notePageDecoration(noteColors),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(kRadiusCard),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('bookmark-open-$index'),
          onTap: onTap,
          highlightColor: noteColors.accentSoft,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace3,
              vertical: kSpace3,
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: noteColors.accentSoft,
                    borderRadius: BorderRadius.circular(kRadiusCard),
                  ),
                  alignment: Alignment.center,
                  child: PhosphorIcon(
                    PhosphorIconsFill.bookmarkSimple,
                    size: 18,
                    color: noteColors.accent,
                  ),
                ),
                const SizedBox(width: kSpace3),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.noteName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextTheme.of(context).bodyMedium?.copyWith(
                          color: noteColors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: kSpace2,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: noteColors.surfaceSunken,
                              borderRadius: BorderRadius.circular(kRadiusChip),
                              border: Border.all(color: noteColors.border),
                            ),
                            child: Text(
                              pageText,
                              style: TextTheme.of(context).labelSmall?.copyWith(
                                color: noteColors.accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (label.isNotEmpty) ...[
                            const SizedBox(width: kSpace2),
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextTheme.of(context).bodySmall
                                    ?.copyWith(color: noteColors.textSecondary),
                              ),
                            ),
                          ] else if (folder.isNotEmpty) ...[
                            const SizedBox(width: kSpace2),
                            Flexible(
                              child: Text(
                                folder,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextTheme.of(context).bodySmall
                                    ?.copyWith(color: noteColors.textTertiary),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: kSpace1),
                IconButton(
                  key: Key('bookmark-remove-$index'),
                  tooltip: isRu ? 'Убрать закладку' : 'Remove bookmark',
                  constraints: const BoxConstraints.tightFor(
                    width: 36,
                    height: 36,
                  ),
                  padding: EdgeInsets.zero,
                  icon: PhosphorIcon(
                    PhosphorIconsLight.trash,
                    size: 16,
                    color: noteColors.textSecondary,
                  ),
                  onPressed: onRemove,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
