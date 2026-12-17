import 'dart:math';

import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/helpers/rect.dart';
import 'package:butterfly/models/page_bookmarks.dart';
import 'package:butterfly/models/paper_settings.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Standard vertical stride between consecutive A4 pages in paged mode.
const double kPagedSlotStride = kPagedA4Height + kPagedVerticalGap;

/// Inserts a new A4 [Area] immediately after [index] (in top-to-bottom paged
/// order) and shifts all subsequent areas down by [kPagedA4Height] +
/// [kPagedVerticalGap].
List<Area> insertPagedAreaAfter(List<Area> areas, int index) {
  if (areas.isEmpty) {
    return PaperSettings.ensureInitialPagedAreas(areas);
  }

  final sorted = _sortPagedAreas(areas);
  final clampedIndex = index.clamp(0, sorted.length - 1);
  final reference = sorted[clampedIndex];
  final existingNames = sorted.map((a) => a.name).toSet();
  final nextName = _nextUniquePageName(existingNames, sorted.length + 1);
  final newPosition = Point<double>(
    reference.position.x,
    reference.position.y + reference.height + kPagedVerticalGap,
  );
  final inserted = Area(
    name: nextName,
    width: kPagedA4Width,
    height: kPagedA4Height,
    position: newPosition,
    isInitial: false,
  );

  final result = <Area>[];
  for (var i = 0; i < sorted.length; i++) {
    final area = sorted[i];
    if (i <= clampedIndex) {
      result.add(area);
      if (i == clampedIndex) {
        result.add(inserted);
      }
    } else {
      result.add(
        area.copyWith(
          position: Point<double>(
            area.position.x,
            area.position.y + kPagedSlotStride,
          ),
        ),
      );
    }
  }
  return result;
}

/// Inserts a new A4 page after [index] on [page] and shifts subsequent areas
/// and the elements inside them down by [kPagedA4Height] + [kPagedVerticalGap].
DocumentPage insertPagedAreaAfterOnPage(DocumentPage page, int index) {
  final sorted = PaperSettings.pagedAreasOf(page);
  if (sorted.isEmpty) {
    return page.copyWith(areas: insertPagedAreaAfter(const [], 0));
  }

  final clampedIndex = index.clamp(0, sorted.length - 1);
  final nextAreas = insertPagedAreaAfter(sorted, clampedIndex);
  final nextLayers = page.layers.map((layer) {
    final updatedContent = <PadElement>[];
    for (final element in layer.content) {
      final ownerIndex = _ownerAreaIndex(element, sorted);
      if (ownerIndex > clampedIndex) {
        updatedContent.add(_translateElement(element, 0, kPagedSlotStride));
      } else {
        updatedContent.add(element);
      }
    }
    return layer.copyWith(content: updatedContent);
  }).toList();

  return page.copyWith(areas: nextAreas, layers: nextLayers);
}

/// Duplicates the paged A4 [Area] at [index] (in top-to-bottom order) along
/// with cloned copies of all elements inside it, shifting subsequent areas and
/// their elements down.
DocumentPage duplicatePagedAreaAt(DocumentPage page, int index) {
  final sorted = PaperSettings.pagedAreasOf(page);
  if (sorted.isEmpty || index < 0 || index >= sorted.length) {
    return page;
  }

  final source = sorted[index];
  final dy = source.height + kPagedVerticalGap;
  final existingNames = sorted.map((a) => a.name).toSet();
  final duplicatedArea = source.copyWith(
    name: _nextUniquePageName(existingNames, sorted.length + 1),
    position: Point<double>(source.position.x, source.position.y + dy),
    isInitial: false,
  );

  final nextAreas = <Area>[];
  for (var i = 0; i < sorted.length; i++) {
    final area = sorted[i];
    if (i < index) {
      nextAreas.add(area);
    } else if (i == index) {
      nextAreas.add(area);
      nextAreas.add(duplicatedArea);
    } else {
      nextAreas.add(
        area.copyWith(
          position: Point<double>(area.position.x, area.position.y + dy),
        ),
      );
    }
  }

  final nextLayers = page.layers.map((layer) {
    final updatedContent = <PadElement>[];
    final clonedContent = <PadElement>[];
    for (final element in layer.content) {
      final ownerIndex = _ownerAreaIndex(element, sorted);
      if (ownerIndex == index) {
        updatedContent.add(element);
        clonedContent.add(
          _translateElement(element, 0, dy).copyWith(id: createUniqueId()),
        );
      } else if (ownerIndex > index) {
        updatedContent.add(_translateElement(element, 0, dy));
      } else {
        updatedContent.add(element);
      }
    }
    updatedContent.addAll(clonedContent);
    return layer.copyWith(content: updatedContent);
  }).toList();

  return page.copyWith(areas: nextAreas, layers: nextLayers);
}

