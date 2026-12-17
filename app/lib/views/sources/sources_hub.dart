import 'dart:convert';

import 'package:butterfly/models/paper_settings.dart';
import 'package:butterfly/services/audio_service.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Exact empty state copy required for Sources Hub.
const String kSourcesHubEmptyText =
    'Nothing imported yet. Scan a sheet or drop a file.';

/// Exact helper copy shown when indexed items do not contain OCR text.
const String kSourcesHubNoOcrNote =
    'Search matches names, page titles & text only (no OCR text yet).';

/// Supported non-pen source material kinds indexed by [SourcesHubView].
enum SourceKind { image, pdf, text, audio }

/// Single indexed material item extracted from a notebook.
@immutable
class SourceItem {
  /// Stable identifier for widget keys and selection matching.
  final String id;

  /// Underlying [PadElement.id] when present.
  final String? elementId;

  /// Zero-based order within its [DocumentPage] (higher = newer import).
  final int elementIndex;

  /// Material category (`image`, `pdf`, or `text`).
  final SourceKind kind;

  /// 1-based page number displayed to the user.
  final int pageNumber;

  /// Real Butterfly page name used for `PageChanged` navigation.
  final String pageRealName;

  /// Human-readable page title (or `Page N`).
  final String pageTitle;

  /// Optional paged-mode [Area.name] containing this item.
  final String? areaName;

  /// Primary display label (filename, scan title, or text snippet).
  final String label;

  /// Optional secondary snippet (OCR excerpt or text preview).
  final String? snippet;

  /// Raw filename extracted from the asset path or metadata, if any.
  final String? fileName;

  /// Human-readable size info (dimensions and/or byte/char count).
  final String sizeLabel;

  /// Raw asset byte length when available.
  final int? byteSize;

  /// Optional OCR text from `element.extra['ocr']`.
  final String? ocrText;

  /// Full text content for `TextElement` / `MarkdownElement` items.
  final String? textContent;

  /// Whether this image originated from the document scanner (`extra['scan']`).
  final bool isScan;

  /// Document-space bounding rectangle used for jump-and-select navigation.
  final Rect bounds;

  /// Optional lecture audio recording ID when [kind] is [SourceKind.audio].
  final String? audioRecordingId;

  /// Optional lecture audio timestamp in milliseconds for jump-to-audio.
  final int? audioPositionMs;

  /// Sorted manual timestamped markers attached to an audio recording.
  final List<AudioMarker> audioMarkers;

  const SourceItem({
    required this.id,
    required this.elementId,
    required this.elementIndex,
    required this.kind,
    required this.pageNumber,
    required this.pageRealName,
    required this.pageTitle,
    required this.label,
    required this.sizeLabel,
    required this.bounds,
    this.areaName,
    this.snippet,
    this.fileName,
    this.byteSize,
    this.ocrText,
    this.textContent,
    this.isScan = false,
    this.audioRecordingId,
    this.audioPositionMs,
    this.audioMarkers = const [],
  });

  /// Returns a copy targeting a specific audio timestamp (e.g., tapping a
  /// marker pill inside Sources Hub to jump directly to that moment).
  SourceItem withAudioPosition(int positionMs) {
    return SourceItem(
      id: id,
      elementId: elementId,
      elementIndex: elementIndex,
      kind: kind,
      pageNumber: pageNumber,
      pageRealName: pageRealName,
      pageTitle: pageTitle,
      areaName: areaName,
      label: label,
      snippet: snippet,
      fileName: fileName,
      sizeLabel: sizeLabel,
      byteSize: byteSize,
      ocrText: ocrText,
      textContent: textContent,
      isScan: isScan,
      bounds: bounds,
      audioRecordingId: audioRecordingId,
      audioPositionMs: positionMs < 0 ? 0 : positionMs,
      audioMarkers: audioMarkers,
    );
  }

  bool get hasOcr => ocrText != null && ocrText!.trim().isNotEmpty;

  /// Returns whether this item matches a case-insensitive search [query].
  bool matchesQuery(String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return true;
    final tokens = normalized
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty);
    final haystack = [
      label,
      ?fileName,
      pageTitle,
      'page $pageNumber',
      ?ocrText,
      ?textContent,
      if (isScan) 'scan',
      if (kind == SourceKind.audio) 'audio lecture аудио лекция',
      if (kind == SourceKind.audio && audioMarkers.isNotEmpty)
        'marker markers метка метки',
      kind.name,
    ].join(' ').toLowerCase();
    return tokens.every(haystack.contains);
  }
}

