import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/helpers/color.dart';
import 'package:butterfly/models/paper_settings.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Tracks pages with an in-flight initial paged `AreasCreated` event per
/// [DocumentBloc] so rapid slider/swatch updates never dispatch duplicate
/// `Page 1` creations before the first sequential event completes.
final Expando<Set<String>> _pendingInitialPagedAreaPages = Expando<Set<String>>(
  'pendingInitialPagedAreaPages',
);

/// Applies [settings] live to the currently loaded page in [bloc]:
/// - Replaces (or prepends) the primary [TextureBackground] with
///   `settings.toBackground()`, preserving any other backgrounds (e.g. PDF/image).
/// - Ensures at least one initial A4 [Area] exists when switching to
///   [CanvasLayoutMode.paged].
void applyPaperSettingsToDocumentBloc(
  DocumentBloc bloc,
  PaperSettings settings,
) {
  final state = bloc.state;
  if (state is! DocumentLoadSuccess) return;

  final existingBackgrounds = state.page.backgrounds;
  final nextBg = settings.toBackground();
  final nextBackgrounds = List<Background>.of(existingBackgrounds);
  final textureIndex = nextBackgrounds.indexWhere(
    (bg) => bg is TextureBackground,
  );
  if (textureIndex >= 0) {
    nextBackgrounds[textureIndex] = nextBg;
  } else {
    nextBackgrounds.insert(0, nextBg);
  }

  bloc.add(
    DocumentBackgroundsChanged(nextBackgrounds, pageName: state.pageName),
  );

  final pendingPages = _pendingInitialPagedAreaPages[bloc] ??= <String>{};
  if (state.page.areas.isNotEmpty) {
    pendingPages.remove(state.pageName);
    return;
  }

  if (settings.layoutMode == CanvasLayoutMode.paged &&
      pendingPages.add(state.pageName)) {
    final initialAreas = PaperSettings.ensureInitialPagedAreas(
      state.page.areas,
    );
    bloc.add(
      AreasCreated([
        for (final area in initialAreas)
          AreaPreset(page: state.pageName, area: area),
      ]),
    );
  }
}

/// Opens the in-editor Paper & Grid Settings modal sheet and streams live
/// [PaperSettings] updates via [onChanged].
Future<void> showPaperSettingsSheet(
  BuildContext context, {
  required PaperSettings initial,
  required ValueChanged<PaperSettings> onChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) =>
        _PaperSettingsSheet(initial: initial, onChanged: onChanged),
  );
}

class _PaperSettingsSheet extends StatefulWidget {
  final PaperSettings initial;
  final ValueChanged<PaperSettings> onChanged;

  const _PaperSettingsSheet({required this.initial, required this.onChanged});

  @override
  State<_PaperSettingsSheet> createState() => _PaperSettingsSheetState();
}

class _PaperSettingsSheetState extends State<_PaperSettingsSheet> {
  late PaperSettings _current = widget.initial;

  void _update(PaperSettings next) {
    setState(() => _current = next);
    widget.onChanged(next);
  }

