import 'dart:math';

import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/dialogs/import/add.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:butterfly/services/import.dart';
import 'package:butterfly/views/toolbar/view.dart';
import 'package:butterfly/visualizer/tool.dart';
import 'package:butterfly/widgets/option_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:material_leap/material_leap.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:reorderable_grid/reorderable_grid.dart';

import '../cubits/settings.dart';
import 'app_bar.dart';

class EditToolbar extends StatefulWidget {
  final bool isMobile;
  final bool? centered;
  final Axis direction;
  final bool edgeAttached;

  const EditToolbar({
    super.key,
    required this.isMobile,
    this.centered,
    this.direction = .horizontal,
    this.edgeAttached = false,
  });

  @override
  State<EditToolbar> createState() => _EditToolbarState();
}

enum _MouseState { normal, multi }

class _EditToolbarState extends State<EditToolbar> {
  final ScrollController _scrollController = .new();

  _MouseState _mouseState = _MouseState.normal;

  @override
  void initState() {
    super.initState();

    HardwareKeyboard.instance.addHandler(_handleKey);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    HardwareKeyboard.instance.removeHandler(_handleKey);
    super.dispose();
  }

  bool _handleKey(KeyEvent event) {
    if (HardwareKeyboard.instance.isControlPressed) {
      _mouseState = _MouseState.multi;
    } else {
      _mouseState = _MouseState.normal;
    }
    return false;
  }

  Axis get direction => widget.isMobile ? Axis.horizontal : widget.direction;

  @override
  Widget build(BuildContext context) {
    final toolbar = Directionality(
      textDirection: .ltr,
      child: BlocBuilder<SettingsCubit, ButterflySettings>(
        buildWhen: (previous, current) =>
            previous.inputConfiguration != current.inputConfiguration ||
            previous.toolbarSize != current.toolbarSize ||
            previous.toolbarRows != current.toolbarRows ||
            previous.toolbarPosition != current.toolbarPosition,
        builder: (context, settings) {
          final shortcuts = settings.inputConfiguration.getShortcuts();
          final size = settings.toolbarSize.size;
          return BlocBuilder<DocumentBloc, DocumentState>(
            builder: (context, state) {
              if (state is! DocumentLoadSuccess) return Container();
              final tools = state.info.tools;

              return BlocBuilder<ToolCubit, ToolRuntimeState>(
                buildWhen: (previous, current) =>
                    previous.index != current.index ||
                    previous.handler != current.handler ||
                    previous.toggleableHandlers != current.toggleableHandlers ||
                    previous.temporaryHandler != current.temporaryHandler ||
                    previous.selection != current.selection,
                builder: (context, toolState) =>
                    BlocBuilder<DocumentSaveCubit, DocumentSaveState>(
                      buildWhen: (previous, current) =>
                          previous.embedding != current.embedding ||
                          previous.fullScreen != current.fullScreen,
                      builder: (context, saveState) {
                        return Card(
                          margin: widget.edgeAttached ? EdgeInsets.zero : null,
                          elevation: widget.edgeAttached ? 6 : 10,
                          child: _buildBody(
                            state,
                            toolState,
                            saveState,
                            settings,
                            tools,
                            shortcuts,
                            size,
                          ),
                        );
                      },
                    ),
              );
            },
          );
        },
      ),
    );
    return widget.edgeAttached
        ? MenuTheme(data: kFloatingEditorMenuTheme, child: toolbar)
        : toolbar;
  }

  Widget _buildIcon(PhosphorIconData data, double size, [Color? color]) =>
      PhosphorIcon(data, size: size * (6 / 16), color: color);

