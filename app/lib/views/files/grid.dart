import 'dart:typed_data';

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly/views/files/list.dart';
import 'package:butterfly/widgets/file_name_display.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

class FileEntityGridItem extends StatelessWidget {
  static const width = 168.0;
  static const height = 286.0;
  static const double previewAspectRatio = 3 / 4;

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
    final isDirectory = entity is FileSystemDirectory;

    final placeholder = Center(
      child: PhosphorIcon(
        icon,
        color: isDirectory ? noteColors.accent : noteColors.textTertiary,
        size: isDirectory ? 44 : 36,
      ),
    );

    final subtitleParts = <String>[
      if (pageCount != null)
        AppLocalizations.of(context).countPages(pageCount!),
      if (modifiedText != null)
        modifiedText!
      else if (pageCount == null && createdText != null)
        createdText!,
    ];

    return SizedBox(
      width: width,
      height: height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            key: const Key('library-card-preview'),
            aspectRatio: previewAspectRatio,
            child: DecoratedBox(
              key: const Key('library-cover-card'),
              decoration: notePageDecoration(noteColors).copyWith(
                color: highlighted ? noteColors.accentSoft : noteColors.surface,
                border: Border.all(
                  color: highlighted ? noteColors.accent : noteColors.border,
                ),
              ),
              child: Material(
                type: MaterialType.transparency,
                borderRadius: BorderRadius.circular(kRadiusCard),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onTap,
                  highlightColor: noteColors.accentSoft,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (thumbnail != null)
                        Image.memory(
                          thumbnail!,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          cacheHeight: kThumbnailHeight,
                          cacheWidth: kThumbnailWidth,
                          errorBuilder: (context, error, stackTrace) =>
                              placeholder,
                        )
                      else
                        placeholder,
                      if (remote is RemoteStorage)
                        Align(
                          alignment: AlignmentDirectional.bottomStart,
                          child: FileSyncStatusButton(
                            remote: remote,
                            location: entity.location,
                            directory: isDirectory,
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
                ),
              ),
            ),
          ),
          const SizedBox(height: kSpace2),
          Expanded(
            key: const Key('library-card-footer'),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: editable
                      ? SizedBox(
                          height: 44,
                          child: TextField(
                            controller: nameController,
                            autofocus: true,
                            style: TextTheme.of(context).labelLarge
                                ?.copyWith(color: noteColors.textPrimary),
                            onSubmitted: onRename,
                            decoration: InputDecoration(
                              filled: true,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: kSpace2,
                                vertical: kSpace1,
                              ),
                              hintText: AppLocalizations.of(context).enterText,
                              suffix: IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 28,
                                  minHeight: 28,
                                ),
                                onPressed: () => onRename(nameController.text),
                                icon: const PhosphorIcon(
                                  PhosphorIconsLight.check,
                                  size: 16,
                                  textDirection: TextDirection.ltr,
                                ),
                                tooltip: AppLocalizations.of(context).save,
                              ),
                            ),
                          ),
                        )
                      : GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onTap,
                          onDoubleTap: () => onEdit(true),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Tooltip(
                                message: entity.fileName,
                                child: FileNameDisplay(
                                  entity: entity,
                                  style: TextTheme.of(context).labelLarge
                                      ?.copyWith(
                                        color: noteColors.textPrimary,
                                        fontWeight: FontWeight.w500,
                                      ),
                                ),
                              ),
                              if (subtitleParts.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  subtitleParts.join(' · '),
                                  style: TextTheme.of(context).bodySmall
                                      ?.copyWith(
                                        color: noteColors.textSecondary,
                                      ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ],
                          ),
                        ),
                ),
                SizedBox(
                  width: 32,
                  height: 32,
                  child: Center(child: actionButton),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