  bool _isRussian(BuildContext context) =>
      Localizations.maybeLocaleOf(context)?.languageCode == 'ru';

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final isRu = _isRussian(context);

    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Container(
          key: const Key('paper-settings-sheet'),
          margin: const EdgeInsets.fromLTRB(kSpace3, 0, kSpace3, kSpace3),
          decoration: BoxDecoration(
            color: noteColors.surface,
            borderRadius: BorderRadius.circular(kRadiusPanel),
            border: Border.all(color: noteColors.border),
            boxShadow: notewisePillShadow(noteColors),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(kSpace4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    PhosphorIcon(
                      PhosphorIconsLight.slidersHorizontal,
                      size: 18,
                      color: noteColors.accent,
                    ),
                    const SizedBox(width: kSpace2),
                    Expanded(
                      child: Text(
                        isRu ? 'Настройки бумаги' : 'Paper Settings',
                        style: TextTheme.of(context).titleMedium?.copyWith(
                          color: noteColors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const Key('paper-settings-close'),
                      icon: PhosphorIcon(
                        PhosphorIconsLight.x,
                        size: 18,
                        color: noteColors.textSecondary,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: kSpace3),
                PaperSettingsControls(value: _current, onChanged: _update),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Reusable Notewise paper & grid settings control panel used in both
/// `NewNoteDialog` and the in-editor `Настройки бумаги` sheet.
class PaperSettingsControls extends StatelessWidget {
  final PaperSettings value;
  final ValueChanged<PaperSettings> onChanged;
  final Map<PaperPattern, Key>? patternItemKeys;
  final bool showPreview;

  const PaperSettingsControls({
    super.key,
    required this.value,
    required this.onChanged,
    this.patternItemKeys,
    this.showPreview = true,
  });

  bool _isRussian(BuildContext context) =>
      Localizations.maybeLocaleOf(context)?.languageCode == 'ru';

  Future<void> _pickCustomColor(
    BuildContext context, {
    required Color current,
    required ValueChanged<Color> onPicked,
  }) async {
    final response = await showDialog<ColorPickerResponse>(
      context: context,
      builder: (ctx) => ColorPicker(value: srgbFromColor(current)),
    );
    final next = response?.toSRGB().toColor();
    if (next != null) {
      onPicked(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final isRu = _isRussian(context);
    final showGridControls = value.pattern != PaperPattern.blank;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showPreview) ...[
          _PaperLivePreview(settings: value),
          const SizedBox(height: kSpace3),
        ],
        _SectionLabel(label: isRu ? 'Режим листа' : 'Layout mode'),
        const SizedBox(height: kSpace2),
        _LayoutModeToggle(
          mode: value.layoutMode,
          isRu: isRu,
          onChanged: (mode) => onChanged(value.copyWith(layoutMode: mode)),
        ),
        const SizedBox(height: kSpace3),
        _SectionLabel(label: isRu ? 'Разлиновка' : 'Pattern'),
        const SizedBox(height: kSpace2),
        _PatternSelectorRow(
          selected: value.pattern,
          isRu: isRu,
          itemKeys: patternItemKeys,
          onChanged: (pattern) => onChanged(value.copyWith(pattern: pattern)),
        ),
        if (showGridControls) ...[
          const SizedBox(height: kSpace3),
          Container(
            key: const Key('paper-cell-size-section'),
            padding: const EdgeInsets.all(kSpace3),
            decoration: BoxDecoration(
              color: noteColors.surfaceSunken,
              borderRadius: BorderRadius.circular(kRadiusCard),
              border: Border.all(color: noteColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _SectionLabel(
                        label: isRu ? 'Размер клетки' : 'Cell size',
                      ),
                    ),
                    Text(
                      '${value.cellSize.round()} px',
                      key: const Key('paper-cell-size-value'),
                      style: TextTheme.of(context).labelMedium?.copyWith(
                        color: noteColors.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: kSpace2),
                Row(
                  children: [
                    Expanded(
                      child: _SizePresetChip(
                        key: const Key('paper-cell-size-s'),
                        label: 'S (${kCellSizeSmall.round()})',
                        selected: (value.cellSize - kCellSizeSmall).abs() < 0.5,
                        onTap: () =>
                            onChanged(value.copyWith(cellSize: kCellSizeSmall)),
                      ),
                    ),
                    const SizedBox(width: kSpace2),
                    Expanded(
                      child: _SizePresetChip(
                        key: const Key('paper-cell-size-m'),
                        label: 'M (${kCellSizeMedium.round()})',
                        selected:
                            (value.cellSize - kCellSizeMedium).abs() < 0.5,
                        onTap: () => onChanged(
                          value.copyWith(cellSize: kCellSizeMedium),
                        ),
                      ),
                    ),
                    const SizedBox(width: kSpace2),
                    Expanded(
                      child: _SizePresetChip(
                        key: const Key('paper-cell-size-l'),
                        label: 'L (${kCellSizeLarge.round()})',
                        selected: (value.cellSize - kCellSizeLarge).abs() < 0.5,
                        onTap: () =>
                            onChanged(value.copyWith(cellSize: kCellSizeLarge)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: kSpace1),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: noteColors.accent,
                    inactiveTrackColor: noteColors.border,
                    thumbColor: noteColors.accent,
                    overlayColor: noteColors.accentSoft,
                    trackHeight: 3,
                  ),
                  child: Slider(
                    key: const Key('paper-cell-size-slider'),
                    value: value.cellSize.clamp(kCellSizeMin, kCellSizeMax),
                    min: kCellSizeMin,
                    max: kCellSizeMax,
                    divisions: (kCellSizeMax - kCellSizeMin).round(),
                    onChanged: (v) =>
                        onChanged(value.copyWith(cellSize: v.roundToDouble())),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: kSpace3),
        _SectionLabel(label: isRu ? 'Цвет бумаги' : 'Paper color'),
        const SizedBox(height: kSpace2),
        _ColorSwatchRow(
          presets: kPaperColorPresets,
          selected: value.paperColor,
          isRu: isRu,
          presetKeyPrefix: 'paper-color-preset',
          customButtonKey: const Key('paper-color-custom'),
          onSelect: (color) => onChanged(value.copyWith(paperColor: color)),
          onPickCustom: () => _pickCustomColor(
            context,
            current: value.paperColor,
            onPicked: (color) => onChanged(value.copyWith(paperColor: color)),
          ),
        ),
        if (showGridControls) ...[
          const SizedBox(height: kSpace3),
          Column(
            key: const Key('paper-grid-color-section'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SectionLabel(label: isRu ? 'Цвет сетки' : 'Grid color'),
              const SizedBox(height: kSpace2),
              _ColorSwatchRow(
                presets: kGridColorPresets,
                selected: value.gridColor,
                isRu: isRu,
                presetKeyPrefix: 'grid-color-preset',
                customButtonKey: const Key('grid-color-custom'),
                onSelect: (color) =>
                    onChanged(value.copyWith(gridColor: color)),
                onPickCustom: () => _pickCustomColor(
                  context,
                  current: value.gridColor,
                  onPicked: (color) =>
                      onChanged(value.copyWith(gridColor: color)),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String label;

  const _SectionLabel({required this.label});

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    return Text(
      label,
      style: TextTheme.of(context).labelMedium?.copyWith(
        color: noteColors.textSecondary,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

class _PaperLivePreview extends StatelessWidget {
  final PaperSettings settings;

  const _PaperLivePreview({required this.settings});

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final isPaged = settings.layoutMode == CanvasLayoutMode.paged;

    return Container(
      key: const Key('paper-settings-preview'),
      height: 112,
      padding: const EdgeInsets.all(kSpace2),
      decoration: BoxDecoration(
        color: noteColors.canvasBg,
        borderRadius: BorderRadius.circular(kRadiusCard),
        border: Border.all(color: noteColors.border),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          children: [
            Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: isPaged ? 76 : constraints.maxWidth,
                height: constraints.maxHeight,
                decoration: BoxDecoration(
                  color: settings.paperColor,
                  borderRadius: BorderRadius.circular(
                    isPaged ? 6 : kRadiusCard,
                  ),
                  border: Border.all(color: noteColors.border),
                  boxShadow: isPaged ? notePageShadow(noteColors) : null,
                ),
                clipBehavior: Clip.antiAlias,
                child: CustomPaint(
                  painter: _MiniPaperPreviewPainter(settings: settings),
                ),
              ),
            ),
            Positioned(
              right: kSpace1,
              bottom: kSpace1,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: noteColors.surface.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(kRadiusChip),
                  border: Border.all(color: noteColors.border),
                ),
                child: Text(
                  isPaged ? 'A4' : '∞',
                  style: TextTheme.of(context).labelSmall?.copyWith(
                    color: noteColors.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniPaperPreviewPainter extends CustomPainter {
  final PaperSettings settings;

  const _MiniPaperPreviewPainter({required this.settings});

  @override
  void paint(Canvas canvas, Size size) {
    if (settings.pattern == PaperPattern.blank) return;

    // Scale canvas cell size (16..80) proportionally into mini preview (6..26).
    final step = (settings.cellSize * 0.32).clamp(6.0, 26.0);
    final paint = Paint()
      ..color = settings.gridColor
      ..strokeWidth = 0.85;

    switch (settings.pattern) {
      case PaperPattern.blank:
        return;
      case PaperPattern.dots:
        final radius = (step * 0.08).clamp(0.9, 2.0);
        paint.style = PaintingStyle.fill;
        for (var x = step; x < size.width - 2; x += step) {
          for (var y = step; y < size.height - 2; y += step) {
            canvas.drawCircle(Offset(x, y), radius, paint);
          }
        }
      case PaperPattern.grid:
        for (var x = step; x < size.width; x += step) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
        }
        for (var y = step; y < size.height; y += step) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
        }
      case PaperPattern.ruled:
        for (var y = step; y < size.height; y += step) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
        }
    }
  }

  @override
  bool shouldRepaint(covariant _MiniPaperPreviewPainter oldDelegate) =>
      oldDelegate.settings != settings;
}

class _LayoutModeToggle extends StatelessWidget {
  final CanvasLayoutMode mode;
  final bool isRu;
  final ValueChanged<CanvasLayoutMode> onChanged;

  const _LayoutModeToggle({
    required this.mode,
    required this.isRu,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: noteColors.surfaceSunken,
        borderRadius: BorderRadius.circular(kRadiusCard),
        border: Border.all(color: noteColors.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: _SegmentButton(
              key: const Key('paper-mode-paged'),
              icon: PhosphorIconsLight.fileText,
              label: isRu ? 'Страничный (A4)' : 'Paged (A4)',
              selected: mode == CanvasLayoutMode.paged,
              onTap: () => onChanged(CanvasLayoutMode.paged),
            ),
          ),
          const SizedBox(width: 3),
          Expanded(
            child: _SegmentButton(
              key: const Key('paper-mode-infinite'),
              icon: PhosphorIconsLight.infinity,
              label: isRu ? 'Бесконечный' : 'Infinite',
              selected: mode == CanvasLayoutMode.infinite,
              onTap: () => onChanged(CanvasLayoutMode.infinite),
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  final PhosphorIconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SegmentButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    return Material(
      color: selected ? noteColors.surface : Colors.transparent,
      borderRadius: BorderRadius.circular(kRadiusCard - 2),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        highlightColor: noteColors.accentSoft,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: kSpace2,
            vertical: kSpace2,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(kRadiusCard - 2),
            border: selected
                ? Border.all(color: noteColors.accent.withValues(alpha: 0.45))
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              PhosphorIcon(
                icon,
                size: 16,
                color: selected ? noteColors.accent : noteColors.textSecondary,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextTheme.of(context).labelMedium?.copyWith(
                    color: selected
                        ? noteColors.textPrimary
                        : noteColors.textSecondary,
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

class _PatternSelectorRow extends StatelessWidget {
  final PaperPattern selected;
  final bool isRu;
  final Map<PaperPattern, Key>? itemKeys;
  final ValueChanged<PaperPattern> onChanged;

  const _PatternSelectorRow({
    required this.selected,
    required this.isRu,
    required this.itemKeys,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final items = [
      (
        pattern: PaperPattern.blank,
        label: isRu ? 'Чистая' : 'Blank',
        icon: PhosphorIconsLight.file,
      ),
      (
        pattern: PaperPattern.dots,
        label: isRu ? 'Точки' : 'Dots',
        icon: PhosphorIconsLight.dotsNine,
      ),
      (
        pattern: PaperPattern.grid,
        label: isRu ? 'Клетка' : 'Grid',
        icon: PhosphorIconsLight.gridFour,
      ),
      (
        pattern: PaperPattern.ruled,
        label: isRu ? 'Линейка' : 'Ruled',
        icon: PhosphorIconsLight.rows,
      ),
    ];

    return Row(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(width: kSpace2),
          Expanded(
            child: _PatternChip(
              key:
                  itemKeys?[items[i].pattern] ??
                  Key('paper-pattern-${items[i].pattern.name}'),
              icon: items[i].icon,
              label: items[i].label,
              selected: selected == items[i].pattern,
              onTap: () => onChanged(items[i].pattern),
            ),
          ),
        ],
      ],
    );
  }
}

class _PatternChip extends StatelessWidget {
  final PhosphorIconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _PatternChip({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    return Material(
      color: selected ? noteColors.accentSoft : noteColors.surfaceSunken,
      borderRadius: BorderRadius.circular(kRadiusCard),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        highlightColor: noteColors.accentSoft,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: kSpace1,
            vertical: kSpace2,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(kRadiusCard),
            border: Border.all(
              color: selected ? noteColors.accent : noteColors.border,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PhosphorIcon(
                icon,
                size: 18,
                color: selected ? noteColors.accent : noteColors.textSecondary,
              ),
              const SizedBox(height: kSpace1),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextTheme.of(context).labelSmall?.copyWith(
                  color: selected
                      ? noteColors.textPrimary
                      : noteColors.textSecondary,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SizePresetChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SizePresetChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    return Material(
      color: selected ? noteColors.accentSoft : noteColors.surface,
      borderRadius: BorderRadius.circular(kRadiusChip),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        highlightColor: noteColors.accentSoft,
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: kSpace2, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(kRadiusChip),
            border: Border.all(
              color: selected ? noteColors.accent : noteColors.border,
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextTheme.of(context).labelSmall?.copyWith(
              color: selected ? noteColors.accent : noteColors.textPrimary,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _ColorSwatchRow extends StatelessWidget {
  final List<PaperColorPreset> presets;
  final Color selected;
  final bool isRu;
  final String presetKeyPrefix;
  final Key customButtonKey;
  final ValueChanged<Color> onSelect;
  final VoidCallback onPickCustom;

  const _ColorSwatchRow({
    required this.presets,
    required this.selected,
    required this.isRu,
    required this.presetKeyPrefix,
    required this.customButtonKey,
    required this.onSelect,
    required this.onPickCustom,
  });

  bool _isCustomSelected() =>
      !presets.any((p) => p.color.toARGB32() == selected.toARGB32());

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final isCustom = _isCustomSelected();

    return Wrap(
      spacing: kSpace2,
      runSpacing: kSpace2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < presets.length; i++)
          Tooltip(
            message: presets[i].label(isRussian: isRu),
            child: InkWell(
              key: Key('$presetKeyPrefix-$i'),
              customBorder: const CircleBorder(),
              onTap: () => onSelect(presets[i].color),
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: presets[i].color,
                  border: Border.all(
                    color: presets[i].color.toARGB32() == selected.toARGB32()
                        ? noteColors.accent
                        : noteColors.border,
                    width: presets[i].color.toARGB32() == selected.toARGB32()
                        ? 2.5
                        : 1.2,
                  ),
                ),
                child: presets[i].color.toARGB32() == selected.toARGB32()
                    ? Center(
                        child: PhosphorIcon(
                          PhosphorIconsBold.check,
                          size: 14,
                          color: presets[i].color.isDark()
                              ? NoteColors.dark.textPrimary
                              : NoteColors.light.textPrimary,
                        ),
                      )
                    : null,
              ),
            ),
          ),
        Tooltip(
          message: isRu ? 'Свой цвет' : 'Custom color',
          child: InkWell(
            key: customButtonKey,
            customBorder: const CircleBorder(),
            onTap: onPickCustom,
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isCustom ? selected : noteColors.surfaceSunken,
                border: Border.all(
                  color: isCustom ? noteColors.accent : noteColors.border,
                  width: isCustom ? 2.5 : 1.2,
                ),
              ),
              child: Center(
                child: PhosphorIcon(
                  PhosphorIconsLight.palette,
                  size: 16,
                  color: isCustom
                      ? (selected.isDark()
                            ? NoteColors.dark.textPrimary
                            : NoteColors.light.textPrimary)
                      : noteColors.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
