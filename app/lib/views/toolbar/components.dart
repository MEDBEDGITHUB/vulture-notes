import 'dart:async';
import 'dart:math' as math;

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/dialogs/packs/bundled.dart';
import 'package:butterfly/dialogs/packs/components.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly/views/toolbar/quick_labels_bar.dart';
import 'package:butterfly/views/toolbar/view.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:material_leap/material_leap.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  VoidCallback? onExitTapeMode,
}) {
  ButterflyFileSystem? fileSystem;
  try {
    fileSystem = context.read<ButterflyFileSystem>();
  } catch (_) {
    fileSystem = null;
  }
  DocumentBloc? documentBloc;
  try {
    documentBloc = context.read<DocumentBloc>();
  } catch (_) {
    documentBloc = null;
  }
  EditorController? editorController;
  try {
    editorController = context.read<EditorController>();
  } catch (_) {
    editorController = null;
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
        documentBloc: documentBloc,
        editorController: editorController,
        onExitTapeMode: onExitTapeMode,
        onPin: onPin == null
            ? null
            : () {
                Navigator.of(dialogContext).pop();
                onPin();
              },
        onLabelInserted: () {
          if (Navigator.of(dialogContext).canPop()) {
            Navigator.of(dialogContext).pop();
          }
        },
        onLabelArmed: (_) {
          if (Navigator.of(dialogContext).canPop()) {
            Navigator.of(dialogContext).pop();
          }
        },
        onSelected: (updatedTool) {
          onSelected(updatedTool);
          Navigator.of(dialogContext).pop(updatedTool);
        },
      ),
    ),
  );
}

/// Stable persistence key for a single stamp inside a pack.
String stampPinKey(PackItem<ButterflyComponent> item) =>
    '${item.namespace}/${item.key}';

/// Persists pinned/favorite stamp keys in [SharedPreferences] under
/// `'vulture_pinned_stamps'` with a safe in-memory fallback for tests.
class PinnedStampsStore {
  static const String prefsKey = 'vulture_pinned_stamps';

  static final ValueNotifier<List<String>> pinnedKeys =
      ValueNotifier<List<String>>(const []);
  static bool _loaded = false;

  static Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(prefsKey);
      if (saved != null && pinnedKeys.value.isEmpty) {
        pinnedKeys.value = List<String>.unmodifiable(saved);
      }
    } catch (_) {
      // Safe in-memory fallback when SharedPreferences is unavailable.
    }
  }

  static bool isPinned(String key) => pinnedKeys.value.contains(key);

  static Future<void> toggle(String key) async {
    final next = List<String>.from(pinnedKeys.value);
    if (next.contains(key)) {
      next.remove(key);
    } else {
      next.add(key);
    }
    pinnedKeys.value = List<String>.unmodifiable(next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(prefsKey, next);
    } catch (_) {
      // Safe in-memory fallback when SharedPreferences is unavailable.
    }
  }

  @visibleForTesting
  static void resetForTest({List<String> initial = const []}) {
    _loaded = false;
    pinnedKeys.value = List<String>.unmodifiable(initial);
  }
}

