import 'dart:math' as math;

import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly/views/agent_panel/agent_panel_source.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Fixed width of the right-hand agent panel.
const double kAgentPanelWidth = 360.0;

const String _kEmptyStateText =
    'Reads your notebook and answers with page sources.';

enum AgentPanelTab { reader, sources }

/// Hosts [child] alongside a collapsible right-hand [AgentPanel].
///
/// The panel sits beside [child] in a [Row] rather than floating over it, so
/// opening or closing the panel resizes [child] instead of covering the page.
class AgentPanelHost extends StatelessWidget {
  final Widget child;
  final bool isOpen;
  final AgentPanelSource source;
  final VoidCallback onCollapse;
  final ValueChanged<AgentAnswer>? onInsert;
  final ValueChanged<AgentAnswer>? onDismiss;
  final ValueChanged<String>? onAsk;
  final ValueChanged<AgentSource>? onSourceTap;
  final VoidCallback? onOpenSettings;
  final Widget? sourcesView;
  final AgentPanelTab initialTab;
  final String title;

  const AgentPanelHost({
    super.key,
    required this.child,
    required this.isOpen,
    required this.source,
    required this.onCollapse,
    this.onInsert,
    this.onDismiss,
    this.onAsk,
    this.onSourceTap,
    this.onOpenSettings,
    this.sourcesView,
    this.initialTab = AgentPanelTab.reader,
    this.title = 'Reader',
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      textDirection: TextDirection.ltr,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: child),
        if (isOpen)
          AgentPanel(
            source: source,
            onCollapse: onCollapse,
            onInsert: onInsert,
            onDismiss: onDismiss,
            onAsk: onAsk,
            onSourceTap: onSourceTap,
            onOpenSettings: onOpenSettings,
            sourcesView: sourcesView,
            initialTab: initialTab,
            title: title,
          ),
      ],
    );
  }
}

/// Right-hand 360 px collapsible agent panel shell.
///
/// Enforces at the widget layer that any [AgentAnswer] without a valid
/// [AgentSource] is never rendered.
class AgentPanel extends StatefulWidget {
  final AgentPanelSource source;
  final VoidCallback onCollapse;
  final ValueChanged<AgentAnswer>? onInsert;
  final ValueChanged<AgentAnswer>? onDismiss;
  final ValueChanged<String>? onAsk;
  final ValueChanged<AgentSource>? onSourceTap;
  final VoidCallback? onOpenSettings;
  final Widget? sourcesView;
  final AgentPanelTab initialTab;
  final String title;

  const AgentPanel({
    super.key,
    required this.source,
    required this.onCollapse,
    this.onInsert,
    this.onDismiss,
    this.onAsk,
    this.onSourceTap,
    this.onOpenSettings,
    this.sourcesView,
    this.initialTab = AgentPanelTab.reader,
    this.title = 'Reader',
  });

  @override
  State<AgentPanel> createState() => _AgentPanelState();
}

