import 'dart:async';
import 'dart:math';

import 'package:butterfly/actions/full_screen.dart';
import 'package:butterfly/actions/background.dart';
import 'package:butterfly/actions/settings.dart';
import 'package:butterfly/actions/svg_export.dart';
import 'package:butterfly/api/open.dart';
import 'package:butterfly/api/save.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/dialogs/collaboration/dialog.dart';
import 'package:butterfly/dialogs/export/batch.dart';
import 'package:butterfly/dialogs/import/add.dart';
import 'package:butterfly/models/paper_settings.dart';
import 'package:butterfly/services/batch_export.dart';
import 'package:butterfly/services/import.dart';
import 'package:butterfly/services/network.dart';
import 'package:butterfly/services/wakelock_service.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly/views/home/paper_settings_sheet.dart';
import 'package:butterfly/views/pen_only_toggle.dart';
import 'package:butterfly/widgets/search.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:material_leap/material_leap.dart';
import 'package:networker/networker.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:synchronized/synchronized.dart';

import '../actions/export.dart';
import '../actions/image_export.dart';
import '../actions/new.dart';
import '../actions/packs.dart';
import '../actions/pdf_export.dart';
import '../bloc/document_bloc.dart';
import '../cubits/settings.dart';
import '../embed/action.dart';
import '../embed/embedding.dart';
import 'navigator/view.dart';

import 'package:lw_file_system/lw_file_system.dart';

const double kNotewiseTopBarHeight = 52.0;

const _floatingTitleShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(20)),
);
const kFloatingEditorMenuTheme = MenuThemeData(
  style: MenuStyle(
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
      ),
    ),
  ),
);

class PadAppBar extends StatelessWidget implements PreferredSizeWidget {
  final GlobalKey viewportKey;
  final ToolbarSize size;
  final bool showTools;
  final SearchController searchController;
  final EdgeInsets? padding;
  final bool inView;
  final TextDirection direction;
  final bool floating;
  final bool agentPanelOpen;
  final VoidCallback? onToggleAgentPanel;
  final bool readingMode;
  final VoidCallback? onToggleReadingMode;

  PadAppBar({
    super.key,
    required this.viewportKey,
    required this.size,
    required this.searchController,
    required this.direction,
    this.showTools = true,
    this.inView = false,
    this.padding,
    this.floating = false,
    this.agentPanelOpen = false,
    this.onToggleAgentPanel,
    this.readingMode = false,
    this.onToggleReadingMode,
  });