/// Pure query helper indexing all non-pen-stroke materials across a notebook:
/// [ImageElement] (including scanned sheets with `extra['scan']`/`extra['ocr']`),
/// [PdfElement] (and PDF-sourced elements), and [TextElement]/[MarkdownElement]
/// blocks.
///
/// Results are ordered by ascending page number, and newest import first
/// (descending element index) within each page.
List<SourceItem> extractNotebookSources(
  NoteData data, {
  DocumentPage? currentPage,
  int currentPageIndex = 0,
  String? currentPageName,
}) {
  final pageEntries = data.getPagesWithNames();
  final resolvedPages =
      <({String displayName, String realName, DocumentPage page})>[];

  if (pageEntries.isEmpty) {
    if (currentPage != null) {
      final resolvedReal = currentPageName ?? '0.';
      resolvedPages.add((
        displayName: NoteData.getPageNameFromRealName(resolvedReal),
        realName: resolvedReal,
        page: currentPage,
      ));
    }
  } else {
    for (var i = 0; i < pageEntries.length; i++) {
      final (displayName, realName) = pageEntries[i];
      final useLiveCurrent =
          currentPage != null &&
          ((currentPageName != null && realName == currentPageName) ||
              (currentPageName == null && i == currentPageIndex));
      final page = useLiveCurrent ? currentPage : data.getPage(realName);
      if (page == null) continue;
      resolvedPages.add((
        displayName: displayName,
        realName: realName,
        page: page,
      ));
    }
  }

  final items = <SourceItem>[];
  final useSinglePagePagedAreas =
      resolvedPages.length == 1 &&
      PaperSettings.isPagedMode(resolvedPages.first.page) &&
      PaperSettings.pagedAreasOf(resolvedPages.first.page).length > 1;
  final pagedAreas = useSinglePagePagedAreas
      ? PaperSettings.pagedAreasOf(resolvedPages.first.page)
      : const <Area>[];

  for (var pageIdx = 0; pageIdx < resolvedPages.length; pageIdx++) {
    final entry = resolvedPages[pageIdx];
    final page = entry.page;
    var elementIndex = 0;

    for (final layer in page.layers) {
      for (final element in layer.content) {
        final item = _extractElementSource(
          data: data,
          element: element,
          elementIndex: elementIndex,
          butterflyPageIndex: pageIdx,
          pageRealName: entry.realName,
          pageDisplayName: entry.displayName,
          pagedAreas: pagedAreas,
        );
        if (item != null) {
          items.add(item);
        }
        elementIndex++;
      }
    }
  }

  final audioRecordings = NoteAudioStore.readRecordings(data);
  if (audioRecordings.isNotEmpty) {
    final firstRealName = resolvedPages.isNotEmpty
        ? resolvedPages.first.realName
        : (currentPageName ?? '0.');
    final firstTitle =
        resolvedPages.isNotEmpty &&
            resolvedPages.first.displayName.trim().isNotEmpty
        ? resolvedPages.first.displayName.trim()
        : 'Page 1';

    for (var i = 0; i < audioRecordings.length; i++) {
      final rec = audioRecordings[i];
      final byteSize = NoteAudioStore.readAudioBytes(
        data,
        rec.assetName,
      )?.length;
      final sortedMarkers = NoteAudioStore.sortMarkers(rec.markers);
      final markerText = sortedMarkers
          .map(
            (m) =>
                '[${NoteAudioStore.formatTimestamp(m.positionMs)}] ${m.label}',
          )
          .join(' ');
      final transcriptText = rec.transcript
          .map(
            (s) => '[${NoteAudioStore.formatTimestamp(s.startMs)}] ${s.text}',
          )
          .join(' ');
      final combinedText = [
        if (markerText.isNotEmpty) markerText,
        if (transcriptText.isNotEmpty) transcriptText,
      ].join('\n').trim();
      final snippetSource = rec.transcript.isNotEmpty
          ? '[${NoteAudioStore.formatTimestamp(rec.transcript.first.startMs)}] '
                '${rec.transcript.first.text}'
          : (sortedMarkers.isNotEmpty
                ? '${NoteAudioStore.formatTimestamp(sortedMarkers.first.positionMs)} '
                      '· ${sortedMarkers.first.label}'
                : null);
      final sizeParts = <String>[
        NoteAudioStore.formatTimestamp(rec.durationMs),
        if (sortedMarkers.isNotEmpty) '${sortedMarkers.length} markers',
        if (rec.transcript.isNotEmpty) 'Transcript',
        if (byteSize != null) _formatBytes(byteSize),
      ];
      items.add(
        SourceItem(
          id: 'audio:${rec.id}',
          elementId: 'audio:${rec.id}',
          elementIndex: -(i + 1),
          kind: SourceKind.audio,
          pageNumber: 1,
          pageRealName: firstRealName,
          pageTitle: firstTitle,
          label: rec.title,
          snippet: snippetSource == null
              ? null
              : _collapseSnippet(snippetSource),
          fileName: rec.assetName,
          sizeLabel: sizeParts.join(' · '),
          byteSize: byteSize,
          textContent: combinedText.isNotEmpty ? combinedText : null,
          bounds: Rect.zero,
          audioRecordingId: rec.id,
          audioPositionMs: 0,
          audioMarkers: sortedMarkers,
        ),
      );
    }
  }

  // Group by ascending page order, newest import first within each page.
  items.sort((a, b) {
    final pageCmp = a.pageNumber.compareTo(b.pageNumber);
    if (pageCmp != 0) return pageCmp;
    return b.elementIndex.compareTo(a.elementIndex);
  });

  return items;
}