class _AgentPanelState extends State<AgentPanel> {
  final Set<String> _dismissedSuggestionIds = <String>{};
  final TextEditingController _queryController = TextEditingController();
  late AgentPanelTab _activeTab;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.sourcesView == null
        ? AgentPanelTab.reader
        : widget.initialTab;
  }

  @override
  void didUpdateWidget(covariant AgentPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sourcesView == null && _activeTab == AgentPanelTab.sources) {
      _activeTab = AgentPanelTab.reader;
    }
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  void _handleDismiss(AgentAnswer answer) {
    setState(() {
      _dismissedSuggestionIds.add(answer.id);
    });
    widget.onDismiss?.call(answer);
  }

  void _submitQuery() {
    widget.onAsk?.call(_queryController.text);
  }

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final panelWidth = math.min(kAgentPanelWidth, viewportWidth);

    return SizedBox(
      width: panelWidth,
      child: DecoratedBox(
        key: const Key('agent-panel-surface'),
        decoration: BoxDecoration(
          color: noteColors.surface,
          border: Border(left: BorderSide(color: noteColors.border)),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: SafeArea(
            left: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(noteColors),
                Divider(height: 1, thickness: 1, color: noteColors.border),
                if (_activeTab == AgentPanelTab.sources &&
                    widget.sourcesView != null)
                  Expanded(child: widget.sourcesView!)
                else ...[
                  if (widget.onAsk != null) _buildQueryBar(noteColors),
                  Expanded(
                    child: ValueListenableBuilder<AgentPanelState>(
                      valueListenable: widget.source.state,
                      builder: (context, panelState, _) =>
                          _buildBody(panelState, noteColors),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(NoteColors noteColors) {
    final hasSourcesTab = widget.sourcesView != null;
    final isRu =
        Localizations.maybeLocaleOf(context)?.languageCode.toLowerCase() ==
        'ru';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        textDirection: TextDirection.ltr,
        children: [
          if (hasSourcesTab)
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: noteColors.surfaceSunken,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: noteColors.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Expanded(
                      child: _PanelTabChip(
                        key: const Key('agent-panel-tab-reader'),
                        label: widget.title,
                        selected: _activeTab == AgentPanelTab.reader,
                        noteColors: noteColors,
                        onTap: () =>
                            setState(() => _activeTab = AgentPanelTab.reader),
                      ),
                    ),
                    Expanded(
                      child: _PanelTabChip(
                        key: const Key('agent-panel-tab-sources'),
                        label: isRu ? 'Источники' : 'Sources',
                        selected: _activeTab == AgentPanelTab.sources,
                        noteColors: noteColors,
                        onTap: () =>
                            setState(() => _activeTab = AgentPanelTab.sources),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            Expanded(
              child: Text(
                widget.title,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  height: 1.3,
                  color: noteColors.textPrimary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          const SizedBox(width: 8),
          if (widget.onOpenSettings != null) ...[
            IconButton(
              key: const Key('agent-panel-llm-settings'),
              onPressed: widget.onOpenSettings,
              tooltip: isRu ? 'Настройки ИИ' : 'AI settings',
              icon: PhosphorIcon(
                PhosphorIconsLight.gear,
                size: 18,
                color: noteColors.textSecondary,
              ),
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              padding: EdgeInsets.zero,
            ),
            const SizedBox(width: 2),
          ],
          IconButton(
            key: const Key('agent-panel-collapse'),
            onPressed: widget.onCollapse,
            tooltip: 'Collapse',
            icon: PhosphorIcon(
              PhosphorIconsLight.caretRight,
              size: 18,
              color: noteColors.textSecondary,
            ),
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
          ),
        ],
      ),
    );
  }

  Widget _buildQueryBar(NoteColors noteColors) {
    final isRu =
        Localizations.maybeLocaleOf(context)?.languageCode.toLowerCase() ==
        'ru';
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: noteColors.border)),
      ),
      child: Row(
        textDirection: TextDirection.ltr,
        children: [
          Expanded(
            child: TextField(
              key: const Key('agent-panel-query-input'),
              controller: _queryController,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _submitQuery(),
              style: TextStyle(fontSize: 13, color: noteColors.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                hintText: isRu
                    ? 'Спросить по конспекту…'
                    : 'Ask about this notebook…',
                hintStyle: TextStyle(
                  fontSize: 13,
                  color: noteColors.textTertiary,
                ),
                filled: true,
                fillColor: noteColors.surfaceSunken,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: noteColors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: noteColors.accent),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            key: const Key('agent-panel-query-submit'),
            onPressed: _submitQuery,
            tooltip: isRu ? 'Найти' : 'Ask',
            constraints: const BoxConstraints.tightFor(width: 34, height: 34),
            padding: EdgeInsets.zero,
            icon: PhosphorIcon(
              PhosphorIconsLight.arrowRight,
              size: 18,
              color: noteColors.accent,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(AgentPanelState panelState, NoteColors noteColors) {
    if (panelState.isLoading) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          panelState.readingStatusLine,
          key: const Key('agent-panel-loading-status'),
          style: TextStyle(
            fontSize: 13,
            height: 1.3,
            color: noteColors.textSecondary,
          ),
        ),
      );
    }

    // Enforce source requirement inside the widget itself:
    // an answer without a valid source is never rendered at all.
    final sourcedAnswers = panelState.answers
        .where((answer) => answer.hasValidSource)
        .toList(growable: false);

    if (sourcedAnswers.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          panelState.emptyMessage ?? _kEmptyStateText,
          key: const Key('agent-panel-empty-state'),
          style: TextStyle(
            fontSize: 14,
            height: 1.55,
            color: noteColors.textSecondary,
          ),
        ),
      );
    }

    return ListView.separated(
      key: const Key('agent-panel-answers-list'),
      padding: const EdgeInsets.all(16),
      itemCount: sourcedAnswers.length,
      separatorBuilder: (_, _) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Divider(height: 1, thickness: 1, color: noteColors.border),
      ),
      itemBuilder: (context, index) {
        final answer = sourcedAnswers[index];
        final showSuggestion =
            answer.hasSuggestion &&
            !_dismissedSuggestionIds.contains(answer.id);
        return _AgentAnswerTile(
          answer: answer,
          noteColors: noteColors,
          showSuggestion: showSuggestion,
          onSourceTap: widget.onSourceTap,
          onInsert: widget.onInsert == null
              ? null
              : () => widget.onInsert!(answer),
          onDismiss: () => _handleDismiss(answer),
        );
      },
    );
  }
}

class _PanelTabChip extends StatelessWidget {
  final String label;
  final bool selected;
  final NoteColors noteColors;
  final VoidCallback onTap;

  const _PanelTabChip({
    super.key,
    required this.label,
    required this.selected,
    required this.noteColors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? noteColors.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: selected ? Border.all(color: noteColors.border) : null,
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? noteColors.textPrimary : noteColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _AgentAnswerTile extends StatelessWidget {
  final AgentAnswer answer;
  final NoteColors noteColors;
  final bool showSuggestion;
  final ValueChanged<AgentSource>? onSourceTap;
  final VoidCallback? onInsert;
  final VoidCallback onDismiss;

  const _AgentAnswerTile({
    required this.answer,
    required this.noteColors,
    required this.showSuggestion,
    this.onSourceTap,
    required this.onInsert,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final source = answer.source;
    // Defensive widget-level guard: never render without a valid source.
    if (source == null || !source.isValid) {
      return const SizedBox.shrink();
    }

    final citationText = Text(
      source.formatted,
      style: TextStyle(
        fontSize: 12,
        height: 1.3,
        color: noteColors.accent,
        decoration: onSourceTap != null ? TextDecoration.underline : null,
        decorationColor: noteColors.accent,
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          answer.text,
          style: TextStyle(
            fontSize: 14,
            height: 1.55,
            color: noteColors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        if (onSourceTap != null)
          InkWell(
            key: Key('agent-source-link-${answer.id}'),
            onTap: () => onSourceTap!(source),
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: citationText,
            ),
          )
        else
          citationText,
        if (showSuggestion) ...[
          const SizedBox(height: 12),
          _SuggestionCard(
            suggestion: answer.suggestion!.trim(),
            noteColors: noteColors,
            onInsert: onInsert,
            onDismiss: onDismiss,
          ),
        ],
      ],
    );
  }
}

class _SuggestionCard extends StatelessWidget {
  final String suggestion;
  final NoteColors noteColors;
  final VoidCallback? onInsert;
  final VoidCallback onDismiss;

  const _SuggestionCard({
    required this.suggestion,
    required this.noteColors,
    required this.onInsert,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('agent-panel-suggestion-card'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: noteColors.surfaceSunken,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: noteColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            suggestion,
            style: TextStyle(
              fontSize: 13,
              height: 1.55,
              color: noteColors.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            textDirection: TextDirection.ltr,
            children: [
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: noteColors.accent,
                  foregroundColor: noteColors.surface,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  elevation: 0,
                ),
                onPressed: onInsert ?? () {},
                child: const Text('Insert', style: TextStyle(fontSize: 13)),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: noteColors.textSecondary,
                  side: BorderSide(color: noteColors.border),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: onDismiss,
                child: const Text('Dismiss', style: TextStyle(fontSize: 13)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
