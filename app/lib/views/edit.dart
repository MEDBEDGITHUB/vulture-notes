import 'dart:async';
import 'dart:convert';

import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/helpers/color.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/models/eraser_filter.dart';
import 'package:butterfly/models/pill_tools_config.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly/views/app_bar.dart';
import 'package:butterfly/views/toolbar/components.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

export 'package:butterfly/theme_design.dart' show kToolbarStrokeWidthPresets;

/// Viewport width below which [EditToolbar] switches to its compact pill layout
/// so portrait mode and the 360 px side panel never clip controls.
const double kCompactPillWidthThreshold = 520.0;

/// One of the 3 customizable quick-access Pen preset slots in the floating pill.
///
/// When [rgb] is `null`, the slot resolves dynamically to a theme-adaptive
/// default color from [NoteColors] (ink, accent blue, or red).
class PenPresetSlot {
  final (int r, int g, int b)? rgb;
  final double strokeWidth;

  const PenPresetSlot({this.rgb, required this.strokeWidth});

  Color resolveColor(NoteColors noteColors, Brightness brightness, int index) {
    final custom = rgb;
    if (custom != null) {
      return Color.fromARGB(255, custom.$1, custom.$2, custom.$3);
    }
    return switch (index) {
      0 => noteColors.ink,
      1 => noteColors.accent,
      _ =>
        brightness == Brightness.dark
            ? NoteColors.inkRedDark
            : NoteColors.inkRedLight,
    };
  }

  Map<String, Object?> toJson() => {
    if (rgb != null) 'r': rgb!.$1,
    if (rgb != null) 'g': rgb!.$2,
    if (rgb != null) 'b': rgb!.$3,
    'w': strokeWidth,
  };

  static PenPresetSlot fromJson(
    Map<String, Object?> json,
    PenPresetSlot fallback,
  ) {
    final r = (json['r'] as num?)?.toInt();
    final g = (json['g'] as num?)?.toInt();
    final b = (json['b'] as num?)?.toInt();
    final w = (json['w'] as num?)?.toDouble() ?? fallback.strokeWidth;
    final hasRgb = r != null && g != null && b != null;
    return PenPresetSlot(
      rgb: hasRgb ? (r.clamp(0, 255), g.clamp(0, 255), b.clamp(0, 255)) : null,
      strokeWidth: w.clamp(0.5, 24.0),
    );
  }
}

/// Manages the 3 persisted quick Pen preset slots (`SharedPreferences`).
class PenPresetsController {
  static const String prefsKey = 'vulture_pen_presets';
  static const List<PenPresetSlot> defaultSlots = [
    PenPresetSlot(strokeWidth: 1.8),
    PenPresetSlot(strokeWidth: 2.2),
    PenPresetSlot(strokeWidth: 2.2),
  ];

  static final PenPresetsController instance = PenPresetsController._();
  PenPresetsController._();

  final ValueNotifier<List<PenPresetSlot>> slots = ValueNotifier(
    List<PenPresetSlot>.unmodifiable(defaultSlots),
  );
  bool _loaded = false;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List || decoded.length != defaultSlots.length) return;
      final parsed = <PenPresetSlot>[];
      for (var i = 0; i < defaultSlots.length; i++) {
        final item = decoded[i];
        if (item is Map) {
          parsed.add(
            PenPresetSlot.fromJson(
              item.cast<String, Object?>(),
              defaultSlots[i],
            ),
          );
        } else {
          parsed.add(defaultSlots[i]);
        }
      }
      slots.value = List<PenPresetSlot>.unmodifiable(parsed);
    } catch (_) {
      // Safe fallback when SharedPreferences is unavailable.
    }
  }

  Future<void> saveSlot(int index, SRGBColor color, double strokeWidth) async {
    if (index < 0 || index >= defaultSlots.length) return;
    final next = List<PenPresetSlot>.from(slots.value);
    next[index] = PenPresetSlot(
      rgb: (color.r, color.g, color.b),
      strokeWidth: strokeWidth.clamp(0.5, 24.0),
    );
    slots.value = List<PenPresetSlot>.unmodifiable(next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        prefsKey,
        jsonEncode(next.map((e) => e.toJson()).toList()),
      );
    } catch (_) {
      // Safe in-memory fallback when SharedPreferences is unavailable.
    }
  }

  @visibleForTesting
  void resetForTest({List<PenPresetSlot>? initial}) {
    _loaded = false;
    slots.value = List<PenPresetSlot>.unmodifiable(initial ?? defaultSlots);
  }
}

class EditToolbar extends StatefulWidget {
  final bool isMobile;
  final bool? centered;
  final Axis direction;
  final bool edgeAttached;
  final VoidCallback? onPinStamps;
  final bool isTapeModeActive;
  final VoidCallback? onToggleTapeMode;
  final VoidCallback? onExitTapeMode;
  final bool isZoomboxOpen;
  final VoidCallback? onToggleZoombox;
  final bool isAudioBarOpen;
  final VoidCallback? onToggleAudioBar;

  const EditToolbar({
    super.key,
    required this.isMobile,
    this.centered,
    this.direction = .horizontal,
    this.edgeAttached = false,
    this.onPinStamps,
    this.isTapeModeActive = false,
    this.onToggleTapeMode,
    this.onExitTapeMode,
    this.isZoomboxOpen = false,
    this.onToggleZoombox,
    this.isAudioBarOpen = false,
    this.onToggleAudioBar,
  });

  @override
  State<EditToolbar> createState() => _EditToolbarState();
}

class _EditToolbarState extends State<EditToolbar> {
  final ScrollController _scrollController = .new();
  final GlobalKey _fullscreenViewportKey = GlobalKey();
  bool _popoverOpen = false;

