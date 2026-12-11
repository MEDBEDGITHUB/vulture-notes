import 'dart:math' as math;

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/dialogs/packs/bundled.dart';
import 'package:butterfly/dialogs/packs/components.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly/views/toolbar/view.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:material_leap/material_leap.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

class ComponentsToolbarView extends StatefulWidget
    implements PreferredSizeWidget {
  final NamedItem<ButterflyComponent>? component;
  final ValueChanged<NamedItem<ButterflyComponent>?> onChanged;

  const ComponentsToolbarView({
    super.key,
    required this.component,
    required this.onChanged,
  });

  @override
  State<ComponentsToolbarView> createState() => _ComponentsToolbarViewState();

  @override
  Size get preferredSize => kToolbarLarge;
}

class _ComponentsToolbarViewState extends State<ComponentsToolbarView> {
  late final PackFileSystem _packSystem;
  final ScrollController _scrollController = .new();
  String? currentPack;
  Brightness? _brightness;
  Future<List<PackItem<ButterflyComponent>>>? _componentsFuture;

  @override
  void initState() {
    super.initState();
    _packSystem = context.read<ButterflyFileSystem>().buildPackSystem();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final brightness = Theme.of(context).brightness;
    if (_brightness != brightness) {
      _brightness = brightness;
      _componentsFuture = _getComponents(brightness);
    }
  }

