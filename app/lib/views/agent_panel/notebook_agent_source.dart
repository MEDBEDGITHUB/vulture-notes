import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:butterfly/models/paper_settings.dart';
import 'package:butterfly/services/audio_service.dart';
import 'package:butterfly/views/agent_panel/agent_panel_source.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter/foundation.dart';

/// A single indexed text passage extracted from the open notebook.
@immutable
class NotebookPassage {
  final int pageNumber;
  final String pageName;
  final String? areaName;
  final String? elementId;
  final Rect? bounds;
  final String text;
  final String sourceLabel;

  const NotebookPassage({
    required this.pageNumber,
    required this.pageName,
    this.areaName,
    this.elementId,
    this.bounds,
    required this.text,
    required this.sourceLabel,
  });
}

/// Optional pluggable backend for future API / local Ollama reasoning while
/// keeping every answer strictly tied to notebook [AgentSource] citations.
abstract class AgentLlmBackend {
  Future<List<AgentAnswer>> answer({
    required String query,
    required List<NotebookPassage> passages,
    required int totalPages,
  });
}

/// Snapshot of indexed notebook content.
@immutable
class NotebookIndex {
  final int totalPages;
  final List<NotebookPassage> passages;

  const NotebookIndex({required this.totalPages, required this.passages});
}

/// Extracts searchable text passages from [document] across all pages (and
/// paged A4 areas when Paged Mode is active), reading `TextElement`,
/// `MarkdownElement`, `extra['ocr']` on imported images/PDFs, and page titles.
NotebookIndex indexNotebookDocument(
  NoteData document, {
  DocumentPage? activePage,
  String? activePageName,
}) {
  final passages = <NotebookPassage>[];
  final pageNames = document.getPages(true);
  var totalPages = 0;

  if (pageNames.isEmpty && activePage != null) {
    totalPages = _indexPage(
      page: activePage,
      pageName: activePageName ?? '',
      basePageOffset: 0,
      out: passages,
    );
    _indexAudioRecordings(
      document: document,
      firstPageName: activePageName ?? '',
      out: passages,
    );
    return NotebookIndex(
      totalPages: math.max(1, totalPages),
      passages: List<NotebookPassage>.unmodifiable(passages),
    );
  }

  for (final name in pageNames) {
    final page = (activePage != null && name == activePageName)
        ? activePage
        : document.getPage(name);
    if (page == null) {
      totalPages += 1;
      continue;
    }
    totalPages += _indexPage(
      page: page,
      pageName: name,
      basePageOffset: totalPages,
      out: passages,
    );
  }

  _indexAudioRecordings(
    document: document,
    firstPageName: pageNames.isNotEmpty
        ? pageNames.first
        : (activePageName ?? ''),
    out: passages,
  );

  return NotebookIndex(
    totalPages: math.max(1, totalPages),
    passages: List<NotebookPassage>.unmodifiable(passages),
  );
}

void _indexAudioRecordings({
  required NoteData document,
  required String firstPageName,
  required List<NotebookPassage> out,
}) {
  final recordings = NoteAudioStore.readRecordings(document);
  if (recordings.isEmpty) return;

  for (final rec in recordings) {
    var addedAny = false;
    for (final segment in rec.transcript) {
      final cleanText = _normalizeWhitespace(segment.text);
      if (cleanText.isEmpty) continue;
      final ts = NoteAudioStore.formatTimestamp(segment.startMs);
      out.add(
        NotebookPassage(
          pageNumber: 1,
          pageName: firstPageName,
          elementId: 'audio:${rec.id}@${segment.startMs}',
          text: '[$ts] ${rec.title}: $cleanText',
          sourceLabel: 'Audio $ts',
        ),
      );
      addedAny = true;
    }
    for (final marker in rec.markers) {
      final cleanLabel = _normalizeWhitespace(marker.label);
      if (cleanLabel.isEmpty) continue;
      final ts = NoteAudioStore.formatTimestamp(marker.positionMs);
      out.add(
        NotebookPassage(
          pageNumber: 1,
          pageName: firstPageName,
          elementId: 'audio:${rec.id}@${marker.positionMs}',
          text: '[$ts] ${rec.title} — $cleanLabel',
          sourceLabel: 'Audio marker $ts',
        ),
      );
      addedAny = true;
    }
    if (!addedAny) {
      final dur = NoteAudioStore.formatTimestamp(rec.durationMs);
      out.add(
        NotebookPassage(
          pageNumber: 1,
          pageName: firstPageName,
          elementId: 'audio:${rec.id}@0',
          text: '${rec.title} ($dur)',
          sourceLabel: 'Audio',
        ),
      );
    }
  }
}