Future<List<PackItem<ButterflyComponent>>> _loadStampComponents({
  required Brightness brightness,
  required PackFileSystem? packSystem,
}) async {
  final packComponents = <PackItem<ButterflyComponent>>[];
  final bundled = await loadBundledPacks(brightness: brightness);
  for (final (namespace, pack) in bundled) {
    final components = pack
        .getNamedComponents()
        .map((e) => e.toPack(pack, namespace))
        .toList();
    packComponents.addAll(components);
  }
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

/// Reusable Notewise-styled stamp picker popover with pack tabs, compact
/// search, optional pin/detach action, pinned favorites strip, and a 4-column
/// grid of SVG thumbnails with readable 1-line labels.
class StampPickerPopover extends StatelessWidget {
  final StampTool currentTool;
  final ValueChanged<StampTool> onSelected;
  final VoidCallback? onPin;
  final ButterflyFileSystem? fileSystem;
  final DocumentBloc? documentBloc;
  final EditorController? editorController;
  final VoidCallback? onExitTapeMode;
  final VoidCallback? onLabelInserted;
  final ValueChanged<String>? onLabelArmed;

  const StampPickerPopover({
    super.key,
    required this.currentTool,
    required this.onSelected,
    this.onPin,
    this.fileSystem,
    this.documentBloc,
    this.editorController,
    this.onExitTapeMode,
    this.onLabelInserted,
    this.onLabelArmed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = NoteColors.of(context);
    final l10n = AppLocalizations.of(context);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 340, maxHeight: 380),
      child: DecoratedBox(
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
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 7, 6, 5),
                child: Row(
                  children: [
                    PhosphorIcon(
                      PhosphorIconsLight.stamp,
                      size: 15,
                      color: colors.textSecondary,
                    ),
                    const SizedBox(width: kSpace2),
                    Expanded(
                      child: Text(
                        l10n.stamp,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    _StampSnapToggleButton(
                      key: const Key('stamp-snap-toggle'),
                      colors: colors,
                      compact: false,
                    ),
                    const SizedBox(width: 4),
                    if (onPin != null)
                      IconButton(
                        key: const Key('stamp-picker-pin-button'),
                        tooltip: l10n.pin,
                        constraints: const BoxConstraints.tightFor(
                          width: 28,
                          height: 28,
                        ),
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          minimumSize: const Size(28, 28),
                        ),
                        padding: EdgeInsets.zero,
                        icon: PhosphorIcon(
                          PhosphorIconsLight.pushPin,
                          size: 16,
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
                          width: 28,
                          height: 28,
                        ),
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          minimumSize: const Size(28, 28),
                        ),
                        padding: EdgeInsets.zero,
                        icon: PhosphorIcon(
                          PhosphorIconsLight.x,
                          size: 15,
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
                  documentBloc: documentBloc,
                  editorController: editorController,
                  onExitTapeMode: onExitTapeMode,
                  onLabelInserted: onLabelInserted,
                  onLabelArmed: onLabelArmed,
                  crossAxisCount: 4,
                  gridPadding: 8,
                  tileIconSize: 28,
                  compact: true,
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

/// Compact detachable, draggable, resizable floating stamps panel positioned
/// over the editor canvas, with an optional icon-only Mini-Strip mode.
///
/// Stays open when stamps are tapped so users can rapidly place multiple
/// different stamps (e.g. Chemistry elements) in 1 tap each.
class FloatingStampsPanel extends StatefulWidget {
  static const double panelWidth = 200.0;
  static const double panelMaxHeight = 280.0;
  static const double minWidth = 170.0;
  static const double maxWidth = 360.0;
  static const double minHeight = 200.0;
  static const double maxHeight = 480.0;
  static const double miniStripWidth = 48.0;

  final StampTool currentTool;
  final ValueChanged<StampTool> onSelected;
  final VoidCallback onClose;
  final VoidCallback? onExitTapeMode;
  final ButterflyFileSystem? fileSystem;
  final Offset initialPosition;
  final String? initialPack;

  const FloatingStampsPanel({
    super.key,
    required this.currentTool,
    required this.onSelected,
    required this.onClose,
    this.onExitTapeMode,
    this.fileSystem,
    this.initialPosition = const Offset(16, 80),
    this.initialPack,
  });

  @override
  State<FloatingStampsPanel> createState() => _FloatingStampsPanelState();
}

class _FloatingStampsPanelState extends State<FloatingStampsPanel> {
  late Offset _position;
  Size _size = const Size(
    FloatingStampsPanel.panelWidth,
    FloatingStampsPanel.panelMaxHeight,
  );
  bool _miniStrip = false;
  String? _selectedPack;
  PackFileSystem? _packSystem;
  Brightness? _brightness;
  Future<List<PackItem<ButterflyComponent>>>? _componentsFuture;

  @override
  void initState() {
    super.initState();
    _position = widget.initialPosition;
    _selectedPack = widget.initialPack;
    unawaited(PinnedStampsStore.ensureLoaded());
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
      _componentsFuture = _loadStampComponents(
        brightness: brightness,
        packSystem: _packSystem,
      );
    }
  }

  ButterflyFileSystem? _maybeReadFileSystem(BuildContext context) {
    try {
      return context.read<ButterflyFileSystem>();
    } catch (_) {
      return null;
    }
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

        if (_miniStrip) {
          return _buildMiniStrip(
            context: context,
            colors: colors,
            l10n: l10n,
            maxWidth: maxWidth,
            maxHeight: maxHeight,
          );
        }

        final effectiveMaxWidth = math.max(
          FloatingStampsPanel.minWidth,
          math.min(FloatingStampsPanel.maxWidth, maxWidth - 16.0),
        );
        final effectiveMaxHeight = math.max(
          FloatingStampsPanel.minHeight,
          math.min(FloatingStampsPanel.maxHeight, maxHeight - 16.0),
        );
        final panelWidth = _size.width.clamp(
          FloatingStampsPanel.minWidth,
          effectiveMaxWidth,
        );
        final panelHeight = _size.height.clamp(
          FloatingStampsPanel.minHeight,
          effectiveMaxHeight,
        );
        const minLeft = 8.0;
        final maxLeft = math.max(minLeft, maxWidth - panelWidth - 8.0);
        const minTop = 8.0;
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
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: colors.border),
                    boxShadow: notewisePillShadow(colors),
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            MouseRegion(
                              cursor: SystemMouseCursors.grab,
                              child: GestureDetector(
                                key: const Key('floating-stamps-drag-handle'),
                                behavior: HitTestBehavior.opaque,
                                onPanUpdate: (details) {
                                  setState(() {
                                    final currentLeft = _position.dx.clamp(
                                      minLeft,
                                      maxLeft,
                                    );
                                    final currentTop = _position.dy.clamp(
                                      minTop,
                                      maxTop,
                                    );
                                    _position = Offset(
                                      (currentLeft + details.delta.dx).clamp(
                                        minLeft,
                                        maxLeft,
                                      ),
                                      (currentTop + details.delta.dy).clamp(
                                        minTop,
                                        maxTop,
                                      ),
                                    );
                                  });
                                },
                                child: Container(
                                  padding: const EdgeInsets.fromLTRB(
                                    8,
                                    3,
                                    2,
                                    3,
                                  ),
                                  color: colors.surfaceSunken,
                                  child: Row(
                                    children: [
                                      PhosphorIcon(
                                        PhosphorIconsLight.dotsSixVertical,
                                        size: 14,
                                        color: colors.textTertiary,
                                      ),
                                      const SizedBox(width: 2),
                                      Expanded(
                                        child: Text(
                                          l10n.stamp,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: colors.textPrimary,
                                          ),
                                        ),
                                      ),
                                      _StampSnapToggleButton(
                                        colors: colors,
                                        compact: true,
                                      ),
                                      IconButton(
                                        key: const Key(
                                          'floating-stamps-ministrip-toggle',
                                        ),
                                        tooltip: 'Мини-панель',
                                        constraints:
                                            const BoxConstraints.tightFor(
                                              width: 24,
                                              height: 24,
                                            ),
                                        style: IconButton.styleFrom(
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                          minimumSize: const Size(24, 24),
                                        ),
                                        padding: EdgeInsets.zero,
                                        icon: PhosphorIcon(
                                          PhosphorIconsLight.arrowsInSimple,
                                          size: 14,
                                          color: colors.textSecondary,
                                        ),
                                        onPressed: () =>
                                            setState(() => _miniStrip = true),
                                      ),
                                      IconButton(
                                        key: const Key(
                                          'floating-stamps-close-button',
                                        ),
                                        tooltip: l10n.unpin,
                                        constraints:
                                            const BoxConstraints.tightFor(
                                              width: 24,
                                              height: 24,
                                            ),
                                        style: IconButton.styleFrom(
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                          minimumSize: const Size(24, 24),
                                        ),
                                        padding: EdgeInsets.zero,
                                        icon: PhosphorIcon(
                                          PhosphorIconsLight.x,
                                          size: 14,
                                          color: colors.textSecondary,
                                        ),
                                        onPressed: widget.onClose,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Divider(
                              height: 1,
                              thickness: 1,
                              color: colors.border,
                            ),
                            Expanded(
                              child: _StampPickerBody(
                                currentTool: widget.currentTool,
                                onSelected: widget.onSelected,
                                onExitTapeMode: widget.onExitTapeMode,
                                fileSystem: widget.fileSystem,
                                componentsFuture: _componentsFuture,
                                selectedPack: _selectedPack,
                                onPackChanged: (pack) =>
                                    setState(() => _selectedPack = pack),
                                crossAxisCount: panelWidth >= 280 ? 4 : 3,
                                gridPadding: 6,
                                tileIconSize: 24,
                                compact: true,
                                searchFieldKey: const Key(
                                  'floating-stamps-search',
                                ),
                                initialPack: widget.initialPack,
                              ),
                            ),
                          ],
                        ),
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: MouseRegion(
                            cursor: SystemMouseCursors.resizeUpLeftDownRight,
                            child: GestureDetector(
                              key: const Key('floating-stamps-resize-handle'),
                              behavior: HitTestBehavior.opaque,
                              onPanUpdate: (details) {
                                final currentLeft = _position.dx.clamp(
                                  minLeft,
                                  maxLeft,
                                );
                                final currentTop = _position.dy.clamp(
                                  minTop,
                                  maxTop,
                                );
                                final maxAllowedWidth = math.max(
                                  FloatingStampsPanel.minWidth,
                                  math.min(
                                    FloatingStampsPanel.maxWidth,
                                    maxWidth - currentLeft - 8.0,
                                  ),
                                );
                                final maxAllowedHeight = math.max(
                                  FloatingStampsPanel.minHeight,
                                  math.min(
                                    FloatingStampsPanel.maxHeight,
                                    maxHeight - currentTop - 8.0,
                                  ),
                                );
                                setState(() {
                                  final currentWidth = _size.width.clamp(
                                    FloatingStampsPanel.minWidth,
                                    maxAllowedWidth,
                                  );
                                  final currentHeight = _size.height.clamp(
                                    FloatingStampsPanel.minHeight,
                                    maxAllowedHeight,
                                  );
                                  _size = Size(
                                    (currentWidth + details.delta.dx).clamp(
                                      FloatingStampsPanel.minWidth,
                                      maxAllowedWidth,
                                    ),
                                    (currentHeight + details.delta.dy).clamp(
                                      FloatingStampsPanel.minHeight,
                                      maxAllowedHeight,
                                    ),
                                  );
                                });
                              },
                              child: SizedBox(
                                width: 22,
                                height: 22,
                                child: CustomPaint(
                                  painter: _ResizeHandlePainter(
                                    colors.textTertiary,
                                  ),
                                ),
                              ),
                            ),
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

  Widget _buildMiniStrip({
    required BuildContext context,
    required NoteColors colors,
    required AppLocalizations l10n,
    required double maxWidth,
    required double maxHeight,
  }) {
    const stripWidth = FloatingStampsPanel.miniStripWidth;
    final maxStripHeight = math.max(120.0, math.min(340.0, maxHeight - 16.0));
    const minLeft = 8.0;
    final maxLeft = math.max(minLeft, maxWidth - stripWidth - 8.0);
    const minTop = 8.0;
    final maxTop = math.max(minTop, maxHeight - maxStripHeight - 8.0);
    final clampedLeft = _position.dx.clamp(minLeft, maxLeft);
    final clampedTop = _position.dy.clamp(minTop, maxTop);
    final selectedComponent = widget.currentTool.component;

    return Stack(
      children: [
        Positioned(
          left: clampedLeft,
          top: clampedTop,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: stripWidth,
              maxWidth: stripWidth,
              maxHeight: maxStripHeight,
            ),
            child: DecoratedBox(
              key: const Key('floating-stamps-panel'),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colors.border),
                boxShadow: notewisePillShadow(colors),
              ),
              child: Material(
                type: MaterialType.transparency,
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: GestureDetector(
                        key: const Key('floating-stamps-drag-handle'),
                        behavior: HitTestBehavior.opaque,
                        onPanUpdate: (details) {
                          setState(() {
                            final currentLeft = _position.dx.clamp(
                              minLeft,
                              maxLeft,
                            );
                            final currentTop = _position.dy.clamp(
                              minTop,
                              maxTop,
                            );
                            _position = Offset(
                              (currentLeft + details.delta.dx).clamp(
                                minLeft,
                                maxLeft,
                              ),
                              (currentTop + details.delta.dy).clamp(
                                minTop,
                                maxTop,
                              ),
                            );
                          });
                        },
                        child: Container(
                          width: stripWidth,
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          color: colors.surfaceSunken,
                          child: Center(
                            child: PhosphorIcon(
                              PhosphorIconsLight.dotsSixVertical,
                              size: 14,
                              color: colors.textTertiary,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Divider(height: 1, thickness: 1, color: colors.border),
                    Flexible(
                      child: FutureBuilder<List<PackItem<ButterflyComponent>>>(
                        future: _componentsFuture,
                        builder: (context, snapshot) {
                          final allComponents = snapshot.data ?? const [];
                          return ValueListenableBuilder<List<String>>(
                            valueListenable: PinnedStampsStore.pinnedKeys,
                            builder: (context, pinnedKeys, _) {
                              final byPinKey = {
                                for (final item in allComponents)
                                  stampPinKey(item): item,
                              };
                              final pinnedItems = [
                                for (final key in pinnedKeys)
                                  if (byPinKey[key] != null) byPinKey[key]!,
                              ];
                              final List<PackItem<ButterflyComponent>> items;
                              if (pinnedItems.isNotEmpty) {
                                items = pinnedItems;
                              } else {
                                final packs = <String>{
                                  for (final item in allComponents)
                                    item.namespace,
                                };
                                var activePack = _selectedPack;
                                if (activePack == null ||
                                    !packs.contains(activePack)) {
                                  if (selectedComponent != null) {
                                    activePack = allComponents
                                        .firstWhereOrNull(
                                          (e) =>
                                              e.toNamed() == selectedComponent,
                                        )
                                        ?.namespace;
                                  }
                                  activePack ??= packs.firstOrNull;
                                }
                                items = allComponents
                                    .where((e) => e.namespace == activePack)
                                    .toList();
                              }

                              if (items.isEmpty) {
                                return const SizedBox(height: 24);
                              }

                              return ListView.separated(
                                shrinkWrap: true,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 5,
                                ),
                                itemCount: items.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 4),
                                itemBuilder: (context, index) {
                                  final item = items[index];
                                  final named = item.toNamed();
                                  final isSelected = selectedComponent == named;
                                  return Tooltip(
                                    message: formatStampLabel(item.key),
                                    child: DecoratedBox(
                                      key: Key('mini-strip-stamp-${item.key}'),
                                      decoration: BoxDecoration(
                                        color: isSelected
                                            ? colors.accentSoft
                                            : colors.surfaceSunken,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: isSelected
                                              ? colors.accent
                                              : colors.border,
                                          width: isSelected ? 1.5 : 1,
                                        ),
                                      ),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(8),
                                        onTap: () {
                                          PendingQuickLabelController.instance
                                              .clear();
                                          widget.onSelected(
                                            widget.currentTool.copyWith(
                                              component: named,
                                            ),
                                          );
                                        },
                                        child: SizedBox(
                                          width: 34,
                                          height: 34,
                                          child: Center(
                                            child: ComponentThumbnail(
                                              component: item.item,
                                              size: 22,
                                              fallback: Icon(
                                                PhosphorIconsLight.selection,
                                                size: 16,
                                                color: colors.textSecondary,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              );
                            },
                          );
                        },
                      ),
                    ),
                    Divider(height: 1, thickness: 1, color: colors.border),
                    Container(
                      width: stripWidth,
                      color: colors.surfaceSunken,
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: const Key('floating-stamps-ministrip-toggle'),
                            tooltip: 'Развернуть',
                            constraints: const BoxConstraints.tightFor(
                              width: 28,
                              height: 24,
                            ),
                            style: IconButton.styleFrom(
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              minimumSize: const Size(28, 24),
                            ),
                            padding: EdgeInsets.zero,
                            icon: PhosphorIcon(
                              PhosphorIconsLight.arrowsOutSimple,
                              size: 14,
                              color: colors.textSecondary,
                            ),
                            onPressed: () => setState(() => _miniStrip = false),
                          ),
                          IconButton(
                            key: const Key('floating-stamps-close-button'),
                            tooltip: l10n.unpin,
                            constraints: const BoxConstraints.tightFor(
                              width: 28,
                              height: 24,
                            ),
                            style: IconButton.styleFrom(
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              minimumSize: const Size(28, 24),
                            ),
                            padding: EdgeInsets.zero,
                            icon: PhosphorIcon(
                              PhosphorIconsLight.x,
                              size: 14,
                              color: colors.textSecondary,
                            ),
                            onPressed: widget.onClose,
                          ),
                        ],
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
  }
}

class _ResizeHandlePainter extends CustomPainter {
  final Color color;

  const _ResizeHandlePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(size.width - 10, size.height - 4),
      Offset(size.width - 4, size.height - 10),
      paint,
    );
    canvas.drawLine(
      Offset(size.width - 6, size.height - 4),
      Offset(size.width - 4, size.height - 6),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _ResizeHandlePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _StampPickerBody extends StatefulWidget {
  final StampTool currentTool;
  final ValueChanged<StampTool> onSelected;
  final ButterflyFileSystem? fileSystem;
  final DocumentBloc? documentBloc;
  final EditorController? editorController;
  final VoidCallback? onExitTapeMode;
  final VoidCallback? onLabelInserted;
  final ValueChanged<String>? onLabelArmed;
  final Future<List<PackItem<ButterflyComponent>>>? componentsFuture;
  final String? selectedPack;
  final ValueChanged<String>? onPackChanged;
  final int crossAxisCount;
  final double gridPadding;
  final double tileIconSize;
  final bool compact;
  final Key? searchFieldKey;
  final String? initialPack;

  const _StampPickerBody({
    required this.currentTool,
    required this.onSelected,
    this.fileSystem,
    this.documentBloc,
    this.editorController,
    this.onExitTapeMode,
    this.onLabelInserted,
    this.onLabelArmed,
    this.componentsFuture,
    this.selectedPack,
    this.onPackChanged,
    this.crossAxisCount = 4,
    this.gridPadding = 8,
    this.tileIconSize = 28,
    this.compact = false,
    this.searchFieldKey,
    this.initialPack,
  });

  @override
  State<_StampPickerBody> createState() => _StampPickerBodyState();
}

/// Virtual tab id inside the stamp picker for 1-tap text labels.
const String kQuickLabelsPackId = '__vulture_quick_labels__';

class _StampSnapToggleButton extends StatelessWidget {
  final NoteColors colors;
  final bool compact;

  const _StampSnapToggleButton({
    super.key,
    required this.colors,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    final isRu =
        Localizations.maybeLocaleOf(context)?.languageCode.toLowerCase() ==
        'ru';
    return ValueListenableBuilder<bool>(
      valueListenable: StampSnapController.instance.snapEnabled,
      builder: (context, snapOn, _) {
        return Tooltip(
          message: isRu
              ? 'Привязка штампов к сетке 8 px'
              : 'Snap stamps to 8 px grid',
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: () => StampSnapController.instance.toggle(),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: snapOn ? colors.accentSoft : colors.surfaceSunken,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: snapOn ? colors.accent : colors.border,
                ),
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 5 : 7,
                  vertical: compact ? 2 : 3,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PhosphorIcon(
                      PhosphorIconsLight.magnetStraight,
                      size: compact ? 11 : 12,
                      color: snapOn ? colors.accent : colors.textSecondary,
                    ),
                    if (!compact) ...[
                      const SizedBox(width: 3),
                      Text(
                        '8px',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: snapOn
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: snapOn ? colors.accent : colors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _StampPickerBodyState extends State<_StampPickerBody> {
  final TextEditingController _searchController = TextEditingController();
  PackFileSystem? _packSystem;
  String? _localSelectedPack;
  Brightness? _brightness;
  Future<List<PackItem<ButterflyComponent>>>? _localComponentsFuture;

  @override
  void initState() {
    super.initState();
    _localSelectedPack = widget.selectedPack ?? widget.initialPack;
    _searchController.addListener(_onSearchChanged);
    unawaited(PinnedStampsStore.ensureLoaded());
    unawaited(StampSnapController.instance.ensureLoaded());
  }

  void _onSearchChanged() {
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.componentsFuture != null) return;
    if (_packSystem == null) {
      final fs = widget.fileSystem ?? _maybeReadFileSystem(context);
      _packSystem = fs?.buildPackSystem();
    }
    final brightness = Theme.of(context).brightness;
    if (_brightness != brightness) {
      _brightness = brightness;
      _localComponentsFuture = _loadStampComponents(
        brightness: brightness,
        packSystem: _packSystem,
      );
    }
  }

  ButterflyFileSystem? _maybeReadFileSystem(BuildContext context) {
    try {
      return context.read<ButterflyFileSystem>();
    } catch (_) {
      return null;
    }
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
    final future = widget.componentsFuture ?? _localComponentsFuture;

    return FutureBuilder<List<PackItem<ButterflyComponent>>>(
      future: future,
      builder: (context, snapshot) {
        final allComponents = snapshot.data ?? [];
        final packs = <String, String>{
          for (final item in allComponents)
            item.namespace: getPackDisplayName(item.pack, item.namespace),
        };
        String? activePack = widget.selectedPack ?? _localSelectedPack;
        final isLabelsTab = activePack == kQuickLabelsPackId;
        if (!isLabelsTab &&
            (activePack == null || !packs.containsKey(activePack))) {
          if (selectedComponent != null) {
            activePack = allComponents
                .firstWhereOrNull((e) => e.toNamed() == selectedComponent)
                ?.namespace;
          }
          activePack ??= packs.keys.firstOrNull;
        }
        final isRu =
            Localizations.maybeLocaleOf(context)?.languageCode.toLowerCase() ==
            'ru';

        final filteredComponents = allComponents.where((item) {
          if (activePack != null && item.namespace != activePack) {
            return false;
          }
          if (query.isEmpty) return true;
          final rawKey = item.key.toLowerCase();
          final label = formatStampLabel(item.key).toLowerCase();
          return rawKey.contains(query) || label.contains(query);
        }).toList();

        final byPinKey = {
          for (final item in allComponents) stampPinKey(item): item,
        };

        return ValueListenableBuilder<List<String>>(
          valueListenable: PinnedStampsStore.pinnedKeys,
          builder: (context, pinnedKeys, _) {
            final pinnedSet = pinnedKeys.toSet();
            final pinnedItems = [
              for (final key in pinnedKeys)
                if (byPinKey[key] != null) byPinKey[key]!,
            ];

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    widget.gridPadding,
                    widget.compact ? 4 : widget.gridPadding * 0.75,
                    widget.gridPadding,
                    isLabelsTab ? (widget.compact ? 4 : 6) : 0,
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ...packs.entries.map((entry) {
                          final isActive = entry.key == activePack;
                          return Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(999),
                              onTap: () {
                                if (activePack != entry.key &&
                                    _searchController.text.isNotEmpty) {
                                  _searchController.clear();
                                }
                                setState(() => _localSelectedPack = entry.key);
                                widget.onPackChanged?.call(entry.key);
                              },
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
                                  padding: EdgeInsets.symmetric(
                                    horizontal: widget.compact ? 8 : 10,
                                    vertical: widget.compact ? 3 : 5,
                                  ),
                                  child: Text(
                                    entry.value,
                                    style: TextStyle(
                                      fontSize: widget.compact ? 11 : 12,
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
                        }),
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: InkWell(
                            key: const Key('stamp-tab-quick-labels'),
                            borderRadius: BorderRadius.circular(999),
                            onTap: () {
                              setState(
                                () => _localSelectedPack = kQuickLabelsPackId,
                              );
                              widget.onPackChanged?.call(kQuickLabelsPackId);
                            },
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: isLabelsTab
                                    ? colors.accentSoft
                                    : colors.surfaceSunken,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: isLabelsTab
                                      ? colors.accent
                                      : colors.border,
                                ),
                              ),
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: widget.compact ? 8 : 10,
                                  vertical: widget.compact ? 3 : 5,
                                ),
                                child: Text(
                                  isRu ? 'Метки' : 'Labels',
                                  style: TextStyle(
                                    fontSize: widget.compact ? 11 : 12,
                                    fontWeight: isLabelsTab
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: isLabelsTab
                                        ? colors.accent
                                        : colors.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (isLabelsTab) ...[
                  Divider(height: 1, thickness: 1, color: colors.border),
                  Expanded(
                    child: QuickLabelsBar(
                      documentBloc: widget.documentBloc,
                      editorController: widget.editorController,
                      onExitTapeMode: widget.onExitTapeMode,
                      onLabelInserted: widget.onLabelInserted,
                      onLabelArmed: widget.onLabelArmed,
                      compact: widget.compact,
                    ),
                  ),
                ] else ...[
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      widget.gridPadding,
                      widget.compact ? 5 : 8,
                      widget.gridPadding,
                      widget.compact ? 5 : 8,
                    ),
                    child: TextField(
                      key: widget.searchFieldKey,
                      controller: _searchController,
                      style: TextStyle(
                        fontSize: widget.compact ? 11 : 12,
                        color: colors.textPrimary,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: AppLocalizations.of(context).search,
                        hintStyle: TextStyle(
                          fontSize: widget.compact ? 11 : 12,
                          color: colors.textTertiary,
                        ),
                        prefixIcon: Icon(
                          PhosphorIconsLight.magnifyingGlass,
                          size: widget.compact ? 13 : 15,
                          color: colors.textSecondary,
                        ),
                        prefixIconConstraints: widget.compact
                            ? const BoxConstraints(minWidth: 26, minHeight: 26)
                            : null,
                        suffixIcon: _searchController.text.isEmpty
                            ? null
                            : IconButton(
                                iconSize: widget.compact ? 13 : 15,
                                padding: EdgeInsets.zero,
                                constraints: widget.compact
                                    ? const BoxConstraints.tightFor(
                                        width: 24,
                                        height: 24,
                                      )
                                    : null,
                                onPressed: _searchController.clear,
                                icon: Icon(
                                  PhosphorIconsLight.x,
                                  color: colors.textSecondary,
                                ),
                              ),
                        filled: true,
                        fillColor: colors.surfaceSunken,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: widget.compact ? 6 : 8,
                          vertical: widget.compact ? 5 : 7,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: colors.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: colors.accent),
                        ),
                      ),
                    ),
                  ),
                  Divider(height: 1, thickness: 1, color: colors.border),
                  if (pinnedItems.isNotEmpty)
                    Container(
                      key: const Key('pinned-stamps-strip'),
                      padding: EdgeInsets.fromLTRB(
                        widget.gridPadding,
                        4,
                        widget.gridPadding,
                        5,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surfaceSunken,
                        border: Border(
                          bottom: BorderSide(color: colors.border),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              PhosphorIcon(
                                PhosphorIconsFill.star,
                                size: 10,
                                color: colors.accent,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Закреплённые',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: colors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          SizedBox(
                            height: 30,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: pinnedItems.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 4),
                              itemBuilder: (context, index) {
                                final item = pinnedItems[index];
                                final named = item.toNamed();
                                final isSelected = selectedComponent == named;
                                final pinKey = stampPinKey(item);
                                return Tooltip(
                                  message: formatStampLabel(item.key),
                                  child: DecoratedBox(
                                    key: Key('pinned-stamp-chip-${item.key}'),
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? colors.accentSoft
                                          : colors.surface,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: isSelected
                                            ? colors.accent
                                            : colors.border,
                                        width: isSelected ? 1.5 : 1,
                                      ),
                                    ),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: () {
                                        PendingQuickLabelController.instance
                                            .clear();
                                        widget.onSelected(
                                          widget.currentTool.copyWith(
                                            component: named,
                                          ),
                                        );
                                      },
                                      onLongPress: () =>
                                          PinnedStampsStore.toggle(pinKey),
                                      child: SizedBox(
                                        width: 30,
                                        height: 30,
                                        child: Center(
                                          child: ComponentThumbnail(
                                            component: item.item,
                                            size: 20,
                                            fallback: Icon(
                                              PhosphorIconsLight.selection,
                                              size: 14,
                                              color: colors.textSecondary,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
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
                            padding: EdgeInsets.all(widget.gridPadding),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: widget.crossAxisCount,
                                  mainAxisSpacing: widget.compact
                                      ? 4
                                      : widget.gridPadding * 0.65,
                                  crossAxisSpacing: widget.compact
                                      ? 4
                                      : widget.gridPadding * 0.65,
                                  childAspectRatio: widget.compact
                                      ? 0.88
                                      : 0.85,
                                ),
                            itemCount: filteredComponents.length,
                            itemBuilder: (context, index) {
                              final current = filteredComponents[index];
                              final named = current.toNamed();
                              final isSelected = selectedComponent == named;
                              final label = formatStampLabel(current.key);
                              final pinKey = stampPinKey(current);
                              final isPinned = pinnedSet.contains(pinKey);
                              return _StampGridTile(
                                component: current.item,
                                rawName: current.key,
                                label: label,
                                iconSize: widget.tileIconSize,
                                compact: widget.compact,
                                selected: isSelected,
                                pinned: isPinned,
                                colors: colors,
                                onTap: () {
                                  PendingQuickLabelController.instance.clear();
                                  widget.onSelected(
                                    widget.currentTool.copyWith(
                                      component: named,
                                    ),
                                  );
                                },
                                onTogglePin: () =>
                                    PinnedStampsStore.toggle(pinKey),
                              );
                            },
                          ),
                  ),
                ],
              ],
            );
          },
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
  final bool compact;
  final bool selected;
  final bool pinned;
  final NoteColors colors;
  final VoidCallback onTap;
  final VoidCallback onTogglePin;

  const _StampGridTile({
    required this.component,
    required this.rawName,
    required this.label,
    this.iconSize = 28,
    this.compact = false,
    required this.selected,
    required this.pinned,
    required this.colors,
    required this.onTap,
    required this.onTogglePin,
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
          borderRadius: BorderRadius.circular(compact ? 9 : 12),
          border: Border.all(
            color: selected ? colors.accent : colors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: InkWell(
                borderRadius: BorderRadius.circular(compact ? 9 : 12),
                onTap: onTap,
                onLongPress: onTogglePin,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    compact ? 3 : 6,
                    compact ? 5 : 8,
                    compact ? 3 : 6,
                    compact ? 3 : 6,
                  ),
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
                      SizedBox(height: compact ? 2 : 4),
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: compact ? 9.5 : 11,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: selected ? colors.accent : colors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 2,
              right: 2,
              child: GestureDetector(
                key: Key('stamp-pin-toggle-$rawName'),
                behavior: HitTestBehavior.opaque,
                onTap: onTogglePin,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: PhosphorIcon(
                    pinned ? PhosphorIconsFill.star : PhosphorIconsLight.star,
                    size: compact ? 11 : 13,
                    color: pinned ? colors.accent : colors.textTertiary,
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