  Future<List<PackItem<ButterflyComponent>>> _getComponents(
    Brightness brightness,
  ) async {
    final files = await _packSystem.getFiles();
    final bundled = await loadBundledPacks(brightness: brightness);
    final packComponents = <PackItem<ButterflyComponent>>[];
    for (final (namespace, pack) in bundled) {
      final components = pack
          .getNamedComponents()
          .map((e) => e.toPack(pack, namespace))
          .toList();
      packComponents.addAll(components);
    }
    for (final file in files) {
      final pack = file.data!;
      final components = pack
          .getNamedComponents()
          .map((e) => e.toPack(pack, file.pathWithoutLeadingSlash))
          .nonNulls
          .toList();
      packComponents.addAll(components);
    }
    return packComponents;
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<PackItem<ButterflyComponent>>>(
      future: _componentsFuture,
      builder: (context, snapshot) {
        final allComponents = snapshot.data ?? [];
        final packs = {
          for (final item in allComponents)
            item.namespace: getPackDisplayName(item.pack, item.namespace),
        };
        var pack = currentPack ?? allComponents.firstOrNull?.namespace;
        final components = allComponents
            .where((e) => e.namespace == pack)
            .toList();
        final value = widget.component;
        if (allComponents.isEmpty) {
          return Center(child: Text(AppLocalizations.of(context).noElements));
        }
        return Row(
          mainAxisAlignment: .spaceBetween,
          crossAxisAlignment: .stretch,
          children: [
            if (value != null &&
                !components.map((e) => e.toNamed()).contains(value)) ...[
              _ComponentsButton(
                onChanged: () {},
                value: value.item,
                name: value.name,
              ),
              const VerticalDivider(),
            ],
            Expanded(
              child: Scrollbar(
                controller: _scrollController,
                child: ListView(
                  controller: _scrollController,
                  scrollDirection: .horizontal,
                  children: [
                    ...List.generate(components.length, (index) {
                      final current = components[index];
                      final named = current.toNamed();
                      return _ComponentsButton(
                        value: current.item,
                        name: current.key,
                        selected: value == named,
                        onChanged: () {
                          widget.onChanged(named);
                        },
                      );
                    }),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8.0),
              child: MenuAnchor(
                builder: defaultMenuButton(
                  tooltip: AppLocalizations.of(context).pack,
                ),
                menuChildren: packs.entries
                    .map(
                      (e) => RadioMenuButton(
                        value: e.key,
                        groupValue: pack,
                        onChanged: (value) =>
                            setState(() => currentPack = value ?? e.key),
                        child: Text(e.value),
                      ),
                    )
                    .toList(),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ComponentsButton extends StatelessWidget {
  final ButterflyComponent value;
  final String? name;
  final bool selected;
  final VoidCallback onChanged;

  const _ComponentsButton({
    required this.value,
    required this.onChanged,
    this.name,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    const fallbackWidget = AspectRatio(
      aspectRatio: 1,
      child: PhosphorIcon(PhosphorIconsLight.selection),
    );
    return Tooltip(
      message: name,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.all(Radius.circular(12)),
          border: Border.all(
            color: selected
                ? NoteColors.of(context).accent
                : Colors.transparent,
            width: 4,
          ),
        ),
        child: InkWell(
          borderRadius: const BorderRadius.all(Radius.circular(12)),
          onTap: onChanged,
          child: Padding(
            padding: const EdgeInsets.all(8.0),
            child: ComponentThumbnail(
              component: value,
              size: 48,
              fallback: fallbackWidget,
            ),
          ),
        ),
      ),
    );
  }
}

/// Formats a raw stamp asset identifier (e.g. `ring-benzene`, `bond-single-00`)
/// into a clean, readable 1-line label (e.g. `Ring Benzene`, `Bond Single 00`).
String formatStampLabel(String rawName) {
  final parts = rawName
      .trim()
      .split(RegExp(r'[-_\s]+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.isEmpty) return rawName;
  return parts
      .map(
        (part) => part.length == 1
            ? part.toUpperCase()
            : '${part[0].toUpperCase()}${part.substring(1)}',
      )
      .join(' ');
}

/// Opens the Notewise-styled stamp picker popover dialog.
///
/// Selecting a stamp calls [onSelected] with the updated [StampTool] and closes
/// the popover immediately so the user can tap the canvas to place it.
/// Tapping the pin/detach button closes the modal popover and invokes [onPin]
/// to open the draggable [FloatingStampsPanel].
Future<StampTool?> showStampPickerPopover(
  BuildContext context, {
  required StampTool currentTool,
  required ValueChanged<StampTool> onSelected,
  VoidCallback? onPin,
}) {
  ButterflyFileSystem? fileSystem;
  try {
    fileSystem = context.read<ButterflyFileSystem>();
  } catch (_) {
    fileSystem = null;
  }
  return showDialog<StampTool>(
    context: context,
    barrierColor: Colors.black26,
    builder: (dialogContext) => Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: StampPickerPopover(
        currentTool: currentTool,
        fileSystem: fileSystem,
        onPin: onPin == null
            ? null
            : () {
                Navigator.of(dialogContext).pop();
                onPin();
              },
        onSelected: (updatedTool) {
          onSelected(updatedTool);
          Navigator.of(dialogContext).pop(updatedTool);
        },
      ),
    ),
  );
}

/// Reusable Notewise-styled stamp picker popover with pack tabs, compact
/// search, optional pin/detach action, and a 4-column grid of SVG thumbnails
/// with readable 1-line labels.
class StampPickerPopover extends StatelessWidget {
  final StampTool currentTool;
  final ValueChanged<StampTool> onSelected;
  final VoidCallback? onPin;
  final ButterflyFileSystem? fileSystem;

  const StampPickerPopover({
    super.key,
    required this.currentTool,
    required this.onSelected,
    this.onPin,
    this.fileSystem,
  });

  @override
  Widget build(BuildContext context) {
    final colors = NoteColors.of(context);
    final l10n = AppLocalizations.of(context);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440, maxHeight: 500),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colors.border),
          boxShadow: notewisePillShadow(colors),
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 6),
                child: Row(
                  children: [
                    PhosphorIcon(
                      PhosphorIconsLight.stamp,
                      size: 16,
                      color: colors.textSecondary,
                    ),
                    const SizedBox(width: kSpace2),
                    Expanded(
                      child: Text(
                        l10n.stamp,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    if (onPin != null)
                      IconButton(
                        key: const Key('stamp-picker-pin-button'),
                        tooltip: l10n.pin,
                        constraints: const BoxConstraints.tightFor(
                          width: 30,
                          height: 30,
                        ),
                        padding: EdgeInsets.zero,
                        icon: PhosphorIcon(
                          PhosphorIconsLight.pushPin,
                          size: 17,
                          color: colors.textSecondary,
                        ),
                        onPressed: onPin,
                      ),
                    if (Navigator.of(context).canPop())
                      IconButton(
                        key: const Key('stamp-picker-close-button'),
                        tooltip: MaterialLocalizations.of(context)
                            .closeButtonTooltip,
                        constraints: const BoxConstraints.tightFor(
                          width: 30,
                          height: 30,
                        ),
                        padding: EdgeInsets.zero,
                        icon: PhosphorIcon(
                          PhosphorIconsLight.x,
                          size: 16,
                          color: colors.textSecondary,
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                  ],
                ),
              ),
              Divider(height: 1, thickness: 1, color: colors.border),
              Expanded(
                child: _StampPickerBody(
                  currentTool: currentTool,
                  onSelected: onSelected,
                  fileSystem: fileSystem,
                  crossAxisCount: 4,
                  gridPadding: 12,
                  tileIconSize: 40,
                  searchFieldKey: const Key('stamp-picker-search'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact detachable, draggable floating stamps panel positioned over the
/// editor canvas.
///
/// Stays open when stamps are tapped so users can rapidly place multiple
/// different stamps (e.g. Chemistry elements) in 1 tap each.
class FloatingStampsPanel extends StatefulWidget {
  static const double panelWidth = 260.0;
  static const double panelMaxHeight = 380.0;

  final StampTool currentTool;
  final ValueChanged<StampTool> onSelected;
  final VoidCallback onClose;
  final ButterflyFileSystem? fileSystem;
  final Offset initialPosition;
  final String? initialPack;

  const FloatingStampsPanel({
    super.key,
    required this.currentTool,
    required this.onSelected,
    required this.onClose,
    this.fileSystem,
    this.initialPosition = const Offset(16, 80),
    this.initialPack,
  });

  @override
  State<FloatingStampsPanel> createState() => _FloatingStampsPanelState();
}

class _FloatingStampsPanelState extends State<FloatingStampsPanel> {
  late Offset _position;

  @override
  void initState() {
    super.initState();
    _position = widget.initialPosition;
  }

  @override
  Widget build(BuildContext context) {
    final colors = NoteColors.of(context);
    final l10n = AppLocalizations.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final maxHeight = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : MediaQuery.sizeOf(context).height;
        final panelWidth = math
            .min(FloatingStampsPanel.panelWidth, maxWidth - 16.0)
            .clamp(180.0, FloatingStampsPanel.panelWidth);
        final panelHeight = math
            .min(FloatingStampsPanel.panelMaxHeight, maxHeight - 16.0)
            .clamp(200.0, FloatingStampsPanel.panelMaxHeight);
        final minLeft = 8.0;
        final maxLeft = math.max(minLeft, maxWidth - panelWidth - 8.0);
        final minTop = 8.0;
        final maxTop = math.max(minTop, maxHeight - panelHeight - 8.0);
        final clampedLeft = _position.dx.clamp(minLeft, maxLeft);
        final clampedTop = _position.dy.clamp(minTop, maxTop);

        return Stack(
          children: [
            Positioned(
              left: clampedLeft,
              top: clampedTop,
              child: SizedBox(
                width: panelWidth,
                height: panelHeight,
                child: DecoratedBox(
                  key: const Key('floating-stamps-panel'),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: colors.border),
                    boxShadow: notewisePillShadow(colors),
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    borderRadius: BorderRadius.circular(16),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        MouseRegion(
                          cursor: SystemMouseCursors.grab,
                          child: GestureDetector(
                            key: const Key('floating-stamps-drag-handle'),
                            behavior: HitTestBehavior.opaque,
                            onPanUpdate: (details) {
                              setState(() {
                                _position = Offset(
                                  (clampedLeft + details.delta.dx).clamp(
                                    minLeft,
                                    maxLeft,
                                  ),
                                  (clampedTop + details.delta.dy).clamp(
                                    minTop,
                                    maxTop,
                                  ),
                                );
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
                              color: colors.surfaceSunken,
                              child: Row(
                                children: [
                                  PhosphorIcon(
                                    PhosphorIconsLight.dotsSixVertical,
                                    size: 16,
                                    color: colors.textTertiary,
                                  ),
                                  const SizedBox(width: kSpace1),
                                  Expanded(
                                    child: Text(
                                      l10n.stamp,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: colors.textPrimary,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    key: const Key(
                                      'floating-stamps-close-button',
                                    ),
                                    tooltip: l10n.unpin,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 28,
                                      height: 28,
                                    ),
                                    padding: EdgeInsets.zero,
                                    icon: PhosphorIcon(
                                      PhosphorIconsLight.x,
                                      size: 15,
                                      color: colors.textSecondary,
                                    ),
                                    onPressed: widget.onClose,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Divider(height: 1, thickness: 1, color: colors.border),
                        Expanded(
                          child: _StampPickerBody(
                            currentTool: widget.currentTool,
                            onSelected: widget.onSelected,
                            fileSystem: widget.fileSystem,
                            crossAxisCount: 3,
                            gridPadding: 8,
                            tileIconSize: 32,
                            searchFieldKey: const Key('floating-stamps-search'),
                            initialPack: widget.initialPack,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StampPickerBody extends StatefulWidget {
  final StampTool currentTool;
  final ValueChanged<StampTool> onSelected;
  final ButterflyFileSystem? fileSystem;
  final int crossAxisCount;
  final double gridPadding;
  final double tileIconSize;
  final Key? searchFieldKey;
  final String? initialPack;

  const _StampPickerBody({
    required this.currentTool,
    required this.onSelected,
    this.fileSystem,
    this.crossAxisCount = 4,
    this.gridPadding = 12,
    this.tileIconSize = 40,
    this.searchFieldKey,
    this.initialPack,
  });

  @override
  State<_StampPickerBody> createState() => _StampPickerBodyState();
}

class _StampPickerBodyState extends State<_StampPickerBody> {
  final TextEditingController _searchController = TextEditingController();
  PackFileSystem? _packSystem;
  String? _selectedPack;
  Brightness? _brightness;
  Future<List<PackItem<ButterflyComponent>>>? _componentsFuture;

  @override
  void initState() {
    super.initState();
    _selectedPack = widget.initialPack;
    _searchController.addListener(_onSearchChanged);
  }

  void _onSearchChanged() {
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_packSystem == null) {
      final fs = widget.fileSystem ?? _maybeReadFileSystem(context);
      _packSystem = fs?.buildPackSystem();
    }
    final brightness = Theme.of(context).brightness;
    if (_brightness != brightness) {
      _brightness = brightness;
      _componentsFuture = _loadComponents(brightness);
    }
  }

  ButterflyFileSystem? _maybeReadFileSystem(BuildContext context) {
    try {
      return context.read<ButterflyFileSystem>();
    } catch (_) {
      return null;
    }
  }

  Future<List<PackItem<ButterflyComponent>>> _loadComponents(
    Brightness brightness,
  ) async {
    final packComponents = <PackItem<ButterflyComponent>>[];
    final bundled = await loadBundledPacks(brightness: brightness);
    for (final (namespace, pack) in bundled) {
      final components = pack
          .getNamedComponents()
          .map((e) => e.toPack(pack, namespace))
          .toList();
      packComponents.addAll(components);
    }
    final packSystem = _packSystem;
    if (packSystem != null) {
      final files = await packSystem.getFiles();
      for (final file in files) {
        final pack = file.data;
        if (pack == null) continue;
        final components = pack
            .getNamedComponents()
            .map((e) => e.toPack(pack, file.pathWithoutLeadingSlash))
            .toList();
        packComponents.addAll(components);
      }
    }
    return packComponents;
  }

  @override
  void dispose() {
    _searchController
      ..removeListener(_onSearchChanged)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = NoteColors.of(context);
    final selectedComponent = widget.currentTool.component;
    final query = _searchController.text.trim().toLowerCase();

    return FutureBuilder<List<PackItem<ButterflyComponent>>>(
      future: _componentsFuture,
      builder: (context, snapshot) {
        final allComponents = snapshot.data ?? [];
        final packs = <String, String>{
          for (final item in allComponents)
            item.namespace: getPackDisplayName(item.pack, item.namespace),
        };
        String? activePack = _selectedPack;
        if (activePack == null || !packs.containsKey(activePack)) {
          if (selectedComponent != null) {
            activePack = allComponents
                .firstWhereOrNull((e) => e.toNamed() == selectedComponent)
                ?.namespace;
          }
          activePack ??= packs.keys.firstOrNull;
        }

        final filteredComponents = allComponents.where((item) {
          if (activePack != null && item.namespace != activePack) {
            return false;
          }
          if (query.isEmpty) return true;
          final rawKey = item.key.toLowerCase();
          final label = formatStampLabel(item.key).toLowerCase();
          return rawKey.contains(query) || label.contains(query);
        }).toList();

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (packs.isNotEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  widget.gridPadding,
                  widget.gridPadding * 0.75,
                  widget.gridPadding,
                  0,
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: packs.entries.map((entry) {
                      final isActive = entry.key == activePack;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () =>
                              setState(() => _selectedPack = entry.key),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: isActive
                                  ? colors.accentSoft
                                  : colors.surfaceSunken,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: isActive ? colors.accent : colors.border,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              child: Text(
                                entry.value,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: isActive
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: isActive
                                      ? colors.accent
                                      : colors.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                widget.gridPadding,
                8,
                widget.gridPadding,
                8,
              ),
              child: TextField(
                key: widget.searchFieldKey,
                controller: _searchController,
                style: TextStyle(fontSize: 12, color: colors.textPrimary),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: AppLocalizations.of(context).search,
                  hintStyle: TextStyle(
                    fontSize: 12,
                    color: colors.textTertiary,
                  ),
                  prefixIcon: Icon(
                    PhosphorIconsLight.magnifyingGlass,
                    size: 15,
                    color: colors.textSecondary,
                  ),
                  suffixIcon: _searchController.text.isEmpty
                      ? null
                      : IconButton(
                          iconSize: 15,
                          padding: EdgeInsets.zero,
                          onPressed: _searchController.clear,
                          icon: Icon(
                            PhosphorIconsLight.x,
                            color: colors.textSecondary,
                          ),
                        ),
                  filled: true,
                  fillColor: colors.surfaceSunken,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 7,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: colors.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: colors.accent),
                  ),
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: colors.border),
            Expanded(
              child:
                  snapshot.connectionState == ConnectionState.waiting &&
                      allComponents.isEmpty
                  ? Center(
                      child: CircularProgressIndicator(color: colors.accent),
                    )
                  : filteredComponents.isEmpty
                  ? Center(
                      child: Text(
                        AppLocalizations.of(context).noElements,
                        style: TextStyle(color: colors.textSecondary),
                      ),
                    )
                  : GridView.builder(
                      padding: EdgeInsets.all(widget.gridPadding),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: widget.crossAxisCount,
                        mainAxisSpacing: widget.gridPadding * 0.65,
                        crossAxisSpacing: widget.gridPadding * 0.65,
                        childAspectRatio: 0.85,
                      ),
                      itemCount: filteredComponents.length,
                      itemBuilder: (context, index) {
                        final current = filteredComponents[index];
                        final named = current.toNamed();
                        final isSelected = selectedComponent == named;
                        final label = formatStampLabel(current.key);
                        return _StampGridTile(
                          component: current.item,
                          rawName: current.key,
                          label: label,
                          iconSize: widget.tileIconSize,
                          selected: isSelected,
                          colors: colors,
                          onTap: () => widget.onSelected(
                            widget.currentTool.copyWith(component: named),
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _StampGridTile extends StatelessWidget {
  final ButterflyComponent component;
  final String rawName;
  final String label;
  final double iconSize;
  final bool selected;
  final NoteColors colors;
  final VoidCallback onTap;

  const _StampGridTile({
    required this.component,
    required this.rawName,
    required this.label,
    this.iconSize = 40,
    required this.selected,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fallbackWidget = Icon(
      PhosphorIconsLight.selection,
      size: iconSize * 0.7,
      color: colors.textSecondary,
    );
    return Tooltip(
      message: rawName,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected ? colors.accentSoft : colors.surfaceSunken,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? colors.accent : colors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 8, 6, 6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Expanded(
                  child: Center(
                    child: ComponentThumbnail(
                      component: component,
                      size: iconSize,
                      fallback: fallbackWidget,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? colors.accent : colors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
