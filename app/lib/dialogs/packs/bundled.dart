import 'dart:convert';
import 'dart:math';

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/dialogs/import/confirmation.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:collection/collection.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_leap/material_leap.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:xml/xml.dart';

class BundledAssetPack {
  final String id;
  final String name;
  final String assetDirectory;
  final List<String> assetIds;

  const BundledAssetPack({
    required this.id,
    required this.name,
    required this.assetDirectory,
    required this.assetIds,
  });

  String get namespace => '$name.bfly';

  String assetPath(String assetId, {required Brightness brightness}) {
    final themeFolder = brightness == Brightness.dark ? 'dark' : 'light';
    return '$assetDirectory/$themeFolder/$assetId.svg';
  }

  Future<NoteData> loadPack({
    required Brightness brightness,
    AssetBundle? bundle,
  }) async {
    final cacheKey = (id, brightness);
    if (bundle == null && _bundledPackCache.containsKey(cacheKey)) {
      return _bundledPackCache[cacheKey]!;
    }
    final assetBundle = bundle ?? rootBundle;
    var pack = DocumentDefaults.createPack().setMetadata(
      DocumentDefaults.createMetadata(type: NoteFileType.pack, name: name),
    );
    for (final assetId in assetIds) {
      final svg = await assetBundle.loadString(
        assetPath(assetId, brightness: brightness),
      );
      final (width, height) = _parseSvgSize(svg);
      final element = SvgElement(
        source: Uri.dataFromString(
          svg,
          mimeType: 'image/svg+xml',
          encoding: utf8,
        ).toString(),
        position: Point(-width / 2, -height / 2),
        width: width,
        height: height,
      );
      pack = pack.setComponent(
        assetId,
        ButterflyComponent(elements: [element]),
      );
    }
    if (bundle == null) {
      _bundledPackCache[cacheKey] = pack;
    }
    return pack;
  }
}

final Map<(String, Brightness), NoteData> _bundledPackCache = {};

@visibleForTesting
void clearBundledPackCache() => _bundledPackCache.clear();

(double, double) _parseSvgSize(String svg) {
  try {
    final document = XmlDocument.parse(svg);
    final root = document.rootElement;
    final width = double.tryParse(root.getAttribute('width') ?? '');
    final height = double.tryParse(root.getAttribute('height') ?? '');
    if (width != null && width > 0 && height != null && height > 0) {
      return (width, height);
    }
    final viewBox = root
        .getAttribute('viewBox')
        ?.trim()
        .split(RegExp(r'[\s,]+'));
    if (viewBox != null && viewBox.length == 4) {
      final vbWidth = double.tryParse(viewBox[2]);
      final vbHeight = double.tryParse(viewBox[3]);
      if (vbWidth != null && vbWidth > 0 && vbHeight != null && vbHeight > 0) {
        return (vbWidth, vbHeight);
      }
    }
  } catch (_) {}
  return (64, 64);
}

const kChemistryPack = BundledAssetPack(
  id: 'chemistry',
  name: 'Chemistry',
  assetDirectory: 'assets/packs/chemistry',
  assetIds: [
    'arrow-curved',
    'arrow-equilibrium',
    'arrow-long-conditions',
    'arrow-right',
    'bond-double-00',
    'bond-double-30',
    'bond-double-60',
    'bond-double-90',
    'bond-single-00',
    'bond-single-30',
    'bond-single-60',
    'bond-single-90',
    'bond-triple-00',
    'bond-triple-30',
    'bond-triple-60',
    'bond-triple-90',
    'charge-lone-pair',
    'charge-minus',
    'charge-plus',
    'charge-radical',
    'ring-benzene',
    'ring-cyclohexane',
    'ring-cyclohexane-chair',
    'ring-cyclopentane',
    'solid-cube-isometric',
    'solid-cube-isometric-hidden',
    'stereo-hash',
    'stereo-wedge',
  ],
);

const kStereometryPack = BundledAssetPack(
  id: 'stereometry',
  name: 'Stereometry',
  assetDirectory: 'assets/packs/stereometry',
  assetIds: [
    'cube-isometric',
    'cube-isometric-hidden',
    'cuboid-isometric',
    'cuboid-isometric-hidden',
    'prism-triangular',
    'prism-triangular-hidden',
    'prism-hexagonal',
    'pyramid-quadrangular',
    'pyramid-quadrangular-hidden',
    'pyramid-triangular',
    'cylinder',
    'cylinder-hidden',
    'cone',
    'cone-hidden',
    'sphere',
    'sphere-hidden',
    'plane',
    'mark-right-angle',
    'mark-parallel',
    'mark-equal-segments',
    'mark-angle-arc',
    'axis-dashed',
    'height-segment',
    'section-triangle',
  ],
);