  late final windowTitleBar = _buildWindowTitleBar();

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    return RepaintBoundary(
      child: Directionality(
        textDirection: .ltr,
        child: floating
            ? MenuTheme(
                data: kFloatingEditorMenuTheme,
                child: _buildFloatingBar(context),
              )
            : DecoratedBox(
                key: const Key('notewise-top-bar'),
                decoration: BoxDecoration(
                  color: noteColors.surface,
                  border: Border(bottom: BorderSide(color: noteColors.border)),
                ),
                child: windowTitleBar,
              ),
      ),
    );
  }

  Widget _buildFloatingBar(BuildContext context) {
    final nativeTitleBar = context.select<SettingsCubit, bool>(
      (cubit) => cubit.state.nativeTitleBar,
    );
    final noteColors = NoteColors.of(context);
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: preferredSize.height,
        child: Stack(
          // Card shadows must continue onto the canvas below the header.
          clipBehavior: Clip.none,
          children: [
            const Positioned.fill(
              child: WindowFreeSpace<SettingsCubit, ButterflySettings>(),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 56,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: _buildLeading(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: MediaQuery.withClampedTextScaling(
                      // Keep the standard app-bar title scaling limit.
                      maxScaleFactor: 1.34,
                      child: _buildTitle(),
                    ),
                  ),
                ),
                if (isWindow && !inView && !nativeTitleBar) ...[
                  const SizedBox(width: 8),
                  Align(
                    alignment: Alignment.topRight,
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        color: noteColors.surface,
                        shape: RoundedRectangleBorder(
                          side: BorderSide(color: noteColors.border),
                        ),
                      ),
                      child:
                          const WindowButtons<SettingsCubit, ButterflySettings>(
                            height: 40,
                          ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  WindowTitleBar _buildWindowTitleBar() =>
      WindowTitleBar<SettingsCubit, ButterflySettings>(
        leadingWidth: 40,
        height: kNotewiseTopBarHeight,
        titleIgnorePointer: false,
        inView: inView,
        leading: _buildLeading(),
        title: _buildTitle(),
      );

  Widget _buildLeading() => Directionality(
    textDirection: direction,
    child: Padding(
      padding: const EdgeInsets.only(left: 4.0),
      child: BlocSelector<DocumentSaveCubit, DocumentSaveState, Embedding?>(
        selector: (state) => state.embedding,
        builder: (context, embedding) {
          final noteColors = NoteColors.of(context);
          if (embedding != null) {
            final isLarge =
                MediaQuery.sizeOf(context).width < LeapBreakpoints.expanded;
            return Center(
              child: MainPopupMenu(
                key: const Key('notewise-overflow-menu'),
                viewportKey: viewportKey,
                isLarge: isLarge,
                padding: padding,
                floating: floating,
                readingMode: readingMode,
                onToggleReadingMode: onToggleReadingMode,
              ),
            );
          }
          final backButton = IconButton(
            key: const Key('notewise-back-button'),
            tooltip: AppLocalizations.of(context).home,
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              minimumSize: const Size(32, 32),
            ),
            icon: PhosphorIcon(
              PhosphorIconsLight.caretLeft,
              size: 20,
              color: noteColors.textPrimary,
            ),
            onPressed: () async {
              final router = GoRouter.of(context);
              final bloc = context.read<DocumentBloc>();
              FocusManager.instance.primaryFocus?.unfocus();
              await Future<void>.delayed(Duration.zero);
              await bloc.save();
              if (router.canPop()) {
                router.pop();
              } else {
                router.go('/');
              }
            },
          );
          return floating
              ? SizedBox.square(
                  dimension: 48,
                  child: DecoratedBox(
                    decoration: notePanelDecoration(noteColors),
                    child: Center(child: backButton),
                  ),
                )
              : Center(child: backButton);
        },
      ),
    ),
  );

  Widget _buildTitle() => Directionality(
    textDirection: direction,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final isMobile =
            MediaQuery.sizeOf(context).width < LeapBreakpoints.compact;
        return _AppBarTitle(
          viewportKey: viewportKey,
          padding: padding,
          isMobile: isMobile,
          searchController: searchController,
          floating: floating,
          showTools: showTools,
          agentPanelOpen: agentPanelOpen,
          onToggleAgentPanel: onToggleAgentPanel,
          readingMode: readingMode,
          onToggleReadingMode: onToggleReadingMode,
        );
      },
    ),
  );

  @override
  Size get preferredSize => floating
      ? Size.fromHeight(max(64, kNotewiseTopBarHeight + 12))
      : const Size.fromHeight(kNotewiseTopBarHeight);
}

class _AppBarTitle extends StatefulWidget {
  final GlobalKey viewportKey;
  final EdgeInsets? padding;
  final SearchController searchController;
  final bool floating;
  final bool showTools;
  final bool agentPanelOpen;
  final VoidCallback? onToggleAgentPanel;
  final bool readingMode;
  final VoidCallback? onToggleReadingMode;

  const _AppBarTitle({
    required this.viewportKey,
    this.padding,
    required this.isMobile,
    required this.searchController,
    this.floating = false,
    this.showTools = true,
    this.agentPanelOpen = false,
    this.onToggleAgentPanel,
    this.readingMode = false,
    this.onToggleReadingMode,
  });

  final bool isMobile;

  @override
  State<_AppBarTitle> createState() => _AppBarTitleState();
}

class _AppBarTitleState extends State<_AppBarTitle> {
  final _nameSubmitLock = Lock();
  final TextEditingController _nameController = .new(),
      _areaController = TextEditingController();
  final FocusNode _nameFocusNode = .new(), _areaFocusNode = FocusNode();

  @override
  void dispose() {
    _nameController.dispose();
    _areaController.dispose();
    _nameFocusNode.dispose();
    _areaFocusNode.dispose();
    super.dispose();
  }

  String _titleFilePath(
    DocumentState state,
    EditorController controller,
    String name,
  ) {
    if (state is! DocumentLoaded) return name;
    final location = controller.saveCubit.state.location;
    return state.fileSystem
        .buildDocumentSystem(
          controller.settingsCubit.getRemote(location.remote),
        )
        .convertNameToFileSystem(
          name: name,
          suffix: location.fileType == .textNote ? '.tbfly' : '.bfly',
          directory: location.parent,
        );
  }

  Future<void> _submitTitle(
    DocumentBloc bloc,
    String? value, {
    Area? area,
    String? areaName,
  }) => _nameSubmitLock.synchronized(() async {
    final submitted =
        value ?? (area == null ? _nameController.text : _areaController.text);
    final currentState = bloc.state;
    if (currentState is! DocumentLoadSuccess) return;
    if (area != null && areaName != null) {
      bloc.add(
        AreaChanged(
          areaName,
          area.copyWith(name: submitted),
          false,
          currentState.pageName,
        ),
      );
      return;
    }
    if (submitted == currentState.metadata.name) return;
    final controller = bloc.editorController;
    final saveState = controller.saveCubit.state;
    if (saveState.embedding != null) {
      bloc.add(DocumentDescriptionChanged(name: submitted));
      return;
    }
    final location = saveState.location;
    if (saveState.isCreating && (location.fileType?.isNote() ?? false)) {
      final savedLocation = await controller.saveCubit.save(
        bloc,
        controller.networkingService,
        location: location.copyWith(
          path: _titleFilePath(currentState, controller, submitted),
        ),
        name: submitted,
        force: true,
        editorSessionCubit: controller.editorSessionCubit,
      );
      if (!location.isEmpty &&
          !savedLocation.isEmpty &&
          (location.path != savedLocation.path ||
              location.remote != savedLocation.remote)) {
        final documentSystem = currentState.fileSystem.buildDocumentSystem(
          controller.settingsCubit.getRemote(location.remote),
        );
        await documentSystem.deleteAsset(location.path);
        await controller.settingsCubit.moveAssetReferences(
          location,
          savedLocation,
        );
      }
    }
    bloc.add(DocumentDescriptionChanged(name: submitted));
  });

  @override
  Widget build(BuildContext context) {
    final bloc = context.read<DocumentBloc>();
    return BlocBuilder<DocumentSaveCubit, DocumentSaveState>(
      buildWhen: (previous, current) =>
          previous.location != current.location ||
          previous.absolute != current.absolute ||
          previous.saved != current.saved ||
          previous.isCreating != current.isCreating ||
          previous.isSaveDelayed != current.isSaveDelayed ||
          previous.embedding?.save != current.embedding?.save ||
          previous.embedding?.editable != current.embedding?.editable ||
          previous.embedding?.fileName != current.embedding?.fileName,
      builder: (context, currentIndex) =>
          BlocBuilder<DocumentBloc, DocumentState>(
            builder: (context, state) {
              final area = state is DocumentLoadSuccess
                  ? state.currentArea
                  : null;
              final areaName = state is DocumentLoadSuccess
                  ? state.currentAreaName
                  : null;
              final displayedName = state is DocumentLoaded
                  ? state.metadata.name
                  : '';
              if (!_nameFocusNode.hasFocus &&
                  displayedName != _nameController.text) {
                _nameController.text = displayedName;
              }
              if (!_areaFocusNode.hasFocus &&
                  _areaController.text != (area?.name ?? '')) {
                _areaController.text = area?.name ?? '';
              }
              return BlocBuilder<SettingsCubit, ButterflySettings>(
                buildWhen: (previous, current) =>
                    previous.flags != current.flags ||
                    previous.showSaveButton != current.showSaveButton,
                builder: (context, settings) {
                  final noteColors = NoteColors.of(context);
                  final canUndo =
                      state is DocumentLoadSuccess && bloc.canSendUndo;
                  final canRedo =
                      state is DocumentLoadSuccess && bloc.canSendRedo;
                  final isLarge =
                      MediaQuery.sizeOf(context).width <
                      LeapBreakpoints.expanded;
                  return LayoutBuilder(
                    builder: (context, constraints) => Row(
                      textDirection: .ltr,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: widget.floating
                              ? SearchButton(
                                  controller: widget.searchController,
                                  viewShape: _floatingTitleShape,
                                  isFullScreen: false,
                                  anchorBuilder: (context, searchButton) =>
                                      DecoratedBox(
                                        decoration: notePanelDecoration(
                                          noteColors,
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 2,
                                          ),
                                          child: _buildAppBar(
                                            state,
                                            area,
                                            areaName,
                                            bloc,
                                            currentIndex,
                                            context,
                                            settings,
                                            searchButton: searchButton,
                                          ),
                                        ),
                                      ),
                                )
                              : _buildAppBar(
                                  state,
                                  area,
                                  areaName,
                                  bloc,
                                  currentIndex,
                                  context,
                                  settings,
                                ),
                        ),
                        const SizedBox(width: kSpace1),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              key: const Key('notewise-undo-button'),
                              tooltip: AppLocalizations.of(context).undo,
                              constraints: const BoxConstraints.tightFor(
                                width: 32,
                                height: 32,
                              ),
                              padding: EdgeInsets.zero,
                              style: IconButton.styleFrom(
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                minimumSize: const Size(32, 32),
                              ),
                              icon: PhosphorIcon(
                                PhosphorIconsLight.arrowArcLeft,
                                size: 18,
                                color: canUndo
                                    ? noteColors.textPrimary
                                    : noteColors.textTertiary,
                              ),
                              onPressed: canUndo ? () => bloc.sendUndo() : null,
                            ),
                            IconButton(
                              key: const Key('notewise-redo-button'),
                              tooltip: AppLocalizations.of(context).redo,
                              constraints: const BoxConstraints.tightFor(
                                width: 32,
                                height: 32,
                              ),
                              padding: EdgeInsets.zero,
                              style: IconButton.styleFrom(
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                minimumSize: const Size(32, 32),
                              ),
                              icon: PhosphorIcon(
                                PhosphorIconsLight.arrowArcRight,
                                size: 18,
                                color: canRedo
                                    ? noteColors.textPrimary
                                    : noteColors.textTertiary,
                              ),
                              onPressed: canRedo ? () => bloc.sendRedo() : null,
                            ),
                            const PenOnlyToggle(),
                            if (widget.onToggleAgentPanel != null)
                              IconButton(
                                key: const Key('agent-panel-toggle'),
                                constraints: const BoxConstraints.tightFor(
                                  width: 32,
                                  height: 32,
                                ),
                                padding: EdgeInsets.zero,
                                style: IconButton.styleFrom(
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  minimumSize: const Size(32, 32),
                                  backgroundColor: widget.agentPanelOpen
                                      ? noteColors.accentSoft
                                      : null,
                                ),
                                icon: PhosphorIcon(
                                  widget.agentPanelOpen
                                      ? PhosphorIconsFill.sidebarSimple
                                      : PhosphorIconsLight.sidebarSimple,
                                  size: 18,
                                  color: widget.agentPanelOpen
                                      ? noteColors.accent
                                      : noteColors.textPrimary,
                                ),
                                tooltip: 'Reader',
                                onPressed: widget.onToggleAgentPanel,
                              ),
                            if (currentIndex.embedding == null)
                              MainPopupMenu(
                                key: const Key('notewise-overflow-menu'),
                                viewportKey: widget.viewportKey,
                                isLarge: isLarge,
                                padding: widget.padding,
                                floating: widget.floating,
                                readingMode: widget.readingMode,
                                onToggleReadingMode: widget.onToggleReadingMode,
                              ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
    );
  }

  Widget _buildAppBar(
    DocumentState state,
    Area? area,
    String? areaName,
    DocumentBloc bloc,
    DocumentSaveState currentIndex,
    BuildContext context,
    ButterflySettings settings, {
    Widget? searchButton,
  }) {
    final noteColors = NoteColors.of(context);
    return Row(
      textDirection: .ltr,
      children: [
        Flexible(
          child: StreamBuilder<NetworkState?>(
            stream: context.read<EditorController>().networkingService.stream,
            builder: (context, snapshot) {
              return StatefulBuilder(
                builder: (context, setState) {
                  Future<void> submit(String? value) =>
                      _submitTitle(bloc, value, area: area, areaName: areaName);

                  Widget title = Column(
                    mainAxisAlignment: .center,
                    crossAxisAlignment: .stretch,
                    mainAxisSize: .min,
                    children: [
                      Focus(
                        onFocusChange: (hasFocus) {
                          if (!hasFocus) submit(null);
                        },
                        child: TextFormField(
                          controller: area == null
                              ? _nameController
                              : _areaController,
                          focusNode: area == null
                              ? _nameFocusNode
                              : _areaFocusNode,
                          onFieldSubmitted: submit,
                          onSaved: submit,
                          readOnly: currentIndex.embedding?.editable == false,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: noteColors.textPrimary,
                          ),
                          decoration: InputDecoration(
                            filled: false,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 4,
                            ),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            hintText: AppLocalizations.of(context).untitled,
                            hintStyle: TextStyle(
                              color: noteColors.textTertiary,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ),
                      ),
                      if (snapshot.data?.connection is NetworkerClient)
                        Text(
                          AppLocalizations.of(context).collaboration,
                          style: TextTheme.of(context).bodySmall
                              ?.copyWith(color: noteColors.textSecondary),
                        )
                      else if (currentIndex.embedding != null &&
                          currentIndex.location.path.isNotEmpty)
                        Text(
                          currentIndex.location.pathWithoutLeadingSlash,
                          style: TextTheme.of(context).bodySmall
                              ?.copyWith(color: noteColors.textSecondary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  );
                  return title;
                },
              );
            },
          ),
        ),
        if (state is DocumentLoadSuccess) ...[
          if (state.currentAreaName.isNotEmpty)
            IconButton(
              icon: PhosphorIcon(
                PhosphorIconsLight.signOut,
                size: 18,
                color: noteColors.textPrimary,
              ),
              tooltip: AppLocalizations.of(context).exitArea,
              onPressed: () {
                context.read<DocumentBloc>().add(
                  CurrentAreaChanged('', pageName: state.pageName),
                );
              },
            ),
          ?searchButton,
        ],
      ],
    );
  }
}

class MainPopupMenu extends StatelessWidget {
  final GlobalKey viewportKey;
  final bool isLarge;
  final EdgeInsets? padding;
  final bool floating;
  final bool readingMode;
  final VoidCallback? onToggleReadingMode;

  const MainPopupMenu({
    super.key,
    required this.viewportKey,
    required this.isLarge,
    this.padding,
    this.floating = false,
    this.readingMode = false,
    this.onToggleReadingMode,
  });

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<EditorController>();
    final windowCubit = context.read<WindowCubit>();
    return BlocSelector<
      SettingsCubit,
      ButterflySettings,
      ({bool collaboration, List<AssetLocation> history, bool navigationRail})
    >(
      selector: (state) => (
        collaboration: state.hasFlag('collaboration'),
        history: state.history,
        navigationRail: state.navigationRail,
      ),
      builder: (context, settings) {
        return BlocSelector<WindowCubit, WindowState, bool>(
          selector: (state) => state.fullScreen,
          builder: (context, fullScreen) {
            return BlocSelector<
              DocumentSaveCubit,
              DocumentSaveState,
              ({Embedding? embedding, bool fullScreen, SaveState saved})
            >(
              selector: (state) => (
                embedding: state.embedding,
                fullScreen: state.fullScreen,
                saved: state.saved,
              ),
              builder: (context, saveState) {
                return BlocSelector<
                  EditorInputCubit,
                  EditorInputState,
                  HideState
                >(
                  selector: (state) => state.hideUi,
                  builder: (context, hideUi) {
                    final size = MediaQuery.sizeOf(context);
                    final navigatorRailEnabled =
                        settings.navigationRail || saveState.embedding != null;
                    final effectiveFullScreen =
                        fullScreen || saveState.fullScreen;
                    final openNavigatorAsSidebar =
                        effectiveFullScreen ||
                        (!navigatorRailEnabled &&
                            size.width >= LeapBreakpoints.expanded);
                    final showNavigatorDialog =
                        MediaQuery.sizeOf(context).width <
                            LeapBreakpoints.expanded ||
                        !navigatorRailEnabled ||
                        effectiveFullScreen ||
                        hideUi != .visible;
                    return MenuAnchor(
                      alignmentOffset: floating
                          ? const Offset(0, 8)
                          : Offset.zero,
                      menuChildren: [
                        if (saveState.embedding == null) ...[
                          if (onToggleReadingMode != null)
                            MenuItemButton(
                              key: const Key('reading-mode-toggle'),
                              leadingIcon: PhosphorIcon(
                                readingMode
                                    ? PhosphorIconsFill.bookOpen
                                    : PhosphorIconsLight.bookOpen,
                                color: readingMode
                                    ? NoteColors.of(context).accent
                                    : null,
                              ),
                              onPressed: onToggleReadingMode,
                              child: const Text('Reading mode'),
                            ),
                          MenuItemButton(
                            key: const Key('overflow-add-import'),
                            leadingIcon: const PhosphorIcon(
                              PhosphorIconsLight.plus,
                            ),
                            onPressed: () {
                              final bloc = context.read<DocumentBloc>();
                              final importService = context
                                  .read<ImportService>();
                              showGeneralDialog(
                                context: context,
                                pageBuilder: (ctx, _, _) => MultiBlocProvider(
                                  providers: [BlocProvider.value(value: bloc)],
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
                                barrierLabel: MaterialLocalizations.of(context)
                                    .modalBarrierDismissLabel,
                                transitionDuration: const Duration(
                                  milliseconds: 200,
                                ),
                              );
                            },
                            child: Text(AppLocalizations.of(context).add),
                          ),
                          MenuItemButton(
                            leadingIcon: const PhosphorIcon(
                              PhosphorIconsLight.wrench,
                            ),
                            onPressed: () {
                              cubit.toolCubit.changeSelection(cubit);
                            },
                            child: Text(AppLocalizations.of(context).document),
                          ),
                        ],
                        ...[
                          if (saveState.embedding == null)
                            MenuItemButton(
                              leadingIcon: const PhosphorIcon(
                                PhosphorIconsLight.house,
                              ),
                              child: Text(AppLocalizations.of(context).home),
                              onPressed: () async {
                                final router = GoRouter.of(context);
                                final bloc = context.read<DocumentBloc>();
                                await bloc.save();
                                if (router.canPop()) {
                                  router.pop();
                                } else {
                                  router.go('/');
                                }
                              },
                            ),
                          MenuItemButton(
                            key: const Key('overflow-paper-settings'),
                            leadingIcon: const PhosphorIcon(
                              PhosphorIconsLight.slidersHorizontal,
                            ),
                            onPressed: () {
                              final bloc = context.read<DocumentBloc>();
                              final state = bloc.state;
                              if (state is! DocumentLoadSuccess) return;
                              final initial = PaperSettings.fromPage(
                                state.page,
                              );
                              showPaperSettingsSheet(
                                context,
                                initial: initial,
                                onChanged: (next) =>
                                    applyPaperSettingsToDocumentBloc(
                                      bloc,
                                      next,
                                    ),
                              );
                            },
                            child: Text(
                              Localizations.maybeLocaleOf(context)
                                          ?.languageCode ==
                                      'ru'
                                  ? 'Настройки бумаги'
                                  : 'Paper settings',
                            ),
                          ),
                          MenuItemButton(
                            leadingIcon: const PhosphorIcon(
                              PhosphorIconsLight.image,
                            ),
                            shortcut: const SingleActivator(
                              LogicalKeyboardKey.keyB,
                              control: true,
                            ),
                            onPressed: () {
                              Actions.maybeInvoke<BackgroundIntent>(
                                context,
                                BackgroundIntent(),
                              );
                            },
                            child: Text(
                              AppLocalizations.of(context).background,
                            ),
                          ),
                          SubmenuButton(
                            menuChildren: [
                              MenuItemButton(
                                key: const Key('overflow-export-a4-pdf'),
                                leadingIcon: const PhosphorIcon(
                                  PhosphorIconsLight.filePdf,
                                  textDirection: .ltr,
                                ),
                                onPressed: () {
                                  final bloc = context.read<DocumentBloc>();
                                  final docState = bloc.state;
                                  if (docState is DocumentLoadSuccess) {
                                    final pagedAreas =
                                        PaperSettings.pagedAreasOf(
                                          docState.page,
                                        );
                                    final areaPresets = [
                                      for (final area in pagedAreas)
                                        AreaPreset(
                                          page: docState.pageName,
                                          name: area.name,
                                          area: area,
                                        ),
                                    ];
                                    showExportDialog(
                                      context,
                                      bloc: bloc,
                                      format: ExportFormat.pdf,
                                      areas: areaPresets.isNotEmpty
                                          ? areaPresets
                                          : null,
                                    );
                                    return;
                                  }
                                  Actions.maybeInvoke<PdfExportIntent>(
                                    context,
                                    const PdfExportIntent(),
                                  );
                                },
                                child: Text(
                                  Localizations.maybeLocaleOf(context)
                                              ?.languageCode ==
                                          'ru'
                                      ? 'Экспорт в PDF (A4)'
                                      : 'Export A4 PDF',
                                ),
                              ),
                              MenuItemButton(
                                leadingIcon: const PhosphorIcon(
                                  PhosphorIconsLight.archive,
                                ),
                                shortcut: const SingleActivator(
                                  LogicalKeyboardKey.keyE,
                                  control: true,
                                ),
                                onPressed: () async {
                                  Actions.maybeInvoke<ExportIntent>(
                                    context,
                                    ExportIntent(),
                                  );
                                },
                                child: Text(
                                  AppLocalizations.of(context).packagedFile,
                                ),
                              ),
                              MenuItemButton(
                                leadingIcon: const PhosphorIcon(
                                  PhosphorIconsLight.file,
                                  textDirection: .ltr,
                                ),
                                shortcut: const SingleActivator(
                                  LogicalKeyboardKey.keyE,
                                  control: true,
                                  shift: true,
                                ),
                                onPressed: () async {
                                  Actions.maybeInvoke<ExportIntent>(
                                    context,
                                    ExportIntent(isText: true),
                                  );
                                },
                                child: Text(
                                  AppLocalizations.of(context).rawFile,
                                ),
                              ),
                              MenuItemButton(
                                leadingIcon: const PhosphorIcon(
                                  PhosphorIconsLight.fileSvg,
                                  textDirection: .ltr,
                                ),
                                shortcut: const SingleActivator(
                                  LogicalKeyboardKey.keyE,
                                  alt: true,
                                  control: true,
                                ),
                                onPressed: () async {
                                  Actions.maybeInvoke<SvgExportIntent>(
                                    context,
                                    SvgExportIntent(),
                                  );
                                },
                                child: Text(AppLocalizations.of(context).svg),
                              ),
                              MenuItemButton(
                                leadingIcon: const PhosphorIcon(
                                  PhosphorIconsLight.fileImage,
                                  textDirection: .ltr,
                                ),
                                shortcut: const SingleActivator(
                                  LogicalKeyboardKey.keyE,
                                  alt: true,
                                  control: true,
                                  shift: true,
                                ),
                                onPressed: () {
                                  Actions.maybeInvoke<ImageExportIntent>(
                                    context,
                                    ImageExportIntent(),
                                  );
                                },
                                child: Text(AppLocalizations.of(context).image),
                              ),
                              MenuItemButton(
                                leadingIcon: const PhosphorIcon(
                                  PhosphorIconsLight.filePdf,
                                  textDirection: .ltr,
                                ),
                                shortcut: const SingleActivator(
                                  LogicalKeyboardKey.keyP,
                                  shift: true,
                                  control: true,
                                ),
                                onPressed: () {
                                  Actions.maybeInvoke<PdfExportIntent>(
                                    context,
                                    PdfExportIntent(),
                                  );
                                },
                                child: Text(AppLocalizations.of(context).pdf),
                              ),
                              MenuItemButton(
                                leadingIcon: const PhosphorIcon(
                                  PhosphorIconsLight.notebook,
                                ),
                                onPressed: () async {
                                  final bloc = context.read<DocumentBloc>();
                                  final state = bloc.state;
                                  if (state is! DocumentLoadSuccess) return;
                                  final data = await state.saveData();
                                  if (!context.mounted) return;
                                  exportXopp(
                                    context,
                                    xoppExporter(data),
                                    fileName: state.metadata.name,
                                  );
                                },
                                child: const Text('Xournal++'),
                              ),
                            ],
                            leadingIcon: const PhosphorIcon(
                              PhosphorIconsLight.paperPlaneRight,
                            ),
                            child: Text(AppLocalizations.of(context).export),
                          ),
                          MenuItemButton(
                            leadingIcon: const PhosphorIcon(
                              PhosphorIconsLight.package,
                            ),
                            shortcut: const SingleActivator(
                              LogicalKeyboardKey.keyP,
                              control: true,
                              alt: true,
                            ),
                            onPressed: () {
                              Actions.maybeInvoke<PacksIntent>(
                                context,
                                PacksIntent(),
                              );
                            },
                            child: Text(AppLocalizations.of(context).packs),
                          ),
                          const Divider(),
                        ],
                        if (showNavigatorDialog) ...[
                          ...NavigatorPage.values
                              .where(
                                (page) =>
                                    saveState.embedding == null ||
                                    page != .files,
                              )
                              .map(
                                (e) => MenuItemButton(
                                  leadingIcon: PhosphorIcon(e.icon()),
                                  child: Text(e.getLocalizedName(context)),
                                  onPressed: () {
                                    final viewCubit = context
                                        .read<EditorViewCubit>();
                                    viewCubit.setNavigator(
                                      page: e,
                                      enabled: openNavigatorAsSidebar
                                          ? true
                                          : null,
                                    );
                                    if (openNavigatorAsSidebar) return;
                                    final bloc = context.read<DocumentBloc>();
                                    final transformCubit = context
                                        .read<TransformCubit>();
                                    showDialog(
                                      context: context,
                                      builder: (context) => MultiBlocProvider(
                                        providers: [
                                          BlocProvider.value(value: bloc),
                                          BlocProvider.value(
                                            value: transformCubit,
                                          ),
                                          if (cubit.editorSessionCubit != null)
                                            BlocProvider.value(
                                              value: cubit.editorSessionCubit!,
                                            ),
                                          BlocProvider.value(
                                            value: cubit.rendererCubit,
                                          ),
                                          BlocProvider.value(
                                            value: cubit.toolCubit,
                                          ),
                                          BlocProvider.value(
                                            value: cubit.inputCubit,
                                          ),
                                          BlocProvider.value(
                                            value: cubit.saveCubit,
                                          ),
                                          BlocProvider.value(
                                            value: cubit.viewCubit,
                                          ),
                                        ],
                                        child: RepositoryProvider.value(
                                          value: cubit,
                                          child: DocumentNavigator(
                                            asDialog: true,
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                          const Divider(),
                        ],
                        if (saveState.embedding == null) ...[
                          MenuItemButton(
                            leadingIcon: const PhosphorIcon(
                              PhosphorIconsLight.filePlus,
                              textDirection: .ltr,
                            ),
                            shortcut: const SingleActivator(
                              LogicalKeyboardKey.keyN,
                              control: true,
                            ),
                            onPressed: () {
                              Actions.maybeInvoke<NewIntent>(
                                context,
                                NewIntent(),
                              );
                            },
                            child: Text(
                              AppLocalizations.of(context).newContent,
                            ),
                          ),
                          MenuItemButton(
                            leadingIcon: const PhosphorIcon(
                              PhosphorIconsLight.file,
                              textDirection: .ltr,
                            ),
                            shortcut: const SingleActivator(
                              LogicalKeyboardKey.keyN,
                              shift: true,
                              control: true,
                            ),
                            onPressed: () {
                              Actions.maybeInvoke<NewIntent>(
                                context,
                                NewIntent(fromTemplate: true),
                              );
                            },
                            child: Text(AppLocalizations.of(context).templates),
                          ),
                        ],
                        if (saveState.embedding == null) ...[
                          SubmenuButton(
                            menuChildren: settings.history
                                .map(
                                  (e) => MenuItemButton(
                                    child: Text(e.identifier),
                                    onPressed: () => openFile(context, true, e),
                                  ),
                                )
                                .toList(),
                            leadingIcon: const PhosphorIcon(
                              PhosphorIconsLight.clock,
                            ),
                            child: Text(
                              AppLocalizations.of(context).recentFiles,
                            ),
                          ),
                          MenuItemButton(
                            leadingIcon: const PhosphorIcon(
                              PhosphorIconsLight.gear,
                            ),
                            shortcut: const SingleActivator(
                              LogicalKeyboardKey.keyS,
                              alt: true,
                              control: true,
                            ),
                            onPressed: () => openSettings(context),
                            child: Text(AppLocalizations.of(context).settings),
                          ),
                          MenuItemButton(
                            leadingIcon: const PhosphorIcon(
                              PhosphorIconsLight.eyeSlash,
                            ),
                            shortcut: const SingleActivator(
                              LogicalKeyboardKey.f12,
                            ),
                            onPressed: () {
                              context
                                  .read<EditorInputCubit>()
                                  .enterTouchHideUI();
                            },
                            child: Text(AppLocalizations.of(context).hideUI),
                          ),
                        ],
                        if (saveState.embedding?.fullScreen.canToggle != false)
                          BlocBuilder<WindowCubit, WindowState>(
                            buildWhen: (previous, current) =>
                                previous.fullScreen != current.fullScreen,
                            builder: (context, windowState) {
                              final isFullScreen = saveState.embedding != null
                                  ? saveState.fullScreen
                                  : windowState.fullScreen;
                              return MenuItemButton(
                                leadingIcon: isFullScreen
                                    ? const PhosphorIcon(
                                        PhosphorIconsLight.arrowsIn,
                                      )
                                    : const PhosphorIcon(
                                        PhosphorIconsLight.arrowsOut,
                                      ),
                                shortcut: const SingleActivator(
                                  LogicalKeyboardKey.f11,
                                ),
                                onPressed: () async {
                                  await toggleFullScreen(cubit, windowCubit);
                                },
                                child: Text(
                                  LeapLocalizations.of(context).fullScreen,
                                ),
                              );
                            },
                          ),
                        if (saveState.embedding == null &&
                            settings.collaboration)
                          BlocBuilder<NetworkingService, NetworkState?>(
                            bloc: context
                                .read<EditorController>()
                                .networkingService,
                            builder: (_, state) {
                              final isOpen = state?.connection.isOpen ?? false;
                              return MenuItemButton(
                                leadingIcon: isOpen
                                    ? Icon(
                                        PhosphorIconsFill.users,
                                        color: ColorScheme.of(context).primary,
                                      )
                                    : Icon(PhosphorIconsLight.users),
                                onPressed: () =>
                                    showCollaborationDialog(context),
                                child: Text(
                                  AppLocalizations.of(context).collaboration,
                                  style: TextStyle(
                                    color: isOpen
                                        ? ColorScheme.of(context).primary
                                        : null,
                                  ),
                                ),
                              );
                            },
                          ),
                        if (saveState.embedding?.onOpen != null) ...[
                          MenuItemButton(
                            leadingIcon: const PhosphorIcon(
                              PhosphorIconsLight.folder,
                            ),
                            onPressed: saveState.embedding?.onOpen,
                            child: Text(AppLocalizations.of(context).open),
                          ),
                        ],
                        if (saveState.embedding != null) ...[
                          MenuItemButton(
                            leadingIcon: const PhosphorIcon(
                              PhosphorIconsLight.door,
                            ),
                            child: Text(AppLocalizations.of(context).exit),
                            onPressed: () async {
                              final embedding = saveState.embedding!;
                              if (embedding.isInternal) {
                                embedding.onExit?.call();
                                return;
                              }
                              final bloc = context.read<DocumentBloc>();
                              final documentState = bloc.state;
                              if (documentState is! DocumentLoaded) return;
                              sendEmbedMessage(
                                'exit',
                                await documentState.saveBytes(),
                              );
                            },
                          ),
                        ],
                        if (saveState.embedding == null)
                          ListenableBuilder(
                            listenable: WakelockService.instance,
                            builder: (context, _) {
                              final awake =
                                  WakelockService.instance.preferenceEnabled;
                              final noteColors = NoteColors.of(context);
                              final isRu =
                                  Localizations.maybeLocaleOf(context)
                                      ?.languageCode
                                      .toLowerCase() ==
                                  'ru';
                              return MenuItemButton(
                                key: const Key('overflow-keep-screen-awake'),
                                leadingIcon: PhosphorIcon(
                                  awake
                                      ? PhosphorIconsFill.sun
                                      : PhosphorIconsLight.sun,
                                  color: awake ? noteColors.accent : null,
                                ),
                                trailingIcon: PhosphorIcon(
                                  awake
                                      ? PhosphorIconsFill.checkCircle
                                      : PhosphorIconsLight.circle,
                                  size: 16,
                                  color: awake
                                      ? noteColors.accent
                                      : noteColors.textTertiary,
                                ),
                                onPressed: () {
                                  unawaited(
                                    WakelockService.instance
                                        .setPreferenceEnabled(!awake),
                                  );
                                },
                                child: Text(
                                  isRu
                                      ? 'Не гасить экран'
                                      : 'Keep screen awake',
                                ),
                              );
                            },
                          ),
                      ],
                      style: MenuStyle(
                        shape: WidgetStateProperty.all(
                          RoundedRectangleBorder(
                            borderRadius: BorderRadius.all(
                              Radius.circular(floating ? 20 : 16),
                            ),
                          ),
                        ),
                        maximumSize: WidgetStateProperty.all(
                          Size(
                            (size.width - 32).clamp(100.0, 300.0),
                            (size.height - 70 - (padding?.bottom ?? 0) * 1.5)
                                .clamp(100.0, double.infinity),
                          ),
                        ),
                      ),
                      builder: (context, controller, child) {
                        final noteColors = NoteColors.of(context);
                        return IconButton(
                          constraints: const BoxConstraints.tightFor(
                            width: 32,
                            height: 32,
                          ),
                          padding: EdgeInsets.zero,
                          icon: PhosphorIcon(
                            PhosphorIconsLight.dotsThree,
                            size: 20,
                            color: noteColors.textPrimary,
                          ),
                          style: IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            minimumSize: const Size(32, 32),
                            backgroundColor: controller.isOpen
                                ? noteColors.accentSoft
                                : null,
                          ),
                          tooltip: AppLocalizations.of(context).actions,
                          onPressed: controller.toggle,
                        );
                      },
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }
}