  void _openAddDialog(DocumentBloc bloc, EditorController cubit) {
    final importService = context.read<ImportService>();
    showGeneralDialog(
      context: context,
      pageBuilder: (ctx, _, _) => MultiBlocProvider(
        providers: [BlocProvider.value(value: bloc)],
        child: MultiRepositoryProvider(
          providers: [
            RepositoryProvider.value(value: cubit),
            RepositoryProvider.value(value: importService),
          ],
          child: const AddDialog(),
        ),
      ),
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      transitionDuration: const Duration(milliseconds: 200),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 1),
            end: .zero,
          ).chain(CurveTween(curve: Curves.easeOutQuart)).animate(animation),
          child: child,
        );
      },
    );
  }

  Widget _buildSingleRowGroupedBody(
    DocumentLoadSuccess state,
    ToolRuntimeState currentIndex,
    DocumentSaveState saveState,
    ButterflySettings settings,
    List<Tool> tools,
    Set<InputMapping> shortcuts,
    double size,
  ) {
    final bloc = context.read<DocumentBloc>();
    final cubit = context.read<EditorController>();
    final l10n = AppLocalizations.of(context);
    final buttonSize = min(size, 46.0);
    final rowHeight = buttonSize + 8;
    final editable = saveState.embedding?.editable ?? true;
    if (!editable) {
      return SizedBox(height: rowHeight);
    }

    int? findFirstIndex<T extends Tool>() {
      final index = tools.indexWhere((t) => t is T);
      return index >= 0 ? index : null;
    }

    final penIndex = findFirstIndex<PenTool>();
    final eraserIndex = findFirstIndex<EraserTool>();
    final shapeIndex = findFirstIndex<ShapeTool>();
    final selectIndex = findFirstIndex<SelectTool>();
    final undoIndex = findFirstIndex<UndoTool>();
    final redoIndex = findFirstIndex<RedoTool>();

    final primaryIndices = <int>{
      ?penIndex,
      ?eraserIndex,
      ?shapeIndex,
      ?selectIndex,
      ?undoIndex,
      ?redoIndex,
    };
    final overflowIndices = <int>[
      for (var i = 0; i < tools.length; i++)
        if (!primaryIndices.contains(i)) i,
    ];

    Widget buildToolButton(int i, {double? dimension}) {
      final d = dimension ?? buttonSize;
      final selected = i == currentIndex.index;
      final tool = tools[i];
      final highlighted =
          currentIndex.selection?.selected.any(
            (element) => element is Tool && element.id == tool.id,
          ) ??
          false;
      return SizedBox.square(
        dimension: d,
        child: cubit.toolCubit.useHandler(bloc, i, (handler) {
          var tooltip = tool.name.trim();
          if (tooltip.isEmpty) {
            tooltip = tool.getLocalizedName(context);
          }
          final status = handler.getStatus(bloc);
          final theme = Theme.of(context);
          final color = switch (status) {
            .normal => null,
            .disabled => theme.disabledColor,
            .selected => theme.colorScheme.secondary,
          };
          final handlerIcon = handler.getIcon(bloc);
          return OptionButton(
            tooltip: tooltip,
            onLongPressed: selected || highlighted
                ? null
                : () => context.read<ToolCubit>().insertSelection(tool, true),
            onSecondaryPressed: () =>
                context.read<ToolCubit>().changeSelection(tool),
            focussed: shortcuts.contains(InputMapping(i)),
            selected:
                selected || currentIndex.toggleableHandlers.containsKey(i),
            showBottom: false,
            highlighted: highlighted,
            selectedIcon: _buildIcon(
              handlerIcon ?? tool.icon(filled: true),
              d,
              color,
            ),
            icon: _buildIcon(handlerIcon ?? tool.icon(), d, color),
            onPressed: () {
              if (_mouseState == _MouseState.multi) {
                cubit.toolCubit.insertSelection(tool, true);
              } else if (!selected || currentIndex.temporaryHandler != null) {
                cubit.toolCubit.resetSelection();
                cubit.toolCubit.changeTool(
                  cubit,
                  bloc,
                  index: i,
                  context: context,
                );
              } else {
                cubit.toolCubit.changeSelection(tool, true);
              }
            },
          );
        }, editable: editable),
      );
    }

    final tempData = currentIndex.temporaryHandler?.data;
    final quickShapeSelected = shapeIndex == null && tempData is ShapeTool;
    final shapeButton = shapeIndex != null
        ? buildToolButton(shapeIndex)
        : SizedBox.square(
            dimension: buttonSize,
            child: OptionButton(
              tooltip: l10n.shape,
              selected: quickShapeSelected,
              icon: _buildIcon(PhosphorIconsLight.shapes, buttonSize),
              selectedIcon: _buildIcon(PhosphorIconsFill.shapes, buttonSize),
              onPressed: () {
                cubit.toolCubit.resetSelection();
                cubit.toolCubit.changeTemporaryHandler(
                  context,
                  cubit,
                  ShapeTool(
                    property: ShapeProperty(shape: PathShape.rectangle()),
                  ),
                  bloc: bloc,
                );
              },
            ),
          );

    // Resolve active color & stroke width from active ColoredHandler or primary PenTool.
    final activeHandler = currentIndex.temporaryHandler ?? currentIndex.handler;
    final coloredHandler = activeHandler is ColoredHandler
        ? activeHandler
        : null;
    final penTool = penIndex != null ? tools[penIndex] as PenTool : null;
    final activeColor =
        coloredHandler?.getColor() ??
        penTool?.property.paint.previewColor ??
        SRGBColor.black;
    final activeStrokeWidth =
        coloredHandler?.getStrokeWidth() ?? penTool?.property.strokeWidth;

    void applyColor(SRGBColor newColor) {
      if (coloredHandler != null) {
        coloredHandler.changeToolColor(bloc, newColor);
        return;
      }
      if (penTool != null && penIndex != null) {
        final updated = penTool.copyWith(
          property: penTool.property.copyWith(
            paint: ElementPaint.solid(
              color: newColor.withValues(a: activeColor.a),
              blur: penTool.property.paint.blur,
            ),
          ),
        );
        bloc.add(ToolsChanged([updated]));
        cubit.toolCubit.changeTool(
          cubit,
          bloc,
          index: penIndex,
          context: context,
        );
      }
    }

    void applyStrokeWidth(double width) {
      if (coloredHandler != null && coloredHandler.getStrokeWidth() != null) {
        coloredHandler.changeToolStrokeWidth(bloc, width);
        return;
      }
      if (penTool != null && penIndex != null) {
        final updated = penTool.copyWith(
          property: penTool.property.copyWith(strokeWidth: width),
        );
        bloc.add(ToolsChanged([updated]));
        cubit.toolCubit.changeTool(
          cubit,
          bloc,
          index: penIndex,
          context: context,
        );
      }
    }

    final colorScheme = ColorScheme.of(context);
    final colorButton = Tooltip(
      message: l10n.colorToolbar,
      child: InkWell(
        borderRadius: const BorderRadius.all(Radius.circular(20)),
        onTap: () async {
          final settingsCubit = context.read<SettingsCubit>();
          final response = await showDialog<ColorPickerResponse<void>>(
            context: context,
            builder: (context) => ColorPicker<void>(
              value: activeColor,
              suggested: settingsCubit.state.recentColors,
            ),
          );
          if (response == null) return;
          final srgb = response.toSRGB();
          applyColor(srgb);
          settingsCubit.addRecentColors(srgb);
        },
        child: SizedBox.square(
          dimension: 38,
          child: Center(
            child: Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: activeColor.withValues(a: 255).toColor(),
                shape: BoxShape.circle,
                border: Border.all(color: colorScheme.outline, width: 1.5),
              ),
            ),
          ),
        ),
      ),
    );

    final strokeButtons = [
      for (final preset in kToolbarStrokeWidthPresets)
        Builder(
          builder: (context) {
            final isSelected =
                activeStrokeWidth != null &&
                (activeStrokeWidth - preset).abs() < 0.5;
            final dotDiameter = (4.0 + preset * 1.4).clamp(5.0, 14.0);
            return Tooltip(
              message:
                  '${l10n.strokeWidth}: ${formatStrokeWidthPreset(preset)}',
              child: InkWell(
                borderRadius: const BorderRadius.all(Radius.circular(18)),
                onTap: () => applyStrokeWidth(preset),
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: isSelected
                        ? colorScheme.primaryContainer
                        : Colors.transparent,
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: Container(
                      width: dotDiameter,
                      height: dotDiameter,
                      decoration: BoxDecoration(
                        color: isSelected
                            ? colorScheme.onPrimaryContainer
                            : colorScheme.onSurface,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
    ];

    final overflowMenu = BlocBuilder<EditorViewCubit, EditorViewState>(
      builder: (context, viewState) {
        final locks = viewState.locks;
        Widget buildLockItem(
          bool selected,
          PersistentLockState Function() update,
          PhosphorIconData icon,
          String title,
        ) => CheckboxMenuButton(
          value: selected,
          trailingIcon: PhosphorIcon(icon),
          onChanged: (_) =>
              context.read<EditorViewCubit>().updateLocks(locks: update()),
          child: Text(title),
        );

        return MenuAnchor(
          alignmentOffset: widget.edgeAttached
              ? const Offset(0, 8)
              : Offset.zero,
          builder: defaultMenuButton(
            icon: const PhosphorIcon(PhosphorIconsLight.dotsThreeVertical),
            tooltip: l10n.more,
          ),
          menuChildren: [
            for (final i in overflowIndices)
              MenuItemButton(
                leadingIcon: PhosphorIcon(
                  i == currentIndex.index
                      ? tools[i].icon(filled: true)
                      : tools[i].icon(),
                ),
                onPressed: () {
                  cubit.toolCubit.resetSelection();
                  cubit.toolCubit.changeTool(
                    cubit,
                    bloc,
                    index: i,
                    context: context,
                  );
                },
                child: Text(
                  tools[i].name.trim().isEmpty
                      ? tools[i].getLocalizedName(context)
                      : tools[i].name.trim(),
                ),
              ),
            if (overflowIndices.isNotEmpty) const Divider(),
            MenuItemButton(
              leadingIcon: const PhosphorIcon(PhosphorIconsLight.plus),
              onPressed: () => _openAddDialog(bloc, cubit),
              child: Text(l10n.add),
            ),
            MenuItemButton(
              leadingIcon: const PhosphorIcon(PhosphorIconsLight.wrench),
              onPressed: () => cubit.toolCubit.changeSelection(cubit),
              child: Text(l10n.document),
            ),
            const Divider(),
            buildLockItem(
              locks.lockZoom,
              () => locks.copyWith(lockZoom: !locks.lockZoom),
              PhosphorIconsLight.magnifyingGlassPlus,
              l10n.zoom,
            ),
            buildLockItem(
              locks.lockRotation,
              () => locks.copyWith(lockRotation: !locks.lockRotation),
              PhosphorIconsLight.arrowClockwise,
              l10n.rotation,
            ),
            buildLockItem(
              locks.lockHorizontal,
              () => locks.copyWith(lockHorizontal: !locks.lockHorizontal),
              PhosphorIconsLight.arrowsHorizontal,
              l10n.horizontal,
            ),
            buildLockItem(
              locks.lockVertical,
              () => locks.copyWith(lockVertical: !locks.lockVertical),
              PhosphorIconsLight.arrowsVertical,
              l10n.vertical,
            ),
            buildLockItem(
              locks.lockLayer,
              () => locks.copyWith(lockLayer: !locks.lockLayer),
              PhosphorIconsLight.folder,
              l10n.layer,
            ),
            buildLockItem(
              locks.lockCollection,
              () => locks.copyWith(lockCollection: !locks.lockCollection),
              PhosphorIconsLight.folder,
              l10n.collection,
            ),
          ],
        );
      },
    );

    const divider = VerticalDivider(width: 12, indent: 8, endIndent: 8);

    return SizedBox(
      height: rowHeight,
      child: SingleChildScrollView(
        controller: _scrollController,
        scrollDirection: Axis.horizontal,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: BlocBuilder<WindowCubit, WindowState>(
            builder: (context, windowState) => Row(
              mainAxisSize: .min,
              textDirection: .ltr,
              children: [
                // Group 1: Pen / Eraser / Shapes
                if (penIndex != null) buildToolButton(penIndex),
                if (eraserIndex != null) buildToolButton(eraserIndex),
                shapeButton,
                divider,
                // Group 2: Selection (+ Undo / Redo)
                if (selectIndex != null) buildToolButton(selectIndex),
                if (undoIndex != null)
                  buildToolButton(undoIndex, dimension: 42),
                if (redoIndex != null)
                  buildToolButton(redoIndex, dimension: 42),
                divider,
                // Group 3: Color & Stroke Width
                colorButton,
                ...strokeButtons,
                divider,
                // Level-2 Overflow (secondary tools, add, document settings, locks)
                overflowMenu,
                if (windowState.fullScreen || saveState.fullScreen)
                  MainPopupMenu(
                    viewportKey: GlobalKey(),
                    isLarge: !widget.isMobile,
                    floating: widget.edgeAttached,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    DocumentLoadSuccess state,
    ToolRuntimeState currentIndex,
    DocumentSaveState saveState,
    ButterflySettings settings,
    List<Tool> tools,
    Set<InputMapping> shortcuts,
    double size,
  ) {
    if (direction == .horizontal && settings.toolbarRows == 1) {
      return _buildSingleRowGroupedBody(
        state,
        currentIndex,
        saveState,
        settings,
        tools,
        shortcuts,
        size,
      );
    }
    final fullSize = (size + 4) * settings.toolbarRows;
    final bloc = context.read<DocumentBloc>();
    final cubit = context.read<EditorController>();
    final isMobile = widget.isMobile;
    final temp = currentIndex.temporaryHandler;
    final tempData = temp?.data;
    PhosphorIconData icon = PhosphorIconsLight.cube;
    PhosphorIconData iconFilled = PhosphorIconsFill.cube;
    var tooltip = tempData?.name.trim();
    if (tooltip?.isEmpty ?? false) {
      if (tempData is Tool) {
        tooltip = tempData.getLocalizedName(context);
        icon = tempData.icon();
        iconFilled = tempData.icon(filled: true);
      }
    }
    tooltip ??= '';
    return SizedBox(
      height: direction == .horizontal ? fullSize : null,
      width: direction == .horizontal ? null : fullSize,
      child: Scrollbar(
        controller: _scrollController,
        child: CustomScrollView(
          controller: _scrollController,
          scrollDirection: direction,
          shrinkWrap: true,
          slivers: [
            if (saveState.embedding?.editable ?? true) ...[
              if (temp != null && tempData != null) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Center(
                      child: SizedBox.square(
                        dimension: size,
                        child: OptionButton(
                          tooltip: tooltip,
                          selected: true,
                          highlighted:
                              currentIndex.selection?.selected.contains(
                                tempData,
                              ) ??
                              false,
                          icon: _buildIcon(icon, size),
                          selectedIcon: _buildIcon(iconFilled, size),
                          onLongPressed: () =>
                              cubit.toolCubit.changeSelection(tempData),
                          onPressed: () {
                            if (_mouseState == _MouseState.multi) {
                              cubit.toolCubit.insertSelection(tempData, true);
                            } else {
                              cubit.toolCubit.changeSelection(tempData, true);
                            }
                          },
                        ),
                      ),
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: VerticalDivider()),
              ],
              SliverReorderableGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: settings.toolbarRows,
                  childAspectRatio: 1,
                ),
                //itemDragEnable: (index) => index != tools.length,
                itemCount: tools.length + 1,
                proxyDecorator: (child, index, animation) {
                  return Material(color: Colors.transparent, child: child);
                },
                itemBuilder: (context, i) {
                  if (tools.length <= i) {
                    final add = Padding(
                      key: ObjectKey('add-button'),
                      padding: direction == .horizontal
                          ? const EdgeInsets.only(
                              right: 4,
                              left: 8,
                              top: 8,
                              bottom: 8,
                            )
                          : const EdgeInsets.only(
                              right: 8,
                              left: 8,
                              top: 8,
                              bottom: 4,
                            ),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          AspectRatio(
                            aspectRatio: 1,
                            child: FloatingActionButton.small(
                              tooltip: AppLocalizations.of(context).add,
                              heroTag: null,
                              onPressed: () {
                                final importService = context
                                    .read<ImportService>();
                                showGeneralDialog(
                                  context: context,
                                  pageBuilder: (ctx, _, _) => MultiBlocProvider(
                                    providers: [
                                      BlocProvider.value(value: bloc),
                                    ],
                                    child: MultiRepositoryProvider(
                                      providers: [
                                        RepositoryProvider.value(value: cubit),
                                        RepositoryProvider.value(
                                          value: importService,
                                        ),
                                      ],
                                      child: const AddDialog(),
                                    ),
                                  ),
                                  barrierDismissible: true,
                                  barrierLabel: MaterialLocalizations.of(
                                    context,
                                  ).modalBarrierDismissLabel,
                                  transitionDuration: const Duration(
                                    milliseconds: 200,
                                  ),
                                  transitionBuilder:
                                      (
                                        context,
                                        animation,
                                        secondaryAnimation,
                                        child,
                                      ) {
                                        // Animate the dialog from bottom to center
                                        return SlideTransition(
                                          position:
                                              Tween<Offset>(
                                                    begin: const Offset(0, 1),
                                                    end: .zero,
                                                  )
                                                  .chain(
                                                    CurveTween(
                                                      curve:
                                                          Curves.easeOutQuart,
                                                    ),
                                                  )
                                                  .animate(animation),
                                          child: child,
                                        );
                                      },
                                );
                              },
                              child: PhosphorIcon(
                                PhosphorIconsLight.plus,
                                size: size * 3 / 7,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                    return add;
                  }
                  final selected = i == currentIndex.index;
                  final tool = tools[i];
                  final highlighted =
                      currentIndex.selection?.selected.any(
                        (element) => (element is Tool && element.id == tool.id),
                      ) ??
                      false;
                  return ReorderableGridDelayedDragStartListener(
                    index: i,
                    key: ObjectKey(tool.id),
                    enabled: selected || highlighted,
                    child: Builder(
                      builder: (context) {
                        return cubit.toolCubit.useHandler(
                          bloc,
                          i,
                          (handler) {
                            String tooltip = tool.name.trim();
                            if (tooltip.isEmpty) {
                              tooltip = tool.getLocalizedName(context);
                            }
                            final status = handler.getStatus(bloc);
                            final theme = Theme.of(context);
                            final color = switch (status) {
                              .normal => null,
                              .disabled => theme.disabledColor,
                              .selected => theme.colorScheme.secondary,
                            };
                            var handlerIcon = handler.getIcon(bloc);
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4.0,
                              ),
                              child: OptionButton(
                                tooltip: tooltip,
                                onLongPressed: selected || highlighted
                                    ? null
                                    : () => context
                                          .read<ToolCubit>()
                                          .insertSelection(tool, true),
                                onDoubleTap: highlighted || selected
                                    ? () => context
                                          .read<ToolCubit>()
                                          .insertSelection(tool, true)
                                    : null,
                                onSecondaryPressed: () => context
                                    .read<ToolCubit>()
                                    .changeSelection(tool),
                                focussed: shortcuts.contains(InputMapping(i)),
                                selected:
                                    selected ||
                                    currentIndex.toggleableHandlers.containsKey(
                                      i,
                                    ),
                                showBottom: selected || tool.isAction(),
                                highlighted: highlighted,
                                bottomIcon: selected || tool.isAction()
                                    ? PhosphorIcon(
                                        tool.isAction()
                                            ? PhosphorIconsLight.playCircle
                                            : isMobile
                                            ? PhosphorIconsLight.caretUp
                                            : switch (settings
                                                  .toolbarPosition) {
                                                .top || .inline =>
                                                  PhosphorIconsLight.caretDown,
                                                .bottom =>
                                                  PhosphorIconsLight.caretUp,
                                                .left =>
                                                  PhosphorIconsLight.caretRight,
                                                .right =>
                                                  PhosphorIconsLight.caretLeft,
                                              },
                                        textDirection: tool.isAction()
                                            ? .ltr
                                            : null,
                                      )
                                    : null,
                                selectedIcon: _buildIcon(
                                  handlerIcon ?? tool.icon(filled: true),
                                  size,
                                  color,
                                ),
                                icon: _buildIcon(
                                  handlerIcon ?? tool.icon(),
                                  size,
                                  color,
                                ),
                                onPressed: () {
                                  if (_mouseState == _MouseState.multi) {
                                    cubit.toolCubit.insertSelection(tool, true);
                                  } else if (!selected || temp != null) {
                                    cubit.toolCubit.resetSelection();
                                    cubit.toolCubit.changeTool(
                                      cubit,
                                      bloc,
                                      index: i,
                                      context: context,
                                    );
                                  } else {
                                    cubit.toolCubit.changeSelection(tool, true);
                                  }
                                },
                              ),
                            );
                          },
                          editable:
                              cubit.saveCubit.state.embedding?.editable !=
                              false,
                        );
                      },
                    ),
                  );
                },
                onReorder: (oldIndex, newIndex) {
                  if (oldIndex == newIndex) {
                    context.read<ToolCubit>().insertSelection(
                      tools[newIndex],
                      true,
                    );
                    return;
                  }
                  final id = tools[oldIndex].id;
                  if (id == null) return;
                  final delete = newIndex >= tools.length;
                  if (delete) {
                    bloc.add(ToolsRemoved([id]));
                    return;
                  }
                  if (oldIndex < newIndex) {
                    newIndex++;
                  }
                  bloc.add(ToolReordered(id, newIndex));
                },
              ),
              SliverToBoxAdapter(
                child: BlocBuilder<WindowCubit, WindowState>(
                  builder: (context, windowState) {
                    final children = [
                      IconButton(
                        icon: const PhosphorIcon(PhosphorIconsLight.wrench),
                        tooltip: AppLocalizations.of(context).document,
                        selectedIcon: const PhosphorIcon(
                          PhosphorIconsFill.wrench,
                        ),
                        isSelected:
                            currentIndex.selection?.selected.any(
                              (element) => element is EditorController,
                            ) ??
                            false,
                        onPressed: () {
                          cubit.toolCubit.changeSelection(cubit);
                        },
                      ),
                      BlocBuilder<EditorViewCubit, EditorViewState>(
                        builder: (context, viewState) {
                          final locks = viewState.locks;
                          Widget buildButton(
                            bool selected,
                            PersistentLockState Function() update,
                            PhosphorIconData icon,
                            String title,
                          ) => CheckboxMenuButton(
                            value: selected,
                            trailingIcon: PhosphorIcon(icon),
                            onChanged: (value) => context
                                .read<EditorViewCubit>()
                                .updateLocks(locks: update()),
                            child: Text(title),
                          );
                          final menuButtonBuilder = defaultMenuButton(
                            icon: const PhosphorIcon(
                              PhosphorIconsLight.lockKey,
                            ),
                            tooltip: AppLocalizations.of(context).lock,
                          );

                          return MenuAnchor(
                            alignmentOffset: widget.edgeAttached
                                ? const Offset(0, 8)
                                : Offset.zero,
                            menuChildren: [
                              buildButton(
                                locks.lockCollection,
                                () => locks.copyWith(
                                  lockCollection: !locks.lockCollection,
                                ),
                                PhosphorIconsLight.folder,
                                AppLocalizations.of(context).collection,
                              ),
                              buildButton(
                                locks.lockLayer,
                                () =>
                                    locks.copyWith(lockLayer: !locks.lockLayer),
                                PhosphorIconsLight.folder,
                                AppLocalizations.of(context).layer,
                              ),
                              buildButton(
                                locks.lockZoom,
                                () => locks.copyWith(lockZoom: !locks.lockZoom),
                                PhosphorIconsLight.magnifyingGlassPlus,
                                AppLocalizations.of(context).zoom,
                              ),
                              buildButton(
                                locks.lockRotation,
                                () => locks.copyWith(
                                  lockRotation: !locks.lockRotation,
                                ),
                                PhosphorIconsLight.arrowClockwise,
                                AppLocalizations.of(context).rotation,
                              ),
                              buildButton(
                                locks.lockHorizontal,
                                () => locks.copyWith(
                                  lockHorizontal: !locks.lockHorizontal,
                                ),
                                PhosphorIconsLight.arrowsHorizontal,
                                AppLocalizations.of(context).horizontal,
                              ),
                              buildButton(
                                locks.lockVertical,
                                () => locks.copyWith(
                                  lockVertical: !locks.lockVertical,
                                ),
                                PhosphorIconsLight.arrowsVertical,
                                AppLocalizations.of(context).vertical,
                              ),
                            ],
                            style: const MenuStyle(
                              alignment: Alignment.bottomLeft,
                            ),
                            builder: (context, controller, child) {
                              final button = menuButtonBuilder(
                                context,
                                controller,
                                child,
                              );
                              if (!widget.edgeAttached) return button;
                              return SizedBox(
                                height: direction == .horizontal
                                    ? fullSize
                                    : null,
                                width: direction == .vertical ? fullSize : null,
                                child: Center(child: button),
                              );
                            },
                          );
                        },
                      ),
                      if (windowState.fullScreen || saveState.fullScreen)
                        MainPopupMenu(
                          viewportKey: GlobalKey(),
                          isLarge: !isMobile,
                          floating: widget.edgeAttached,
                        ),
                    ];
                    if (direction == .horizontal) {
                      return Row(textDirection: .ltr, children: children);
                    }
                    return Column(children: children);
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
