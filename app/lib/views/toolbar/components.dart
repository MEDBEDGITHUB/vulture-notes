import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/dialogs/packs/bundled.dart';
import 'package:butterfly/dialogs/packs/components.dart';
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
Future<StampTool?> showStampPickerPopover(
  BuildContext context, {
  required StampTool currentTool,
  required ValueChanged<StampTool> onSelected,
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
        onSelected: (updatedTool) {
          onSelected(updatedTool);
          Navigator.of(dialogContext).pop(updatedTool);
        },
      ),
    ),
  );
}

/// Reusable Notewise-styled stamp picker popover with pack tabs, compact
/// search, and a 4-column grid of SVG thumbnails with readable 1-line labels.
class StampPickerPopover extends StatefulWidget {
  final StampTool currentTool;
  final ValueChanged<StampTool> onSelected;
  final ButterflyFileSystem? fileSystem;

  const StampPickerPopover({
    super.key,
    required this.currentTool,
    required this.onSelected,
    this.fileSystem,
  });

  @override
  State<StampPickerPopover> createState() => _StampPickerPopoverState();
}

class _StampPickerPopoverState extends State<StampPickerPopover> {
  final TextEditingController _searchController = TextEditingController();
  PackFileSystem? _packSystem;
  String? _selectedPack;
  Brightness? _brightness;
  Future<List<PackItem<ButterflyComponent>>>? _componentsFuture;

  @override
  void initState() {
    super.initState();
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

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440, maxHeight: 480),
      child: Material(
        color: colors.surface,
        elevation: 8,
        shadowColor: Colors.black26,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: colors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: FutureBuilder<List<PackItem<ButterflyComponent>>>(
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
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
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
                                    color: isActive
                                        ? colors.accent
                                        : colors.border,
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  child: Text(
                                    entry.value,
                                    style: TextStyle(
                                      fontSize: 13,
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
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                  child: TextField(
                    controller: _searchController,
                    style: TextStyle(fontSize: 13, color: colors.textPrimary),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: AppLocalizations.of(context).search,
                      hintStyle: TextStyle(
                        fontSize: 13,
                        color: colors.textTertiary,
                      ),
                      prefixIcon: Icon(
                        PhosphorIconsLight.magnifyingGlass,
                        size: 16,
                        color: colors.textSecondary,
                      ),
                      suffixIcon: _searchController.text.isEmpty
                          ? null
                          : IconButton(
                              iconSize: 16,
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
                        horizontal: 10,
                        vertical: 8,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: colors.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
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
                          child: CircularProgressIndicator(
                            color: colors.accent,
                          ),
                        )
                      : filteredComponents.isEmpty
                      ? Center(
                          child: Text(
                            AppLocalizations.of(context).noElements,
                            style: TextStyle(color: colors.textSecondary),
                          ),
                        )
                      : GridView.builder(
                          padding: const EdgeInsets.all(12),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 4,
                                mainAxisSpacing: 8,
                                crossAxisSpacing: 8,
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
        ),
      ),
    );
  }
}

class _StampGridTile extends StatelessWidget {
  final ButterflyComponent component;
  final String rawName;
  final String label;
  final bool selected;
  final NoteColors colors;
  final VoidCallback onTap;

  const _StampGridTile({
    required this.component,
    required this.rawName,
    required this.label,
    required this.selected,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fallbackWidget = Icon(
      PhosphorIconsLight.selection,
      size: 28,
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
                      size: 40,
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
