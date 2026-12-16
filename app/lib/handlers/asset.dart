part of 'handler.dart';

class AssetHandler extends Handler<AssetTool> {
  AssetHandler(super.data);

  @override
  void onTapUp(TapUpDetails details, EventContext context) {
    final globalPos = context.getCameraTransform().localToGlobal(
      details.localPosition,
    );
    showImportAssetWizard(
      data.importType,
      context.buildContext,
      context.getDocumentBloc(),
      context.getImportService(),
      position: globalPos,
      advanced: data.advanced,
    );
  }
}

/// Opens the multi-page Document Scanner and inserts all returned pages
/// stacked vertically with [kScanStackGap] (`16 px`) using ordinary
/// [ImageElement]s carrying `extra['scan']` metadata (SCANNER.md §4–§6).
Future<void> showScanDocumentWizard(
  BuildContext context,
  DocumentBloc bloc, {
  Offset? position,
}) async {
  final results = await showScanDialog(context);
  if (results == null || results.isEmpty || bloc.isClosed) return;
  insertScannedPagesIntoDocument(bloc, results, position: position);
}

/// Pure insertion helper placing [pages] stacked vertically with `16 px` gap.
///
/// Scales each sheet to the current paged area width when Paged Mode is active
/// (otherwise natural width capped to A4 width when large), and writes
/// `extra['scan']` on every [ImageElement] with zero schema changes.
List<ImageElement> insertScannedPagesIntoDocument(
  DocumentBloc bloc,
  List<ScannedPageResult> pages, {
  Offset? position,
}) {
  final state = bloc.state;
  if (state is! DocumentLoadSuccess || pages.isEmpty) return const [];

  final pagedAreas = PaperSettings.isPagedMode(state.page)
      ? PaperSettings.pagedAreasOf(state.page)
      : const <Area>[];
  final targetArea = pagedAreas.isNotEmpty ? pagedAreas.first : null;
  final targetWidth = targetArea?.width;

  var originX = position?.dx ?? (targetArea?.position.x ?? 0.0);
  var cursorY = position?.dy ?? (targetArea?.position.y ?? 0.0);
  if (position == null && targetArea == null) {
    final cam = bloc.transformCubit.state.position;
    originX = cam.dx;
    cursorY = cam.dy;
  }

  final assets = <String, Uint8List>{};
  final elements = <ImageElement>[];
  final timestamp = DateTime.now().millisecondsSinceEpoch;

  for (var i = 0; i < pages.length; i++) {
    final page = pages[i];
    final assetKey = 'scan_${timestamp}_${i + 1}.${page.fileExtension}';
    assets[assetKey] = page.encodedBytes;

    final naturalW = page.width.toDouble();
    final naturalH = page.height.toDouble();
    final double placedW;
    final double placedH;
    if (targetWidth != null && naturalW > 0) {
      placedW = targetWidth;
      placedH = naturalH * (targetWidth / naturalW);
    } else {
      placedW = naturalW;
      placedH = naturalH;
    }

    final ocrText = page.ocrText?.trim();
    final extra = <String, dynamic>{
      'scan': page.toScanExtraJson(),
      'fileName': assetKey,
      if (ocrText != null && ocrText.isNotEmpty) 'ocr': ocrText,
    };

    elements.add(
      ImageElement(
        id: createUniqueId(),
        source: assetKey,
        position: Point<double>(originX, cursorY),
        width: placedW,
        height: placedH,
        collection: state.currentCollection,
        extra: extra,
      ),
    );
    cursorY += placedH + kScanStackGap;
  }

  bloc.add(
    ElementsCreated(
      elements,
      assets: assets,
      pageName: state.pageName,
      layer: state.currentLayer,
    ),
  );
  return elements;
}

Future<void> showImportAssetWizard(
  ImportType type,
  BuildContext context,
  DocumentBloc bloc,
  ImportService service, {
  Offset? position,
  bool advanced = true,
}) async {
  final viewportRotation = position == null
      ? 0.0
      : bloc.transformCubit.state.rotation;

  Future<void> importAsset(
    AssetFileType type,
    Uint8List bytes, {
    String? name,
  }) async {
    final state = bloc.state;
    if (state is! DocumentLoaded) return;
    await service
        .import(
          type,
          bytes,
          document: state.data,
          position: position,
          advanced: advanced,
          name: name,
        )
        .then(
          (e) =>
              e?.submit(position: position, viewportRotation: viewportRotation),
        );
  }

  Future<void> importWithDialog(
    List<AssetFileType> type, {
    bool multiple = false,
  }) async {
    final files = await importFiles(context, types: type, multiple: multiple);
    final state = bloc.state;
    if (state is! DocumentLoaded || files.isEmpty) return;
    final result = await service.importBatch(
      files.map(
        (file) => (
          AssetFileTypeHelper.fromFileExtension(file.$2) ?? AssetFileType.note,
          file.$1,
          file.$3,
        ),
      ),
      document: state.data,
      position: position,
      advanced: advanced,
    );
    await result?.submit(
      position: position,
      viewportRotation: viewportRotation,
    );
  }

  if (!await type.isAvailable()) return;

  switch (type) {
    case .file:
      return importWithDialog(AssetFileType.values, multiple: true);
    case .oneNote:
      return importWithDialog([
        AssetFileType.oneNote,
        AssetFileType.oneNotePackage,
      ]);
    case .image:
      return importWithDialog([AssetFileType.image], multiple: true);
    case .camera:
      final content = await showDialog<Uint8List>(
        context: context,
        builder: (context) => const CameraDialog(),
      );
      if (content == null) return;
      return importAsset(AssetFileType.image, content);
    case .svg:
      return importWithDialog([AssetFileType.svg]);
    case .svgText:
      final controller = TextEditingController();
      final result = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(AppLocalizations.of(context).import),
          scrollable: true,
          content: TextField(
            maxLines: null,
            minLines: 3,
            controller: controller,
            autocorrect: false,
            autofocus: true,
            decoration: InputDecoration(
              hintText: AppLocalizations.of(context).svgText,
              border: OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: const Icon(PhosphorIconsLight.clipboard),
                onPressed: () async {
                  final clipboard = await Clipboard.getData(
                    Clipboard.kTextPlain,
                  );
                  final data = clipboard?.text;
                  if (data != null) controller.text = data;
                },
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(AppLocalizations.of(context).import),
            ),
          ],
        ),
      );
      if (result != true) return;
      return importAsset(AssetFileType.svg, utf8.encode(controller.text));
    case .pdf:
      return importWithDialog([AssetFileType.pdf]);
    case .document:
      return importWithDialog([
        AssetFileType.note,
        AssetFileType.textNote,
        AssetFileType.oneNote,
        AssetFileType.oneNotePackage,
      ]);
    case .markdown:
      return importWithDialog([AssetFileType.markdown]);
    case .xopp:
      return importWithDialog([AssetFileType.xopp]);
  }
}