const kBundledAssetPacks = <BundledAssetPack>[kChemistryPack, kStereometryPack];

Future<List<(String, NoteData)>> loadBundledPacks({
  required Brightness brightness,
  AssetBundle? bundle,
}) async {
  return Future.wait(
    kBundledAssetPacks.map(
      (pack) async => (
        pack.namespace,
        await pack.loadPack(brightness: brightness, bundle: bundle),
      ),
    ),
  );
}

class BundledPacksDialog extends StatefulWidget {
  final VoidCallback? onRefresh;

  const BundledPacksDialog({super.key, this.onRefresh});

  @override
  State<BundledPacksDialog> createState() => _BundledPacksDialogState();
}

class _BundledPacksDialogState extends State<BundledPacksDialog> {
  @override
  Widget build(BuildContext context) {
    return ResponsiveAlertDialog(
      title: Text(AppLocalizations.of(context).bundledPacks),
      leading: IconButton.outlined(
        onPressed: () => Navigator.of(context).pop(),
        icon: const PhosphorIcon(PhosphorIconsLight.x),
      ),
      constraints: const BoxConstraints(
        maxWidth: LeapBreakpoints.compact,
        maxHeight: 700,
      ),
      content: ListView(
        shrinkWrap: true,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                mainAxisSize: .min,
                children: [
                  Row(
                    children: [
                      const PhosphorIcon(PhosphorIconsLight.info),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          AppLocalizations.of(context).information,
                          style: TextTheme.of(context).bodyMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(AppLocalizations.of(context).bundledPacksDescription),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          for (final bundled in kBundledAssetPacks)
            ListTile(
              leading: const PhosphorIcon(PhosphorIconsLight.package),
              title: Text(bundled.name),
              subtitle: Text('${bundled.assetIds.length}'),
              onTap: () async {
                final packSystem = context
                    .read<ButterflyFileSystem>()
                    .buildDefaultPackSystem();
                final brightness = Theme.of(context).brightness;
                final pack = await bundled.loadPack(brightness: brightness);
                final metadata = pack.getMetadata();
                if (!context.mounted || metadata == null) return;
                final result = await showDialog(
                  context: context,
                  builder: (context) =>
                      PackImportConfirmationDialog(pack: metadata),
                );
                if (result != true) return;
                await packSystem.createFileWithName(
                  pack,
                  name: bundled.name,
                  suffix: '.bfly',
                );
                widget.onRefresh?.call();
              },
            ),
          BlocBuilder<DocumentBloc, DocumentState>(
            buildWhen: (previous, current) => !ListEquality().equals(
              previous.data?.getBundledPacks().toList() ?? [],
              current.data?.getBundledPacks().toList() ?? [],
            ),
            builder: (context, state) {
              final packs = state.data?.getBundledPacks().toList() ?? [];
              if (packs.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    AppLocalizations.of(context).noPacks,
                    style: TextTheme.of(context).bodyMedium,
                  ),
                );
              }
              return ListView.builder(
                shrinkWrap: true,
                itemCount: packs.length,
                physics: const NeverScrollableScrollPhysics(),
                itemBuilder: (context, index) {
                  final name = packs[index];
                  final pack = state.data?.getBundledPack(name);
                  final metadata =
                      pack?.getMetadata() ?? DocumentDefaults.createMetadata();
                  return ListTile(
                    title: Text(name),
                    subtitle: Column(
                      crossAxisAlignment: .start,
                      children: [
                        if (metadata.author.isNotEmpty)
                          Text(
                            AppLocalizations.of(context)
                                .byAuthor(metadata.author),
                          ),
                        if (metadata.description.isNotEmpty)
                          Text(metadata.description),
                      ],
                    ),
                    onTap: () async {
                      final packSystem = context
                          .read<ButterflyFileSystem>()
                          .buildDefaultPackSystem();
                      final metadata = pack?.getMetadata();
                      if (pack == null || metadata == null) return;
                      final result = await showDialog(
                        context: context,
                        builder: (context) =>
                            PackImportConfirmationDialog(pack: metadata),
                      );
                      if (result != true) return;
                      await packSystem.createFileWithName(
                        pack,
                        name: name,
                        suffix: '.bfly',
                      );
                      widget.onRefresh?.call();
                    },
                    trailing: IconButton(
                      icon: const Icon(PhosphorIconsLight.trash),
                      onPressed: () {
                        context.read<DocumentBloc>().add(PackRemoved(name));
                      },
                    ),
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }
}
