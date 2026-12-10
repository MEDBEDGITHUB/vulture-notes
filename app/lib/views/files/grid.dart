import 'dart:typed_data';

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly/views/files/list.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:butterfly/widgets/file_name_display.dart';

class FileEntityGridItem extends StatelessWidget {
  static const width = 160.0;
  static const height = 192.0;

  final String? modifiedText, createdText;
  final int? pageCount;
  final bool active, editable, collapsed;
  final bool? selected;
  final Widget actionButton;
  final PhosphorIconData icon;
  final VoidCallback onTap, onDelete;
  final ValueChanged<bool> onEdit, onSelectedChanged;
  final Future<void> Function(String) onRename;
  final Uint8List? thumbnail;
  final FileSystemEntity<NoteFile> entity;
  final TextEditingController nameController;

  const FileEntityGridItem({
    super.key,
    this.createdText,
    this.modifiedText,
    this.pageCount,
    this.selected = false,
    this.active = false,
    this.editable = false,
    this.collapsed = false,
    required this.actionButton,
    required this.icon,
    required this.onTap,
    required this.onDelete,
    required this.onEdit,
    required this.onRename,
    required this.onSelectedChanged,
    this.thumbnail,
    required this.entity,
    required this.nameController,
  });

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final highlighted = active || selected == true;
    final fileSystem = context.read<ButterflyFileSystem>();
    final settingsCubit = fileSystem.settingsCubit;
    final remote = settingsCubit.getRemote(entity.location.remote);
    final leading = Align(
      alignment: Alignment.bottomCenter,
      child: PhosphorIcon(icon, color: noteColors.textTertiary, size: 48),
    );
    return DecoratedBox(
      key: const Key('library-cover-card'),
      decoration: notePageDecoration(noteColors).copyWith(
        color: highlighted ? noteColors.accentSoft : noteColors.surface,
        border: Border.all(
          color: active ? noteColors.accent : noteColors.border,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(kRadiusCard),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          highlightColor: noteColors.accentSoft,
          child: SizedBox(
            width: width,
            height: height,
            child: Column(
              crossAxisAlignment: .stretch,
              children: [
                Stack(
                  children: [
                    Center(
                      child: Container(
                        height: 96,
                        padding: const EdgeInsets.only(
                          left: kSpace1,
                          right: kSpace1,
                          top: kSpace1,
                          bottom: 2,
                        ),
                        child: thumbnail != null
                            ? AspectRatio(
                                aspectRatio: kThumbnailRatio,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(
                                    kRadiusCard,
                                  ),
                                  child: Image.memory(
                                    thumbnail!,
                                    fit: .cover,
                                    gaplessPlayback: true,
                                    cacheHeight: kThumbnailHeight,
                                    cacheWidth: kThumbnailWidth,
                                    errorBuilder:
                                        (context, error, stackTrace) => leading,
                                  ),
                                ),
                              )
                            : leading,
                      ),
                    ),
                    Align(
                      alignment: AlignmentDirectional.topEnd,
                      child: actionButton,
                    ),
                    if (remote is RemoteStorage)
                      Align(
                        alignment: AlignmentDirectional.bottomStart,
                        child: FileSyncStatusButton(
                          remote: remote,
                          location: entity.location,
                          directory: entity is FileSystemDirectory,
                        ),
                      ),
                    if (selected != null)
                      Align(
                        alignment: AlignmentDirectional.topStart,
                        child: Checkbox(
                          value: selected,
                          onChanged: (value) =>
                              onSelectedChanged(value ?? false),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: kSpace2),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: kSpace1,
                      horizontal: kSpace3,
                    ),
                    child: Column(
                      mainAxisAlignment: .end,
                      crossAxisAlignment: .stretch,
                      children: [
                        if (pageCount != null)
                          SizedBox(
                            height: kSpace4,
                            child: Text(
                              AppLocalizations.of(
                                context,
                              ).countPages(pageCount!),
                              style: TextTheme.of(context).bodySmall?.copyWith(
                                color: noteColors.textSecondary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        SizedBox(
                          height: kSpace4,
                          child: modifiedText != null
                              ? Tooltip(
                                  message: AppLocalizations.of(
                                    context,
                                  ).modified,
                                  child: Row(
                                    children: [
                                      PhosphorIcon(
                                        PhosphorIconsLight
                                            .clockCounterClockwise,
                                        size: 12,
                                        color: noteColors.textTertiary,
                                      ),
                                      const SizedBox(width: kSpace2),
                                      Expanded(
                                        child: Text(
                                          modifiedText!,
                                          style: TextTheme.of(context).bodySmall
                                              ?.copyWith(
                                                color: noteColors.textTertiary,
                                              ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : null,
                        ),
                        if (pageCount == null && createdText != null)
                          SizedBox(
                            height: kSpace4,
                            child: Tooltip(
                              message: AppLocalizations.of(context).created,
                              child: Row(
                                children: [
                                  PhosphorIcon(
                                    PhosphorIconsLight.plus,
                                    size: 12,
                                    color: noteColors.textTertiary,
                                  ),
                                  const SizedBox(width: kSpace2),
                                  Expanded(
                                    child: Text(
                                      createdText!,
                                      style: TextTheme.of(context).bodySmall
                                          ?.copyWith(
                                            color: noteColors.textTertiary,
                                          ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        const SizedBox(height: kSpace1),
                        SizedBox(
                          height: 32,
                          child: editable
                              ? ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 200,
                                  ),
                                  child: TextField(
                                    controller: nameController,
                                    autofocus: true,
                                    style: TextTheme.of(context).labelLarge
                                        ?.copyWith(
                                          color: noteColors.textPrimary,
                                        ),
                                    onSubmitted: onRename,
                                    decoration: InputDecoration(
                                      filled: true,
                                      hintText: AppLocalizations.of(
                                        context,
                                      ).enterText,
                                      suffix: IconButton(
                                        onPressed: () =>
                                            onRename(nameController.text),
                                        icon: const PhosphorIcon(
                                          PhosphorIconsLight.check,
                                          textDirection: .ltr,
                                        ),
                                        tooltip: AppLocalizations.of(
                                          context,
                                        ).save,
                                      ),
                                    ),
                                  ),
                                )
                              : Align(
                                  alignment: Alignment.centerLeft,
                                  child: Tooltip(
                                    message: entity.fileName,
                                    child: GestureDetector(
                                      onDoubleTap: () => onEdit(true),
                                      child: FileNameDisplay(
                                        entity: entity,
                                        style: TextTheme.of(context).labelLarge
                                            ?.copyWith(
                                              color: noteColors.textPrimary,
                                            ),
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                      ],
                    ),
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
