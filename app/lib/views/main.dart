import 'dart:async';
import 'dart:ui';

import 'package:butterfly/actions/shortcuts.dart';
import 'package:butterfly/api/close.dart';
import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/api/stylus_button.dart';
import 'package:butterfly/api/swamp.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/editor_controller.dart';
import 'package:butterfly/cubits/editor_session.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/cubits/transform.dart';
import 'package:butterfly/dialogs/collaboration/swamp_token.dart';
import 'package:butterfly/embed/embedding.dart';
import 'package:butterfly/embed/view_state.dart';
import 'package:butterfly/handlers/handler.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/models/page_bookmarks.dart';
import 'package:butterfly/models/tape_model.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:butterfly/renderers/renderer.dart';
import 'package:butterfly/services/audio_service.dart';
import 'package:butterfly/services/document_state.dart';
import 'package:butterfly/services/display_calibration.dart';
import 'package:butterfly/services/export.dart';
import 'package:butterfly/services/font.dart';
import 'package:butterfly/services/import.dart';
import 'package:butterfly/services/llm_backend.dart';
import 'package:butterfly/services/network.dart';
import 'package:butterfly/services/wakelock_service.dart';
import 'package:butterfly/views/agent_panel/agent_panel.dart';
import 'package:butterfly/views/agent_panel/agent_panel_source.dart';
import 'package:butterfly/views/agent_panel/notebook_agent_source.dart';
import 'package:butterfly/views/app_bar.dart';
import 'package:butterfly/views/audio/audio_bar.dart';
import 'package:butterfly/views/home/paged_manager_sheet.dart';
import 'package:butterfly/views/sources/sources_hub.dart';
import 'package:butterfly/views/toolbar/quick_labels_bar.dart';
import 'package:butterfly/views/toolbar/tape_overlay.dart';
import 'package:butterfly/views/toolbar/zoombox_panel.dart';
import 'package:butterfly/views/view/reading_mode.dart';
import 'package:butterfly/views/navigator/view.dart';
import 'package:butterfly/views/toolbar/components.dart';
import 'package:butterfly/views/edit.dart';
import 'package:butterfly/views/error.dart';
import 'package:butterfly/views/property.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly/view_painter.dart';
import 'package:butterfly/widgets/document_page_preview.dart';
import 'package:butterfly/widgets/global_shortcuts.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:lw_sysapi/lw_sysapi.dart' show isBrowserPasteShortcut;
import 'package:material_leap/material_leap.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:swamp_api/connection.dart' show SwampAuthenticationException;

import '../actions/color_palette.dart';
import '../models/viewport.dart';
import '../services/asset.dart';
import '../api/changes.dart';
import 'view.dart';
import 'zoom.dart';

class ProjectPage extends StatefulWidget {
  // Route exit callbacks run above the page, outside its widget context.
  static final Map<(GoRouter, LocalKey), FutureOr<bool> Function()>
  _exitChecks = {};

  static FutureOr<bool> onExit(BuildContext context, GoRouterState state) =>
      _exitChecks[(GoRouter.of(context), state.pageKey)]?.call() ?? true;

  final bool absolute;
  final bool isNewDocument;
  final AssetLocation? location;
  final String? initialDirectory;
  final Embedding? embedding;
  final String type;
  final Object? data;
  final String? uri;
  final CollaborationSettings? collaborationSettings;
  final AgentPanelSource? agentPanelSource;

  const ProjectPage({
    super.key,
    this.location,
    this.initialDirectory,
    this.embedding,
    this.type = '',
    this.data,
    this.uri,
    this.collaborationSettings,
    this.absolute = false,
    this.isNewDocument = false,
    this.agentPanelSource,
  });

  @override
  _ProjectPageState createState() => _ProjectPageState();
}

class _ProjectDocumentRuntime {
  final DocumentBloc bloc;
  final TransformCubit transformCubit;
  final EditorSessionCubit? editorSessionCubit;
  final EditorController editorController;
  final ImportService? importService;
  final ExportService? exportService;
  final Embedding? embedding;
  var _closed = false;

  _ProjectDocumentRuntime({
    required this.bloc,
    required this.transformCubit,
    this.editorSessionCubit,
    required this.editorController,
    this.importService,
    this.exportService,
    this.embedding,
  });

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    clearDocumentPagePreviewCache(bloc);
    if (embedding == null &&
        !bloc.isClosed &&
        bloc.state is DocumentLoadSuccess) {
      final saveCubit = bloc.editorController.saveCubit;
      final autosaveEnabled =
          bloc.editorController.settingsCubit.state.autosave;
      if (saveCubit.hasPendingAutosave ||
          (autosaveEnabled && saveCubit.state.saved == SaveState.unsaved)) {
        try {
          await bloc.save();
        } catch (error, stackTrace) {
          debugPrint('Could not save document on close: $error');
          debugPrintStack(stackTrace: stackTrace);
        }
      }
    }
    try {
      await bloc.captureAutomaticThumbnail();
    } catch (error, stackTrace) {
      debugPrint('Could not update automatic thumbnail: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
    embedding?.handler?.unregister();
    if (!bloc.isClosed) {
      await bloc.close();
    }
    if (editorSessionCubit != null && !editorSessionCubit!.isClosed) {
      await editorSessionCubit!.close();
    }
  }
}

class _ProjectPageState extends State<ProjectPage> with WidgetsBindingObserver {
  _ProjectDocumentRuntime? _runtime;
  (GoRouter, LocalKey)? _exitKey;
  Future<bool>? _exitConfirmation;
  final SearchController _searchController = .new();
  late final CloseSubscription _closeSubscription;
  VoidCallback? _stylusButtonUnsubscribe;
  final GlobalKey<MainViewViewportState> _viewportKey = GlobalKey();
  late final AgentPanelSource _agentPanelSource;
  late final bool _ownsAgentPanelSource;
  bool _agentPanelOpen = false;
  bool _readingMode = false;
  bool _floatingStampsOpen = false;
  bool _tapeModeActive = false;
  bool _audioBarOpen = false;
  late final ZoomboxController _zoomboxController;
  bool _isPopping = false;
  int _loadGeneration = 0;
  int _calibrationGeneration = 0;

  @override
  void initState() {
    super.initState();
    _zoomboxController = ZoomboxController();
    unawaited(WakelockService.instance.applyForActiveNote());
    _ownsAgentPanelSource = widget.agentPanelSource == null;
    _agentPanelSource =
        widget.agentPanelSource ??
        NotebookAgentSource(
          documentProvider: () {
            final s = _runtime?.bloc.state;
            return s is DocumentLoadSuccess ? s.data : null;
          },
          activePageProvider: () {
            final s = _runtime?.bloc.state;
            return s is DocumentLoadSuccess ? s.page : null;
          },
          activePageNameProvider: () {
            final s = _runtime?.bloc.state;
            return s is DocumentLoadSuccess ? s.pageName : null;
          },
          llmBackend: HttpAgentLlmBackend(),
        );
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    _closeSubscription = onPreventClose(context, _preventClose);
    _stylusButtonUnsubscribe = StylusButtonService.instance.addListener(
      _handleStylusButtonPressed,
    );
  }

  void _handleStylusButtonPressed() {
    if (!mounted || _readingMode) return;
    final runtime = _runtime;
    if (runtime == null || runtime.editorController.isClosed) return;
    unawaited(runtime.editorController.togglePenEraser());
  }

  void _handleAgentAsk(String query) {
    final source = _agentPanelSource;
    if (source is NotebookAgentSource) {
      unawaited(source.ask(query));
    }
  }

  void _jumpToNotebookTarget({
    String? pageName,
    String? areaName,
    Rect? bounds,
  }) {
    final runtime = _runtime;
    if (runtime == null || runtime.bloc.isClosed) return;
    final state = runtime.bloc.state;
    if (state is! DocumentLoadSuccess) return;

    if (pageName != null && pageName.isNotEmpty && pageName != state.pageName) {
      runtime.bloc.add(PageChanged(pageName));
    }

    final viewportSize =
        runtime
            .editorController
            .rendererCubit
            .state
            .cameraViewport
            .viewportSize ??
        MediaQuery.maybeSizeOf(context) ??
        const Size(800, 600);
    final transform = runtime.transformCubit.state;

    if (areaName != null && areaName.isNotEmpty) {
      final pagedAreas = PaperSettings.pagedAreasOf(state.page);
      for (final area in pagedAreas) {
        if (area.name == areaName) {
          final targetPos = computePagedTargetCameraPosition(
            targetArea: area,
            transform: transform,
            viewportSize: viewportSize,
          );
          runtime.transformCubit.teleport(targetPos);
          return;
        }
      }
    }

    if (bounds != null && !bounds.isEmpty) {
      final zoom = transform.size <= 0 ? 1.0 : transform.size;
      final targetPos = Offset(
        bounds.center.dx - viewportSize.width / (2 * zoom),
        bounds.center.dy - viewportSize.height / (2 * zoom),
      );
      runtime.transformCubit.teleport(targetPos);
    }
  }

  void _handleAgentSourceTap(AgentSource source) {
    _jumpToNotebookTarget(
      pageName: source.pageName,
      areaName: source.areaName,
      bounds: source.bounds,
    );
  }

  void _handleSelectSourceItem(SourceItem item) {
    final runtime = _runtime;
    if (runtime == null || runtime.bloc.isClosed) return;
    if (item.kind == SourceKind.audio) {
      setState(() => _audioBarOpen = true);
      final recId = item.audioRecordingId;
      if (recId != null && recId.isNotEmpty) {
        unawaited(
          AudioSessionController.instance.jumpToAudioTag(
            {'recId': recId, 'ms': item.audioPositionMs ?? 0},
            loadAsset: (assetName) async {
              final s = runtime.bloc.state;
              if (s is! DocumentLoadSuccess) return null;
              return NoteAudioStore.readAudioBytes(s.data, assetName);
            },
          ),
        );
      }
      return;
    }
    unawaited(
      selectSourceItemOnCanvas(
        context: context,
        bloc: runtime.bloc,
        editorController: runtime.editorController,
        item: item,
      ),
    );
  }