SourceItem? _extractElementSource({
  required NoteData data,
  required PadElement element,
  required int elementIndex,
  required int butterflyPageIndex,
  required String pageRealName,
  required String pageDisplayName,
  required List<Area> pagedAreas,
}) {
  if (element is ImageElement) {
    final ocrText = _extractOcrText(element.extra);
    final isScan = element.extra['scan'] != null;
    final isPdfSourced =
        element.extra['sourceType'] == 'pdf' ||
        element.extra['pdf'] != null ||
        element.source.toLowerCase().endsWith('.pdf');
    final bounds = _computeSizedBounds(
      positionX: element.position.x,
      positionY: element.position.y,
      width: element.width,
      height: element.height,
      constraints: element.constraints,
    );
    final (:pageNumber, :pageTitle, :areaName) = _resolvePageInfo(
      bounds: bounds,
      butterflyPageIndex: butterflyPageIndex,
      pageDisplayName: pageDisplayName,
      pagedAreas: pagedAreas,
    );
    final fileName = _resolveFileName(element.source, element.extra);
    final label =
        _nonEmptyString(element.extra['title']) ??
        _nonEmptyString(element.extra['name']) ??
        fileName ??
        (isScan ? 'Scanned sheet' : (isPdfSourced ? 'PDF page' : 'Image'));
    final byteSize = _resolveAssetByteSize(data, element.source, element.extra);
    final sizeLabel = _formatImageSizeLabel(
      bounds.width,
      bounds.height,
      byteSize,
    );
    return SourceItem(
      id: element.id ?? '$pageRealName:$elementIndex',
      elementId: element.id,
      elementIndex: elementIndex,
      kind: isPdfSourced ? SourceKind.pdf : SourceKind.image,
      pageNumber: pageNumber,
      pageRealName: pageRealName,
      pageTitle: pageTitle,
      areaName: areaName,
      label: label,
      snippet: ocrText == null ? null : _collapseSnippet(ocrText),
      fileName: fileName,
      sizeLabel: sizeLabel,
      byteSize: byteSize,
      ocrText: ocrText,
      isScan: isScan,
      bounds: bounds,
    );
  }

  if (element is PdfElement) {
    final ocrText = _extractOcrText(element.extra);
    final bounds = _computeSizedBounds(
      positionX: element.position.x,
      positionY: element.position.y,
      width: element.width,
      height: element.height,
      constraints: element.constraints,
    );
    final (:pageNumber, :pageTitle, :areaName) = _resolvePageInfo(
      bounds: bounds,
      butterflyPageIndex: butterflyPageIndex,
      pageDisplayName: pageDisplayName,
      pagedAreas: pagedAreas,
    );
    final fileName = _resolveFileName(element.source, element.extra);
    final baseLabel =
        _nonEmptyString(element.extra['title']) ??
        _nonEmptyString(element.extra['name']) ??
        fileName ??
        'PDF document';
    final byteSize = _resolveAssetByteSize(data, element.source, element.extra);
    final sizeParts = <String>[
      'PDF p.${element.page + 1}',
      if (bounds.width > 0 && bounds.height > 0)
        '${bounds.width.round()}×${bounds.height.round()}',
      if (byteSize != null) _formatBytes(byteSize),
    ];
    return SourceItem(
      id: element.id ?? '$pageRealName:$elementIndex',
      elementId: element.id,
      elementIndex: elementIndex,
      kind: SourceKind.pdf,
      pageNumber: pageNumber,
      pageRealName: pageRealName,
      pageTitle: pageTitle,
      areaName: areaName,
      label: baseLabel,
      snippet: ocrText == null ? null : _collapseSnippet(ocrText),
      fileName: fileName,
      sizeLabel: sizeParts.join(' · '),
      byteSize: byteSize,
      ocrText: ocrText,
      bounds: bounds,
    );
  }

  if (element is TextElement || element is MarkdownElement) {
    final rawText = element is TextElement
        ? element.area.paragraph.text
        : (element as MarkdownElement).text;
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return null;

    final labelEl = element as LabelElement;
    final position = labelEl.position;
    final constraintSize = labelEl.constraint.size;
    final width = constraintSize > 0
        ? constraintSize.clamp(120.0, 600.0)
        : 240.0;
    final lineCount = trimmed.split('\n').length.clamp(1, 8);
    final bounds = Rect.fromLTWH(
      position.x,
      position.y,
      width,
      lineCount * 24.0 + 16.0,
    );
    final (:pageNumber, :pageTitle, :areaName) = _resolvePageInfo(
      bounds: bounds,
      butterflyPageIndex: butterflyPageIndex,
      pageDisplayName: pageDisplayName,
      pagedAreas: pagedAreas,
    );
    final ocrText = _extractOcrText(element.extra);
    final byteSize = utf8.encode(trimmed).length;
    final firstLine = trimmed
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => trimmed);
    final label = _collapseSnippet(firstLine, maxChars: 64);
    final restSnippet = trimmed.length > firstLine.length
        ? _collapseSnippet(trimmed, maxChars: 96)
        : null;
    return SourceItem(
      id: element.id ?? '$pageRealName:$elementIndex',
      elementId: element.id,
      elementIndex: elementIndex,
      kind: SourceKind.text,
      pageNumber: pageNumber,
      pageRealName: pageRealName,
      pageTitle: pageTitle,
      areaName: areaName,
      label: label,
      snippet: restSnippet,
      sizeLabel: '${trimmed.length} chars · ${_formatBytes(byteSize)}',
      byteSize: byteSize,
      ocrText: ocrText,
      textContent: trimmed,
      bounds: bounds,
    );
  }

  return null;
}