int _indexPage({
  required DocumentPage page,
  required String pageName,
  required int basePageOffset,
  required List<NotebookPassage> out,
}) {
  final isPaged = PaperSettings.isPagedMode(page);
  final pagedAreas = isPaged
      ? PaperSettings.pagedAreasOf(page)
      : const <Area>[];
  final pageCountForThisSheet = pagedAreas.isNotEmpty ? pagedAreas.length : 1;

  int resolvePageNumber(Rect? bounds) {
    if (pagedAreas.isEmpty || bounds == null) return basePageOffset + 1;
    final centerY = bounds.center.dy;
    final centerX = bounds.center.dx;
    for (var i = 0; i < pagedAreas.length; i++) {
      final a = pagedAreas[i];
      if (centerX >= a.position.x &&
          centerX <= a.position.x + a.width &&
          centerY >= a.position.y &&
          centerY <= a.position.y + a.height) {
        return basePageOffset + i + 1;
      }
    }
    var bestIndex = 0;
    var bestDist = double.infinity;
    for (var i = 0; i < pagedAreas.length; i++) {
      final a = pagedAreas[i];
      final areaCenterY = a.position.y + a.height / 2;
      final dist = (centerY - areaCenterY).abs();
      if (dist < bestDist) {
        bestDist = dist;
        bestIndex = i;
      }
    }
    return basePageOffset + bestIndex + 1;
  }

  String? resolveAreaName(int resolvedPageNum) {
    if (pagedAreas.isEmpty) return null;
    final idx = resolvedPageNum - basePageOffset - 1;
    if (idx < 0 || idx >= pagedAreas.length) return null;
    return pagedAreas[idx].name;
  }

  for (final layer in page.layers) {
    for (final element in layer.content) {
      final bounds = _boundsOfElement(element);
      final pageNum = resolvePageNumber(bounds);
      final areaName = resolveAreaName(pageNum);

      final text = _extractTextFromElement(element);
      if (text != null && text.trim().isNotEmpty) {
        out.add(
          NotebookPassage(
            pageNumber: pageNum,
            pageName: pageName,
            areaName: areaName,
            elementId: element.id,
            bounds: bounds,
            text: _normalizeWhitespace(text),
            sourceLabel: _sourceLabelForElement(element),
          ),
        );
      }

      final ocr = _extractOcr(element.extra);
      if (ocr != null && ocr.trim().isNotEmpty) {
        out.add(
          NotebookPassage(
            pageNumber: pageNum,
            pageName: pageName,
            areaName: areaName,
            elementId: element.id,
            bounds: bounds,
            text: _normalizeWhitespace(ocr),
            sourceLabel: 'OCR',
          ),
        );
      }
    }
  }

  return pageCountForThisSheet;
}

String? _extractTextFromElement(PadElement element) {
  if (element is TextElement) {
    return element.area.paragraph.text;
  }
  if (element is MarkdownElement) {
    return element.text;
  }
  return null;
}

String? _extractOcr(Map<String, dynamic> extra) {
  final raw = extra['ocr'];
  if (raw is String && raw.trim().isNotEmpty) return raw;
  return null;
}

String _sourceLabelForElement(PadElement element) {
  if (element is TextElement) return 'Text';
  if (element is MarkdownElement) return 'Markdown';
  if (element is ImageElement) return 'Image';
  if (element is PdfElement) return 'PDF';
  return 'Note';
}

Rect? _boundsOfElement(PadElement element) {
  if (element is TextElement || element is MarkdownElement) {
    final labelEl = element as LabelElement;
    final constraintSize = labelEl.constraint.size;
    final w = constraintSize > 0 ? constraintSize.clamp(120.0, 600.0) : 240.0;
    return Rect.fromLTWH(labelEl.position.x, labelEl.position.y, w, 48.0);
  }
  if (element is ImageElement) {
    return Rect.fromLTWH(
      element.position.x,
      element.position.y,
      element.width,
      element.height,
    );
  }
  if (element is PdfElement) {
    return Rect.fromLTWH(
      element.position.x,
      element.position.y,
      element.width,
      element.height,
    );
  }
  return null;
}

String _normalizeWhitespace(String raw) =>
    raw.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Live offline notebook reader backing the right-hand [AgentPanel].
///
/// Reads text blocks, markdown blocks, page titles, and `extra['ocr']` from
/// the open notebook, returning strictly cited [AgentAnswer]s with zero
/// external dependencies. Supports an optional [AgentLlmBackend] hook.
class NotebookAgentSource extends AgentPanelSource {
  final NoteData? Function() documentProvider;
  final DocumentPage? Function()? activePageProvider;
  final String? Function()? activePageNameProvider;
  final AgentLlmBackend? llmBackend;
  final ValueNotifier<AgentPanelState> _state;
  String _lastQuery = '';
  bool _disposed = false;

  NotebookAgentSource({
    required this.documentProvider,
    this.activePageProvider,
    this.activePageNameProvider,
    this.llmBackend,
    AgentPanelState? initialState,
  }) : _state = ValueNotifier<AgentPanelState>(
         initialState ?? const AgentPanelState.empty(),
       );

  @override
  ValueListenable<AgentPanelState> get state => _state;

  String get lastQuery => _lastQuery;