  void _toggleTapeMode() {
    setState(() => _tapeModeActive = !_tapeModeActive);
  }

  void _exitTapeMode() {
    if (_tapeModeActive) {
      setState(() => _tapeModeActive = false);
    }
  }

  void _toggleZoombox() {
    final runtime = _runtime;
    final viewportSize =
        runtime
            ?.editorController
            .rendererCubit
            .state
            .cameraViewport
            .viewportSize ??
        MediaQuery.maybeSizeOf(context) ??
        const Size(800, 600);
    _zoomboxController.toggle(
      transform: runtime?.transformCubit.state,
      viewportSize: viewportSize,
    );
    setState(() {});
  }

  void _closeZoombox() {
    _zoomboxController.close();
    setState(() {});
  }

  void _toggleAudioBar() {
    setState(() => _audioBarOpen = !_audioBarOpen);
  }

  void _closeAudioBar() {
    setState(() => _audioBarOpen = false);
  }

  void _handleInsertAgentSuggestion(AgentAnswer answer) {
    final suggestion = answer.suggestion?.trim();
    if (suggestion == null || suggestion.isEmpty) return;
    final runtime = _runtime;
    if (runtime == null || runtime.bloc.isClosed) return;
    final state = runtime.bloc.state;
    if (state is! DocumentLoadSuccess) return;

    final viewportSize =
        MediaQuery.maybeSizeOf(context) ?? const Size(800, 600);
    final centerScreen = Offset(
      viewportSize.width / 2,
      viewportSize.height / 2,
    );
    final canvasPos = runtime.transformCubit.state.localToGlobal(centerScreen);
    final element = createQuickLabelElement(
      label: suggestion,
      position: canvasPos,
      colors: NoteColors.of(context),
      collection: state.currentCollection,
      fontSize: 16.0,
    );
    runtime.bloc.add(
      ElementsCreated(
        [element],
        pageName: state.pageName,
        layer: state.currentLayer,
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_exitKey == null) _registerExitCheck();
    _refreshDisplayCalibration();
  }

  void _registerExitCheck() {
    if (widget.embedding != null) return;
    final settings = ModalRoute.of(context)?.settings;
    final key = settings is Page ? settings.key : null;
    if (key == null) return;
    final exitKey = (GoRouter.of(context), key);
    _exitKey = exitKey;
    ProjectPage._exitChecks[exitKey] = _confirmExit;
  }

  void _refreshDisplayCalibration() => unawaited(_updateDisplayCalibration());

  Future<void> _updateDisplayCalibration() async {
    final runtime = _runtime;
    final generation = ++_calibrationGeneration;
    if (runtime == null ||
        !mounted ||
        !context.read<SettingsCubit>().state.hasFlag('calibratedZoom')) {
      return;
    }
    final profile = await readDisplayCalibrationProfile(context);
    if (mounted &&
        identical(runtime, _runtime) &&
        !runtime.transformCubit.isClosed &&
        generation == _calibrationGeneration) {
      runtime.editorController.viewCubit.setDisplayCalibration(profile);
    }
  }

  @override
  void didChangeMetrics() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refreshDisplayCalibration();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshDisplayCalibration();
      unawaited(WakelockService.instance.applyForActiveNote());
      return;
    }
    final runtime = _runtime;
    if (widget.embedding == null &&
        runtime != null &&
        !runtime.bloc.isClosed &&
        runtime.bloc.state is DocumentLoadSuccess) {
      unawaited(runtime.bloc.save());
    }
  }

