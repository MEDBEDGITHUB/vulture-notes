import 'dart:typed_data';

import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

Offset _positionTooltipOutsideCard(TooltipPositionContext context) =>
    positionDependentBox(
      size: context.overlaySize,
      childSize: context.tooltipSize,
      target: context.target,
      verticalOffset: context.targetSize.height / 2 + 8,
      preferBelow: context.preferBelow,
    );

class AssetCard extends StatelessWidget {
  const AssetCard({
    super.key,
    required this.metadata,
    required this.thumbnail,
    required this.onTap,
    this.name,
    this.tooltip,
    this.height = 128,
  });
  final String? name;
  final String? tooltip;
  final FileMetadata? metadata;
  final Uint8List? thumbnail;
  final VoidCallback onTap;
  final double height;

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final textStyle = TextTheme.of(context).bodyLarge
        ?.copyWith(color: noteColors.textPrimary);
    return Tooltip(
      message: tooltip ?? name ?? metadata?.name,
      waitDuration: const Duration(seconds: 1),
      positionDelegate: _positionTooltipOutsideCard,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: height),
        child: AspectRatio(
          aspectRatio: kThumbnailRatio,
          child: DecoratedBox(
            decoration: notePageDecoration(noteColors),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(kRadiusCard),
              child: Stack(
                children: [
                  if (thumbnail?.isNotEmpty ?? false)
                    Align(
                      child: Image.memory(
                        thumbnail!,
                        fit: .cover,
                        width: 640,
                        gaplessPlayback: true,
                        alignment: Alignment.center,
                        errorBuilder: (context, error, stackTrace) {
                          return Center(
                            child: Icon(
                              PhosphorIconsLight.warningCircle,
                              color: noteColors.textSecondary,
                            ),
                          );
                        },
                      ),
                    ),
                  if ((metadata?.name.isNotEmpty ?? false) ||
                      (name?.isNotEmpty ?? false))
                    Align(
                      alignment: Alignment.bottomLeft,
                      child: Container(
                        padding: const EdgeInsets.all(kSpace2),
                        margin: const EdgeInsets.all(kSpace2),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(kRadiusCard),
                          color: noteColors.surface.withValues(alpha: 0.92),
                          border: Border.all(color: noteColors.border),
                        ),
                        child: Text(
                          (metadata?.name.isNotEmpty ?? false)
                              ? metadata!.name
                              : name!,
                          style: textStyle,
                        ),
                      ),
                    ),
                  Positioned.fill(
                    child: Material(
                      type: .transparency,
                      child: InkWell(onTap: onTap),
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
}
