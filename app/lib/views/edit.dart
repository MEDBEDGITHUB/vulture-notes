import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/dialogs/import/add.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:butterfly/services/import.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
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
                        final noteColors = NoteColors.of(context);
                        return Padding(
                          padding: widget.edgeAttached
                              ? EdgeInsets.zero
                              : const EdgeInsets.all(kSpace1),
                          child: DecoratedBox(
                            key: const Key('edit-toolbar-surface'),
                            decoration: notePanelDecoration(noteColors),
                            child: Material(
                              type: MaterialType.transparency,
                              borderRadius: BorderRadius.circular(kRadiusPanel),
                              clipBehavior: Clip.antiAlias,
                              child: _buildBody(
                                state,
                                toolState,
                                saveState,
                                settings,
                                tools,
                                shortcuts,
                                size,
                              ),
                            ),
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
  Widget _buildBody(
    DocumentLoadSuccess state,
    ToolRuntimeState currentIndex,
    DocumentSaveState saveState,
    ButterflySettings settings,
    List<Tool> tools,
    Set<InputMapping> shortcuts,
    double size,
  ) {
    final fullSize = (size + kSpace1) * settings.toolbarRows;
    final bloc = context.read<DocumentBloc>();
    final cubit = context.read<EditorController>();
    final isMobile = widget.isMobile;
    final noteColors = NoteColors.of(context);
    final temp = currentIndex.temporaryHandler;
    final tempData = temp?.data;
    final hasTemp = temp != null && tempData != null;
    final windowState = context.watch<WindowCubit>().state;
    final hasFullScreenMenu = windowState.fullScreen || saveState.fullScreen;
    final reservedSlots = 2 + (hasTemp ? 1 : 0) + (hasFullScreenMenu ? 1 : 0);
    final visibleToolCount = (kMaxVisibleToolbarButtons - reservedSlots).clamp(
      0,
      tools.length,
    );
    final visibleTools = tools.take(visibleToolCount).toList(growable: false);
    final overflowTools = tools.skip(visibleToolCount).toList(growable: false);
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
              if (hasTemp) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: kSpace1),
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
                //itemDragEnable: (index) => index != visibleTools.length,
                itemCount: visibleTools.length + 1,
                proxyDecorator: (child, index, animation) {
                  return Material(color: Colors.transparent, child: child);
                },
                itemBuilder: (context, i) {
                  if (visibleTools.length <= i) {
                    final add = Padding(
                      key: ObjectKey('add-button'),
                      padding: direction == .horizontal
                          ? const EdgeInsets.only(
                              right: kSpace1,
                              left: kSpace2,
                              top: kSpace2,
                              bottom: kSpace2,
                            )
                          : const EdgeInsets.only(
                              right: kSpace2,
                              left: kSpace2,
                              top: kSpace2,
                              bottom: kSpace1,
                            ),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          AspectRatio(
                            aspectRatio: 1,
                            child: FloatingActionButton.small(
                              tooltip: AppLocalizations.of(context).add,
                              heroTag: null,
                              elevation: 0,
                              focusElevation: 0,
                              hoverElevation: 0,
                              highlightElevation: 0,
                              backgroundColor: noteColors.accent,
                              foregroundColor: noteColors.surface,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  kRadiusCard,
                                ),
                              ),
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
                  final tool = visibleTools[i];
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
                            final noteColors = NoteColors.of(context);
                            final color = switch (status) {
                              .normal => null,
                              .disabled => noteColors.textTertiary,
                              .selected => noteColors.accent,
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
                      visibleTools[newIndex],
                      true,
                    );
                    return;
                  }
                  final id = visibleTools[oldIndex].id;
                  if (id == null) return;
                  final delete = newIndex >= visibleTools.length;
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
                child: BlocBuilder<EditorViewCubit, EditorViewState>(
                  builder: (context, viewState) {
                    final locks = viewState.locks;
                    Widget buildLockButton(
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
                      icon: const PhosphorIcon(PhosphorIconsLight.dotsThree),
                      tooltip: MaterialLocalizations.of(context)
                          .moreButtonTooltip,
                    );
                    final overflowMenu = MenuAnchor(
                      key: const Key('toolbar-overflow-menu'),
                      alignmentOffset: widget.edgeAttached
                          ? const Offset(0, kSpace2)
                          : Offset.zero,
                      menuChildren: [
                        for (
                          var offset = 0;
                          offset < overflowTools.length;
                          offset++
                        ) ...[
                          Builder(
                            builder: (context) {
                              final toolIndex = visibleToolCount + offset;
                              final tool = overflowTools[offset];
                              final toolSelected =
                                  toolIndex == currentIndex.index;
                              var label = tool.name.trim();
                              if (label.isEmpty) {
                                label = tool.getLocalizedName(context);
                              }
                              return MenuItemButton(
                                leadingIcon: PhosphorIcon(
                                  tool.icon(filled: toolSelected),
                                  color: toolSelected
                                      ? noteColors.accent
                                      : null,
                                ),
                                onPressed: () {
                                  if (_mouseState == _MouseState.multi) {
                                    cubit.toolCubit.insertSelection(tool, true);
                                  } else if (!toolSelected || temp != null) {
                                    cubit.toolCubit.resetSelection();
                                    cubit.toolCubit.changeTool(
                                      cubit,
                                      bloc,
                                      index: toolIndex,
                                      context: context,
                                    );
                                  } else {
                                    cubit.toolCubit.changeSelection(tool, true);
                                  }
                                },
                                child: Text(label),
                              );
                            },
                          ),
                        ],
                        if (overflowTools.isNotEmpty) const Divider(height: 1),
                        MenuItemButton(
                          leadingIcon: const PhosphorIcon(
                            PhosphorIconsLight.wrench,
                          ),
                          onPressed: () {
                            cubit.toolCubit.changeSelection(cubit);
                          },
                          child: Text(AppLocalizations.of(context).document),
                        ),
                        SubmenuButton(
                          leadingIcon: const PhosphorIcon(
                            PhosphorIconsLight.lockKey,
                          ),
                          menuChildren: [
                            buildLockButton(
                              locks.lockCollection,
                              () => locks.copyWith(
                                lockCollection: !locks.lockCollection,
                              ),
                              PhosphorIconsLight.folder,
                              AppLocalizations.of(context).collection,
                            ),
                            buildLockButton(
                              locks.lockLayer,
                              () => locks.copyWith(lockLayer: !locks.lockLayer),
                              PhosphorIconsLight.folder,
                              AppLocalizations.of(context).layer,
                            ),
                            buildLockButton(
                              locks.lockZoom,
                              () => locks.copyWith(lockZoom: !locks.lockZoom),
                              PhosphorIconsLight.magnifyingGlassPlus,
                              AppLocalizations.of(context).zoom,
                            ),
                            buildLockButton(
                              locks.lockRotation,
                              () => locks.copyWith(
                                lockRotation: !locks.lockRotation,
                              ),
                              PhosphorIconsLight.arrowClockwise,
                              AppLocalizations.of(context).rotation,
                            ),
                            buildLockButton(
                              locks.lockHorizontal,
                              () => locks.copyWith(
                                lockHorizontal: !locks.lockHorizontal,
                              ),
                              PhosphorIconsLight.arrowsHorizontal,
                              AppLocalizations.of(context).horizontal,
                            ),
                            buildLockButton(
                              locks.lockVertical,
                              () => locks.copyWith(
                                lockVertical: !locks.lockVertical,
                              ),
                              PhosphorIconsLight.arrowsVertical,
                              AppLocalizations.of(context).vertical,
                            ),
                          ],
                          child: Text(AppLocalizations.of(context).lock),
                        ),
                      ],
                      style: const MenuStyle(alignment: Alignment.bottomLeft),
                      builder: (context, controller, child) {
                        final button = menuButtonBuilder(
                          context,
                          controller,
                          child,
                        );
                        if (!widget.edgeAttached) return button;
                        return SizedBox(
                          height: direction == .horizontal ? fullSize : null,
                          width: direction == .vertical ? fullSize : null,
                          child: Center(child: button),
                        );
                      },
                    );
                    final children = [
                      overflowMenu,
                      if (hasFullScreenMenu)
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