  Future<void> _handleBackPop() async {
    if (_isPopping) return;
    setState(() => _isPopping = true);
    try {
      FocusManager.instance.primaryFocus?.unfocus();
      await Future<void>.delayed(Duration.zero);
      final runtime = _runtime;
      if (runtime != null && !runtime.bloc.isClosed) {
        await runtime.bloc.save();
      }
    } catch (error, stackTrace) {
      debugPrint('Could not save document before pop: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
    if (!mounted) return;
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      if (router.canPop()) {
        router.pop();
      } else {
        router.go('/');
      }
    } else {
      await Navigator.of(context).maybePop();
    }
  }

  @override
  void didUpdateWidget(ProjectPage oldWidget) {
    if (oldWidget.location != widget.location ||
        oldWidget.initialDirectory != widget.initialDirectory ||
        oldWidget.absolute != widget.absolute ||
        oldWidget.isNewDocument != widget.isNewDocument ||
        oldWidget.type != widget.type ||
        !identical(oldWidget.data, widget.data) ||
        oldWidget.uri != widget.uri) {
      unawaited(_reloadDocumentState());
    }
    super.didUpdateWidget(oldWidget);
  }

  Future<void> _reloadDocumentState() async {
    await _disposeDocumentState();
    if (mounted) {
      unawaited(_load());
    }
  }

  Future<void> _disposeDocumentState() async {
    _loadGeneration++;
    final runtime = _runtime;
    _runtime = null;
    await runtime?.close();
  }

  Future<void> _load() async {
    final loadGeneration = ++_loadGeneration;
    bool isCurrentLoad() => mounted && loadGeneration == _loadGeneration;
    final settingsCubit = context.read<SettingsCubit>();
    final windowCubit = context.read<WindowCubit>();
    final fileSystem = context.read<ButterflyFileSystem>();
    final absolute = widget.absolute || (widget.location?.absolute ?? false);
    var location = widget.location?.copyWith(absolute: absolute);
    var initialDirectory = widget.initialDirectory;
    final remote = settingsCubit.getRemote(location?.remote);
    final documentSystem = fileSystem.buildDocumentSystem(remote);
    final embedding = widget.embedding;

    if (embedding != null) {
      var language = embedding.language;
      if (language == 'system') {
        language = '';
      }
      if (language != 'user') {
        settingsCubit.changeLocaleTemporarily(language);
      }
    }
    final networkingService = NetworkingService(
      settingsCubit: settingsCubit,
      initialSettings: widget.collaborationSettings,
    );
    final pendingRenderers = <Renderer>[];
    final pendingBackgrounds = <Renderer>[];
    AssetService? pendingAssetService;
    TransformCubit? pendingTransformCubit;
    var runtimeCommitted = false;
    var swampTokenStorageFailed = false;

    Future<void> disposePendingRuntime({
      bool closeNetworkingService = true,
    }) async {
      if (runtimeCommitted) {
        return;
      }
      final transformCubit = pendingTransformCubit;
      if (transformCubit != null && !transformCubit.isClosed) {
        await transformCubit.close();
      }
      pendingTransformCubit = null;
      final assetService = pendingAssetService;
      pendingAssetService = null;
      if (assetService != null) {
        await assetService.dispose();
      }
      for (final renderer in pendingRenderers) {
        renderer.dispose();
      }
      pendingRenderers.clear();
      for (final renderer in pendingBackgrounds) {
        renderer.dispose();
      }
      pendingBackgrounds.clear();
      if (closeNetworkingService && !networkingService.isClosed) {
        await networkingService.close();
      }
    }

    Future<void> cancelLoad() async {
      await disposePendingRuntime();
      if (mounted) context.go('/');
    }

    bool isEncryptedNote(Object? data) {
      try {
        return switch (data) {
          NoteFile file => file.isEncrypted(),
          Uint8List bytes => NoteFile(bytes).isEncrypted(),
          FileSystemFile<NoteFile> file => file.data?.isEncrypted() ?? false,
          _ => false,
        };
      } catch (_) {
        return false;
      }
    }

    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    try {
      if (!absolute && (location?.isRemote ?? false) && remote == null) {
        throw StateError(
          'Storage connection "${location!.remote}" is unavailable',
        );
      }
      final globalImportService = ImportService(
        context,
        storage: remote,
        useDefaultStorage: false,
      );
      final fileType = AssetFileTypeHelper.fromFileExtension(
        location?.fileExtension,
      )?.name;
      NoteData? document;
      final embedData =
          widget.embedding == null || widget.data is! EmbedDocumentData
          ? null
          : widget.data as EmbedDocumentData;
      var data = embedData?.data ?? widget.data;
      Uint8List? loadedDocumentBytes;
      final uri = Uri.tryParse(widget.uri ?? '');
      var type = widget.type.isEmpty ? (fileType ?? widget.type) : widget.type;
      if (widget.uri != null && uri != null) {
        final connectionTechnology = ConnectionTechnology.values.byNameOrNull(
          type,
        );
        try {
          data = await networkingService.createClient(
            uri,
            connectionTechnology,
          );
        } on SwampAuthenticationException {
          final savedToken = await SwampTokenStorage.join.read(uri);
          if (!isCurrentLoad()) rethrow;
          final token = await showSwampJoinTokenDialog(
            context,
            savedToken: savedToken,
          );
          if (!isCurrentLoad()) rethrow;
          if (token == null) {
            final router = GoRouter.of(context);
            if (router.canPop()) {
              router.pop();
            } else {
              router.goNamed('home');
            }
            await disposePendingRuntime();
            return;
          }
          data = await networkingService.createSwampClient(
            uri,
            accessToken: token.value,
          );
          if (isCurrentLoad()) {
            swampTokenStorageFailed = !await SwampTokenStorage.join.save(
              uri,
              token,
            );
          }
        }
        type = '';
      }
      final name = absolute ? location!.fileNameWithoutExtension : '';
      NoteData? defaultDocument;
      final defaultTemplate = settingsCubit.state.defaultTemplate;
      if (embedding == null) {
        final template = await fileSystem.buildTemplateSystem().getDefaultFile(
          defaultTemplate,
        );
        if (template != null && mounted) {
          defaultDocument = template.createDocument(
            name: name,
            createdAt: DateTime.now(),
          );
        }
      }
      defaultDocument ??= DocumentDefaults.createDocument(name: name);
      defaultDocument = addConnectionPasswordToNoteData(
        remote,
        defaultDocument,
      );
      bool failedToLoad = false;
      if (data != null) {
        final encrypted = isEncryptedNote(data);
        if (data is Uint8List) {
          loadedDocumentBytes = data;
        } else if (data is NoteFile) {
          loadedDocumentBytes = data.data;
        }
        document ??= await globalImportService
            .load(type: type, data: data, document: defaultDocument)
            .then((e) => e?.export());
        if (document == null) {
          if (encrypted) {
            await cancelLoad();
            return;
          }
          failedToLoad = true;
        }
      }
      if (location != null &&
          location.path.isNotEmpty &&
          document == null &&
          !failedToLoad) {
        if (!absolute) {
          final asset = await documentSystem.getAsset(location.path);
          if (!isCurrentLoad()) {
            await disposePendingRuntime();
            return;
          }
          if (asset is FileSystemFile<NoteFile>) {
            final encrypted = isEncryptedNote(asset);
            loadedDocumentBytes = asset.data?.data;
            final NoteData? noteData = await globalImportService
                .load(
                  document: defaultDocument,
                  type: widget.type.isEmpty
                      ? (fileType ?? widget.type)
                      : widget.type,
                  data: asset.data,
                )
                .then((e) => e?.export());
            if (noteData != null) {
              document = noteData;
            } else {
              if (encrypted) {
                await cancelLoad();
                return;
              }
              failedToLoad = true;
            }
          }
        } else {
          final data = await documentSystem.loadAbsolute(location.path);
          if (data != null) {
            final encrypted = isEncryptedNote(data);
            loadedDocumentBytes = data;
            document = await globalImportService
                .load(
                  document: defaultDocument,
                  type: widget.type.isEmpty
                      ? (fileType ?? widget.type)
                      : widget.type,
                  data: data,
                )
                .then((e) => e?.export());
            if (document == null) {
              if (encrypted) {
                await cancelLoad();
                return;
              }
              failedToLoad = true;
            }
          }
        }
      }
      if (document != null) {
        document = await checkFileChanges(context, document);
        if (!isCurrentLoad()) {
          await disposePendingRuntime();
          return;
        }
        if (document == null) {
          await cancelLoad();
          return;
        }
      }
      if (!isCurrentLoad()) {
        await disposePendingRuntime();
        return;
      }
      if (failedToLoad) {
        final transformCubit = TransformCubit(pixelRatio);
        final editorController = EditorController(
          settingsCubit,
          transformCubit,
          CameraViewport.unbaked(),
          networkingService: networkingService,
        );
        final bloc = DocumentBloc.error(
          fileSystem,
          editorController,
          windowCubit,
          AppLocalizations.of(context).errorWhileImportingContent,
        );
        setState(() {
          _runtime = _ProjectDocumentRuntime(
            bloc: bloc,
            transformCubit: transformCubit,
            editorController: editorController,
            importService: ImportService(context, bloc: bloc),
            exportService: ExportService(context, bloc),
            embedding: embedding,
          );
        });
        runtimeCommitted = true;
        return;
      }
      var documentOpened = document != null;
      if (!documentOpened && !absolute) {
        location = null;
      }
      if (!isCurrentLoad()) {
        await disposePendingRuntime();
        return;
      }
      if (document == null) {
        if (embedding != null) {
          document = defaultDocument;
        } else {
          final template =
              await fileSystem
                  .buildTemplateSystem(remote)
                  .getDefaultFile(defaultTemplate) ??
              await DocumentDefaults.createTemplate();
          document = template.createDocument(
            name: name,
            createdAt: DateTime.now(),
          );
          initialDirectory ??= template.getMetadata()?.directory;
        }
      }
      await context.read<FontService>().loadFonts(document);
      if (!isCurrentLoad()) {
        await disposePendingRuntime();
        return;
      }
      location ??= embedding?.location;
      location ??= AssetLocation(
        path: embedding?.fileName ?? widget.location?.path ?? '',
        remote: remote?.identifier ?? '',
      );
      if (!absolute &&
          embedding == null &&
          !location.isEmpty &&
          (!documentOpened || !(location.fileType?.isNote() ?? false))) {
        initialDirectory = documentOpened ? location.parent : location.path;
        location = location.copyWith(path: '');
      }
      final persistDocumentState = embedding == null;
      final pathKey = persistDocumentState
          ? documentStatePathKeyOrNull(
              location,
              remoteStorage: remote is RemoteStorage,
            )
          : null;
      final contentHash = !persistDocumentState || loadedDocumentBytes == null
          ? null
          : documentStateContentHash(loadedDocumentBytes);
      final documentStateService = DocumentStateService(
        fileSystem.buildDocumentStateSystem(remote),
        settingsProvider: () => settingsCubit.state.documentStatePersistence,
      );
      final restoredSession = await documentStateService.load(
        contentHash: contentHash,
        pathKey: pathKey,
        allowContentHash: loadedDocumentBytes != null,
      );
      final fallbackPageName = document.getPages(true).firstOrNull;
      final jumpCandidates = <String>[
        if (location.path.isNotEmpty) location.path,
        if (widget.location?.path.isNotEmpty == true) widget.location!.path,
      ];
      int? pendingPageIndex;
      for (final candidate in jumpCandidates) {
        pendingPageIndex = PendingPageJump.consumeFor(candidate);
        if (pendingPageIndex != null) break;
      }
      final allDocPages = document.getPages(true);
      final restoredPageName = restoredSession?.pageName;
      var pageName =
          restoredPageName != null && allDocPages.contains(restoredPageName)
          ? restoredPageName
          : fallbackPageName;
      var page =
          document.getPage(pageName ?? '') ?? DocumentDefaults.createPage();
      if (pendingPageIndex != null &&
          !PaperSettings.isPagedMode(page) &&
          allDocPages.length > 1) {
        final targetDocIdx = pendingPageIndex.clamp(0, allDocPages.length - 1);
        pageName = allDocPages[targetDocIdx];
        page = document.getPage(pageName) ?? page;
      }
      final initialSession = EditorSessionCubit.buildInitial(
        restored: restoredSession,
        document: document,
        page: page,
        fallbackPageName: pageName,
        fallbackLocks:
            settingsCubit.state.documentStatePersistence.defaultLocks,
        pathKey: pathKey,
        contentHash: contentHash,
        isCreating:
            ((widget.isNewDocument || !documentOpened) &&
            embedding == null &&
            !absolute),
      );
      final renderers = page.layers
          .expand(
            (layer) => layer.content.map(
              (element) => Renderer.fromInstance(element, layer.id),
            ),
          )
          .toList();
      final assetService = AssetService();
      final transformCubit = TransformCubit(pixelRatio);
      transformCubit.teleport(
        Offset(
          initialSession.camera.positionX,
          initialSession.camera.positionY,
        ),
        initialSession.camera.zoom,
        initialSession.camera.rotation,
      );
      final editorSessionCubit = EditorSessionCubit(
        service: documentStateService,
        transformCubit: transformCubit,
        initialState: initialSession,
        pathKey: pathKey,
        contentHash: contentHash,
      );
      pendingAssetService = assetService;
      pendingTransformCubit = transformCubit;
      pendingRenderers.addAll(renderers);
      await Future.wait(
        renderers.map(
          (e) async =>
              await e.setup(transformCubit, document!, assetService, page),
        ),
      );
      if (!isCurrentLoad()) {
        await disposePendingRuntime();
        return;
      }
      final backgrounds = page.backgrounds.map(Renderer.fromInstance).toList();
      pendingBackgrounds.addAll(backgrounds);
      await Future.wait(
        backgrounds.map(
          (e) async => e.setup(transformCubit, document!, assetService, page),
        ),
      );
      if (!isCurrentLoad()) {
        await disposePendingRuntime();
        return;
      }
      Area? pendingPagedArea;
      if (pendingPageIndex != null && PaperSettings.isPagedMode(page)) {
        final pagedAreas = PaperSettings.pagedAreasOf(page);
        if (pagedAreas.isNotEmpty) {
          final targetIdx = pendingPageIndex.clamp(0, pagedAreas.length - 1);
          pendingPagedArea = pagedAreas[targetIdx];
          final viewportSize = MediaQuery.maybeSizeOf(context) ?? Size.zero;
          final targetPos = computePagedTargetCameraPosition(
            targetArea: pendingPagedArea,
            transform: transformCubit.state,
            viewportSize: viewportSize,
          );
          transformCubit.teleport(targetPos);
        }
      } else if (restoredSession == null) {
        final pagedAreas = PaperSettings.isPagedMode(page)
            ? PaperSettings.pagedAreasOf(page)
            : const <Area>[];
        if (pagedAreas.isNotEmpty) {
          final viewportSize = MediaQuery.maybeSizeOf(context) ?? Size.zero;
          final targetPos = computePagedTargetCameraPosition(
            targetArea: pagedAreas.first,
            transform: transformCubit.state,
            viewportSize: viewportSize,
          );
          transformCubit.teleport(targetPos);
        } else {
          transformCubit.teleportToWaypoint(page.getOriginWaypoint());
        }
      }
      embedData?.viewState?.apply(transformCubit);
      final editorController = EditorController(
        settingsCubit,
        transformCubit,
        CameraViewport.unbaked(
          backgrounds: backgrounds,
          unbakedElements: renderers,
          visibleElements: renderers,
          visibleUnbakedElements: renderers,
        ),
        embedding: embedding,
        networkingService: networkingService,
        editorSessionCubit: editorSessionCubit,
        initialDirectory: initialDirectory,
        absolute: absolute && !(location.fileType?.isNote() ?? false),
      );
      final bloc = DocumentBloc(
        fileSystem,
        editorController,
        windowCubit,
        document,
        location,
        assetService,
        page,
        pageName,
        false,
        initialSession.layers.currentLayer.isEmpty
            ? null
            : initialSession.layers.currentLayer,
        initialSession.layers.currentCollection,
        initialSession.layers.invisibleLayers,
      );
      final isImportedDocument =
          documentOpened && !(location.fileType?.isNote() ?? false);
      if (!absolute && isImportedDocument) {
        editorController.saveCubit.setSaveState(saved: SaveState.unsaved);
      }
      networkingService.setup(bloc);
      setState(() {
        _runtime = _ProjectDocumentRuntime(
          bloc: bloc,
          transformCubit: transformCubit,
          editorSessionCubit: editorSessionCubit,
          editorController: editorController,
          importService: ImportService(context, bloc: bloc),
          exportService: ExportService(context, bloc),
          embedding: embedding,
        );
      });
      embedding?.handler?.register(context, bloc);
      runtimeCommitted = true;
      pendingAssetService = null;
      pendingTransformCubit = null;
      pendingRenderers.clear();
      pendingBackgrounds.clear();
      if (pendingPagedArea != null) {
        final jumpArea = pendingPagedArea;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!isCurrentLoad()) return;
          final activeRuntime = _runtime;
          if (activeRuntime == null || activeRuntime.transformCubit.isClosed) {
            return;
          }
          final viewportSize =
              activeRuntime
                  .editorController
                  .rendererCubit
                  .state
                  .cameraViewport
                  .viewportSize ??
              MediaQuery.maybeSizeOf(context) ??
              Size.zero;
          if (viewportSize.isEmpty) return;
          final targetPos = computePagedTargetCameraPosition(
            targetArea: jumpArea,
            transform: activeRuntime.transformCubit.state,
            viewportSize: viewportSize,
          );
          activeRuntime.transformCubit.teleport(targetPos);
        });
      }
    } catch (e, stackTrace) {
      if (kDebugMode) {
        print(e);
      }
      if (!isCurrentLoad()) {
        await disposePendingRuntime();
        return;
      }
      await disposePendingRuntime(closeNetworkingService: false);
      final transformCubit = TransformCubit(pixelRatio);
      final editorController = EditorController(
        settingsCubit,
        transformCubit,
        CameraViewport.unbaked(),
        networkingService: networkingService,
      );
      final bloc = DocumentBloc.error(
        fileSystem,
        editorController,
        windowCubit,
        e.toString(),
        stackTrace,
      );
      setState(() {
        _runtime = _ProjectDocumentRuntime(
          bloc: bloc,
          transformCubit: transformCubit,
          editorSessionCubit: null,
          editorController: editorController,
          embedding: embedding,
        );
      });
      runtimeCommitted = true;
    }
    _refreshDisplayCalibration();
    WidgetsBinding.instance.scheduleFrameCallback((_) async {
      if (!isCurrentLoad()) return;
      _runtime?.bloc.load();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (isCurrentLoad()) {
          _runtime?.editorController.focusNode.requestFocus();
          if (swampTokenStorageFailed) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  AppLocalizations.of(context).swampTokenStorageFailed,
                ),
              ),
            );
          }
        }
      });
    });
  }

  @override
  void dispose() {
    unawaited(WakelockService.instance.setScreenAwake(false));
    if (AudioSessionController.instance.isActive) {
      unawaited(AudioSessionController.instance.stopAll());
    }
    _zoomboxController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    final exitKey = _exitKey;
    if (ProjectPage._exitChecks[exitKey] == _confirmExit) {
      ProjectPage._exitChecks.remove(exitKey);
    }
    _closeSubscription.dispose();
    _stylusButtonUnsubscribe?.call();
    _stylusButtonUnsubscribe = null;
    unawaited(_disposeDocumentState());
    if (_ownsAgentPanelSource) {
      _agentPanelSource.dispose();
    }
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    context.select<SettingsCubit, bool>(
      (cubit) => cubit.state.hasFlag('calibratedZoom'),
    );
    final runtime = _runtime;
    if (runtime == null) {
      return const Material(child: Center(child: CircularProgressIndicator()));
    }
    final padding = MediaQuery.paddingOf(context);
    return MultiBlocProvider(
      providers: [
        BlocProvider.value(value: runtime.bloc),
        BlocProvider.value(value: runtime.transformCubit),
        if (runtime.editorSessionCubit != null)
          BlocProvider.value(value: runtime.editorSessionCubit!),
        BlocProvider.value(value: runtime.editorController.rendererCubit),
        BlocProvider.value(value: runtime.editorController.toolCubit),
        BlocProvider.value(value: runtime.editorController.inputCubit),
        BlocProvider.value(value: runtime.editorController.saveCubit),
        BlocProvider.value(value: runtime.editorController.viewCubit),
      ],
      child: BlocBuilder<DocumentBloc, DocumentState>(
        buildWhen: (previous, current) =>
            previous.runtimeType != current.runtimeType,
        builder: (context, state) {
          if (state is DocumentLoadFailure) {
            return ErrorPage(
              message: state.message,
              stackTrace: state.stackTrace,
            );
          }
          return MultiRepositoryProvider(
            providers: [
              RepositoryProvider.value(value: runtime.editorController),
              RepositoryProvider.value(value: runtime.importService!),
              RepositoryProvider.value(value: runtime.exportService!),
            ],
            child: GestureDetector(
              onTap: () {
                FocusScopeNode currentFocus = FocusScope.of(context);
                if (!currentFocus.hasPrimaryFocus &&
                    currentFocus.focusedChild != null) {
                  FocusManager.instance.primaryFocus?.unfocus();
                }
              },
              child: BlocSelector<WindowCubit, WindowState, bool>(
                selector: (state) => state.fullScreen,
                builder: (context, fullScreen) =>
                    BlocSelector<EditorInputCubit, EditorInputState, HideState>(
                      selector: (state) => state.hideUi,
                      builder: (context, hideUi) =>
                          BlocSelector<
                            DocumentSaveCubit,
                            DocumentSaveState,
                            ({bool editable, bool fullScreen, bool inView})
                          >(
                            selector: (state) => (
                              editable: state.embedding?.editable != false,
                              fullScreen: state.fullScreen,
                              inView: state.embedding?.isInternal ?? false,
                            ),
                            builder: (context, saveState) =>
                                BlocSelector<
                                  SettingsCubit,
                                  ButterflySettings,
                                  ({
                                    bool isInline,
                                    ToolbarSize toolbarSize,
                                    bool floatingEditor,
                                  })
                                >(
                                  selector: (state) => (
                                    isInline: state.isInline,
                                    toolbarSize: state.toolbarSize,
                                    floatingEditor: state.hasFlag(
                                      'floatingEditor',
                                    ),
                                  ),
                                  builder: (context, settings) {
                                    final actions = _buildActions(context);
                                    final floatingEditor =
                                        settings.floatingEditor &&
                                        MediaQuery.sizeOf(context).width >=
                                            LeapBreakpoints.expanded;
                                    final body = _MainBody(
                                      viewportKey: _viewportKey,
                                      agentPanelOpen: _agentPanelOpen,
                                      agentPanelSource: _agentPanelSource,
                                      onCloseAgentPanel: () => setState(
                                        () => _agentPanelOpen = false,
                                      ),
                                      onAgentAsk:
                                          _agentPanelSource
                                              is NotebookAgentSource
                                          ? _handleAgentAsk
                                          : null,
                                      onAgentSourceTap: _handleAgentSourceTap,
                                      onInsertAgentSuggestion:
                                          _handleInsertAgentSuggestion,
                                      onSelectSourceItem:
                                          _handleSelectSourceItem,
                                      onOpenAgentSettings: () => unawaited(
                                        showLlmSettingsDialog(context),
                                      ),
                                      readingMode: _readingMode,
                                      floatingStampsOpen: _floatingStampsOpen,
                                      onPinStamps: () => setState(
                                        () => _floatingStampsOpen = true,
                                      ),
                                      onCloseFloatingStamps: () => setState(
                                        () => _floatingStampsOpen = false,
                                      ),
                                      tapeModeActive: _tapeModeActive,
                                      onToggleTapeMode: _toggleTapeMode,
                                      onExitTapeMode: _exitTapeMode,
                                      zoomboxController: _zoomboxController,
                                      onToggleZoombox: _toggleZoombox,
                                      onCloseZoombox: _closeZoombox,
                                      audioBarOpen: _audioBarOpen,
                                      onToggleAudioBar: _toggleAudioBar,
                                      onCloseAudioBar: _closeAudioBar,
                                    );

                                    return ListenableBuilder(
                                      listenable: keybinder,
                                      builder: (context, child) {
                                        return Actions(
                                          actions: actions,
                                          child: GlobalShortcuts(
                                            shortcuts: _buildShortcuts(
                                              runtime.editorController,
                                            ),
                                            child: child!,
                                          ),
                                        );
                                      },
                                      child: ClipRect(
                                        child: Focus(
                                          focusNode: runtime
                                              .editorController
                                              .focusNode,
                                          autofocus: true,
                                          skipTraversal: true,
                                          onFocusChange: (_) => false,
                                          child: PopScope(
                                            canPop:
                                                widget.embedding != null ||
                                                _isPopping,
                                            onPopInvokedWithResult:
                                                (didPop, result) {
                                                  if (didPop || _isPopping) {
                                                    return;
                                                  }
                                                  unawaited(_handleBackPop());
                                                },
                                            child: Scaffold(
                                              extendBodyBehindAppBar:
                                                  floatingEditor,
                                              appBar:
                                                  state is DocumentPresentationState ||
                                                      fullScreen ||
                                                      saveState.fullScreen ||
                                                      hideUi != .visible
                                                  ? null
                                                  : PadAppBar(
                                                      viewportKey: _viewportKey,
                                                      size:
                                                          settings.toolbarSize,
                                                      searchController:
                                                          _searchController,
                                                      padding: padding,
                                                      direction:
                                                          Directionality.of(
                                                            context,
                                                          ),
                                                      inView: saveState.inView,
                                                      showTools:
                                                          settings.isInline &&
                                                          saveState.editable &&
                                                          !_readingMode,
                                                      floating: floatingEditor,
                                                      agentPanelOpen:
                                                          _agentPanelOpen,
                                                      onToggleAgentPanel: () =>
                                                          setState(
                                                            () => _agentPanelOpen =
                                                                !_agentPanelOpen,
                                                          ),
                                                      readingMode: _readingMode,
                                                      onToggleReadingMode: () =>
                                                          setState(() {
                                                            _readingMode =
                                                                !_readingMode;
                                                            if (_readingMode) {
                                                              _tapeModeActive =
                                                                  false;
                                                              _zoomboxController
                                                                  .close();
                                                            }
                                                          }),
                                                    ),
                                              body: floatingEditor
                                                  ? MenuTheme(
                                                      data:
                                                          kFloatingEditorMenuTheme,
                                                      child: PopupMenuTheme(
                                                        data:
                                                            PopupMenuTheme.of(
                                                              context,
                                                            ).copyWith(
                                                              shape:
                                                                  kFloatingEditorMenuTheme
                                                                      .style!
                                                                      .shape!
                                                                      .resolve(
                                                                        {},
                                                                      ),
                                                            ),
                                                        child: body,
                                                      ),
                                                    )
                                                  : body,
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                          ),
                    ),
              ),
            ),
          );
        },
      ),
    );
  }

  FutureOr<bool> _confirmExit() {
    if (_runtime == null) return true;
    final request = _preventClose();
    if (request == null) return true;
    return _exitConfirmation ??= confirmClose(
      context,
      request,
      onSaveFailed: (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error?.toString() ?? request.message)),
        );
      },
    ).whenComplete(() => _exitConfirmation = null);
  }

  CloseRequest? _preventClose() {
    final saveState = _runtime?.editorController.saveCubit.state;
    final sessionDirty = _runtime?.editorSessionCubit?.isDirty ?? false;
    return saveState?.saved == .saved && !sessionDirty
        ? null
        : CloseRequest(
            message: AppLocalizations.of(context).thereAreUnsavedChanges,
            onSave: _saveBeforeClose,
          );
  }

  Future<bool> _saveBeforeClose() async {
    final runtime = _runtime;
    final bloc = runtime?.bloc;
    if (bloc == null || bloc.isClosed) return false;
    if (bloc.editorController.saveCubit.state.saved != .saved) {
      await bloc.save(force: true);
    } else {
      await runtime?.editorSessionCubit?.saveNow();
    }
    return bloc.editorController.saveCubit.state.saved == .saved &&
        !(runtime?.editorSessionCubit?.isDirty ?? false);
  }

  Map<Type, Action<Intent>> _buildActions(BuildContext context) {
    return <Type, Action<Intent>>{
      UndoIntent: UndoAction(context),
      RedoIntent: RedoAction(context),
      if (widget.embedding == null) NewIntent: NewAction(context),
      SvgExportIntent: SvgExportAction(context),
      ImageExportIntent: ImageExportAction(context),
      PdfExportIntent: PdfExportAction(context),
      ExportIntent: ExportAction(context),
      SettingsIntent: SettingsAction(context),
      ColorPaletteIntent: ColorPaletteAction(context),
      BackgroundIntent: BackgroundAction(context),
      ChangePathIntent: ChangePathAction(context),
      SaveIntent: SaveAction(context),
      ChangeToolIntent: ChangeToolAction(context),
      PacksIntent: PacksAction(context),
      ExitIntent: ExitAction(context),
      FullScreenIntent: FullScreenAction(context),
      HideUIIntent: HideUIAction(context),
      NextIntent: NextAction(context),
      PreviousIntent: PreviousAction(context),
      NextPageIntent: NextPageAction(context),
      PreviousPageIntent: PreviousPageAction(context),
      TogglePresentationIntent: TogglePresentationAction(context),
      PasteIntent: PasteAction(context),
      SelectAllIntent: SelectAllAction(context),
      ZoomIntent: ZoomAction(context),
      RotateIntent: RotateAction(context),
      RotateDragIntent: CallbackAction<RotateDragIntent>(onInvoke: (_) => null),
      ContextMenuIntent: ContextMenuAction(
        () => _viewportKey.currentState?.openContextMenu(),
      ),
      SearchIntent: CallbackAction<SearchIntent>(
        onInvoke: (_) {
          if (_searchController.isOpen) {
            _searchController.closeView(null);
            return null;
          }
          _searchController.openView();
          return null;
        },
      ),
    };
  }

  Map<ShortcutActivator, Intent> _buildShortcuts(EditorController controller) {
    var shortcuts = keybinder.getShortcuts();
    if (widget.embedding != null) {
      shortcuts = Map.from(shortcuts)
        ..removeWhere((key, intent) {
          return intent is ExportIntent ||
              intent is NewIntent ||
              intent is ImageExportIntent ||
              intent is PdfExportIntent ||
              intent is SvgExportIntent ||
              intent is SettingsIntent ||
              intent is ChangePathIntent ||
              intent is SaveIntent ||
              intent is PacksIntent ||
              intent is ZoomIntent ||
              intent is RotateIntent ||
              intent is ChangeToolIntent;
        });
    }
    return {
      for (final entry in shortcuts.entries)
        if (entry.value is! PasteIntent || !isBrowserPasteShortcut(entry.key))
          _EditorShortcutActivator(
            entry.key,
            entry.value is UndoIntent || entry.value is RedoIntent
                ? () => controller.hasFocusedTextField
                : () => controller.isEditingText,
          ): entry.value,
    };
  }
}

/// Checks text input when a key arrives, without requiring a focus change or
/// a rebuild of the project's shortcuts.
class _EditorShortcutActivator extends ShortcutActivator {
  const _EditorShortcutActivator(this.activator, this.isBlocked);

  final ShortcutActivator activator;
  final bool Function() isBlocked;

  @override
  Iterable<LogicalKeyboardKey>? get triggers => activator.triggers;

  @override
  bool accepts(KeyEvent event, HardwareKeyboard state) =>
      activator.accepts(event, state) && !isBlocked();

  @override
  String debugDescribeKeys() => activator.debugDescribeKeys();
}

class _MainBody extends StatelessWidget {
  const _MainBody({
    required this.viewportKey,
    required this.agentPanelOpen,
    required this.agentPanelSource,
    required this.onCloseAgentPanel,
    this.onAgentAsk,
    this.onAgentSourceTap,
    this.onInsertAgentSuggestion,
    this.onSelectSourceItem,
    this.onOpenAgentSettings,
    required this.readingMode,
    required this.floatingStampsOpen,
    required this.onPinStamps,
    required this.onCloseFloatingStamps,
    required this.tapeModeActive,
    required this.onToggleTapeMode,
    required this.onExitTapeMode,
    required this.zoomboxController,
    required this.onToggleZoombox,
    required this.onCloseZoombox,
    required this.audioBarOpen,
    required this.onToggleAudioBar,
    required this.onCloseAudioBar,
  });

  final GlobalKey<MainViewViewportState> viewportKey;
  final bool agentPanelOpen;
  final AgentPanelSource agentPanelSource;
  final VoidCallback onCloseAgentPanel;
  final ValueChanged<String>? onAgentAsk;
  final ValueChanged<AgentSource>? onAgentSourceTap;
  final ValueChanged<AgentAnswer>? onInsertAgentSuggestion;
  final ValueChanged<SourceItem>? onSelectSourceItem;
  final VoidCallback? onOpenAgentSettings;
  final bool readingMode;
  final bool floatingStampsOpen;
  final VoidCallback onPinStamps;
  final VoidCallback onCloseFloatingStamps;
  final bool tapeModeActive;
  final VoidCallback onToggleTapeMode;
  final VoidCallback onExitTapeMode;
  final ZoomboxController zoomboxController;
  final VoidCallback onToggleZoombox;
  final VoidCallback onCloseZoombox;
  final bool audioBarOpen;
  final VoidCallback onToggleAudioBar;
  final VoidCallback onCloseAudioBar;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<DocumentBloc, DocumentState>(
      buildWhen: (previous, current) =>
          (previous is DocumentLoadSuccess &&
              current is! DocumentLoadSuccess) ||
          (previous is! DocumentLoadSuccess && current is DocumentLoadSuccess),
      builder: (context, state) => BlocBuilder<ToolCubit, ToolRuntimeState>(
        buildWhen: (previous, current) =>
            previous.pinned != current.pinned ||
            previous.selection != current.selection,
        builder: (context, toolState) =>
            BlocBuilder<EditorInputCubit, EditorInputState>(
              buildWhen: (previous, current) =>
                  previous.hideUi != current.hideUi,
              builder: (context, inputState) =>
                  BlocBuilder<DocumentSaveCubit, DocumentSaveState>(
                    buildWhen: (previous, current) =>
                        previous.embedding != current.embedding ||
                        previous.fullScreen != current.fullScreen,
                    builder: (context, saveState) =>
                        BlocBuilder<WindowCubit, WindowState>(
                          builder: (context, windowState) =>
                              BlocBuilder<SettingsCubit, ButterflySettings>(
                                buildWhen: (previous, current) =>
                                    previous.toolbarPosition !=
                                        current.toolbarPosition ||
                                    previous.toolbarSize !=
                                        current.toolbarSize ||
                                    previous.toolbarRows !=
                                        current.toolbarRows ||
                                    previous.navigationRail !=
                                        current.navigationRail ||
                                    previous.navigatorPosition !=
                                        current.navigatorPosition ||
                                    previous.optionsPanelPosition !=
                                        current.optionsPanelPosition ||
                                    previous.zoomPosition !=
                                        current.zoomPosition ||
                                    previous.cameraControlsVisibility !=
                                        current.cameraControlsVisibility ||
                                    previous.zoomPanelControls !=
                                        current.zoomPanelControls ||
                                    previous.propertyPosition !=
                                        current.propertyPosition ||
                                    previous.hasFlag('floatingEditor') !=
                                        current.hasFlag('floatingEditor'),
                                builder: (context, settings) {
                                  return LayoutBuilder(
                                    builder: (context, constraints) =>
                                        _buildLayout(
                                          context,
                                          constraints,
                                          state,
                                          toolState,
                                          inputState,
                                          saveState,
                                          windowState,
                                          settings,
                                        ),
                                  );
                                },
                              ),
                        ),
                  ),
            ),
      ),
    );
  }

  Widget _buildLayout(
    BuildContext context,
    BoxConstraints constraints,
    DocumentState state,
    ToolRuntimeState toolState,
    EditorInputState inputState,
    DocumentSaveState saveState,
    WindowState windowState,
    ButterflySettings settings,
  ) {
    // Use PlatformDispatcher as a workaround for MediaQuery.viewInsets not updating fast enough. See: https://stackoverflow.com/a/64473806
    final Iterable<FlutterView> windowViews = PlatformDispatcher.instance.views;
    final double bottomInset = windowViews.isEmpty
        ? 0
        : windowViews.first.viewInsets.bottom /
              windowViews.first.devicePixelRatio;
    final bool isMobile = constraints.maxWidth < LeapBreakpoints.compact;
    final bool isLarge =
        constraints.maxWidth >= LeapBreakpoints.expanded &&
        (constraints.maxHeight + bottomInset) >= 400;

    final floatingEditor =
        settings.hasFlag('floatingEditor') &&
        MediaQuery.sizeOf(context).width >= LeapBreakpoints.expanded;
    final toolbar = ListenableBuilder(
      listenable: Listenable.merge([
        zoomboxController,
        AudioSessionController.instance,
      ]),
      builder: (context, _) => EditToolbar(
        isMobile: isMobile,
        centered: true,
        direction: Axis.horizontal,
        edgeAttached: floatingEditor,
        onPinStamps: onPinStamps,
        isTapeModeActive: tapeModeActive,
        onToggleTapeMode: onToggleTapeMode,
        onExitTapeMode: onExitTapeMode,
        isZoomboxOpen: zoomboxController.isOpen,
        onToggleZoombox: onToggleZoombox,
        isAudioBarOpen:
            audioBarOpen || AudioSessionController.instance.isRecording,
        onToggleAudioBar: onToggleAudioBar,
      ),
    );
    final spacedToolbar = Padding(
      padding: const EdgeInsets.only(
        top: kSpace2,
        left: kSpace3,
        right: kSpace3,
      ),
      child: toolbar,
    );
    final navigatorRailEnabled =
        settings.navigationRail || saveState.embedding != null;
    final fullScreen = windowState.fullScreen || saveState.fullScreen;
    final navigatorEnabled = context.select<EditorViewCubit, bool>(
      (cubit) => cubit.state.navigatorEnabled,
    );
    final showNavigator =
        isLarge &&
        ((navigatorRailEnabled && !fullScreen) ||
            (navigatorEnabled && (fullScreen || !navigatorRailEnabled))) &&
        state is DocumentLoadSuccess &&
        inputState.hideUi == .visible;

    final showAgentPanel =
        agentPanelOpen &&
        state is DocumentLoadSuccess &&
        inputState.hideUi == .visible;

    final Widget? sourcesView = showAgentPanel && onSelectSourceItem != null
        ? BlocBuilder<DocumentBloc, DocumentState>(
            builder: (context, docState) {
              if (docState is! DocumentLoadSuccess) {
                return const SizedBox.shrink();
              }
              return SourcesHubView.fromNoteData(
                data: docState.data,
                currentPage: docState.page,
                currentPageName: docState.pageName,
                onSelectSource: onSelectSourceItem!,
              );
            },
          )
        : null;

    if (readingMode && state is DocumentLoadSuccess) {
      final pageTitle = state.pageName.trim().isNotEmpty
          ? state.pageName
          : state.metadata.name;
      return AgentPanelHost(
        isOpen: showAgentPanel,
        source: agentPanelSource,
        onCollapse: onCloseAgentPanel,
        onAsk: onAgentAsk,
        onSourceTap: onAgentSourceTap,
        onInsert: onInsertAgentSuggestion,
        onOpenSettings: onOpenAgentSettings,
        sourcesView: sourcesView,
        child: ReadingModeView.fromPage(title: pageTitle, page: state.page),
      );
    }

    return AgentPanelHost(
      isOpen: showAgentPanel,
      source: agentPanelSource,
      onCollapse: onCloseAgentPanel,
      onAsk: onAgentAsk,
      onSourceTap: onAgentSourceTap,
      onInsert: onInsertAgentSuggestion,
      onOpenSettings: onOpenAgentSettings,
      sourcesView: sourcesView,
      child: Stack(
        children: [
          MainViewViewport(
            key: viewportKey,
            reserveBottomSystemGestures: windowState.fullScreen,
          ),
          if (!tapeModeActive &&
              state is DocumentLoadSuccess &&
              inputState.hideUi == .visible)
            Positioned.fill(
              child: _AudioStrokeSeekListener(audioBarOpen: audioBarOpen),
            ),
          if (tapeModeActive &&
              state is DocumentLoadSuccess &&
              inputState.hideUi == .visible)
            const Positioned.fill(child: TapeInteractionOverlay()),
          if (state is DocumentLoadSuccess && inputState.hideUi == .visible)
            ListenableBuilder(
              listenable: zoomboxController,
              builder: (context, _) {
                if (!zoomboxController.isOpen) {
                  return const SizedBox.shrink();
                }
                return Positioned.fill(
                  child: ZoomboxFocusFrameOverlay(
                    controller: zoomboxController,
                  ),
                );
              },
            ),
          _buildSelectionListener(context, toolState),
          SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: Row(
                    textDirection: .ltr,
                    children: [
                      if (showNavigator && settings.navigatorPosition == .left)
                        NavigatorView(floating: floatingEditor),
                      _buildCenterColumn(
                        context,
                        settings,
                        fullScreen,
                        inputState,
                        isMobile,
                        spacedToolbar,
                      ),
                      if (showNavigator && settings.navigatorPosition == .right)
                        NavigatorView(floating: floatingEditor),
                    ],
                  ),
                ),
                if (state is DocumentLoadSuccess &&
                    inputState.hideUi == .visible)
                  ListenableBuilder(
                    listenable: zoomboxController,
                    builder: (context, _) {
                      if (!zoomboxController.isOpen) {
                        return const SizedBox.shrink();
                      }
                      return ZoomboxDockedPanel(
                        controller: zoomboxController,
                        onClose: onCloseZoombox,
                      );
                    },
                  ),
              ],
            ),
          ),
          if (floatingStampsOpen &&
              state is DocumentLoadSuccess &&
              inputState.hideUi == .visible)
            Positioned.fill(child: _buildFloatingStampsOverlay(context)),
        ],
      ),
    );
  }

  Widget _buildFloatingStampsOverlay(BuildContext context) {
    return BlocBuilder<DocumentBloc, DocumentState>(
      builder: (context, docState) {
        if (docState is! DocumentLoadSuccess) {
          return const SizedBox.shrink();
        }
        final tools = docState.info.tools;
        final existingIndex = tools.indexWhere((t) => t is StampTool);
        final currentStampTool = existingIndex >= 0
            ? tools[existingIndex] as StampTool
            : StampTool(id: createUniqueId());
        return FloatingStampsPanel(
          currentTool: currentStampTool,
          onClose: onCloseFloatingStamps,
          onExitTapeMode: onExitTapeMode,
          onSelected: (updated) {
            unawaited(
              applyFloatingStampSelection(
                bloc: context.read<DocumentBloc>(),
                cubit: context.read<EditorController>(),
                updated: updated,
                context: context,
                onExitTapeMode: onExitTapeMode,
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSelectionListener(
    BuildContext context,
    ToolRuntimeState toolState,
  ) {
    return Listener(
      behavior: toolState.pinned || toolState.selection == null
          ? HitTestBehavior.translucent
          : .opaque,
      onPointerUp: (details) {
        if (toolState.pinned) return;
        context.read<ToolCubit>().resetSelection();
      },
    );
  }

  Widget _buildCenterColumn(
    BuildContext context,
    ButterflySettings settings,
    bool fullScreen,
    EditorInputState inputState,
    bool isMobile,
    Widget toolbar,
  ) {
    final edgeAttached =
        settings.hasFlag('floatingEditor') &&
        MediaQuery.sizeOf(context).width >= LeapBreakpoints.expanded;
    final showPillToolbar = inputState.hideUi == .visible;

    return Expanded(
      child: Column(
        crossAxisAlignment: .center,
        children: [
          if (showPillToolbar) Center(child: toolbar),
          Expanded(
            child: Stack(
              children: [
                _buildZoomAndTools(
                  context,
                  settings,
                  isMobile,
                  inputState,
                  hideZoomTools: false,
                ),
                Align(
                  alignment: switch (settings.propertyPosition) {
                    .topRight => Alignment.topRight,
                    .topLeft => Alignment.topLeft,
                    .bottomRight => Alignment.bottomRight,
                    .bottomLeft => Alignment.bottomLeft,
                  },
                  child: PropertyView(
                    position: settings.propertyPosition,
                    edgeAttached: edgeAttached,
                  ),
                ),
                if (tapeModeActive && inputState.hideUi == .visible)
                  const Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: EdgeInsets.only(top: kSpace2),
                      child: TapeAllTogglePill(),
                    ),
                  ),
                if (inputState.hideUi == .visible)
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.only(
                        left: kSpace3,
                        right: kSpace3,
                        bottom: kSpace4,
                      ),
                      child: ListenableBuilder(
                        listenable: AudioSessionController.instance,
                        builder: (context, _) {
                          final shouldShowAudio =
                              audioBarOpen ||
                              AudioSessionController.instance.isRecording;
                          if (!shouldShowAudio) {
                            return const SizedBox.shrink();
                          }
                          return BlocBuilder<DocumentBloc, DocumentState>(
                            builder: (context, docState) {
                              if (docState is! DocumentLoadSuccess) {
                                return const SizedBox.shrink();
                              }
                              final bloc = context.read<DocumentBloc>();
                              final locale =
                                  Localizations.maybeLocaleOf(context)
                                          ?.languageCode
                                          .toLowerCase() ==
                                      'en'
                                  ? 'en-US'
                                  : 'ru-RU';
                              return AudioBar(
                                recordings: NoteAudioStore.readRecordings(
                                  docState.data,
                                ),
                                loadAudioBytes: (assetName) async {
                                  final latest = bloc.state;
                                  if (latest is! DocumentLoadSuccess) {
                                    return null;
                                  }
                                  return NoteAudioStore.readAudioBytes(
                                    latest.data,
                                    assetName,
                                  );
                                },
                                onSaveRecording: (meta, audioBytes) =>
                                    NoteAudioStore.persistRecordingToBloc(
                                      bloc,
                                      meta,
                                      audioBytes: audioBytes,
                                    ),
                                onDeleteRecording: (recordingId) =>
                                    NoteAudioStore.deleteRecordingFromBloc(
                                      bloc,
                                      recordingId,
                                    ),
                                onClose: onCloseAudioBar,
                                locale: locale,
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ),
                if (inputState.hideUi == .visible)
                  const Align(
                    alignment: Alignment.bottomRight,
                    child: Padding(
                      padding: EdgeInsets.all(kSpace4),
                      child: PagedModePageCounterPill(),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildZoomAndTools(
    BuildContext context,
    ButterflySettings settings,
    bool isMobile,
    EditorInputState inputState, {
    bool hideZoomTools = false,
  }) {
    final edgeAttached =
        settings.hasFlag('floatingEditor') &&
        MediaQuery.sizeOf(context).width >= LeapBreakpoints.expanded;
    return Padding(
      padding: edgeAttached ? EdgeInsets.zero : const EdgeInsets.all(8.0),
      child: Align(
        alignment: switch (settings.zoomPosition) {
          .topRight => Alignment.topRight,
          .topLeft => Alignment.topLeft,
          .bottomRight => Alignment.bottomRight,
          .bottomLeft => Alignment.bottomLeft,
        },
        child: SizedBox(
          width: settings.zoomPanelControls.panelWidth(),
          child: Column(
            mainAxisSize: .min,
            crossAxisAlignment: switch (settings.zoomPosition) {
              .topRight || .bottomRight => CrossAxisAlignment.end,
              .topLeft || .bottomLeft => CrossAxisAlignment.start,
            },
            children: [
              if (!hideZoomTools)
                _buildZoomToolsRow(
                  settings,
                  isMobile,
                  edgeAttached: edgeAttached,
                ),
              if (inputState.hideUi == .touch)
                FloatingActionButton.small(
                  tooltip: AppLocalizations.of(context).exit,
                  child: const Icon(PhosphorIconsLight.door),
                  onPressed: () {
                    context.read<EditorInputCubit>().exitHideUI();
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildZoomToolsRow(
    ButterflySettings settings,
    bool isMobile, {
    bool edgeAttached = false,
  }) {
    final isLeft =
        settings.zoomPosition == .topLeft ||
        settings.zoomPosition == .bottomLeft;
    final children = [
      if (settings.cameraControlsVisibility != CameraControlsVisibility.hidden)
        Flexible(
          child: ZoomView(isMobile: isMobile, edgeAttached: edgeAttached),
        ),
    ];
    return Row(
      mainAxisAlignment: isLeft ? MainAxisAlignment.start : .end,
      spacing: 8,
      children: isLeft ? children.reversed.toList() : children,
    );
  }
}

bool _matchesSourceKind(PadElement element, SourceKind kind) {
  return switch (kind) {
    SourceKind.image => element is ImageElement,
    SourceKind.pdf => element is PdfElement || element is ImageElement,
    SourceKind.text => element is TextElement || element is MarkdownElement,
    SourceKind.audio => false,
  };
}

/// Non-blocking translucent listener that detects short taps on audio-linked
/// strokes ([findAudioTagAt]) during audio playback or when [AudioBar] is open
/// and not recording, seeking [AudioSessionController] to the stroke's exact
/// millisecond.
class _AudioStrokeSeekListener extends StatefulWidget {
  final bool audioBarOpen;

  const _AudioStrokeSeekListener({required this.audioBarOpen});

  @override
  State<_AudioStrokeSeekListener> createState() =>
      _AudioStrokeSeekListenerState();
}

class _AudioStrokeSeekListenerState extends State<_AudioStrokeSeekListener> {
  Offset? _downPos;
  Duration? _downTime;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AudioSessionController.instance,
      builder: (context, _) {
        final audio = AudioSessionController.instance;
        final active =
            (audio.isPlaying || widget.audioBarOpen) && !audio.isRecording;
        if (!active) {
          return const SizedBox.shrink();
        }
        return Listener(
          key: const Key('audio-stroke-seek-listener'),
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            _downPos = event.localPosition;
            _downTime = event.timeStamp;
          },
          onPointerCancel: (_) {
            _downPos = null;
            _downTime = null;
          },
          onPointerUp: (event) {
            final startPos = _downPos;
            final startTime = _downTime;
            _downPos = null;
            _downTime = null;
            if (startPos == null || startTime == null) return;
            if ((event.localPosition - startPos).distance > 12.0) return;
            if ((event.timeStamp - startTime) >
                const Duration(milliseconds: 350)) {
              return;
            }
            final controller = context.read<EditorController>();
            final handler = controller.toolCubit.getHandler();
            final canSeek =
                audio.isPlaying ||
                audio.isPlaybackPaused ||
                handler is SelectHandler ||
                handler is HandHandler;
            if (!canSeek) return;
            final bloc = context.read<DocumentBloc>();
            final docState = bloc.state;
            if (docState is! DocumentLoadSuccess) return;
            final transform = context.read<TransformCubit>().state;
            final worldPos = transform.localToGlobal(event.localPosition);
            final tag = findAudioTagAt(docState, worldPos);
            if (tag == null) return;
            unawaited(
              audio.jumpToAudioTag(
                tag,
                loadAsset: (assetName) async {
                  final latest = bloc.state;
                  if (latest is! DocumentLoadSuccess) return null;
                  return NoteAudioStore.readAudioBytes(latest.data, assetName);
                },
              ),
            );
          },
        );
      },
    );
  }
}

/// Applies a stamp selected from [FloatingStampsPanel] synchronously to both
/// [DocumentBloc] and [EditorController.toolCubit], clearing any armed quick
/// label, exiting tape mode, replacing stale temporary handlers, and creating
/// a [StampTool] when the document does not have one yet.
@visibleForTesting
Future<void> applyFloatingStampSelection({
  required DocumentBloc bloc,
  required EditorController cubit,
  required StampTool updated,
  BuildContext? context,
  VoidCallback? onExitTapeMode,
}) async {
  PendingQuickLabelController.instance.clear();
  onExitTapeMode?.call();
  if (bloc.isClosed || cubit.isClosed) return;
  final latestState = bloc.state;
  if (latestState is! DocumentLoadSuccess) return;
  final latestTools = latestState.info.tools;
  final stampIndex = latestTools.indexWhere((t) => t is StampTool);
  if (stampIndex >= 0) {
    final existing = latestTools[stampIndex] as StampTool;
    final targetTool = existing.copyWith(component: updated.component);
    bloc.add(ToolsChanged([targetTool]));
    final alreadyOnStamp =
        cubit.toolCubit.state.index == stampIndex &&
        cubit.toolCubit.state.temporaryHandler == null &&
        cubit.toolCubit.state.handler is StampHandler;
    if (alreadyOnStamp) {
      (cubit.toolCubit.state.handler as StampHandler).data = targetTool;
    } else {
      cubit.toolCubit.resetSelection();
      await cubit.toolCubit.changeTool(
        cubit,
        bloc,
        index: stampIndex,
        handler: Handler.fromTool(targetTool),
        context: context,
      );
    }
  } else {
    final created = updated.id != null
        ? updated
        : updated.copyWith(id: createUniqueId());
    bloc.add(ToolCreated(created));
    cubit.toolCubit.resetSelection();
    await cubit.toolCubit.changeTool(
      cubit,
      bloc,
      index: latestTools.length,
      handler: Handler.fromTool(created),
      context: context,
    );
  }
}

/// Locates the live [Renderer] corresponding to a [SourceItem] in [renderers],
/// preferring an exact [SourceItem.elementId] match and falling back to
/// matching element kind + bounds overlap / nearest center.
@visibleForTesting
Renderer<PadElement>? findMatchingSourceRenderer(
  Iterable<Renderer<PadElement>> renderers,
  SourceItem item,
) {
  final list = renderers.toList(growable: false);
  if (list.isEmpty) return null;

  final elementId = item.elementId;
  final hasElementId = elementId != null && elementId.isNotEmpty;
  if (hasElementId) {
    for (final renderer in list) {
      if (renderer.element.id == elementId) {
        return renderer;
      }
    }
  }

  final candidates = list
      .where(
        (renderer) =>
            _matchesSourceKind(renderer.element, item.kind) &&
            (!hasElementId || renderer.element.id == null),
      )
      .toList(growable: false);
  if (candidates.isEmpty) return null;

  if (!item.bounds.isEmpty && item.bounds.isFinite) {
    Renderer<PadElement>? bestOverlapping;
    double bestOverlapDist = double.infinity;
    Renderer<PadElement>? bestNear;
    double bestNearDist = double.infinity;

    for (final renderer in candidates) {
      final rect = renderer.rect ?? renderer.expandedRect;
      if (rect == null || !rect.isFinite) continue;
      final dist = (rect.center - item.bounds.center).distance;
      if (rect.overlaps(item.bounds) && dist < bestOverlapDist) {
        bestOverlapDist = dist;
        bestOverlapping = renderer;
      }
      if (dist <= 64.0 && dist < bestNearDist) {
        bestNearDist = dist;
        bestNear = renderer;
      }
    }
    if (bestOverlapping != null) return bestOverlapping;
    if (bestNear != null) return bestNear;
  }

  return candidates.length == 1 ? candidates.first : null;
}

/// Switches to [item]'s Butterfly page (if needed), pans the camera to its
/// area / bounds, activates a temporary [SelectHandler], and selects the
/// matching element renderer on the canvas so it is visibly highlighted.
@visibleForTesting
Future<Renderer<PadElement>?> selectSourceItemOnCanvas({
  required BuildContext context,
  required DocumentBloc bloc,
  required EditorController editorController,
  required SourceItem item,
}) async {
  if (bloc.isClosed || editorController.isClosed) return null;
  final initialState = bloc.state;
  if (initialState is! DocumentLoadSuccess) return null;

  final targetPageName = item.pageRealName;
  final needsPageSwitch =
      targetPageName.isNotEmpty && targetPageName != initialState.pageName;

  if (needsPageSwitch) {
    final pageSwitchedFuture = bloc.stream
        .where(
          (next) =>
              next is DocumentLoadSuccess && next.pageName == targetPageName,
        )
        .first
        .timeout(const Duration(seconds: 2));
    final renderersReadyFuture = editorController.rendererCubit.stream
        .where(
          (_) =>
              bloc.state is DocumentLoadSuccess &&
              (bloc.state as DocumentLoadSuccess).pageName == targetPageName &&
              findMatchingSourceRenderer(
                    editorController.rendererCubit.renderers,
                    item,
                  ) !=
                  null,
        )
        .first
        .timeout(const Duration(seconds: 2));
    bloc.add(PageChanged(targetPageName));
    try {
      await pageSwitchedFuture;
    } catch (_) {
      // Proceed best-effort if superseded or timed out.
    }
    if (!context.mounted || bloc.isClosed || editorController.isClosed) {
      return null;
    }
    if (findMatchingSourceRenderer(
          editorController.rendererCubit.renderers,
          item,
        ) ==
        null) {
      try {
        await renderersReadyFuture;
      } catch (_) {
        // Best-effort wait for page renderers to finish reloading.
      }
    }
    if (!context.mounted || bloc.isClosed || editorController.isClosed) {
      return null;
    }
  }

  final currentState = bloc.state;
  if (currentState is! DocumentLoadSuccess) return null;

  final viewportSize =
      editorController.rendererCubit.state.cameraViewport.viewportSize ??
      MediaQuery.maybeSizeOf(context) ??
      const Size(800, 600);
  final transform = editorController.transformCubit.state;

  var pannedToArea = false;
  final areaName = item.areaName;
  if (areaName != null && areaName.isNotEmpty) {
    final pagedAreas = PaperSettings.pagedAreasOf(currentState.page);
    for (final area in pagedAreas) {
      if (area.name == areaName) {
        final targetPos = computePagedTargetCameraPosition(
          targetArea: area,
          transform: transform,
          viewportSize: viewportSize,
        );
        editorController.transformCubit.teleport(targetPos);
        pannedToArea = true;
        break;
      }
    }
  }

  if (!pannedToArea && !item.bounds.isEmpty && item.bounds.isFinite) {
    final zoom = transform.size <= 0 ? 1.0 : transform.size;
    final targetPos = Offset(
      item.bounds.center.dx - viewportSize.width / (2 * zoom),
      item.bounds.center.dy - viewportSize.height / (2 * zoom),
    );
    editorController.transformCubit.teleport(targetPos);
  }

  if (editorController.saveCubit.state.embedding?.editable == false) {
    return null;
  }

  final matched = findMatchingSourceRenderer(
    editorController.rendererCubit.renderers,
    item,
  );
  if (matched == null) return null;

  SelectTool selectTool = SelectTool();
  for (final tool in currentState.info.tools) {
    if (tool is SelectTool) {
      selectTool = tool;
      break;
    }
  }

  final handler = await editorController.toolCubit.changeTemporaryHandler(
    context,
    editorController,
    selectTool,
    bloc: bloc,
    temporaryState: TemporaryState.removeAfterClick,
  );
  if (!context.mounted || bloc.isClosed || editorController.isClosed) {
    return matched;
  }
  if (handler is SelectHandler) {
    await handler.selectElements(bloc, {matched}, returnOnClear: true);
  }
  return matched;
}

/// Compact Notewise floating page-counter pill (`1 / 3  +`) shown in the
/// bottom-right corner when the open page uses Paged A4 layout mode.
class PagedModePageCounterPill extends StatefulWidget {
  const PagedModePageCounterPill({super.key});

  @override
  State<PagedModePageCounterPill> createState() =>
      _PagedModePageCounterPillState();
}

class _PagedModePageCounterPillState extends State<PagedModePageCounterPill>
    with SingleTickerProviderStateMixin {
  static const Duration _addPageDebounce = Duration(milliseconds: 250);

  late final AnimationController _panController;
  Animation<Offset>? _panAnimation;
  TransformCubit? _activeTransformCubit;
  Timer? _addPageDebounceTimer;
  bool _addPageDebouncing = false;

  @override
  void initState() {
    super.initState();
    _panController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 260),
        )..addListener(() {
          final animation = _panAnimation;
          final cubit = _activeTransformCubit;
          if (animation == null || cubit == null || cubit.isClosed) return;
          cubit.teleport(animation.value);
        });
  }

  @override
  void dispose() {
    _addPageDebounceTimer?.cancel();
    _panController.dispose();
    super.dispose();
  }

  void _panToArea(BuildContext context, Area targetArea) {
    final bloc = context.read<DocumentBloc>();
    final transformCubit = context.read<TransformCubit>();
    final controller = context.read<EditorController>();
    final viewportSize =
        controller.rendererCubit.state.cameraViewport.viewportSize ??
        MediaQuery.sizeOf(context);
    final startPos = transformCubit.state.position;
    final targetPos = computePagedTargetCameraPosition(
      targetArea: targetArea,
      transform: transformCubit.state,
      viewportSize: viewportSize,
    );
    _activeTransformCubit = transformCubit;
    _panAnimation = Tween<Offset>(begin: startPos, end: targetPos).animate(
      CurvedAnimation(parent: _panController, curve: Curves.easeOutCubic),
    );
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    unawaited(
      _panController.forward(from: 0).then((_) {
        if (!mounted || bloc.isClosed) return;
        bloc.delayedBake(
          viewportSize: viewportSize,
          pixelRatio: pixelRatio,
          testTransform: false,
        );
      }),
    );
  }

  void _addPageAndPan(BuildContext context) {
    if (_addPageDebouncing) return;
    final bloc = context.read<DocumentBloc>();
    final liveState = bloc.state;
    if (liveState is! DocumentLoadSuccess) return;
    if (!PaperSettings.isPagedMode(liveState.page)) return;

    _addPageDebouncing = true;
    _addPageDebounceTimer?.cancel();
    _addPageDebounceTimer = Timer(_addPageDebounce, () {
      _addPageDebouncing = false;
    });

    final nextArea = PaperSettings.createNextPagedArea(liveState.page.areas);
    bloc.add(
      AreasCreated([AreaPreset(page: liveState.pageName, area: nextArea)]),
    );
    _panToArea(context, nextArea);
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<DocumentBloc, DocumentState>(
      builder: (context, docState) {
        if (docState is! DocumentLoadSuccess) {
          return const SizedBox.shrink();
        }
        if (!PaperSettings.isPagedMode(docState.page)) {
          return const SizedBox.shrink();
        }
        final pagedAreas = PaperSettings.pagedAreasOf(docState.page);
        if (pagedAreas.isEmpty) {
          return const SizedBox.shrink();
        }
        final editable =
            context.read<DocumentSaveCubit>().state.embedding?.editable !=
            false;
        final noteColors = NoteColors.of(context);
        final controller = context.read<EditorController>();
        return BlocBuilder<TransformCubit, CameraTransform>(
          builder: (context, transform) {
            final viewportSize =
                controller.rendererCubit.state.cameraViewport.viewportSize ??
                MediaQuery.sizeOf(context);
            final currentPage = computeCurrentPagedIndex(
              pagedAreas: pagedAreas,
              transform: transform,
              viewportSize: viewportSize,
            );
            return ValueListenableBuilder<int>(
              valueListenable: NoteBookmarksStore.changes,
              builder: (context, _, _) {
                final pageIndex = currentPage - 1;
                final isBookmarked = NoteBookmarksStore.isPageBookmarked(
                  docState.data,
                  pageIndex,
                );
                return DecoratedBox(
                  key: const Key('paged-page-counter-pill'),
                  decoration: notewisePillDecoration(noteColors),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: kSpace3,
                      vertical: kSpace1,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Tooltip(
                          message: 'Менеджер страниц',
                          child: InkWell(
                            key: const Key('paged-page-counter-open-manager'),
                            borderRadius: BorderRadius.circular(kRadiusChip),
                            onTap: () {
                              final bloc = context.read<DocumentBloc>();
                              unawaited(
                                showPagedManagerSheet(
                                  context,
                                  bloc: bloc,
                                  onJumpToPage: (area) =>
                                      _panToArea(context, area),
                                ),
                              );
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: kSpace1,
                                vertical: 2,
                              ),
                              child: Text(
                                '$currentPage / ${pagedAreas.length}',
                                key: const Key('paged-page-counter-label'),
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(
                                      color: noteColors.textPrimary,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ),
                          ),
                        ),
                        if (editable) ...[
                          const SizedBox(width: kSpace1),
                          IconButton(
                            key: const Key('paged-bookmark-toggle'),
                            tooltip: isBookmarked
                                ? 'Убрать закладку'
                                : 'Добавить в закладки',
                            constraints: const BoxConstraints.tightFor(
                              width: 28,
                              height: 28,
                            ),
                            padding: EdgeInsets.zero,
                            style: IconButton.styleFrom(
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              minimumSize: const Size(28, 28),
                            ),
                            icon: PhosphorIcon(
                              isBookmarked
                                  ? PhosphorIconsFill.bookmarkSimple
                                  : PhosphorIconsLight.bookmarkSimple,
                              size: 16,
                              color: isBookmarked
                                  ? noteColors.accent
                                  : noteColors.textSecondary,
                            ),
                            onPressed: () {
                              final bloc = context.read<DocumentBloc>();
                              NoteBookmarksStore.toggleOnBloc(bloc, pageIndex);
                            },
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: kSpace2,
                            ),
                            child: SizedBox(
                              width: 1,
                              height: 18,
                              child: ColoredBox(color: noteColors.border),
                            ),
                          ),
                          Tooltip(
                            message: 'Добавить страницу',
                            child: InkWell(
                              key: const Key('paged-add-page-button'),
                              borderRadius: BorderRadius.circular(kRadiusChip),
                              onTap: () => _addPageAndPan(context),
                              child: Padding(
                                padding: const EdgeInsets.all(kSpace1),
                                child: Icon(
                                  PhosphorIconsLight.plus,
                                  size: 16,
                                  color: noteColors.accent,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}