({int pageNumber, String pageTitle, String? areaName}) _resolvePageInfo({
  required Rect bounds,
  required int butterflyPageIndex,
  required String pageDisplayName,
  required List<Area> pagedAreas,
}) {
  if (pagedAreas.isNotEmpty) {
    final center = bounds.center;
    var bestIndex = 0;
    var bestDist = double.infinity;
    for (var i = 0; i < pagedAreas.length; i++) {
      final area = pagedAreas[i];
      final areaRect = Rect.fromLTWH(
        area.position.x,
        area.position.y,
        area.width,
        area.height,
      );
      if (areaRect.contains(center)) {
        bestIndex = i;
        bestDist = 0;
        break;
      }
      final dist = (center.dy - areaRect.center.dy).abs();
      if (dist < bestDist) {
        bestDist = dist;
        bestIndex = i;
      }
    }
    final area = pagedAreas[bestIndex];
    final number = bestIndex + 1;
    final title = area.name.trim().isNotEmpty
        ? area.name.trim()
        : 'Page $number';
    return (pageNumber: number, pageTitle: title, areaName: area.name);
  }

  final number = butterflyPageIndex + 1;
  final title = pageDisplayName.trim().isNotEmpty
      ? pageDisplayName.trim()
      : 'Page $number';
  return (pageNumber: number, pageTitle: title, areaName: null);
}