/// Deletes the paged A4 [Area] at [index] (in top-to-bottom order) and all
/// elements inside it when more than one page exists, shifting subsequent areas
/// and their elements up.
DocumentPage deletePagedAreaAt(DocumentPage page, int index) {
  final sorted = PaperSettings.pagedAreasOf(page);
  if (sorted.length <= 1 || index < 0 || index >= sorted.length) {
    return page;
  }

  final removed = sorted[index];
  final dy = -(removed.height + kPagedVerticalGap);

  final nextAreas = <Area>[];
  for (var i = 0; i < sorted.length; i++) {
    if (i == index) continue;
    final area = sorted[i];
    if (i > index) {
      nextAreas.add(
        area.copyWith(
          position: Point<double>(area.position.x, area.position.y + dy),
        ),
      );
    } else {
      nextAreas.add(area);
    }
  }

  if (removed.isInitial && nextAreas.isNotEmpty) {
    nextAreas[0] = nextAreas[0].copyWith(isInitial: true);
  }

  final nextLayers = page.layers.map((layer) {
    final updatedContent = <PadElement>[];
    for (final element in layer.content) {
      final ownerIndex = _ownerAreaIndex(element, sorted);
      if (ownerIndex == index) {
        continue;
      } else if (ownerIndex > index) {
        updatedContent.add(_translateElement(element, 0, dy));
      } else {
        updatedContent.add(element);
      }
    }
    return layer.copyWith(content: updatedContent);
  }).toList();

  return page.copyWith(areas: nextAreas, layers: nextLayers);
}

/// Reorders paged A4 [Area]s from [oldIndex] to [newIndex] (0-based destination
/// index in top-to-bottom order) and translates every element inside each moved
/// area to its new Y slot.
DocumentPage reorderPagedAreas(DocumentPage page, int oldIndex, int newIndex) {
  final sorted = PaperSettings.pagedAreasOf(page);
  if (sorted.length <= 1 ||
      oldIndex < 0 ||
      oldIndex >= sorted.length ||
      newIndex < 0 ||
      newIndex >= sorted.length ||
      oldIndex == newIndex) {
    return page;
  }

  final reorderedOldIndices = List<int>.generate(sorted.length, (i) => i);
  final moved = reorderedOldIndices.removeAt(oldIndex);
  reorderedOldIndices.insert(newIndex, moved);

  var currentY = sorted.first.position.y;
  final nextAreas = <Area>[];
  final deltaByOldIndex = <int, Offset>{};
  for (var slot = 0; slot < reorderedOldIndices.length; slot++) {
    final oldIdx = reorderedOldIndices[slot];
    final oldArea = sorted[oldIdx];
    final nextPosition = Point<double>(oldArea.position.x, currentY);
    deltaByOldIndex[oldIdx] = Offset(
      nextPosition.x - oldArea.position.x,
      nextPosition.y - oldArea.position.y,
    );
    nextAreas.add(
      oldArea.copyWith(position: nextPosition, isInitial: slot == 0),
    );
    currentY += oldArea.height + kPagedVerticalGap;
  }

  final nextLayers = page.layers.map((layer) {
    final updatedContent = <PadElement>[];
    for (final element in layer.content) {
      final ownerIndex = _ownerAreaIndex(element, sorted);
      final delta = ownerIndex >= 0 ? deltaByOldIndex[ownerIndex] : null;
      if (delta != null && delta != Offset.zero) {
        updatedContent.add(_translateElement(element, delta.dx, delta.dy));
      } else {
        updatedContent.add(element);
      }
    }
    return layer.copyWith(content: updatedContent);
  }).toList();

  return page.copyWith(areas: nextAreas, layers: nextLayers);
}