  @override
  void initState() {
    super.initState();
    EraserFilterController.instance.ensureLoaded();
    unawaited(PenPresetsController.instance.ensureLoaded());
    unawaited(PillToolsConfigStore.instance.ensureLoaded());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  bool _matchesSlot(Tool tool, PillToolId slot) => switch (slot) {
    PillToolId.pen =>
      tool is PenTool && !DocumentDefaults.isHighlighterTool(tool),
    PillToolId.highlighter => DocumentDefaults.isHighlighterTool(tool),
    PillToolId.eraser => tool is EraserTool,
    PillToolId.select => tool is SelectTool,
    PillToolId.shape => tool is ShapeTool,
    PillToolId.text => tool is LabelTool,
    PillToolId.stamp => tool is StampTool,
    PillToolId.spacer => tool is SpacerTool,
    PillToolId.ruler => tool is RulerTool,
    PillToolId.laser => tool is LaserTool,
    PillToolId.tape || PillToolId.zoombox || PillToolId.audio => false,
  };

  bool _slotSupportsPopover(PillToolId slot) => switch (slot) {
    PillToolId.pen ||
    PillToolId.highlighter ||
    PillToolId.eraser ||
    PillToolId.shape ||
    PillToolId.spacer => true,
    _ => false,
  };

  Tool _createDefaultToolForSlot(
    PillToolId slot,
    NoteColors colors,
    Brightness brightness,
  ) {
    final ink = srgbFromColor(colors.ink);
    final laserColor = srgbFromColor(
      brightness == Brightness.dark
          ? NoteColors.inkRedDark
          : NoteColors.inkRedLight,
    );
    return switch (slot) {
      PillToolId.pen => PenTool(
        id: createUniqueId(),
        property: DocumentDefaults.createBallpointPenProperty(ink),
      ),
      PillToolId.highlighter => PenTool(
        id: createUniqueId(),
        name: 'Highlighter',
        combinePaths: true,
        property: DocumentDefaults.createHighlighterProperty(),
      ),
      PillToolId.eraser => EraserTool(
        id: createUniqueId(),
        mode: EraserMode.path,
      ),
      PillToolId.select => SelectTool(
        id: createUniqueId(),
        mode: SelectMode.lasso,
      ),
      PillToolId.shape => ShapeTool(
        id: createUniqueId(),
        property: ShapeProperty(
          shape: const PathShape.rectangle(),
          strokeWidth: kDefaultBallpointStrokeWidth,
          paint: ElementPaint.solid(color: ink),
        ),
      ),
      PillToolId.text => LabelTool(id: createUniqueId(), foreground: ink),
      PillToolId.stamp => StampTool(id: createUniqueId()),
      PillToolId.spacer => SpacerTool(
        id: createUniqueId(),
        axis: Axis2D.vertical,
      ),
      PillToolId.ruler => RulerTool(id: createUniqueId()),
      PillToolId.laser => LaserTool(id: createUniqueId(), color: laserColor),
      PillToolId.tape || PillToolId.zoombox || PillToolId.audio => PenTool(
        id: createUniqueId(),
        property: DocumentDefaults.createBallpointPenProperty(ink),
      ),
    };
  }

  int _findSlotIndex(List<Tool> tools, PillToolId slot) =>
      tools.indexWhere((tool) => _matchesSlot(tool, slot));

  PillToolId? _activeSlotFor(Tool? tool) {
    if (tool == null) return null;
    for (final slot in PillToolId.values) {
      if (_matchesSlot(tool, slot)) return slot;
    }
    return null;
  }

  Future<void> _waitForToolCount(DocumentBloc bloc, int minCount) async {
    final current = bloc.state;
    if (current is DocumentLoadSuccess &&
        current.info.tools.length >= minCount) {
      return;
    }
    try {
      await bloc.stream
          .where(
            (s) => s is DocumentLoadSuccess && s.info.tools.length >= minCount,
          )
          .first
          .timeout(const Duration(milliseconds: 120));
    } catch (_) {
      // Best-effort wait; mock blocs in tests may update synchronously or omit stream events.
    }
  }

  Future<void> _onSlotPressed(
    BuildContext context,
    DocumentBloc bloc,
    EditorController cubit,
    List<Tool> tools,
    Tool? activeTool,
    PillToolId slot,
    NoteColors noteColors,
  ) async {
    final brightness = Theme.of(context).brightness;

    // Mode / panel toggles hosted by ProjectPage
    if (slot == PillToolId.tape) {
      PendingQuickLabelController.instance.clear();
      setState(() => _popoverOpen = false);
      widget.onToggleTapeMode?.call();
      return;
    }
    if (slot == PillToolId.zoombox) {
      setState(() => _popoverOpen = false);
      widget.onToggleZoombox?.call();
      return;
    }
    if (slot == PillToolId.audio) {
      setState(() => _popoverOpen = false);
      widget.onToggleAudioBar?.call();
      return;
    }

    // Any standard canvas tool exits Tape mode so ink is never intercepted.
    widget.onExitTapeMode?.call();

    if (slot == PillToolId.ruler) {
      setState(() => _popoverOpen = false);
      final rulerIndex = _findSlotIndex(tools, PillToolId.ruler);
      if (rulerIndex >= 0) {
        await cubit.toolCubit.changeTool(
          cubit,
          bloc,
          index: rulerIndex,
          context: context,
        );
        return;
      }
      final created = _createDefaultToolForSlot(
        PillToolId.ruler,
        noteColors,
        brightness,
      );
      bloc.add(ToolCreated(created));
      await _waitForToolCount(bloc, tools.length + 1);
      if (!context.mounted) return;
      await cubit.toolCubit.changeTool(
        cubit,
        bloc,
        index: tools.length,
        handler: Handler.fromTool(created),
        context: context,
      );
      return;
    }

    final currentSlot = widget.isTapeModeActive
        ? null
        : _activeSlotFor(activeTool);
    if (slot == PillToolId.stamp) {
      setState(() => _popoverOpen = false);
      var stampIndex = _findSlotIndex(tools, PillToolId.stamp);
      StampTool stampTool;
      if (stampIndex >= 0) {
        stampTool = tools[stampIndex] as StampTool;
        cubit.toolCubit.resetSelection();
        final alreadyActiveStamp =
            cubit.toolCubit.state.index == stampIndex &&
            cubit.toolCubit.state.temporaryHandler == null &&
            cubit.toolCubit.state.handler is StampHandler;
        if (!alreadyActiveStamp) {
          await cubit.toolCubit.changeTool(
            cubit,
            bloc,
            index: stampIndex,
            handler: Handler.fromTool(stampTool),
            context: context,
          );
        }
      } else {
        stampTool = _createDefaultToolForSlot(
          PillToolId.stamp,
          noteColors,
          brightness,
        ) as StampTool;
        bloc.add(ToolCreated(stampTool));
        await _waitForToolCount(bloc, tools.length + 1);
        stampIndex = tools.length;
        if (!context.mounted) return;
        await cubit.toolCubit.changeTool(
          cubit,
          bloc,
          index: stampIndex,
          handler: Handler.fromTool(stampTool),
          context: context,
        );
      }
      if (!context.mounted) return;
      await showStampPickerPopover(
        context,
        currentTool: stampTool,
        onExitTapeMode: widget.onExitTapeMode,
        onSelected: (updated) {
          PendingQuickLabelController.instance.clear();
          widget.onExitTapeMode?.call();
          final latestState = bloc.state;
          final latestTools = latestState is DocumentLoadSuccess
              ? latestState.info.tools
              : tools;
          final latestStampIndex = _findSlotIndex(
            latestTools,
            PillToolId.stamp,
          );
          final targetTool = latestStampIndex >= 0
              ? (latestTools[latestStampIndex] as StampTool).copyWith(
                  component: updated.component,
                )
              : updated;
          bloc.add(ToolsChanged([targetTool]));
          final effectiveIndex = latestStampIndex >= 0
              ? latestStampIndex
              : stampIndex;
          final alreadyOnStamp =
              cubit.toolCubit.state.index == effectiveIndex &&
              cubit.toolCubit.state.temporaryHandler == null &&
              cubit.toolCubit.state.handler is StampHandler;
          if (alreadyOnStamp) {
            (cubit.toolCubit.state.handler as StampHandler).data = targetTool;
          } else {
            cubit.toolCubit.resetSelection();
            unawaited(
              cubit.toolCubit.changeTool(
                cubit,
                bloc,
                index: effectiveIndex,
                handler: Handler.fromTool(targetTool),
                context: context,
              ),
            );
          }
        },
        onPin: widget.onPinStamps,
      );
      return;
    }

    PendingQuickLabelController.instance.clear();

    if (currentSlot == slot) {
      if (_slotSupportsPopover(slot)) {
        setState(() => _popoverOpen = !_popoverOpen);
      }
      return;
    }

    setState(() => _popoverOpen = false);
    final existingIndex = _findSlotIndex(tools, slot);
    if (existingIndex >= 0) {
      cubit.toolCubit.resetSelection();
      await cubit.toolCubit.changeTool(
        cubit,
        bloc,
        index: existingIndex,
        context: context,
      );
      return;
    }

    final created = _createDefaultToolForSlot(slot, noteColors, brightness);
    bloc.add(ToolCreated(created));
    await _waitForToolCount(bloc, tools.length + 1);
    if (!context.mounted) return;
    await cubit.toolCubit.changeTool(
      cubit,
      bloc,
      index: tools.length,
      handler: Handler.fromTool(created),
      context: context,
    );
  }

  SRGBColor? _toolColor(Tool? tool) => switch (tool) {
    PenTool e => e.property.paint.previewColor,
    ShapeTool e => e.property.paint.previewColor,
    PolygonTool e => e.property.paint.previewColor,
    LabelTool e => e.foreground,
    LaserTool e => e.color,
    _ => null,
  };

  double? _toolStrokeWidth(Tool? tool) => switch (tool) {
    PenTool e => e.property.strokeWidth,
    ShapeTool e => e.property.strokeWidth,
    PolygonTool e => e.property.strokeWidth,
    EraserTool e => e.strokeWidth,
    _ => null,
  };

  void _applyColorToTool(
    DocumentBloc bloc,
    EditorController cubit,
    List<Tool> tools,
    Tool? activeTool,
    SRGBColor color,
  ) {
    final target = activeTool;
    Tool? updated;
    int? switchToIndex;
    if (target is PenTool) {
      final alpha = DocumentDefaults.isHighlighterTool(target)
          ? (color.a < 255 ? color.a : target.property.paint.previewColor.a)
          : 255;
      updated = target.copyWith(
        property: target.property.copyWith(
          paint: ElementPaint.solid(
            color: color.withValues(a: alpha),
            blur: target.property.paint.blur,
          ),
        ),
      );
    } else if (target is ShapeTool) {
      updated = target.copyWith(
        property: target.property.copyWith(
          paint: ElementPaint.solid(
            color: color.withValues(a: 255),
            blur: target.property.paint.blur,
          ),
        ),
      );
    } else if (target is PolygonTool) {
      updated = target.copyWith(
        property: target.property.copyWith(
          paint: ElementPaint.solid(
            color: color.withValues(a: 255),
            blur: target.property.paint.blur,
          ),
        ),
      );
    } else if (target is LabelTool) {
      updated = target.copyWith(foreground: color.withValues(a: 255));
    } else if (target is LaserTool) {
      updated = target.copyWith(color: color.withValues(a: 255));
    } else {
      final penIndex = _findSlotIndex(tools, PillToolId.pen);
      if (penIndex >= 0) {
        final pen = tools[penIndex] as PenTool;
        updated = pen.copyWith(
          property: pen.property.copyWith(
            paint: ElementPaint.solid(
              color: color.withValues(a: 255),
              blur: pen.property.paint.blur,
            ),
          ),
        );
        switchToIndex = penIndex;
      }
    }
    if (updated != null) {
      PendingQuickLabelController.instance.clear();
      widget.onExitTapeMode?.call();
      bloc.add(ToolsChanged([updated]));
      if (switchToIndex != null) {
        unawaited(
          cubit.toolCubit.changeTool(
            cubit,
            bloc,
            index: switchToIndex,
            handler: Handler.fromTool(updated),
          ),
        );
      } else if (cubit.toolCubit.state.temporaryHandler != null) {
        unawaited(
          cubit.toolCubit.changeTool(
            cubit,
            bloc,
            index: cubit.toolCubit.state.index,
            handler: Handler.fromTool(updated),
          ),
        );
      } else if (cubit.toolCubit.state.handler.data.runtimeType ==
          updated.runtimeType) {
        cubit.toolCubit.state.handler.data = updated;
      }
    }
  }

  void _applyStrokeWidthToTool(
    DocumentBloc bloc,
    EditorController cubit,
    List<Tool> tools,
    Tool? activeTool,
    double width,
  ) {
    final target = activeTool;
    Tool? updated;
    int? switchToIndex;
    if (target is PenTool) {
      updated = target.copyWith(
        property: target.property.copyWith(strokeWidth: width),
      );
    } else if (target is ShapeTool) {
      updated = target.copyWith(
        property: target.property.copyWith(strokeWidth: width),
      );
    } else if (target is PolygonTool) {
      updated = target.copyWith(
        property: target.property.copyWith(strokeWidth: width),
      );
    } else if (target is EraserTool) {
      updated = target.copyWith(strokeWidth: width);
    } else {
      final penIndex = _findSlotIndex(tools, PillToolId.pen);
      if (penIndex >= 0) {
        final pen = tools[penIndex] as PenTool;
        updated = pen.copyWith(
          property: pen.property.copyWith(strokeWidth: width),
        );
        switchToIndex = penIndex;
      }
    }
    if (updated != null) {
      PendingQuickLabelController.instance.clear();
      widget.onExitTapeMode?.call();
      bloc.add(ToolsChanged([updated]));
      if (switchToIndex != null) {
        unawaited(
          cubit.toolCubit.changeTool(
            cubit,
            bloc,
            index: switchToIndex,
            handler: Handler.fromTool(updated),
          ),
        );
      } else if (cubit.toolCubit.state.temporaryHandler != null) {
        unawaited(
          cubit.toolCubit.changeTool(
            cubit,
            bloc,
            index: cubit.toolCubit.state.index,
            handler: Handler.fromTool(updated),
          ),
        );
      } else if (cubit.toolCubit.state.handler.data.runtimeType ==
          updated.runtimeType) {
        cubit.toolCubit.state.handler.data = updated;
      }
    }
  }

  Future<void> _openColorPaletteDialog(
    BuildContext context,
    DocumentBloc bloc,
    EditorController cubit,
    List<Tool> tools,
    Tool? activeTool,
    NoteColors noteColors,
  ) async {
    final settingsCubit = context.read<SettingsCubit>();
    final currentColor =
        _toolColor(activeTool) ?? srgbFromColor(noteColors.ink);
    final response = await showDialog<ColorPickerResponse<void>>(
      context: context,
      builder: (context) => ColorPicker<void>(
        value: currentColor,
        suggested: settingsCubit.state.recentColors,
      ),
    );
    if (response == null || !context.mounted) return;
    final picked = response.toSRGB();
    settingsCubit.addRecentColors(picked);
    _applyColorToTool(bloc, cubit, tools, activeTool, picked);
  }

  List<Color> _quickColorsFor(
    BuildContext context,
    NoteColors noteColors,
    Tool? activeTool,
  ) {
    if (activeTool != null && DocumentDefaults.isHighlighterTool(activeTool)) {
      return const [
        NoteColors.highlighterYellow,
        NoteColors.highlighterBlue,
        NoteColors.highlighterPink,
      ];
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return [
      noteColors.ink,
      noteColors.accent,
      isDark ? NoteColors.inkRedDark : NoteColors.inkRedLight,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final toolbar = Directionality(
      textDirection: .ltr,
      child: BlocBuilder<DocumentBloc, DocumentState>(
        builder: (context, state) {
          if (state is! DocumentLoadSuccess) return const SizedBox.shrink();
          final tools = state.info.tools;

          return BlocBuilder<ToolCubit, ToolRuntimeState>(
            buildWhen: (previous, current) =>
                previous.index != current.index ||
                previous.handler != current.handler ||
                previous.handler.data != current.handler.data ||
                previous.temporaryHandler != current.temporaryHandler ||
                previous.toggleableHandlers != current.toggleableHandlers,
            builder: (context, toolState) =>
                BlocBuilder<DocumentSaveCubit, DocumentSaveState>(
                  buildWhen: (previous, current) =>
                      previous.embedding != current.embedding ||
                      previous.fullScreen != current.fullScreen,
                  builder: (context, saveState) {
                    if (saveState.embedding?.editable == false) {
                      return const SizedBox.shrink();
                    }
                    final noteColors = NoteColors.of(context);
                    final bloc = context.read<DocumentBloc>();
                    final cubit = context.read<EditorController>();
                    final windowState = context.watch<WindowCubit>().state;
                    final hasFullScreenMenu =
                        windowState.fullScreen || saveState.fullScreen;
                    final activeIndex = toolState.index;
                    final activeTool =
                        activeIndex != null &&
                            activeIndex >= 0 &&
                            activeIndex < tools.length
                        ? tools[activeIndex]
                        : tools.firstOrNull;
                    final activeSlot = _activeSlotFor(activeTool);
                    final isRulerActive = toolState.toggleableHandlers.values
                        .any((h) => h is RulerHandler);
                    final showPopover =
                        _popoverOpen &&
                        !widget.isTapeModeActive &&
                        activeTool != null &&
                        activeSlot != null &&
                        _slotSupportsPopover(activeSlot);

                    return LayoutBuilder(
                      builder: (context, constraints) {
                        Widget? popoverWidget;
                        if (showPopover) {
                          final popoverContent = Padding(
                            padding: const EdgeInsets.only(top: kSpace2),
                            child: _NotewiseToolSettingsPopover(
                              tool: activeTool,
                              noteColors: noteColors,
                              quickColors: _quickColorsFor(
                                context,
                                noteColors,
                                activeTool,
                              ),
                              activeColor: _toolColor(activeTool),
                              onPickColor: (color) => _applyColorToTool(
                                bloc,
                                cubit,
                                tools,
                                activeTool,
                                color,
                              ),
                              onOpenColorPalette: () => _openColorPaletteDialog(
                                context,
                                bloc,
                                cubit,
                                tools,
                                activeTool,
                                noteColors,
                              ),
                              onChanged: (updated) {
                                bloc.add(ToolsChanged([updated]));
                              },
                              onClose: () =>
                                  setState(() => _popoverOpen = false),
                            ),
                          );
                          popoverWidget = constraints.hasBoundedHeight
                              ? Flexible(
                                  fit: FlexFit.loose,
                                  child: popoverContent,
                                )
                              : popoverContent;
                        }

                        final maxWidth = constraints.maxWidth.isFinite
                            ? constraints.maxWidth
                            : MediaQuery.sizeOf(context).width;
                        final compactPill =
                            maxWidth < kCompactPillWidthThreshold;

                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            ListenableBuilder(
                              listenable: PillToolsConfigStore.instance,
                              builder: (context, _) => _buildPill(
                                context: context,
                                bloc: bloc,
                                cubit: cubit,
                                tools: tools,
                                activeTool: activeTool,
                                activeSlot: activeSlot,
                                isRulerActive: isRulerActive,
                                noteColors: noteColors,
                                hasFullScreenMenu: hasFullScreenMenu,
                                compact: compactPill,
                              ),
                            ),
                            ?popoverWidget,
                          ],
                        );
                      },
                    );
                  },
                ),
          );
        },
      ),
    );
    return widget.edgeAttached
        ? MenuTheme(data: kFloatingEditorMenuTheme, child: toolbar)
        : toolbar;
  }

  Widget _buildPill({
    required BuildContext context,
    required DocumentBloc bloc,
    required EditorController cubit,
    required List<Tool> tools,
    required Tool? activeTool,
    required PillToolId? activeSlot,
    required bool isRulerActive,
    required NoteColors noteColors,
    required bool hasFullScreenMenu,
    required bool compact,
  }) {
    final l10n = AppLocalizations.of(context);
    final brightness = Theme.of(context).brightness;
    final quickColors = _quickColorsFor(context, noteColors, activeTool);
    final activeColor = _toolColor(activeTool);
    final activeWidth = _toolStrokeWidth(activeTool);
    final isRu =
        Localizations.maybeLocaleOf(context)?.languageCode.toLowerCase() ==
        'ru';

    final enabledSet = PillToolsConfigStore.instance.enabledTools;

    final allToolSpecs = _buildAllToolSpecs(l10n);
    final visibleSpecs = [
      for (final spec in allToolSpecs)
        if (enabledSet.contains(spec.slot)) spec,
    ];

    bool isSlotSelected(PillToolId slot) => switch (slot) {
      PillToolId.tape => widget.isTapeModeActive,
      PillToolId.zoombox => widget.isZoomboxOpen,
      PillToolId.audio => widget.isAudioBarOpen,
      PillToolId.ruler => isRulerActive,
      _ => !widget.isTapeModeActive && activeSlot == slot,
    };

    const dotVisualSizes = [6.0, 10.0, 14.0];

    return DecoratedBox(
      key: const Key('edit-toolbar-surface'),
      decoration: notewisePillDecoration(noteColors),
      child: Material(
        key: const Key('notewise-pill-toolbar'),
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(kNotewisePillRadius),
        clipBehavior: Clip.antiAlias,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Flexible(
              child: SingleChildScrollView(
                controller: _scrollController,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(
                  kSpace3,
                  kSpace1,
                  kSpace1,
                  kSpace1,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Enabled tools (core 7 by default, plus any opt-in study/extra tools)
                    for (final spec in visibleSpecs)
                      _PillToolButton(
                        key: spec.key,
                        tooltip: spec.tooltip,
                        icon: isSlotSelected(spec.slot)
                            ? spec.activeIcon
                            : spec.icon,
                        selected: isSlotSelected(spec.slot),
                        noteColors: noteColors,
                        onPressed: () => _onSlotPressed(
                          context,
                          bloc,
                          cubit,
                          tools,
                          activeTool,
                          spec.slot,
                          noteColors,
                        ),
                      ),

                    _PillDivider(color: noteColors.border),

                    if (compact)
                      _PillCompactStyleButton(
                        key: const Key('pill-compact-style-button'),
                        color: activeColor != null
                            ? activeColor.toColor()
                            : noteColors.ink,
                        strokeWidth:
                            activeWidth ?? kDefaultBallpointStrokeWidth,
                        selected: _popoverOpen,
                        noteColors: noteColors,
                        tooltip: isRu ? 'Цвет и толщина' : 'Color & stroke',
                        onTap: () {
                          if (activeSlot != null &&
                              !widget.isTapeModeActive &&
                              _slotSupportsPopover(activeSlot)) {
                            setState(() => _popoverOpen = !_popoverOpen);
                          } else {
                            _onSlotPressed(
                              context,
                              bloc,
                              cubit,
                              tools,
                              activeTool,
                              PillToolId.pen,
                              noteColors,
                            );
                          }
                        },
                      )
                    else ...[
                      // 3 customizable Pen preset slots (1-tap apply, long-press save)
                      ValueListenableBuilder<List<PenPresetSlot>>(
                        valueListenable: PenPresetsController.instance.slots,
                        builder: (context, penSlots, _) {
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (var i = 0; i < penSlots.length; i++)
                                Builder(
                                  builder: (context) {
                                    final preset = penSlots[i];
                                    final slotColor = preset.resolveColor(
                                      noteColors,
                                      brightness,
                                      i,
                                    );
                                    final isActivePreset =
                                        !widget.isTapeModeActive &&
                                        activeSlot == PillToolId.pen &&
                                        activeColor != null &&
                                        _colorsMatch(
                                          activeColor,
                                          srgbFromColor(slotColor),
                                        ) &&
                                        activeWidth != null &&
                                        (activeWidth - preset.strokeWidth)
                                                .abs() <
                                            0.25;
                                    return _PillPenPresetButton(
                                      key: Key('pill-pen-slot-$i'),
                                      color: slotColor,
                                      strokeWidth: preset.strokeWidth,
                                      selected: isActivePreset,
                                      noteColors: noteColors,
                                      tooltip: isRu
                                          ? 'Ручка ${i + 1} (${preset.strokeWidth.toStringAsFixed(1)} px · удержание сохраняет)'
                                          : 'Pen ${i + 1} (${preset.strokeWidth.toStringAsFixed(1)} px · long-press to save)',
                                      onTap: () => _applyPenPresetSlot(
                                        context: context,
                                        bloc: bloc,
                                        cubit: cubit,
                                        tools: tools,
                                        noteColors: noteColors,
                                        color: slotColor,
                                        strokeWidth: preset.strokeWidth,
                                      ),
                                      onLongPress: () => _saveCurrentPenToSlot(
                                        context: context,
                                        tools: tools,
                                        activeTool: activeTool,
                                        noteColors: noteColors,
                                        slotIndex: i,
                                      ),
                                    );
                                  },
                                ),
                            ],
                          );
                        },
                      ),

                      _PillDivider(color: noteColors.border),

                      // 3 quick color dots + palette button
                      for (var i = 0; i < quickColors.length; i++)
                        _PillColorDot(
                          key: Key('pill-color-dot-$i'),
                          color: quickColors[i],
                          selected:
                              activeColor != null &&
                              _colorsMatch(
                                activeColor,
                                srgbFromColor(quickColors[i]),
                              ),
                          noteColors: noteColors,
                          onTap: () => _applyColorToTool(
                            bloc,
                            cubit,
                            tools,
                            activeTool,
                            srgbFromColor(quickColors[i]),
                          ),
                        ),
                      IconButton(
                        key: const Key('pill-color-palette-button'),
                        tooltip: l10n.colorToolbar,
                        constraints: const BoxConstraints.tightFor(
                          width: 34,
                          height: 34,
                        ),
                        padding: EdgeInsets.zero,
                        icon: PhosphorIcon(
                          PhosphorIconsLight.palette,
                          size: 18,
                          color: noteColors.textSecondary,
                        ),
                        onPressed: () => _openColorPaletteDialog(
                          context,
                          bloc,
                          cubit,
                          tools,
                          activeTool,
                          noteColors,
                        ),
                      ),

                      _PillDivider(color: noteColors.border),

                      // 3 quick stroke width dots (1.5, 3.0, 6.0)
                      for (
                        var i = 0;
                        i < kToolbarStrokeWidthPresets.length;
                        i++
                      )
                        _PillWidthDot(
                          key: Key('pill-width-dot-$i'),
                          strokeWidth: kToolbarStrokeWidthPresets[i],
                          visualDiameter: dotVisualSizes[i],
                          selected:
                              activeWidth != null &&
                              (activeWidth - kToolbarStrokeWidthPresets[i])
                                      .abs() <
                                  0.25,
                          noteColors: noteColors,
                          onTap: () => _applyStrokeWidthToTool(
                            bloc,
                            cubit,
                            tools,
                            activeTool,
                            kToolbarStrokeWidthPresets[i],
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),

            _PillDivider(color: noteColors.border),

            Padding(
              padding: EdgeInsets.only(
                top: kSpace1,
                bottom: kSpace1,
                right: hasFullScreenMenu ? 0 : kSpace3,
              ),
              child: Tooltip(
                message: 'Настройка панели',
                child: InkWell(
                  key: const Key('pill-customize-button'),
                  onTap: () => _openCustomizeSheet(context, l10n),
                  borderRadius: BorderRadius.circular(18),
                  child: Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: noteColors.surfaceSunken,
                      shape: BoxShape.circle,
                      border: Border.all(color: noteColors.border),
                    ),
                    child: PhosphorIcon(
                      PhosphorIconsLight.plus,
                      size: 17,
                      color: noteColors.textPrimary,
                    ),
                  ),
                ),
              ),
            ),

            if (hasFullScreenMenu) ...[
              _PillDivider(color: noteColors.border),
              Padding(
                padding: const EdgeInsets.only(
                  top: kSpace1,
                  bottom: kSpace1,
                  right: kSpace2,
                ),
                child: MainPopupMenu(
                  viewportKey: _fullscreenViewportKey,
                  isLarge: !widget.isMobile,
                  floating: widget.edgeAttached,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<
    ({
      PillToolId slot,
      Key key,
      PhosphorIconData icon,
      PhosphorIconData activeIcon,
      String tooltip,
      String sheetLabel,
    })
  >
  _buildAllToolSpecs(AppLocalizations l10n) => [
    (
      slot: PillToolId.pen,
      key: const Key('pill-tool-pen'),
      icon: PhosphorIconsLight.pen,
      activeIcon: PhosphorIconsFill.pen,
      tooltip: l10n.pen,
      sheetLabel: 'Ручка',
    ),
    (
      slot: PillToolId.highlighter,
      key: const Key('pill-tool-highlighter'),
      icon: PhosphorIconsLight.highlighter,
      activeIcon: PhosphorIconsFill.highlighter,
      tooltip: 'Highlighter',
      sheetLabel: 'Маркер',
    ),
    (
      slot: PillToolId.eraser,
      key: const Key('pill-tool-eraser'),
      icon: PhosphorIconsLight.eraser,
      activeIcon: PhosphorIconsFill.eraser,
      tooltip: l10n.eraser,
      sheetLabel: 'Ластик',
    ),
    (
      slot: PillToolId.select,
      key: const Key('pill-tool-select'),
      icon: PhosphorIconsLight.lasso,
      activeIcon: PhosphorIconsFill.lasso,
      tooltip: l10n.select,
      sheetLabel: 'Лассо',
    ),
    (
      slot: PillToolId.shape,
      key: const Key('pill-tool-shape'),
      icon: PhosphorIconsLight.shapes,
      activeIcon: PhosphorIconsFill.shapes,
      tooltip: l10n.shape,
      sheetLabel: 'Фигуры',
    ),
    (
      slot: PillToolId.text,
      key: const Key('pill-tool-text'),
      icon: PhosphorIconsLight.textT,
      activeIcon: PhosphorIconsFill.textT,
      tooltip: l10n.label,
      sheetLabel: 'Текст',
    ),
    (
      slot: PillToolId.stamp,
      key: const Key('pill-tool-stamp'),
      icon: PhosphorIconsLight.stamp,
      activeIcon: PhosphorIconsFill.stamp,
      tooltip: l10n.stamp,
      sheetLabel: 'Штампы',
    ),
    (
      slot: PillToolId.tape,
      key: const Key('pill-tool-tape'),
      icon: PhosphorIconsLight.bandaids,
      activeIcon: PhosphorIconsFill.bandaids,
      tooltip: 'Лента',
      sheetLabel: 'Лента',
    ),
    (
      slot: PillToolId.spacer,
      key: const Key('pill-tool-spacer'),
      icon: PhosphorIconsLight.splitVertical,
      activeIcon: PhosphorIconsFill.splitVertical,
      tooltip: 'Отступ',
      sheetLabel: 'Отступ',
    ),
    (
      slot: PillToolId.zoombox,
      key: const Key('pill-tool-zoombox'),
      icon: PhosphorIconsLight.magnifyingGlassPlus,
      activeIcon: PhosphorIconsFill.magnifyingGlassPlus,
      tooltip: 'Лупа',
      sheetLabel: 'Лупа',
    ),
    (
      slot: PillToolId.ruler,
      key: const Key('pill-tool-ruler'),
      icon: PhosphorIconsLight.ruler,
      activeIcon: PhosphorIconsFill.ruler,
      tooltip: 'Линейка',
      sheetLabel: 'Линейка',
    ),
    (
      slot: PillToolId.laser,
      key: const Key('pill-tool-laser'),
      icon: PhosphorIconsLight.cursor,
      activeIcon: PhosphorIconsFill.cursor,
      tooltip: 'Лазер',
      sheetLabel: 'Лазер',
    ),
    (
      slot: PillToolId.audio,
      key: const Key('pill-tool-audio'),
      icon: PhosphorIconsLight.microphone,
      activeIcon: PhosphorIconsFill.microphone,
      tooltip: 'Аудио',
      sheetLabel: 'Аудио',
    ),
  ];

  Future<void> _openCustomizeSheet(
    BuildContext context,
    AppLocalizations l10n,
  ) async {
    setState(() => _popoverOpen = false);
    final specsBySlot = {
      for (final spec in _buildAllToolSpecs(l10n)) spec.slot: spec,
    };
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final noteColors = NoteColors.of(sheetContext);
        final maxHeight = (MediaQuery.sizeOf(sheetContext).height * 0.78).clamp(
          280.0,
          620.0,
        );
        return SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 460, maxHeight: maxHeight),
              child: DecoratedBox(
                key: const Key('pill-customize-sheet'),
                decoration: BoxDecoration(
                  color: noteColors.surface,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(kRadiusPanel),
                  ),
                  border: Border.all(color: noteColors.border),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: ListenableBuilder(
                    listenable: PillToolsConfigStore.instance,
                    builder: (context, _) {
                      final store = PillToolsConfigStore.instance;
                      final enabledCount = store.enabledTools.length;

                      Widget buildRow(PillToolId id) {
                        final spec = specsBySlot[id]!;
                        final isOn = store.isEnabled(id);
                        final canTurnOff = !isOn || enabledCount > 1;
                        return InkWell(
                          key: Key('pill-customize-row-${id.name}'),
                          onTap: canTurnOff
                              ? () => unawaited(store.toggle(id))
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: kSpace4,
                              vertical: kSpace2,
                            ),
                            child: Row(
                              children: [
                                PhosphorIcon(
                                  isOn ? spec.activeIcon : spec.icon,
                                  size: 20,
                                  color: isOn
                                      ? noteColors.accent
                                      : noteColors.textSecondary,
                                ),
                                const SizedBox(width: kSpace3),
                                Expanded(
                                  child: Text(
                                    spec.sheetLabel,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                      color: noteColors.textPrimary,
                                    ),
                                  ),
                                ),
                                Switch(
                                  key: Key('pill-customize-switch-${id.name}'),
                                  value: isOn,
                                  onChanged: canTurnOff
                                      ? (value) => unawaited(
                                          store.setEnabled(id, value),
                                        )
                                      : null,
                                  activeThumbColor: noteColors.surface,
                                  activeTrackColor: noteColors.accent,
                                  inactiveThumbColor: noteColors.surface,
                                  inactiveTrackColor: noteColors.border,
                                  trackOutlineColor: WidgetStatePropertyAll(
                                    isOn
                                        ? noteColors.accent
                                        : noteColors.border,
                                  ),
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                              ],
                            ),
                          ),
                        );
                      }

                      Widget buildSectionHeader(String title) => Padding(
                        padding: const EdgeInsets.fromLTRB(
                          kSpace4,
                          kSpace3,
                          kSpace4,
                          kSpace1,
                        ),
                        child: Text(
                          title,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: noteColors.textSecondary,
                          ),
                        ),
                      );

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
                                Expanded(
                                  child: Text(
                                    'Настройка панели',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: noteColors.textPrimary,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  key: const Key('pill-customize-reset'),
                                  onPressed: () =>
                                      unawaited(store.resetToDefaults()),
                                  child: Text(
                                    'Сбросить',
                                    style: TextStyle(color: noteColors.accent),
                                  ),
                                ),
                                IconButton(
                                  key: const Key('pill-customize-close'),
                                  onPressed: () =>
                                      Navigator.of(sheetContext).pop(),
                                  icon: PhosphorIcon(
                                    PhosphorIconsLight.x,
                                    size: 18,
                                    color: noteColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Divider(height: 1, color: noteColors.border),
                          Flexible(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.only(bottom: kSpace4),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  buildSectionHeader('Основные'),
                                  for (final id
                                      in PillToolsConfigStore.coreTools)
                                    buildRow(id),
                                  Divider(
                                    height: kSpace3,
                                    color: noteColors.border,
                                  ),
                                  buildSectionHeader('Учёба и дополнительно'),
                                  for (final id
                                      in PillToolsConfigStore.extraTools)
                                    buildRow(id),
                                ],
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _applyPenPresetSlot({
    required BuildContext context,
    required DocumentBloc bloc,
    required EditorController cubit,
    required List<Tool> tools,
    required NoteColors noteColors,
    required Color color,
    required double strokeWidth,
  }) async {
    PendingQuickLabelController.instance.clear();
    widget.onExitTapeMode?.call();
    setState(() => _popoverOpen = false);
    final srgb = srgbFromColor(color).withValues(a: 255);
    var penIndex = _findSlotIndex(tools, PillToolId.pen);
    PenTool updated;
    if (penIndex >= 0) {
      final pen = tools[penIndex] as PenTool;
      updated = pen.copyWith(
        property: pen.property.copyWith(
          strokeWidth: strokeWidth,
          paint: ElementPaint.solid(color: srgb, blur: pen.property.paint.blur),
        ),
      );
      bloc.add(ToolsChanged([updated]));
    } else {
      final created = _createDefaultToolForSlot(
        PillToolId.pen,
        noteColors,
        Theme.of(context).brightness,
      ) as PenTool;
      updated = created.copyWith(
        property: created.property.copyWith(
          strokeWidth: strokeWidth,
          paint: ElementPaint.solid(
            color: srgb,
            blur: created.property.paint.blur,
          ),
        ),
      );
      bloc.add(ToolCreated(updated));
      penIndex = tools.length;
    }
    cubit.toolCubit.resetSelection();
    final alreadyOnPen =
        cubit.toolCubit.state.index == penIndex &&
        cubit.toolCubit.state.temporaryHandler == null &&
        cubit.toolCubit.state.handler is PenHandler;
    if (alreadyOnPen) {
      cubit.toolCubit.state.handler.data = updated;
    } else {
      await cubit.toolCubit.changeTool(
        cubit,
        bloc,
        index: penIndex,
        handler: Handler.fromTool(updated),
        context: context,
      );
    }
  }

  Future<void> _saveCurrentPenToSlot({
    required BuildContext context,
    required List<Tool> tools,
    required Tool? activeTool,
    required NoteColors noteColors,
    required int slotIndex,
  }) async {
    PenTool? pen;
    if (activeTool is PenTool &&
        !DocumentDefaults.isHighlighterTool(activeTool)) {
      pen = activeTool;
    } else {
      final penIndex = _findSlotIndex(tools, PillToolId.pen);
      if (penIndex >= 0) {
        pen = tools[penIndex] as PenTool;
      }
    }
    final color =
        pen?.property.paint.previewColor ?? srgbFromColor(noteColors.ink);
    final width = pen?.property.strokeWidth ?? kDefaultBallpointStrokeWidth;
    await PenPresetsController.instance.saveSlot(slotIndex, color, width);
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger != null) {
      final isRu =
          Localizations.maybeLocaleOf(context)?.languageCode.toLowerCase() ==
          'ru';
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(milliseconds: 1400),
            content: Text(
              isRu
                  ? 'Слот ручки ${slotIndex + 1} сохранён'
                  : 'Pen slot ${slotIndex + 1} saved',
            ),
          ),
        );
    }
  }

  bool _colorsMatch(SRGBColor a, SRGBColor b) =>
      a.r == b.r && a.g == b.g && a.b == b.b;
}

class _PillDivider extends StatelessWidget {
  final Color color;

  const _PillDivider({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 22,
      margin: const EdgeInsets.symmetric(horizontal: kSpace2),
      color: color,
    );
  }
}

class _PillPenPresetButton extends StatelessWidget {
  final Color color;
  final double strokeWidth;
  final bool selected;
  final NoteColors noteColors;
  final String tooltip;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _PillPenPresetButton({
    super.key,
    required this.color,
    required this.strokeWidth,
    required this.selected,
    required this.noteColors,
    required this.tooltip,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final barWidth = (strokeWidth * 3.0).clamp(6.0, 16.0);
    final barHeight = (strokeWidth * 0.85).clamp(2.0, 4.5);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1),
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            width: 34,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? noteColors.accentSoft : Colors.transparent,
              borderRadius: BorderRadius.circular(18),
              border: selected ? Border.all(color: noteColors.accent) : null,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                PhosphorIcon(
                  selected
                      ? PhosphorIconsFill.penNibStraight
                      : PhosphorIconsLight.penNibStraight,
                  size: 16,
                  color: color,
                ),
                const SizedBox(height: 2),
                Container(
                  width: barWidth,
                  height: barHeight,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(999),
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

class _PillCompactStyleButton extends StatelessWidget {
  final Color color;
  final double strokeWidth;
  final bool selected;
  final NoteColors noteColors;
  final String tooltip;
  final VoidCallback onTap;

  const _PillCompactStyleButton({
    super.key,
    required this.color,
    required this.strokeWidth,
    required this.selected,
    required this.noteColors,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final dotSize = (strokeWidth * 1.4 + 4.0).clamp(6.0, 14.0);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: selected ? noteColors.accentSoft : noteColors.surfaceSunken,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected ? noteColors.accent : noteColors.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(color: noteColors.border),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                width: dotSize,
                height: dotSize,
                decoration: BoxDecoration(
                  color: noteColors.textPrimary,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PillToolButton extends StatelessWidget {
  final String tooltip;
  final PhosphorIconData icon;
  final bool selected;
  final NoteColors noteColors;
  final VoidCallback onPressed;

  const _PillToolButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.selected,
    required this.noteColors,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(20),
          child: Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? noteColors.accentSoft : Colors.transparent,
              borderRadius: BorderRadius.circular(20),
              border: selected ? Border.all(color: noteColors.accent) : null,
            ),
            child: PhosphorIcon(
              icon,
              size: 20,
              color: selected ? noteColors.accent : noteColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _PillColorDot extends StatelessWidget {
  final Color color;
  final bool selected;
  final NoteColors noteColors;
  final VoidCallback onTap;

  const _PillColorDot({
    super.key,
    required this.color,
    required this.selected,
    required this.noteColors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: selected
                ? Border.all(color: noteColors.accent, width: 2)
                : null,
          ),
          child: Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: noteColors.border),
            ),
          ),
        ),
      ),
    );
  }
}

class _PillWidthDot extends StatelessWidget {
  final double strokeWidth;
  final double visualDiameter;
  final bool selected;
  final NoteColors noteColors;
  final VoidCallback onTap;

  const _PillWidthDot({
    super.key,
    required this.strokeWidth,
    required this.visualDiameter,
    required this.selected,
    required this.noteColors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Tooltip(
        message: '${strokeWidth.toStringAsFixed(1)} px',
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? noteColors.accentSoft : Colors.transparent,
              shape: BoxShape.circle,
              border: selected ? Border.all(color: noteColors.accent) : null,
            ),
            child: Container(
              width: visualDiameter,
              height: visualDiameter,
              decoration: BoxDecoration(
                color: selected ? noteColors.accent : noteColors.textPrimary,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NotewiseToolSettingsPopover extends StatelessWidget {
  final Tool tool;
  final NoteColors noteColors;
  final List<Color> quickColors;
  final SRGBColor? activeColor;
  final ValueChanged<SRGBColor> onPickColor;
  final VoidCallback onOpenColorPalette;
  final ValueChanged<Tool> onChanged;
  final VoidCallback onClose;

  const _NotewiseToolSettingsPopover({
    required this.tool,
    required this.noteColors,
    required this.quickColors,
    required this.activeColor,
    required this.onPickColor,
    required this.onOpenColorPalette,
    required this.onChanged,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.maybeOf(context);
    final maxPopoverHeight = mediaQuery == null
        ? 440.0
        : (mediaQuery.size.height - mediaQuery.padding.vertical - 156.0).clamp(
            120.0,
            440.0,
          );
    final maxPopoverWidth = mediaQuery == null
        ? 320.0
        : (mediaQuery.size.width - kSpace4 * 2).clamp(200.0, 320.0);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: maxPopoverWidth,
        maxHeight: maxPopoverHeight,
      ),
      child: DecoratedBox(
        key: const Key('notewise-tool-popover'),
        decoration: notePanelDecoration(noteColors),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(kRadiusPanel),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            key: const Key('notewise-tool-popover-scroll'),
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace4,
              vertical: kSpace3,
            ),
            child: switch (tool) {
              PenTool pen => _buildPenSettings(context, pen),
              EraserTool eraser => _buildEraserSettings(context, eraser),
              ShapeTool shape => _buildShapeSettings(context, shape),
              SpacerTool spacer => _buildSpacerSettings(context, spacer),
              _ => const SizedBox.shrink(),
            },
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(String title) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: noteColors.textPrimary,
            ),
          ),
        ),
        IconButton(
          key: const Key('popover-close-button'),
          onPressed: onClose,
          constraints: const BoxConstraints.tightFor(width: 28, height: 28),
          padding: EdgeInsets.zero,
          icon: PhosphorIcon(
            PhosphorIconsLight.x,
            size: 16,
            color: noteColors.textSecondary,
          ),
        ),
      ],
    );
  }

  Widget _buildColorPickerRow(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Row(
      children: [
        Text(
          l10n.solidColor,
          style: TextStyle(fontSize: 12, color: noteColors.textSecondary),
        ),
        const Spacer(),
        for (var i = 0; i < quickColors.length; i++)
          _PillColorDot(
            key: Key('popover-color-dot-$i'),
            color: quickColors[i],
            selected:
                activeColor != null &&
                activeColor!.r == srgbFromColor(quickColors[i]).r &&
                activeColor!.g == srgbFromColor(quickColors[i]).g &&
                activeColor!.b == srgbFromColor(quickColors[i]).b,
            noteColors: noteColors,
            onTap: () => onPickColor(srgbFromColor(quickColors[i])),
          ),
        IconButton(
          key: const Key('popover-color-palette-button'),
          tooltip: l10n.colorToolbar,
          constraints: const BoxConstraints.tightFor(width: 30, height: 30),
          padding: EdgeInsets.zero,
          icon: PhosphorIcon(
            PhosphorIconsLight.palette,
            size: 17,
            color: noteColors.textSecondary,
          ),
          onPressed: onOpenColorPalette,
        ),
      ],
    );
  }

  Widget _buildSliderRow({
    required Key key,
    required String label,
    required String valueText,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onSlide,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 12, color: noteColors.textSecondary),
            ),
            Text(
              valueText,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: noteColors.textPrimary,
              ),
            ),
          ],
        ),
        SizedBox(
          height: 30,
          child: SliderTheme(
            data: SliderThemeData(
              activeTrackColor: noteColors.accent,
              thumbColor: noteColors.accent,
              inactiveTrackColor: noteColors.border,
              overlayColor: noteColors.accentSoft,
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: Slider(
              key: key,
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChanged: onSlide,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPenSettings(BuildContext context, PenTool pen) {
    final isHighlighter = DocumentDefaults.isHighlighterTool(pen);
    final prop = pen.property;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(
          isHighlighter ? 'Highlighter' : AppLocalizations.of(context).pen,
        ),
        const SizedBox(height: kSpace1),
        _buildColorPickerRow(context),
        const SizedBox(height: kSpace1),
        _buildSliderRow(
          key: const Key('popover-stroke-width-slider'),
          label: AppLocalizations.of(context).strokeWidth,
          valueText: '${prop.strokeWidth.toStringAsFixed(1)} px',
          value: prop.strokeWidth,
          min: 0.5,
          max: 30.0,
          onSlide: (v) =>
              onChanged(pen.copyWith(property: prop.copyWith(strokeWidth: v))),
        ),
        Wrap(
          spacing: kSpace2,
          children: [
            for (var i = 0; i < kToolbarStrokeWidthPresets.length; i++)
              ChoiceChip(
                key: Key('popover-width-preset-$i'),
                label: Text(
                  '${kToolbarStrokeWidthPresets[i].toStringAsFixed(1)} px',
                ),
                selected:
                    (prop.strokeWidth - kToolbarStrokeWidthPresets[i]).abs() <
                    0.25,
                selectedColor: noteColors.accentSoft,
                labelStyle: TextStyle(
                  fontSize: 11,
                  color:
                      (prop.strokeWidth - kToolbarStrokeWidthPresets[i]).abs() <
                          0.25
                      ? noteColors.accent
                      : noteColors.textPrimary,
                ),
                onSelected: (_) => onChanged(
                  pen.copyWith(
                    property: prop.copyWith(
                      strokeWidth: kToolbarStrokeWidthPresets[i],
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: kSpace1),
        _buildSliderRow(
          key: const Key('popover-smoothing-slider'),
          label: AppLocalizations.of(context).smoothing,
          valueText: prop.smoothing.toStringAsFixed(2),
          value: prop.smoothing,
          min: 0.0,
          max: 1.0,
          onSlide: (v) =>
              onChanged(pen.copyWith(property: prop.copyWith(smoothing: v))),
        ),
        _buildSliderRow(
          key: const Key('popover-thinning-slider'),
          label: AppLocalizations.of(context).thinning,
          valueText: prop.thinning.toStringAsFixed(2),
          value: prop.thinning,
          min: 0.0,
          max: 1.0,
          onSlide: (v) =>
              onChanged(pen.copyWith(property: prop.copyWith(thinning: v))),
        ),
        _buildSliderRow(
          key: const Key('popover-streamline-slider'),
          label: AppLocalizations.of(context).streamline,
          valueText: prop.streamline.toStringAsFixed(2),
          value: prop.streamline,
          min: 0.1,
          max: 1.0,
          onSlide: (v) =>
              onChanged(pen.copyWith(property: prop.copyWith(streamline: v))),
        ),
      ],
    );
  }

  Widget _buildEraserSettings(BuildContext context, EraserTool eraser) {
    final l10n = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(l10n.eraser),
        const SizedBox(height: kSpace2),
        Wrap(
          spacing: kSpace2,
          runSpacing: kSpace1,
          children: [
            for (final mode in EraserMode.values)
              ChoiceChip(
                key: Key('popover-eraser-mode-${mode.name}'),
                label: Text(mode == EraserMode.path ? l10n.path : l10n.stroke),
                selected: eraser.mode == mode,
                selectedColor: noteColors.accentSoft,
                labelStyle: TextStyle(
                  color: eraser.mode == mode
                      ? noteColors.accent
                      : noteColors.textPrimary,
                ),
                onSelected: (_) => onChanged(eraser.copyWith(mode: mode)),
              ),
            FilterChip(
              key: const Key('popover-eraser-elements-toggle'),
              label: Text(l10n.eraseAllElements),
              selected: eraser.eraseElements,
              selectedColor: noteColors.accentSoft,
              checkmarkColor: noteColors.accent,
              labelStyle: TextStyle(
                color: eraser.eraseElements
                    ? noteColors.accent
                    : noteColors.textPrimary,
              ),
              onSelected: (selected) =>
                  onChanged(eraser.copyWith(eraseElements: selected)),
            ),
          ],
        ),
        const SizedBox(height: kSpace2),
        _buildSliderRow(
          key: const Key('popover-eraser-width-slider'),
          label: l10n.strokeWidth,
          valueText: '${eraser.strokeWidth.toStringAsFixed(1)} px',
          value: eraser.strokeWidth,
          min: 1.0,
          max: 40.0,
          onSlide: (v) => onChanged(eraser.copyWith(strokeWidth: v)),
        ),
        const SizedBox(height: kSpace2),
        Divider(height: 1, color: noteColors.border),
        const SizedBox(height: kSpace2),
        ValueListenableBuilder<EraserFilter>(
          valueListenable: EraserFilterController.instance,
          builder: (context, filter, _) {
            final controller = EraserFilterController.instance;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildEraserFilterRow(
                  key: const Key('popover-eraser-filter-ink'),
                  label: 'Чернила',
                  value: filter.eraseInk,
                  onChanged: controller.setEraseInk,
                ),
                _buildEraserFilterRow(
                  key: const Key('popover-eraser-filter-stamps'),
                  label: 'Штампы',
                  value: filter.eraseStamps,
                  onChanged: controller.setEraseStamps,
                ),
                _buildEraserFilterRow(
                  key: const Key('popover-eraser-filter-shapes'),
                  label: 'Фигуры',
                  value: filter.eraseShapes,
                  onChanged: controller.setEraseShapes,
                ),
                _buildEraserFilterRow(
                  key: const Key('popover-eraser-filter-other'),
                  label: 'Текст и картинки',
                  value: filter.eraseOther,
                  onChanged: controller.setEraseOther,
                ),
              ],
            );
          },
        ),
        const SizedBox(height: kSpace2),
        Divider(height: 1, color: noteColors.border),
        const SizedBox(height: kSpace2),
        Text(
          'Жесты',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: noteColors.textSecondary,
          ),
        ),
        const SizedBox(height: kSpace1),
        BlocBuilder<SettingsCubit, ButterflySettings>(
          buildWhen: (previous, current) =>
              previous.scribbleToErase != current.scribbleToErase ||
              previous.scribbleEraseAllElements !=
                  current.scribbleEraseAllElements ||
              previous.circleToLasso != current.circleToLasso,
          builder: (context, settings) {
            final settingsCubit = context.read<SettingsCubit>();
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildGestureToggleRow(
                  key: const Key('popover-eraser-gesture-scribble'),
                  label: 'Зачёркивание для стирания',
                  value: settings.scribbleToErase,
                  onChanged: settingsCubit.changeScribbleToErase,
                ),
                _buildGestureToggleRow(
                  key: const Key('popover-eraser-gesture-scribble-all'),
                  label: 'Зачёркивание стирает всё',
                  value: settings.scribbleEraseAllElements,
                  enabled: settings.scribbleToErase,
                  indented: true,
                  onChanged: settingsCubit.changeScribbleEraseAllElements,
                ),
                _buildGestureToggleRow(
                  key: const Key('popover-eraser-gesture-circle-lasso'),
                  label: 'Круг для выделения',
                  value: settings.circleToLasso,
                  onChanged: settingsCubit.changeCircleToLasso,
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildGestureToggleRow({
    required Key key,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
    bool enabled = true,
    bool indented = false,
  }) {
    return InkWell(
      key: key,
      onTap: enabled ? () => onChanged(!value) : null,
      borderRadius: BorderRadius.circular(kRadiusCard),
      child: Padding(
        padding: EdgeInsets.only(
          left: indented ? kSpace4 : 0,
          top: 2,
          bottom: 2,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  color: enabled
                      ? noteColors.textPrimary
                      : noteColors.textTertiary,
                ),
              ),
            ),
            const SizedBox(width: kSpace2),
            SizedBox(
              height: 28,
              child: FittedBox(
                fit: BoxFit.contain,
                child: Switch(
                  value: value,
                  onChanged: enabled ? onChanged : null,
                  activeThumbColor: noteColors.surface,
                  activeTrackColor: noteColors.accent,
                  inactiveThumbColor: noteColors.surface,
                  inactiveTrackColor: noteColors.border,
                  trackOutlineColor: WidgetStatePropertyAll(
                    value && enabled ? noteColors.accent : noteColors.border,
                  ),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEraserFilterRow({
    required Key key,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      key: key,
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(kRadiusCard),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: Checkbox(
                value: value,
                onChanged: (next) => onChanged(next ?? false),
                activeColor: noteColors.accent,
                checkColor: noteColors.surface,
                side: BorderSide(color: noteColors.border, width: 1.5),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(width: kSpace2),
            Expanded(
              child: Text(
                label,
                style: TextStyle(fontSize: 13, color: noteColors.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }

  ElementPaint _currentShapeFillPaint(PathShape shape) => switch (shape) {
    RectangleShape(:final fillPaint) => fillPaint,
    CircleShape(:final fillPaint) => fillPaint,
    TriangleShape(:final fillPaint) => fillPaint,
    LineShape() => const ElementPaint.solid(color: SRGBColor.transparent),
  };

  PathShape _withFillPaint(PathShape shape, ElementPaint fillPaint) =>
      switch (shape) {
        RectangleShape s => s.copyWith(fillPaint: fillPaint),
        CircleShape s => s.copyWith(fillPaint: fillPaint),
        TriangleShape s => s.copyWith(fillPaint: fillPaint),
        LineShape s => s,
      };

  Widget _buildShapeSettings(BuildContext context, ShapeTool shape) {
    final l10n = AppLocalizations.of(context);
    final currentShape = shape.property.shape;
    final currentFill = _currentShapeFillPaint(currentShape);
    final isFilled = currentFill.previewColor.a > 0;
    final options = <(String, String, PhosphorIconData, PathShape)>[
      (
        'line',
        l10n.line,
        PhosphorIconsLight.lineSegment,
        const PathShape.line(),
      ),
      (
        'rectangle',
        l10n.rectangle,
        PhosphorIconsLight.rectangle,
        PathShape.rectangle(fillPaint: currentFill),
      ),
      (
        'circle',
        l10n.circle,
        PhosphorIconsLight.circle,
        PathShape.circle(fillPaint: currentFill),
      ),
      (
        'triangle',
        l10n.triangle,
        PhosphorIconsLight.triangle,
        PathShape.triangle(fillPaint: currentFill),
      ),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(l10n.shape),
        const SizedBox(height: kSpace2),
        Wrap(
          spacing: kSpace1,
          runSpacing: kSpace1,
          children: [
            for (final (id, label, icon, candidate) in options)
              ChoiceChip(
                key: Key('popover-shape-$id'),
                avatar: PhosphorIcon(
                  icon,
                  size: 15,
                  color: currentShape.runtimeType == candidate.runtimeType
                      ? noteColors.accent
                      : noteColors.textSecondary,
                ),
                label: Text(label),
                selected: currentShape.runtimeType == candidate.runtimeType,
                selectedColor: noteColors.accentSoft,
                labelStyle: TextStyle(
                  color: currentShape.runtimeType == candidate.runtimeType
                      ? noteColors.accent
                      : noteColors.textPrimary,
                ),
                onSelected: (_) => onChanged(
                  shape.copyWith(
                    property: shape.property.copyWith(shape: candidate),
                  ),
                ),
              ),
          ],
        ),
        if (currentShape is! LineShape) ...[
          const SizedBox(height: kSpace2),
          Wrap(
            spacing: kSpace2,
            children: [
              ChoiceChip(
                key: const Key('popover-shape-stroke-only'),
                label: Text(l10n.stroke),
                selected: !isFilled,
                selectedColor: noteColors.accentSoft,
                labelStyle: TextStyle(
                  color: !isFilled ? noteColors.accent : noteColors.textPrimary,
                ),
                onSelected: (_) => onChanged(
                  shape.copyWith(
                    property: shape.property.copyWith(
                      shape: _withFillPaint(
                        currentShape,
                        const ElementPaint.solid(color: SRGBColor.transparent),
                      ),
                    ),
                  ),
                ),
              ),
              ChoiceChip(
                key: const Key('popover-shape-fill-toggle'),
                label: Text(l10n.fill),
                selected: isFilled,
                selectedColor: noteColors.accentSoft,
                labelStyle: TextStyle(
                  color: isFilled ? noteColors.accent : noteColors.textPrimary,
                ),
                onSelected: (_) {
                  final strokeColor = shape.property.paint.previewColor;
                  final nextFill = ElementPaint.solid(
                    color: strokeColor.withValues(a: 64),
                  );
                  onChanged(
                    shape.copyWith(
                      property: shape.property.copyWith(
                        shape: _withFillPaint(currentShape, nextFill),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ],
        const SizedBox(height: kSpace2),
        _buildSliderRow(
          key: const Key('popover-shape-width-slider'),
          label: l10n.strokeWidth,
          valueText: '${shape.property.strokeWidth.toStringAsFixed(1)} px',
          value: shape.property.strokeWidth,
          min: 1.0,
          max: 20.0,
          onSlide: (v) => onChanged(
            shape.copyWith(property: shape.property.copyWith(strokeWidth: v)),
          ),
        ),
        const SizedBox(height: kSpace1),
        _buildColorPickerRow(context),
      ],
    );
  }

  Widget _buildSpacerSettings(BuildContext context, SpacerTool spacer) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader('Отступ'),
        const SizedBox(height: kSpace2),
        Wrap(
          spacing: kSpace2,
          children: [
            ChoiceChip(
              key: const Key('popover-spacer-vertical'),
              label: const Text('Вертикально'),
              selected: spacer.axis == Axis2D.vertical,
              selectedColor: noteColors.accentSoft,
              labelStyle: TextStyle(
                color: spacer.axis == Axis2D.vertical
                    ? noteColors.accent
                    : noteColors.textPrimary,
              ),
              onSelected: (_) =>
                  onChanged(spacer.copyWith(axis: Axis2D.vertical)),
            ),
            ChoiceChip(
              key: const Key('popover-spacer-horizontal'),
              label: const Text('Горизонтально'),
              selected: spacer.axis == Axis2D.horizontal,
              selectedColor: noteColors.accentSoft,
              labelStyle: TextStyle(
                color: spacer.axis == Axis2D.horizontal
                    ? noteColors.accent
                    : noteColors.textPrimary,
              ),
              onSelected: (_) =>
                  onChanged(spacer.copyWith(axis: Axis2D.horizontal)),
            ),
          ],
        ),
      ],
    );
  }
}