Rect _computeSizedBounds({
  required double positionX,
  required double positionY,
  required double width,
  required double height,
  required ElementConstraints? constraints,
}) {
  var effectiveWidth = width;
  var effectiveHeight = height;
  if (constraints is ScaledElementConstraints) {
    effectiveWidth = width * constraints.scaleX;
    effectiveHeight = height * constraints.scaleY;
  } else if (constraints is FixedElementConstraints) {
    effectiveWidth = constraints.width;
    effectiveHeight = constraints.height;
  } else if (constraints is DynamicElementConstraints) {
    if (constraints.width > 0) effectiveWidth = constraints.width;
    if (constraints.height > 0) effectiveHeight = constraints.height;
  }
  return Rect.fromLTWH(
    positionX,
    positionY,
    effectiveWidth.abs(),
    effectiveHeight.abs(),
  );
}

String? _extractOcrText(Map<String, dynamic> extra) {
  final raw = extra['ocr'];
  if (raw is String) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
  if (raw is Map) {
    final text = raw['text'];
    if (text is String && text.trim().isNotEmpty) {
      return text.trim();
    }
  }
  return null;
}

String? _nonEmptyString(Object? value) {
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isNotEmpty) return trimmed;
  }
  return null;
}

String? _resolveFileName(String source, Map<String, dynamic> extra) {
  final explicit =
      _nonEmptyString(extra['fileName']) ?? _nonEmptyString(extra['filename']);
  if (explicit != null) return explicit;
  final trimmed = source.trim();
  if (trimmed.isEmpty) return null;
  final normalized = trimmed.replaceAll('\\', '/');
  final segments = normalized.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.isEmpty) return null;
  return segments.last;
}

int? _resolveAssetByteSize(
  NoteData data,
  String source,
  Map<String, dynamic> extra,
) {
  if (source.isNotEmpty) {
    final assetBytes = data.getAsset(source);
    if (assetBytes != null) {
      return assetBytes.length;
    }
  }
  final extraBytes = extra['byteSize'] ?? extra['bytes'];
  if (extraBytes is int && extraBytes >= 0) {
    return extraBytes;
  }
  return null;
}

String _formatImageSizeLabel(double width, double height, int? byteSize) {
  final parts = <String>[
    if (width > 0 && height > 0) '${width.round()}×${height.round()}',
    if (byteSize != null) _formatBytes(byteSize),
  ];
  return parts.isEmpty ? 'Image' : parts.join(' · ');
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb >= 100 ? 0 : 1)} KB';
  final mb = kb / 1024;
  return '${mb.toStringAsFixed(1)} MB';
}

String _collapseSnippet(String text, {int maxChars = 84}) {
  final singleLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (singleLine.length <= maxChars) return singleLine;
  return '${singleLine.substring(0, maxChars - 1).trimRight()}…';
}

/// Sources Hub panel listing all non-pen materials across a notebook.
///
/// Clicking any row jumps directly to the element on its page and selects it
/// via [onSelectSource] — never opening a modal preview overlay.
class SourcesHubView extends StatefulWidget {
  final List<SourceItem> items;
  final ValueChanged<SourceItem> onSelectSource;
  final String initialQuery;

  const SourcesHubView({
    super.key,
    required this.items,
    required this.onSelectSource,
    this.initialQuery = '',
  });

  factory SourcesHubView.fromNoteData({
    Key? key,
    required NoteData data,
    required ValueChanged<SourceItem> onSelectSource,
    DocumentPage? currentPage,
    int currentPageIndex = 0,
    String? currentPageName,
    String initialQuery = '',
  }) {
    return SourcesHubView(
      key: key,
      items: extractNotebookSources(
        data,
        currentPage: currentPage,
        currentPageIndex: currentPageIndex,
        currentPageName: currentPageName,
      ),
      onSelectSource: onSelectSource,
      initialQuery: initialQuery,
    );
  }

  @override
  State<SourcesHubView> createState() => _SourcesHubViewState();
}

