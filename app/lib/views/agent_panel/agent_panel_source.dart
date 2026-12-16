import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

/// Citation pointing to a page and short quote from the notebook.
@immutable
class AgentSource {
  final int pageNumber;
  final String quote;
  final String? pageName;
  final String? elementId;
  final String? areaName;
  final Rect? bounds;

  const AgentSource({
    required this.pageNumber,
    required this.quote,
    this.pageName,
    this.elementId,
    this.areaName,
    this.bounds,
  });

  bool get isValid => pageNumber > 0 && quote.trim().isNotEmpty;

  String get formatted => 'page $pageNumber · "${quote.trim()}"';

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AgentSource &&
        other.pageNumber == pageNumber &&
        other.quote == quote &&
        other.pageName == pageName &&
        other.elementId == elementId &&
        other.areaName == areaName &&
        other.bounds == bounds;
  }

  @override
  int get hashCode =>
      Object.hash(pageNumber, quote, pageName, elementId, areaName, bounds);
}

/// A single answer produced by an [AgentPanelSource].
///
/// [source] is intentionally nullable so that the panel widget itself can
/// enforce the invariant that sourceless answers are never rendered.
@immutable
class AgentAnswer {
  final String id;
  final String text;
  final AgentSource? source;
  final String? suggestion;

  const AgentAnswer({
    required this.id,
    required this.text,
    this.source,
    this.suggestion,
  });

  bool get hasValidSource => source != null && source!.isValid;

  bool get hasSuggestion => suggestion != null && suggestion!.trim().isNotEmpty;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AgentAnswer &&
        other.id == id &&
        other.text == text &&
        other.source == source &&
        other.suggestion == suggestion;
  }

  @override
  int get hashCode => Object.hash(id, text, source, suggestion);
}

/// Snapshot of data rendered by the agent panel.
@immutable
class AgentPanelState {
  final bool isLoading;
  final int readingPageCount;
  final List<AgentAnswer> answers;
  final String? emptyMessage;

  const AgentPanelState({
    this.isLoading = false,
    this.readingPageCount = 0,
    this.answers = const [],
    this.emptyMessage,
  });

  const AgentPanelState.empty({this.emptyMessage})
    : isLoading = false,
      readingPageCount = 0,
      answers = const [];

  const AgentPanelState.loading({required int pageCount})
    : isLoading = true,
      readingPageCount = pageCount,
      answers = const [],
      emptyMessage = null;

  const AgentPanelState.ready(this.answers)
    : isLoading = false,
      readingPageCount = 0,
      emptyMessage = null;

  String get readingStatusLine =>
      'reading $readingPageCount ${readingPageCount == 1 ? 'page' : 'pages'}';
}

/// Abstract data source for the right-hand agent panel.
abstract class AgentPanelSource {
  ValueListenable<AgentPanelState> get state;

  void dispose() {}
}

/// Local stub implementation returning three fixed sourced answers.
///
/// Performs no network requests and requires no API key or model.
class StubAgentPanelSource extends AgentPanelSource {
  static const List<AgentAnswer> defaultAnswers = [
    AgentAnswer(
      id: 'stub-1',
      text:
          'Reaction rate doubles roughly every 10 °C in this range because '
          'more collisions exceed the activation energy.',
      source: AgentSource(
        pageNumber: 12,
        quote: 'At 30 °C the measured rate constant reached 2.1× the 20 °C baseline.',
      ),
    ),
    AgentAnswer(
      id: 'stub-2',
      text:
          'You defined the benzene ring resonance energy on page 4 but left '
          'the comparison blank on the current page.',
      source: AgentSource(
        pageNumber: 4,
        quote:
            'Benzene stabilization energy is ~150 kJ/mol relative to '
            'cyclohexatriene.',
      ),
      suggestion:
          'Benzene resonance stabilization (~150 kJ/mol) explains why '
          'electrophilic substitution is favoured over addition.',
    ),
    AgentAnswer(
      id: 'stub-3',
      text:
          'Both lab sections used the same 0.1 M buffer; only the titration '
          'endpoint indicator differed.',
      source: AgentSource(
        pageNumber: 9,
        quote: 'Prepared 0.1 M phosphate buffer, pH 7.2, shared across runs A and B.',
      ),
    ),
  ];

  final ValueNotifier<AgentPanelState> _state;

  StubAgentPanelSource({AgentPanelState? initialState})
    : _state = ValueNotifier<AgentPanelState>(
        initialState ?? const AgentPanelState.ready(defaultAnswers),
      );

  @override
  ValueListenable<AgentPanelState> get state => _state;

  void updateState(AgentPanelState next) {
    _state.value = next;
  }

  @override
  void dispose() {
    _state.dispose();
  }
}