/// Dispatches the minimal sequence of [DocumentEvent]s to transition [bloc]
/// from [oldPage] to [nextPage] on [pageName].
void applyPagedPageUpdateToDocumentBloc(
  DocumentBloc bloc, {
  required String pageName,
  required DocumentPage oldPage,
  required DocumentPage nextPage,
}) {
  final oldElementsById = <String, PadElement>{};
  for (final layer in oldPage.layers) {
    for (final element in layer.content) {
      final id = element.id;
      if (id != null) {
        oldElementsById[id] = element;
      }
    }
  }

  final nextElementsById = <String, PadElement>{};
  final createdByLayer = <String?, List<PadElement>>{};
  for (final layer in nextPage.layers) {
    for (final element in layer.content) {
      final id = element.id;
      if (id != null && oldElementsById.containsKey(id)) {
        nextElementsById[id] = element;
      } else {
        createdByLayer.putIfAbsent(layer.id, () => <PadElement>[]).add(element);
      }
    }
  }

  final removedIds = <String>[
    for (final id in oldElementsById.keys)
      if (!nextElementsById.containsKey(id)) id,
  ];
  if (removedIds.isNotEmpty) {
    bloc.add(ElementsRemoved(removedIds, pageName: pageName));
  }

  final changedElements = <String, List<PadElement>>{
    for (final entry in nextElementsById.entries)
      if (oldElementsById[entry.key] != entry.value) entry.key: [entry.value],
  };
  if (changedElements.isNotEmpty) {
    bloc.add(ElementsChanged(changedElements, pageName: pageName));
  }

  for (final entry in createdByLayer.entries) {
    if (entry.value.isNotEmpty) {
      bloc.add(
        ElementsCreated(entry.value, pageName: pageName, layer: entry.key),
      );
    }
  }

  if (oldPage.areas.isNotEmpty) {
    bloc.add(
      AreasRemoved([
        for (final area in oldPage.areas)
          AreaPreset(page: pageName, name: area.name),
      ]),
    );
  }
  if (nextPage.areas.isNotEmpty) {
    bloc.add(
      AreasCreated([
        for (final area in nextPage.areas)
          AreaPreset(page: pageName, area: area),
      ]),
    );
  }
}

/// Opens the A4 Page Manager modal sheet for inspecting, jumping to,
/// inserting, duplicating, deleting, and reordering paged A4 areas.
Future<void> showPagedManagerSheet(
  BuildContext context, {
  required DocumentBloc bloc,
  required ValueChanged<Area> onJumpToPage,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => PagedManagerSheet(bloc: bloc, onJumpToPage: onJumpToPage),
  );
}

class PagedManagerSheet extends StatefulWidget {
  final DocumentBloc bloc;
  final ValueChanged<Area> onJumpToPage;

  const PagedManagerSheet({
    super.key,
    required this.bloc,
    required this.onJumpToPage,
  });

  @override
  State<PagedManagerSheet> createState() => _PagedManagerSheetState();
}

class _PagedManagerSheetState extends State<PagedManagerSheet> {
  bool _onlyBookmarked = false;

  bool _isRussian(BuildContext context) =>
      Localizations.maybeLocaleOf(context)?.languageCode == 'ru';

  void _applyMutation(
    DocumentPage Function(DocumentPage page) mutate, {
    void Function(NoteData data)? onBookmarksRemap,
  }) {
    final current = widget.bloc.state;
    if (current is! DocumentLoadSuccess) return;
    final oldPage = current.page;
    final nextPage = mutate(oldPage);
    if (identical(oldPage, nextPage) || oldPage == nextPage) return;
    onBookmarksRemap?.call(current.data);
    applyPagedPageUpdateToDocumentBloc(
      widget.bloc,
      pageName: current.pageName,
      oldPage: oldPage,
      nextPage: nextPage,
    );
  }