class _SourcesHubViewState extends State<SourcesHubView> {
  late final TextEditingController _searchController;
  late String _query;

  @override
  void initState() {
    super.initState();
    _query = widget.initialQuery;
    _searchController = TextEditingController(text: widget.initialQuery);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);

    if (widget.items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(kSpace4),
        child: Text(
          kSourcesHubEmptyText,
          key: const Key('sources-hub-empty-state'),
          style: TextStyle(
            fontSize: 14,
            height: kReadingLineHeight,
            color: noteColors.textSecondary,
          ),
        ),
      );
    }

    final hasAnyOcr = widget.items.any((item) => item.hasOcr);
    final filtered = _query.trim().isEmpty
        ? widget.items
        : widget.items
              .where((item) => item.matchesQuery(_query))
              .toList(growable: false);

    // Group filtered items by ascending pageNumber (preserving newest-first within page).
    final grouped = <int, List<SourceItem>>{};
    for (final item in filtered) {
      grouped.putIfAbsent(item.pageNumber, () => <SourceItem>[]).add(item);
    }
    final pageNumbers = grouped.keys.toList()..sort();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            kSpace4,
            kSpace3,
            kSpace4,
            kSpace2,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: noteColors.surfaceSunken,
                  borderRadius: BorderRadius.circular(kRadiusCard),
                  border: Border.all(color: noteColors.border),
                ),
                child: Row(
                  textDirection: TextDirection.ltr,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: kSpace3),
                      child: PhosphorIcon(
                        PhosphorIconsLight.magnifyingGlass,
                        size: 16,
                        color: noteColors.textTertiary,
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        key: const Key('sources-hub-search-field'),
                        controller: _searchController,
                        onChanged: (value) => setState(() => _query = value),
                        style: TextStyle(
                          fontSize: 13,
                          height: kReadingUiLineHeight,
                          color: noteColors.textPrimary,
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: false,
                          border: InputBorder.none,
                          hintText: hasAnyOcr
                              ? 'Filter by name, page, or OCR…'
                              : 'Filter by name or text…',
                          hintStyle: TextStyle(
                            fontSize: 13,
                            color: noteColors.textTertiary,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: kSpace2,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                    if (_query.isNotEmpty)
                      InkWell(
                        key: const Key('sources-hub-search-clear'),
                        borderRadius: BorderRadius.circular(kRadiusChip),
                        onTap: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(kSpace2),
                          child: PhosphorIcon(
                            PhosphorIconsLight.x,
                            size: 14,
                            color: noteColors.textSecondary,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (!hasAnyOcr) ...[
                const SizedBox(height: kSpace2),
                Text(
                  kSourcesHubNoOcrNote,
                  key: const Key('sources-hub-no-ocr-note'),
                  style: TextStyle(
                    fontSize: 12,
                    height: kReadingUiLineHeight,
                    color: noteColors.textTertiary,
                  ),
                ),
              ],
            ],
          ),
        ),
        Divider(height: 1, thickness: 1, color: noteColors.border),
        Expanded(
          child: filtered.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(kSpace4),
                  child: Text(
                    hasAnyOcr
                        ? 'No sources match "${_query.trim()}".'
                        : 'No sources match "${_query.trim()}". Search matches names & text only.',
                    key: const Key('sources-hub-no-matches'),
                    style: TextStyle(
                      fontSize: 13,
                      height: kReadingLineHeight,
                      color: noteColors.textSecondary,
                    ),
                  ),
                )
              : ListView.builder(
                  key: const Key('sources-hub-list'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: kSpace4,
                    vertical: kSpace3,
                  ),
                  itemCount: pageNumbers.length,
                  itemBuilder: (context, groupIndex) {
                    final pageNumber = pageNumbers[groupIndex];
                    final pageItems = grouped[pageNumber]!;
                    final rawTitle = pageItems.first.pageTitle;
                    final headerLabel = rawTitle == 'Page $pageNumber'
                        ? rawTitle
                        : 'Page $pageNumber · $rawTitle';
                    return Padding(
                      padding: EdgeInsets.only(
                        bottom: groupIndex == pageNumbers.length - 1
                            ? 0
                            : kSpace4,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(bottom: kSpace2),
                            child: Text(
                              headerLabel,
                              key: Key('sources-hub-page-header-$pageNumber'),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                height: kReadingUiLineHeight,
                                color: noteColors.textSecondary,
                              ),
                            ),
                          ),
                          for (var i = 0; i < pageItems.length; i++) ...[
                            if (i > 0) const SizedBox(height: kSpace2),
                            _SourceRowTile(
                              item: pageItems[i],
                              noteColors: noteColors,
                              onTap: () => widget.onSelectSource(pageItems[i]),
                              onTapAudioMarker: (marker) =>
                                  widget.onSelectSource(
                                    pageItems[i].withAudioPosition(
                                      marker.positionMs,
                                    ),
                                  ),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _SourceRowTile extends StatelessWidget {
  final SourceItem item;
  final NoteColors noteColors;
  final VoidCallback onTap;
  final ValueChanged<AudioMarker>? onTapAudioMarker;

  const _SourceRowTile({
    required this.item,
    required this.noteColors,
    required this.onTap,
    this.onTapAudioMarker,
  });

  PhosphorIconData get _icon {
    if (item.isScan) return PhosphorIconsLight.scan;
    return switch (item.kind) {
      SourceKind.image => PhosphorIconsLight.image,
      SourceKind.pdf => PhosphorIconsLight.filePdf,
      SourceKind.text => PhosphorIconsLight.textT,
      SourceKind.audio => PhosphorIconsLight.microphone,
    };
  }

  @override
  Widget build(BuildContext context) {
    final subtitleParts = <String>[
      if (item.kind == SourceKind.audio) 'Audio' else 'Page ${item.pageNumber}',
      item.sizeLabel,
      if (item.isScan) 'Scan',
      if (item.hasOcr) 'OCR',
    ];

    return Material(
      color: noteColors.surfaceSunken,
      borderRadius: BorderRadius.circular(kRadiusCard),
      child: InkWell(
        key: Key('source-item-${item.id}'),
        borderRadius: BorderRadius.circular(kRadiusCard),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(kSpace3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(kRadiusCard),
            border: Border.all(color: noteColors.border),
          ),
          child: Row(
            textDirection: TextDirection.ltr,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: PhosphorIcon(
                  _icon,
                  size: 18,
                  color: item.kind == SourceKind.text
                      ? noteColors.textSecondary
                      : noteColors.accent,
                ),
              ),
              const SizedBox(width: kSpace3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        height: kReadingUiLineHeight,
                        color: noteColors.textPrimary,
                      ),
                    ),
                    if (item.snippet != null &&
                        item.snippet!.isNotEmpty &&
                        item.snippet != item.label) ...[
                      const SizedBox(height: kSpace1),
                      Text(
                        item.snippet!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: kReadingUiLineHeight,
                          color: noteColors.textSecondary,
                        ),
                      ),
                    ],
                    const SizedBox(height: kSpace1),
                    Text(
                      subtitleParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        height: kReadingUiLineHeight,
                        color: noteColors.textTertiary,
                      ),
                    ),
                    if (item.kind == SourceKind.audio &&
                        item.audioMarkers.isNotEmpty) ...[
                      const SizedBox(height: kSpace2),
                      Wrap(
                        spacing: kSpace1,
                        runSpacing: kSpace1,
                        children: [
                          for (final marker in item.audioMarkers)
                            InkWell(
                              key: Key(
                                'source-audio-marker-${item.audioRecordingId}-${marker.id}',
                              ),
                              borderRadius: BorderRadius.circular(kRadiusChip),
                              onTap: () => onTapAudioMarker?.call(marker),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 240,
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: kSpace2,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: noteColors.surface,
                                    borderRadius: BorderRadius.circular(
                                      kRadiusChip,
                                    ),
                                    border: Border.all(
                                      color: noteColors.border,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      PhosphorIcon(
                                        PhosphorIconsFill.bookmarkSimple,
                                        size: 11,
                                        color: noteColors.accent,
                                      ),
                                      const SizedBox(width: kSpace1),
                                      Text(
                                        NoteAudioStore.formatTimestamp(
                                          marker.positionMs,
                                        ),
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: noteColors.accent,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: kSpace1),
                                      Flexible(
                                        child: Text(
                                          marker.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: noteColors.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
