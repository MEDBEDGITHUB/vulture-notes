part of '../view.dart';

Future<void> _importDroppedContent(
  BuildContext context,
  SystemDropDetails details,
) async {
  final bloc = context.read<DocumentBloc>();
  final state = bloc.state;
  if (state is! DocumentLoadSuccess) return;
  final camera = bloc.transformCubit.state;
  final position = camera.localToGlobal(details.localPosition);
  // Drops can resolve remote content. Pasted text stays as clipboard data.
  final imported = await details.readContents(safeMode: false);
  if (!context.mounted || bloc.isClosed) return;
  final errors = [...imported.errors];
  final result = await context.read<ImportService>().importContents(
    imported.contents,
    document: state.data,
    position: position,
    onError: errors.add,
  );
  if (!context.mounted || bloc.isClosed) return;
  await result?.submit(
    pageName: state.pageName,
    layer: state.currentLayer,
    position: position,
    viewportRotation: camera.rotation,
  );
  if (errors.isNotEmpty) throw errors.first;
}

void _reportDropError(BuildContext context, Object error, StackTrace stack) {
  talker.error('Could not import dropped content', error, stack);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(AppLocalizations.of(context).errorWhileImportingContent),
    ),
  );
}

Handler _getViewportHandler(DocumentLoaded state, EditorController cubit) =>
    state is DocumentPresentationState
    ? state.handler
    : cubit.toolCubit.getHandler(
        editable: cubit.saveCubit.state.embedding?.editable != false,
      );

class _LoadedViewport extends StatefulWidget {
  const _LoadedViewport({
    required this.bloc,
    required this.state,
    required this.viewportSize,
    required this.touchBottom,
    required this.input,
    required this.canvasKey,
    required this.bake,
    required this.delayBake,
  });

  final DocumentBloc bloc;
  final DocumentLoaded state;
  final Size viewportSize;
  final double touchBottom;
  final _ViewportInputCoordinator input;
  final GlobalKey<_ViewportCanvasState> canvasKey;
  final VoidCallback bake;
  final VoidCallback delayBake;

  @override
  State<_LoadedViewport> createState() => _LoadedViewportState();
}