  void _toggleBookmark(int pageIndex) {
    NoteBookmarksStore.toggleOnBloc(widget.bloc, pageIndex);
  }

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final isRu = _isRussian(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.78;

    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 560, maxHeight: maxHeight),
        child: Container(
          key: const Key('paged-manager-sheet'),
          margin: const EdgeInsets.fromLTRB(kSpace3, 0, kSpace3, kSpace3),
          decoration: BoxDecoration(
            color: noteColors.surface,
            borderRadius: BorderRadius.circular(kRadiusPanel),
            border: Border.all(color: noteColors.border),
            boxShadow: notewisePillShadow(noteColors),
          ),
          child: ValueListenableBuilder<int>(
            valueListenable: NoteBookmarksStore.changes,
            builder: (context, _, _) {
              return BlocBuilder<DocumentBloc, DocumentState>(
                bloc: widget.bloc,
                builder: (context, state) {
                  final loaded = state is DocumentLoadSuccess ? state : null;
                  final page = loaded?.page;
                  final pagedAreas = page != null
                      ? PaperSettings.pagedAreasOf(page)
                      : const <Area>[];
                  final elementCounts = _countElementsPerArea(page, pagedAreas);
                  final bookmarks = loaded != null
                      ? NoteBookmarksStore.readBookmarks(loaded.data)
                      : const <PageBookmark>[];
                  final bookmarksByIndex = <int, PageBookmark>{
                    for (final b in bookmarks)
                      if (b.pageIndex >= 0 && b.pageIndex < pagedAreas.length)
                        b.pageIndex: b,
                  };
                  final visibleIndices = <int>[
                    for (var i = 0; i < pagedAreas.length; i++)
                      if (!_onlyBookmarked || bookmarksByIndex.containsKey(i))
                        i,
                  ];

                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          kSpace4,
                          kSpace3,
                          kSpace2,
                          kSpace2,
                        ),
                        child: Row(
                          children: [
                            PhosphorIcon(
                              PhosphorIconsLight.squaresFour,
                              size: 18,
                              color: noteColors.accent,
                            ),
                            const SizedBox(width: kSpace2),
                            Expanded(
                              child: Text(
                                isRu ? 'Страницы (A4)' : 'Pages (A4)',
                                style: TextTheme.of(context).titleMedium
                                    ?.copyWith(
                                      color: noteColors.textPrimary,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ),
                            Container(
                              key: const Key('paged-manager-count-badge'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: kSpace2,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: noteColors.accentSoft,
                                borderRadius: BorderRadius.circular(
                                  kRadiusChip,
                                ),
                              ),
                              child: Text(
                                '${pagedAreas.length}',
                                style: TextTheme.of(context).labelSmall
                                    ?.copyWith(
                                      color: noteColors.accent,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ),
                            const SizedBox(width: kSpace2),
                            FilledButton.icon(
                              key: const Key('paged-manager-add-end'),
                              onPressed: page == null
                                  ? null
                                  : () => _applyMutation(
                                      (p) => insertPagedAreaAfterOnPage(
                                        p,
                                        pagedAreas.isEmpty
                                            ? 0
                                            : pagedAreas.length - 1,
                                      ),
                                    ),
                              style: FilledButton.styleFrom(
                                backgroundColor: noteColors.accent,
                                foregroundColor: noteColors.surface,
                                elevation: 0,
                                minimumSize: const Size(0, 32),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: kSpace3,
                                  vertical: 6,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    kRadiusCard,
                                  ),
                                ),
                              ),
                              icon: const PhosphorIcon(
                                PhosphorIconsBold.plus,
                                size: 14,
                              ),
                              label: Text(
                                isRu ? 'Страница' : 'Add page',
                                style: TextTheme.of(context).labelMedium
                                    ?.copyWith(
                                      color: noteColors.surface,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ),
                            const SizedBox(width: kSpace1),
                            IconButton(
                              key: const Key('paged-manager-close'),
                              tooltip: isRu ? 'Закрыть' : 'Close',
                              icon: PhosphorIcon(
                                PhosphorIconsLight.x,
                                size: 18,
                                color: noteColors.textSecondary,
                              ),
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                          ],
                        ),
                      ),
                      if (pagedAreas.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            kSpace4,
                            0,
                            kSpace4,
                            kSpace2,
                          ),
                          child: _PagedBookmarkFilterBar(
                            onlyBookmarked: _onlyBookmarked,
                            totalCount: pagedAreas.length,
                            bookmarkedCount: bookmarksByIndex.length,
                            isRu: isRu,
                            onChanged: (onlyBookmarked) {
                              if (_onlyBookmarked == onlyBookmarked) return;
                              setState(() => _onlyBookmarked = onlyBookmarked);
                            },
                          ),
                        ),
                      Divider(height: 1, color: noteColors.border),
                      if (pagedAreas.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(kSpace6),
                          child: Center(
                            child: Text(
                              isRu ? 'Нет страниц A4' : 'No A4 pages yet',
                              style: TextTheme.of(context).bodyMedium
                                  ?.copyWith(color: noteColors.textSecondary),
                            ),
                          ),
                        )
                      else if (visibleIndices.isEmpty)
                        Padding(
                          key: const Key('paged-manager-bookmarks-empty'),
                          padding: const EdgeInsets.all(kSpace6),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              PhosphorIcon(
                                PhosphorIconsLight.bookmarkSimple,
                                size: 28,
                                color: noteColors.textTertiary,
                              ),
                              const SizedBox(height: kSpace2),
                              Text(
                                isRu
                                    ? 'Нет страниц в закладках'
                                    : 'No bookmarked pages yet',
                                textAlign: TextAlign.center,
                                style: TextTheme.of(context).bodyMedium
                                    ?.copyWith(
                                      color: noteColors.textPrimary,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                              const SizedBox(height: kSpace1),
                              Text(
                                isRu
                                    ? 'Нажмите на значок закладки у нужной страницы.'
                                    : 'Tap the bookmark icon on any page to save it here.',
                                textAlign: TextAlign.center,
                                style: TextTheme.of(context).bodySmall
                                    ?.copyWith(color: noteColors.textSecondary),
                              ),
                            ],
                          ),
                        )
                      else
                        Flexible(
                          child: ListView.separated(
                            shrinkWrap: true,
                            padding: const EdgeInsets.all(kSpace3),
                            itemCount: visibleIndices.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: kSpace2),
                            itemBuilder: (context, listPos) {
                              final pageIndex = visibleIndices[listPos];
                              final area = pagedAreas[pageIndex];
                              final count = elementCounts[pageIndex];
                              final bookmark = bookmarksByIndex[pageIndex];
                              return _PagedAreaTile(
                                index: pageIndex,
                                totalCount: pagedAreas.length,
                                area: area,
                                elementCount: count,
                                isBookmarked: bookmark != null,
                                bookmarkLabel: bookmark?.label ?? '',
                                isRu: isRu,
                                onToggleBookmark: () =>
                                    _toggleBookmark(pageIndex),
                                onJump: () {
                                  Navigator.of(context).pop();
                                  widget.onJumpToPage(area);
                                },
                                onInsertAfter: () => _applyMutation(
                                  (p) =>
                                      insertPagedAreaAfterOnPage(p, pageIndex),
                                  onBookmarksRemap: (data) =>
                                      NoteBookmarksStore.remapOnInsertAfter(
                                        data,
                                        pageIndex,
                                      ),
                                ),
                                onDuplicate: () => _applyMutation(
                                  (p) => duplicatePagedAreaAt(p, pageIndex),
                                  onBookmarksRemap: (data) =>
                                      NoteBookmarksStore.remapOnInsertAfter(
                                        data,
                                        pageIndex,
                                      ),
                                ),
                                onDelete: pagedAreas.length > 1
                                    ? () => _applyMutation(
                                        (p) => deletePagedAreaAt(p, pageIndex),
                                        onBookmarksRemap: (data) =>
                                            NoteBookmarksStore.remapOnDelete(
                                              data,
                                              pageIndex,
                                            ),
                                      )
                                    : null,
                                onMoveUp: pageIndex > 0
                                    ? () => _applyMutation(
                                        (p) => reorderPagedAreas(
                                          p,
                                          pageIndex,
                                          pageIndex - 1,
                                        ),
                                        onBookmarksRemap: (data) =>
                                            NoteBookmarksStore.remapOnReorder(
                                              data,
                                              pageIndex,
                                              pageIndex - 1,
                                            ),
                                      )
                                    : null,
                                onMoveDown: pageIndex < pagedAreas.length - 1
                                    ? () => _applyMutation(
                                        (p) => reorderPagedAreas(
                                          p,
                                          pageIndex,
                                          pageIndex + 1,
                                        ),
                                        onBookmarksRemap: (data) =>
                                            NoteBookmarksStore.remapOnReorder(
                                              data,
                                              pageIndex,
                                              pageIndex + 1,
                                            ),
                                      )
                                    : null,
                              );
                            },
                          ),
                        ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _PagedBookmarkFilterBar extends StatelessWidget {
  final bool onlyBookmarked;
  final int totalCount;
  final int bookmarkedCount;
  final bool isRu;
  final ValueChanged<bool> onChanged;

  const _PagedBookmarkFilterBar({
    required this.onlyBookmarked,
    required this.totalCount,
    required this.bookmarkedCount,
    required this.isRu,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    return Container(
      key: const Key('paged-manager-filter-bar'),
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: noteColors.surfaceSunken,
        borderRadius: BorderRadius.circular(kRadiusCard),
        border: Border.all(color: noteColors.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: _FilterSegment(
              key: const Key('paged-manager-filter-all'),
              label: isRu ? 'Все ($totalCount)' : 'All ($totalCount)',
              selected: !onlyBookmarked,
              onTap: () => onChanged(false),
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: _FilterSegment(
              key: const Key('paged-manager-filter-bookmarks'),
              icon: onlyBookmarked
                  ? PhosphorIconsFill.bookmarkSimple
                  : PhosphorIconsLight.bookmarkSimple,
              label: isRu
                  ? 'Закладки ($bookmarkedCount)'
                  : 'Bookmarks ($bookmarkedCount)',
              selected: onlyBookmarked,
              onTap: () => onChanged(true),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterSegment extends StatelessWidget {
  final PhosphorIconData? icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterSegment({
    super.key,
    this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final foreground = selected ? noteColors.accent : noteColors.textSecondary;
    return Material(
      color: selected ? noteColors.surface : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        highlightColor: noteColors.accentSoft,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: kSpace2, vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                PhosphorIcon(icon!, size: 14, color: foreground),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextTheme.of(context).labelMedium?.copyWith(
                    color: foreground,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PagedAreaTile extends StatelessWidget {
  final int index;
  final int totalCount;
  final Area area;
  final int elementCount;
  final bool isBookmarked;
  final String bookmarkLabel;
  final bool isRu;
  final VoidCallback onToggleBookmark;
  final VoidCallback onJump;
  final VoidCallback onInsertAfter;
  final VoidCallback onDuplicate;
  final VoidCallback? onDelete;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  const _PagedAreaTile({
    required this.index,
    required this.totalCount,
    required this.area,
    required this.elementCount,
    required this.isBookmarked,
    required this.bookmarkLabel,
    required this.isRu,
    required this.onToggleBookmark,
    required this.onJump,
    required this.onInsertAfter,
    required this.onDuplicate,
    required this.onDelete,
    required this.onMoveUp,
    required this.onMoveDown,
  });

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final displayTitle = area.name.isNotEmpty
        ? area.name
        : (isRu ? 'Страница ${index + 1}' : 'Page ${index + 1}');
    final baseSubtitle = elementCount > 0
        ? (isRu
              ? '${index + 1} / $totalCount · A4 · $elementCount эл.'
              : '${index + 1} / $totalCount · A4 · $elementCount items')
        : '${index + 1} / $totalCount · A4';
    final subtitle = bookmarkLabel.isNotEmpty
        ? '$baseSubtitle · $bookmarkLabel'
        : baseSubtitle;

    return Container(
      key: Key('paged-manager-card-$index'),
      decoration: BoxDecoration(
        color: noteColors.surfaceSunken,
        borderRadius: BorderRadius.circular(kRadiusCard),
        border: Border.all(
          color: isBookmarked
              ? noteColors.accent.withValues(alpha: 0.45)
              : noteColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: Colors.transparent,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(kRadiusCard),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: Key('paged-manager-jump-$index'),
              onTap: onJump,
              highlightColor: noteColors.accentSoft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  kSpace3,
                  kSpace2,
                  kSpace2,
                  kSpace2,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 46,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isBookmarked
                            ? noteColors.accentSoft
                            : noteColors.surface,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: isBookmarked
                              ? noteColors.accent
                              : noteColors.border,
                        ),
                        boxShadow: notePageShadow(noteColors),
                      ),
                      child: Text(
                        '${index + 1}',
                        style: TextTheme.of(context).labelMedium?.copyWith(
                          color: noteColors.accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: kSpace3),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextTheme.of(context).bodyMedium?.copyWith(
                              color: noteColors.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextTheme.of(context).labelSmall
                                ?.copyWith(color: noteColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: Key('paged-manager-bookmark-$index'),
                      tooltip: isRu
                          ? (isBookmarked
                                ? 'Убрать закладку'
                                : 'Добавить в закладки')
                          : (isBookmarked
                                ? 'Remove bookmark'
                                : 'Bookmark page'),
                      constraints: const BoxConstraints.tightFor(
                        width: 32,
                        height: 32,
                      ),
                      padding: EdgeInsets.zero,
                      icon: PhosphorIcon(
                        isBookmarked
                            ? PhosphorIconsFill.bookmarkSimple
                            : PhosphorIconsLight.bookmarkSimple,
                        size: 16,
                        color: isBookmarked
                            ? noteColors.accent
                            : noteColors.textSecondary,
                      ),
                      onPressed: onToggleBookmark,
                    ),
                    IconButton(
                      key: Key('paged-manager-move-up-$index'),
                      tooltip: isRu ? 'Вверх' : 'Move up',
                      constraints: const BoxConstraints.tightFor(
                        width: 32,
                        height: 32,
                      ),
                      padding: EdgeInsets.zero,
                      icon: PhosphorIcon(
                        PhosphorIconsLight.arrowUp,
                        size: 16,
                        color: onMoveUp != null
                            ? noteColors.textPrimary
                            : noteColors.textTertiary,
                      ),
                      onPressed: onMoveUp,
                    ),
                    IconButton(
                      key: Key('paged-manager-move-down-$index'),
                      tooltip: isRu ? 'Вниз' : 'Move down',
                      constraints: const BoxConstraints.tightFor(
                        width: 32,
                        height: 32,
                      ),
                      padding: EdgeInsets.zero,
                      icon: PhosphorIcon(
                        PhosphorIconsLight.arrowDown,
                        size: 16,
                        color: onMoveDown != null
                            ? noteColors.textPrimary
                            : noteColors.textTertiary,
                      ),
                      onPressed: onMoveDown,
                    ),
                  ],
                ),
              ),
            ),
          ),
          Divider(height: 1, color: noteColors.border),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace2,
              vertical: kSpace1,
            ),
            child: Wrap(
              spacing: kSpace1,
              runSpacing: kSpace1,
              children: [
                _PageActionChip(
                  key: Key('paged-manager-insert-after-$index'),
                  icon: PhosphorIconsLight.plus,
                  label: isRu ? '+ После' : '+ After',
                  onTap: onInsertAfter,
                ),
                _PageActionChip(
                  key: Key('paged-manager-duplicate-$index'),
                  icon: PhosphorIconsLight.copy,
                  label: isRu ? 'Дублировать' : 'Duplicate',
                  onTap: onDuplicate,
                ),
                _PageActionChip(
                  key: Key('paged-manager-delete-$index'),
                  icon: PhosphorIconsLight.trash,
                  label: isRu ? 'Удалить' : 'Delete',
                  destructive: true,
                  onTap: onDelete,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PageActionChip extends StatelessWidget {
  final PhosphorIconData icon;
  final String label;
  final bool destructive;
  final VoidCallback? onTap;

  const _PageActionChip({
    super.key,
    required this.icon,
    required this.label,
    this.destructive = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final enabled = onTap != null;
    final foreground = !enabled
        ? noteColors.textTertiary
        : destructive
        ? Theme.of(context).colorScheme.error
        : noteColors.textPrimary;

    return Material(
      color: noteColors.surface,
      borderRadius: BorderRadius.circular(kRadiusChip),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        highlightColor: noteColors.accentSoft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: kSpace2, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(kRadiusChip),
            border: Border.all(color: noteColors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PhosphorIcon(icon, size: 14, color: foreground),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextTheme.of(context).labelSmall
                    ?.copyWith(color: foreground, fontWeight: FontWeight.w500),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

List<Area> _sortPagedAreas(List<Area> areas) {
  final sorted = List<Area>.of(areas);
  sorted.sort((a, b) {
    final yCmp = a.position.y.compareTo(b.position.y);
    if (yCmp != 0) return yCmp;
    return a.position.x.compareTo(b.position.x);
  });
  return sorted;
}

String _nextUniquePageName(Set<String> existingNames, int startNumber) {
  var number = startNumber < 1 ? 1 : startNumber;
  while (existingNames.contains('Page $number')) {
    number++;
  }
  return 'Page $number';
}

List<int> _countElementsPerArea(DocumentPage? page, List<Area> sortedAreas) {
  final counts = List<int>.filled(sortedAreas.length, 0);
  if (page == null || sortedAreas.isEmpty) return counts;
  for (final layer in page.layers) {
    for (final element in layer.content) {
      final owner = _ownerAreaIndex(element, sortedAreas);
      if (owner >= 0) {
        counts[owner]++;
      }
    }
  }
  return counts;
}

int _ownerAreaIndex(PadElement element, List<Area> sortedAreas) {
  final bounds = _elementBounds(element);
  if (bounds == null) return -1;
  final center = bounds.center;
  for (var i = 0; i < sortedAreas.length; i++) {
    if (sortedAreas[i].rect.contains(center)) {
      return i;
    }
  }
  var bestIndex = -1;
  var bestOverlap = 0.0;
  for (var i = 0; i < sortedAreas.length; i++) {
    final rect = sortedAreas[i].rect;
    if (!rect.overlaps(bounds)) continue;
    final intersection = rect.intersect(bounds);
    final area = intersection.width * intersection.height;
    if (area > bestOverlap) {
      bestOverlap = area;
      bestIndex = i;
    }
  }
  if (bestIndex >= 0) return bestIndex;
  // Fallback for zero-area elements (single-point strokes or text anchors) on edges.
  for (var i = 0; i < sortedAreas.length; i++) {
    if (sortedAreas[i].rect.inflate(1.0).contains(center)) {
      return i;
    }
  }
  return -1;
}

Rect? _elementBounds(PadElement element) {
  return switch (element) {
    PenElement(:final points) => _pointsBounds(
      points.map((p) => Offset(p.x, p.y)),
    ),
    PolygonElement(:final points) => _pointsBounds(
      points.map((p) => Offset(p.x, p.y)),
    ),
    TextElement(:final position) => Rect.fromLTWH(position.x, position.y, 1, 1),
    MarkdownElement(:final position) => Rect.fromLTWH(
      position.x,
      position.y,
      1,
      1,
    ),
    ImageElement(:final position, :final width, :final height) => Rect.fromLTWH(
      position.x,
      position.y,
      width.abs(),
      height.abs(),
    ),
    PdfElement(:final position, :final width, :final height) => Rect.fromLTWH(
      position.x,
      position.y,
      width.abs(),
      height.abs(),
    ),
    SvgElement(:final position, :final width, :final height) => Rect.fromLTWH(
      position.x,
      position.y,
      width.abs(),
      height.abs(),
    ),
    ShapeElement(:final firstPosition, :final secondPosition) =>
      Rect.fromPoints(
        Offset(firstPosition.x, firstPosition.y),
        Offset(secondPosition.x, secondPosition.y),
      ),
    TableElement(:final firstPosition, :final secondPosition) =>
      Rect.fromPoints(
        Offset(firstPosition.x, firstPosition.y),
        Offset(secondPosition.x, secondPosition.y),
      ),
    TextureElement(:final firstPosition, :final secondPosition) =>
      Rect.fromPoints(
        Offset(firstPosition.x, firstPosition.y),
        Offset(secondPosition.x, secondPosition.y),
      ),
  };
}

Rect? _pointsBounds(Iterable<Offset> points) {
  var minX = double.infinity;
  var minY = double.infinity;
  var maxX = double.negativeInfinity;
  var maxY = double.negativeInfinity;
  var hasPoint = false;
  for (final p in points) {
    hasPoint = true;
    if (p.dx < minX) minX = p.dx;
    if (p.dy < minY) minY = p.dy;
    if (p.dx > maxX) maxX = p.dx;
    if (p.dy > maxY) maxY = p.dy;
  }
  if (!hasPoint) return null;
  return Rect.fromLTRB(minX, minY, maxX, maxY);
}

PadElement _translateElement(PadElement element, double dx, double dy) {
  if (dx == 0 && dy == 0) return element;
  return switch (element) {
    PenElement() => element.copyWith(
      points: [
        for (final p in element.points) p.copyWith(x: p.x + dx, y: p.y + dy),
      ],
    ),
    PolygonElement() => element.copyWith(
      points: [
        for (final p in element.points)
          p.copyWith(
            x: p.x + dx,
            y: p.y + dy,
            handleIn: p.handleIn != null
                ? SimplePoint(p.handleIn!.x + dx, p.handleIn!.y + dy)
                : null,
            handleOut: p.handleOut != null
                ? SimplePoint(p.handleOut!.x + dx, p.handleOut!.y + dy)
                : null,
          ),
      ],
    ),
    TextElement() => element.copyWith(
      position: Point<double>(element.position.x + dx, element.position.y + dy),
    ),
    MarkdownElement() => element.copyWith(
      position: Point<double>(element.position.x + dx, element.position.y + dy),
    ),
    ImageElement() => element.copyWith(
      position: Point<double>(element.position.x + dx, element.position.y + dy),
    ),
    PdfElement() => element.copyWith(
      position: Point<double>(element.position.x + dx, element.position.y + dy),
    ),
    SvgElement() => element.copyWith(
      position: Point<double>(element.position.x + dx, element.position.y + dy),
    ),
    ShapeElement() => element.copyWith(
      firstPosition: Point<double>(
        element.firstPosition.x + dx,
        element.firstPosition.y + dy,
      ),
      secondPosition: Point<double>(
        element.secondPosition.x + dx,
        element.secondPosition.y + dy,
      ),
    ),
    TableElement() => element.copyWith(
      firstPosition: Point<double>(
        element.firstPosition.x + dx,
        element.firstPosition.y + dy,
      ),
      secondPosition: Point<double>(
        element.secondPosition.x + dx,
        element.secondPosition.y + dy,
      ),
    ),
    TextureElement() => element.copyWith(
      firstPosition: Point<double>(
        element.firstPosition.x + dx,
        element.firstPosition.y + dy,
      ),
      secondPosition: Point<double>(
        element.secondPosition.x + dx,
        element.secondPosition.y + dy,
      ),
    ),
  };
}
