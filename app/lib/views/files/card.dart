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
    this.height = 160,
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
    final label = (metadata?.name.isNotEmpty ?? false)
        ? metadata!.name
        : (name?.isNotEmpty ?? false ? name! : null);
    final textStyle = TextTheme.of(context).labelMedium
        ?.copyWith(color: noteColors.textPrimary, fontWeight: FontWeight.w500);

    return Tooltip(
      message: tooltip ?? name ?? metadata?.name ?? '',
      waitDuration: const Duration(seconds: 1),
      positionDelegate: _positionTooltipOutsideCard,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: height),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: kSpace1),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: AspectRatio(
                  aspectRatio: 3 / 4,
                  child: DecoratedBox(
                    decoration: notePageDecoration(noteColors),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(kRadiusCard),
                      child: Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          onTap: onTap,
                          highlightColor: noteColors.accentSoft,
                          child: (thumbnail?.isNotEmpty ?? false)
                              ? Image.memory(
                                  thumbnail!,
                                  fit: BoxFit.cover,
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
                                )
                              : Center(
                                  child: PhosphorIcon(
                                    PhosphorIconsLight.file,
                                    color: noteColors.textTertiary,
                                    size: 28,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (label != null) ...[
                const SizedBox(height: kSpace1),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 140),
                  child: Text(
                    label,
                    style: textStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