  /// Queries the open notebook offline (or via [llmBackend] if configured).
  ///
  /// Transitions through `AgentPanelState.loading(pageCount: N)` (`reading N
  /// pages`) before emitting strictly sourced [AgentAnswer]s.
  Future<void> ask(String query) async {
    if (_disposed) return;
    final trimmed = query.trim();
    _lastQuery = trimmed;
    final doc = documentProvider();
    if (doc == null) {
      _state.value = const AgentPanelState.empty();
      return;
    }

    final index = indexNotebookDocument(
      doc,
      activePage: activePageProvider?.call(),
      activePageName: activePageNameProvider?.call(),
    );

    _state.value = AgentPanelState.loading(pageCount: index.totalPages);
    // Allow at least one frame to render the calm `reading N pages` status.
    await Future<void>.delayed(Duration.zero);
    if (_disposed) return;

    if (trimmed.isEmpty) {
      if (index.passages.isEmpty) {
        _state.value = const AgentPanelState.empty();
        return;
      }
      final overview = _buildOverviewAnswers(index.passages);
      _state.value = AgentPanelState.ready(overview);
      return;
    }

    if (llmBackend != null) {
      try {
        final backendAnswers = await llmBackend!.answer(
          query: trimmed,
          passages: index.passages,
          totalPages: index.totalPages,
        );
        if (_disposed) return;
        final valid = backendAnswers
            .where((a) => a.hasValidSource)
            .toList(growable: false);
        if (valid.isNotEmpty) {
          _state.value = AgentPanelState.ready(valid);
          return;
        }
      } catch (_) {
        // Fall back to deterministic offline search if backend fails.
      }
    }

    final matches = _searchPassages(trimmed, index.passages);
    if (_disposed) return;
    if (matches.isEmpty) {
      _state.value = AgentPanelState.empty(
        emptyMessage:
            'No matches across ${index.totalPages} '
            '${index.totalPages == 1 ? 'page' : 'pages'} for "$trimmed".',
      );
      return;
    }
    _state.value = AgentPanelState.ready(matches);
  }

  /// Resets the panel back to its calm initial empty state.
  void clear() {
    if (_disposed) return;
    _lastQuery = '';
    _state.value = const AgentPanelState.empty();
  }

  List<AgentAnswer> _buildOverviewAnswers(List<NotebookPassage> passages) {
    final picked = passages.take(4).toList();
    return [
      for (var i = 0; i < picked.length; i++)
        _passageToAnswer(
          id: 'overview-$i-${picked[i].elementId ?? picked[i].pageNumber}',
          passage: picked[i],
          headline:
              '${picked[i].sourceLabel} note on page ${picked[i].pageNumber}: '
              '${_truncate(picked[i].text, 140)}',
        ),
    ];
  }

  List<AgentAnswer> _searchPassages(
    String query,
    List<NotebookPassage> passages,
  ) {
    final normalizedQuery = query.toLowerCase();
    final tokens = normalizedQuery
        .split(RegExp(r'[\s,.;:!?()\[\]{}"\x27/\\]+'))
        .where((t) => t.length >= 2)
        .toSet()
        .toList();
    if (tokens.isEmpty) {
      tokens.add(normalizedQuery);
    }

    final scored = <({NotebookPassage passage, double score})>[];
    for (final passage in passages) {
      final hay = passage.text.toLowerCase();
      var score = 0.0;
      if (hay.contains(normalizedQuery)) {
        score += 5.0;
      }
      var matchedTokens = 0;
      for (final token in tokens) {
        if (hay.contains(token)) {
          matchedTokens++;
          score += 2.0 + math.min(2.0, token.length / 6.0);
        }
      }
      if (score > 0 && matchedTokens > 0) {
        scored.add((passage: passage, score: score));
      }
    }

    scored.sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      if (cmp != 0) return cmp;
      return a.passage.pageNumber.compareTo(b.passage.pageNumber);
    });

    final top = scored.take(6).toList();
    return [
      for (var i = 0; i < top.length; i++)
        _passageToAnswer(
          id: 'match-$i-${top[i].passage.elementId ?? top[i].passage.pageNumber}',
          passage: top[i].passage,
          headline: _buildMatchSummary(query, top[i].passage),
        ),
    ];
  }

  AgentAnswer _passageToAnswer({
    required String id,
    required NotebookPassage passage,
    required String headline,
  }) {
    final quote = _truncate(passage.text, 120);
    return AgentAnswer(
      id: id,
      text: headline,
      source: AgentSource(
        pageNumber: passage.pageNumber,
        quote: quote,
        pageName: passage.pageName,
        elementId: passage.elementId,
        areaName: passage.areaName,
        bounds: passage.bounds,
      ),
      suggestion: _truncate(passage.text, 180),
    );
  }

  String _buildMatchSummary(String query, NotebookPassage passage) {
    final excerpt = _truncate(passage.text, 160);
    return 'Found on page ${passage.pageNumber} (${passage.sourceLabel}): '
        '$excerpt';
  }

  String _truncate(String text, int maxChars) {
    final clean = _normalizeWhitespace(text);
    if (clean.length <= maxChars) return clean;
    return '${clean.substring(0, maxChars - 1).trimRight()}…';
  }

  @override
  void dispose() {
    _disposed = true;
    _state.dispose();
  }
}