class _LoadedViewportState extends State<_LoadedViewport>
    with SingleTickerProviderStateMixin {
  bool _pullGestureActive = false;
  double _pullStartOverscroll = 0;
  double _pullOverscroll = 0;
  bool _pullReadyToAdd = false;
  bool _pullPageAdded = false;

  late final AnimationController _panAnimationController;
  Animation<Offset>? _panAnimation;

  @override
  void initState() {
    super.initState();
    _panAnimationController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 260),
        )..addListener(() {
          final animation = _panAnimation;
          if (animation == null || widget.bloc.transformCubit.isClosed) return;
          widget.bloc.transformCubit.teleport(animation.value);
        });
  }

  @override
  void dispose() {
    _panAnimationController.dispose();
    super.dispose();
  }

  void _stopPanAnimation() {
    if (_panAnimationController.isAnimating) {
      _panAnimationController.stop();
    }
    _panAnimation = null;
  }

  void _beginPullUpTracking(EditorController cubit, ScaleStartDetails details) {
    _stopPanAnimation();
    _pullPageAdded = false;
    final state = widget.bloc.state;
    if (state is! DocumentLoadSuccess ||
        details.pointerCount != 1 ||
        cubit.saveCubit.state.embedding?.editable == false ||
        !PaperSettings.isPagedMode(state.page)) {
      _resetPullUpState();
      return;
    }
    final pagedAreas = PaperSettings.pagedAreasOf(state.page);
    if (pagedAreas.isEmpty) {
      _resetPullUpState();
      return;
    }
    _pullGestureActive = true;
    _pullStartOverscroll = computePagedBottomOverscroll(
      lastPageRect: pagedAreas.last.rect,
      transform: widget.bloc.transformCubit.state,
      viewportSize: widget.viewportSize,
    );
    if (_pullOverscroll != 0 || _pullReadyToAdd) {
      setState(() {
        _pullOverscroll = 0;
        _pullReadyToAdd = false;
      });
    }
  }

  void _updatePullUpOverscroll(ScaleUpdateDetails details) {
    if (!mounted || !_pullGestureActive || _pullPageAdded) return;
    // Never track pull-up page creation during multi-touch, pinch-zoom, or
    // tool-handled drawing gestures.
    if (details.pointerCount != 1 ||
        (details.scale - 1.0).abs() >= 0.01 ||
        widget.input._isHandlerGesture) {
      _resetPullUpState();
      return;
    }
    final docState = widget.bloc.state;
    if (docState is! DocumentLoadSuccess ||
        !PaperSettings.isPagedMode(docState.page)) {
      _resetPullUpState();
      return;
    }
    final pagedAreas = PaperSettings.pagedAreasOf(docState.page);
    if (pagedAreas.isEmpty) {
      _resetPullUpState();
      return;
    }
    final rawOverscroll = computePagedBottomOverscroll(
      lastPageRect: pagedAreas.last.rect,
      transform: widget.bloc.transformCubit.state,
      viewportSize: widget.viewportSize,
    );
    final effectiveOverscroll = computeEffectivePullUpOverscroll(
      rawOverscroll: rawOverscroll,
      startOverscroll: _pullStartOverscroll,
    );
    final ready = effectiveOverscroll >= kPullUpAddPageTriggerThreshold;
    final wasVisible = _pullOverscroll >= kPullUpAddPageHintThreshold;
    final isVisible = effectiveOverscroll >= kPullUpAddPageHintThreshold;
    if (wasVisible != isVisible ||
        _pullReadyToAdd != ready ||
        (isVisible && (_pullOverscroll - effectiveOverscroll).abs() >= 2.0)) {
      setState(() {
        _pullOverscroll = effectiveOverscroll;
        _pullReadyToAdd = ready;
      });
    } else {
      _pullOverscroll = effectiveOverscroll;
      _pullReadyToAdd = ready;
    }
  }

  void _resetPullUpState() {
    final needsRebuild =
        _pullOverscroll >= kPullUpAddPageHintThreshold || _pullReadyToAdd;
    _pullGestureActive = false;
    _pullStartOverscroll = 0;
    if (needsRebuild && mounted) {
      setState(() {
        _pullOverscroll = 0;
        _pullReadyToAdd = false;
      });
    } else {
      _pullOverscroll = 0;
      _pullReadyToAdd = false;
    }
  }

  void _appendNextPagedAreaAndScroll() {
    final docState = widget.bloc.state;
    if (docState is! DocumentLoadSuccess ||
        !PaperSettings.isPagedMode(docState.page)) {
      return;
    }
    final nextArea = PaperSettings.createNextPagedArea(docState.page.areas);
    widget.bloc.add(
      AreasCreated([AreaPreset(page: docState.pageName, area: nextArea)]),
    );
    final transformCubit = widget.bloc.transformCubit;
    widget.canvasKey.currentState?.settleSlide(transformCubit);
    final startPos = transformCubit.state.position;
    final targetPos = computePagedTargetCameraPosition(
      targetArea: nextArea,
      transform: transformCubit.state,
      viewportSize: widget.viewportSize,
    );
    _panAnimation = Tween<Offset>(begin: startPos, end: targetPos).animate(
      CurvedAnimation(
        parent: _panAnimationController,
        curve: Curves.easeOutCubic,
      ),
    );
    unawaited(
      _panAnimationController.forward(from: 0).then((_) {
        if (!mounted) return;
        widget.delayBake();
      }),
    );
  }

  Widget _buildPullUpIndicator(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final accentColor = _pullReadyToAdd
        ? noteColors.accent
        : noteColors.textSecondary;
    final decoration = notewisePillDecoration(noteColors).copyWith(
      border: Border.all(
        color: _pullReadyToAdd ? noteColors.accent : noteColors.border,
      ),
    );
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.only(bottom: kSpace6),
        child: IgnorePointer(
          child: DecoratedBox(
            key: const Key('paged-pull-up-indicator'),
            decoration: decoration,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kSpace4,
                vertical: kSpace2,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _pullReadyToAdd
                        ? Icons.add_circle_outline
                        : Icons.arrow_upward_rounded,
                    size: 16,
                    color: accentColor,
                  ),
                  const SizedBox(width: kSpace2),
                  Text(
                    _pullReadyToAdd
                        ? 'Отпустите для новой страницы'
                        : 'Потяните вверх, чтобы добавить страницу',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: accentColor,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInputSurface(
    BuildContext context,
    EditorController cubit,
    RendererRuntimeState rendererState,
    _HandlerGetter getHandler,
  ) {
    EventContext getEventContext() =>
        widget.input.createEventContext(context, widget.viewportSize);
    final pointerInput = (
      context: context,
      cubit: cubit,
      state: widget.state,
      bloc: widget.bloc,
      getHandler: getHandler,
      getEventContext: getEventContext,
      delayBake: widget.delayBake,
    );

    bool handlePointer(PointerEvent event) => widget.input.handlePointer(
      event,
      pointerInput,
      touchBottom: widget.touchBottom,
    );

    final gestureSettings = MediaQuery.maybeGestureSettingsOf(context);
    final recognizers = <GestureRecognizer>[];
    GestureRecognizerFactory bind<T extends GestureRecognizer>(
      T Function() create,
      void Function(T) configure,
    ) => GestureRecognizerFactoryWithHandlers<T>(create, (recognizer) {
      recognizers.add(recognizer..gestureSettings = gestureSettings);
      configure(recognizer);
    });

    // Manage the stock recognizers and their semantics without hit testing
    // them directly. The listener admits pointers before they enter the arena.
    final gestures = RawGestureDetector(
      behavior: .deferToChild,
      gestures: {
        TapGestureRecognizer: bind(TapGestureRecognizer.new, (recognizer) {
          recognizer.onTapDown = (details) => widget.input.handleGesture(() {
            getHandler().onTapDown(details, getEventContext());
          });
          recognizer.onTapUp = (details) => widget.input.handleGesture(() {
            getHandler().onTapUp(details, getEventContext());
            cubit.inputCubit.removeButtons();
          });
          recognizer.onSecondaryTapUp = (details) =>
              widget.input.handleGesture(() {
                getHandler().onSecondaryTapUp(details, getEventContext());
              });
        }),
        LongPressGestureRecognizer: bind(LongPressGestureRecognizer.new, (
          recognizer,
        ) {
          recognizer.onLongPressDown = (details) =>
              widget.input.handleGesture(() {
                getHandler().onLongPressDown(details, getEventContext());
              });
          recognizer.onLongPressStart = (details) =>
              widget.input.handleGesture(() {
                getHandler().onLongPressStart(details, getEventContext());
              });
          recognizer.onLongPressEnd = (details) =>
              widget.input.handleGesture(() {
                getHandler().onLongPressEnd(details, getEventContext());
              });
        }),
        ScaleGestureRecognizer: bind(ScaleGestureRecognizer.new, (recognizer) {
          recognizer.dragStartBehavior = .start;
          recognizer.onStart = (details) {
            _beginPullUpTracking(cubit, details);
            widget.input.handleScaleStart(details, pointerInput);
          };
          recognizer.onUpdate = (details) {
            widget.input
                .handleScaleUpdate(details, pointerInput)
                .whenComplete(() => _updatePullUpOverscroll(details));
          };
          recognizer.onEnd = (details) {
            final shouldAddPage =
                _pullGestureActive && _pullReadyToAdd && !_pullPageAdded;
            if (shouldAddPage) {
              _pullPageAdded = true;
            }
            _resetPullUpState();
            widget.input
                .handleScaleEnd(
                  details,
                  pointerInput,
                  suppressSlide: shouldAddPage,
                )
                .whenComplete(() {
                  if (!mounted || !shouldAddPage) return;
                  _appendNextPagedAreaAndScroll();
                });
          };
        }),
      },
    );

    final showPullUpIndicator =
        _pullGestureActive && _pullOverscroll >= kPullUpAddPageHintThreshold;

    return Listener(
      behavior: .translucent,
      onPointerSignal: (event) =>
          widget.input.handlePointerSignal(event, pointerInput),
      onPointerPanZoomStart: (event) {
        widget.input.beginTrackpadGesture();
        for (final recognizer in recognizers) {
          recognizer.addPointerPanZoom(event);
        }
      },
      onPointerDown: (event) {
        if (!handlePointer(event)) return;
        for (final recognizer in recognizers) {
          recognizer.addPointer(event);
        }
      },
      onPointerMove: handlePointer,
      onPointerUp: handlePointer,
      onPointerCancel: (event) {
        _resetPullUpState();
        handlePointer(event);
      },
      onPointerHover: (event) {
        StylusButtonService.instance.handlePointerHover(event);
        cubit.inputCubit.updateLastPosition(event.localPosition);
        getHandler().onPointerHover(event, getEventContext());
      },
      child: Stack(
        fit: .expand,
        children: [
          _ViewportCanvas(
            key: widget.canvasKey,
            rendererState: rendererState,
            documentState: widget.state,
            delayBake: widget.delayBake,
          ),
          gestures,
          if (showPullUpIndicator) _buildPullUpIndicator(context),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<EditorController>();
    Handler getHandler() => _getViewportHandler(widget.state, cubit);

    return BlocBuilder<RendererCubit, RendererRuntimeState>(
      buildWhen: (previous, current) =>
          previous.cameraViewport != current.cameraViewport ||
          previous.rendererStates != current.rendererStates ||
          previous.temporaryRendererStates != current.temporaryRendererStates,
      builder: (context, rendererState) =>
          BlocBuilder<ToolCubit, ToolRuntimeState>(
            buildWhen: (previous, current) =>
                previous.handler != current.handler ||
                previous.temporaryHandler != current.temporaryHandler ||
                previous.cursor != current.cursor ||
                previous.temporaryCursor != current.temporaryCursor,
            builder: (context, toolState) {
              // Rotated caches cover a larger axis-aligned rectangle than
              // the screen. Compare the measured viewport, not the cache.
              final realSize =
                  rendererState.cameraViewport.viewportSize ??
                  rendererState.cameraViewport.toRealSize();
              final viewportMatches =
                  (realSize.width - widget.viewportSize.width).abs() < 2 &&
                  (realSize.height - widget.viewportSize.height).abs() < 2;
              if (widget.state is DocumentLoadSuccess && !viewportMatches) {
                widget.bake();
              }

              final actions = getHandler().getActions(context);
              if (kIsWeb) actions.remove(PasteTextIntent);
              return Actions(
                actions: actions,
                child: DefaultTextEditingShortcuts(
                  child: Focus(
                    child: MouseRegion(
                      cursor: toolState.currentCursor,
                      onExit: (event) {
                        StylusButtonService.instance.resetHoverState();
                        getHandler().onPointerExit(
                          event,
                          widget.input.createEventContext(
                            context,
                            widget.viewportSize,
                          ),
                        );
                      },
                      child: SystemDropTarget(
                        showFeedback: true,
                        paste: (
                          types: ImportService.clipboardTypes,
                          enabled: () => !cubit.isEditingText,
                          localPosition: () =>
                              cubit.inputCubit.state.lastPosition,
                        ),
                        onDrop: (details) =>
                            _importDroppedContent(context, details),
                        onError: (error, stack) =>
                            _reportDropError(context, error, stack),
                        enabled:
                            widget.state is DocumentLoadSuccess &&
                            cubit.saveCubit.state.embedding?.editable != false,
                        child: Builder(
                          builder: (context) => _buildInputSurface(
                            context,
                            cubit,
                            rendererState,
                            getHandler,
                          ),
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
}
