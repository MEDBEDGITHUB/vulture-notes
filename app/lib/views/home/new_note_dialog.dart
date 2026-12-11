import 'package:butterfly/actions/new.dart';
import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/api/open.dart';
import 'package:butterfly/api/save.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/services/import.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// User selection in the compact Notewise paper-style / PDF import dialog.
enum NewNoteChoice { blank, dots, grid, ruled, importPdf }

/// Opens the compact Notewise paper-chooser / PDF-import dialog and returns
/// the selected [NewNoteChoice], or `null` if dismissed.
Future<NewNoteChoice?> showNewNoteDialog(BuildContext context) {
  return showDialog<NewNoteChoice>(
    context: context,
    builder: (context) => const NewNoteDialog(),
  );
}

/// Builds a [NoteData] template for the given paper [choice].
Future<NoteData> createPaperTemplate(NewNoteChoice choice) async {
  final pattern = switch (choice) {
    NewNoteChoice.blank => PatternTemplate.plain,
    NewNoteChoice.dots => PatternTemplate.dotted,
    NewNoteChoice.grid => PatternTemplate.quadSimple,
    NewNoteChoice.ruled => PatternTemplate.ruledSimple,
    NewNoteChoice.importPdf => PatternTemplate.plain,
  };
  return DocumentDefaults.createTemplate(
    backgrounds: [Background.texture(texture: pattern.create())],
  );
}

/// Handles a [NewNoteChoice]: either creates & immediately opens a new note
/// with the chosen paper background, or launches the existing PDF/file import
/// flow into [directory] on [remote].
Future<void> handleNewNoteChoice(
  BuildContext context,
  NewNoteChoice choice, {
  ExternalStorage? remote,
  String directory = '',
  VoidCallback? onCompleted,
}) async {
  if (choice == NewNoteChoice.importPdf) {
    await _importPdfOrFile(
      context,
      remote: remote,
      directory: directory,
      onCompleted: onCompleted,
    );
    return;
  }

  final template = await createPaperTemplate(choice);
  if (!context.mounted) return;
  await openNewDocument(
    context,
    false,
    template: template,
    remote: remote?.identifier,
    autoSave: false,
  );
  onCompleted?.call();
}

Future<void> _importPdfOrFile(
  BuildContext context, {
  ExternalStorage? remote,
  String directory = '',
  VoidCallback? onCompleted,
}) async {
  final files = await pickImportFiles();
  if (files.isEmpty || !context.mounted) return;

  final fileSystem = context.read<ButterflyFileSystem>();
  final settingsCubit = context.read<SettingsCubit>();
  final documentSystem = fileSystem.buildDocumentSystem(remote);
  final templateSystem = fileSystem.buildTemplateSystem();
  final templateFile = await templateSystem.getDefaultFile(
    settingsCubit.state.defaultTemplate,
  );

  for (final file in files) {
    if (!context.mounted) return;
    final (result, extension, nameWithoutExtension) = await readImportFile(
      file,
    );
    var fileExtension = extension;
    if (fileExtension == 'bin') {
      fileExtension = '';
    }
    if (!context.mounted) return;

    final importService = ImportService(
      context,
      storage: remote,
      path: directory,
      useDefaultStorage: false,
    );
    final importResult = await importService.load(
      data: result,
      type: fileExtension,
      document:
          templateFile?.createDocument(name: nameWithoutExtension) ??
          DocumentDefaults.createDocument(name: nameWithoutExtension),
      preserveEncrypted: true,
    );
    if (importResult == null) continue;

    final noteFile = importResult.file;
    final note = noteFile == null ? await importResult.export() : null;

    var docName = note?.name ?? noteFile?.display()?.name;
    if (docName == null || docName.trim().isEmpty) {
      docName = nameWithoutExtension;
    }
    if (docName.trim().isEmpty) {
      docName = null;
    } else {
      docName = sanitizeExportFileName(docName);
    }

    final bytes = noteFile == null
        ? note!.exportAsStream()
        : Stream.value(noteFile.data);
    final newFile = await documentSystem.createFileStreamWithName(
      bytes,
      directory: directory,
      name: docName,
      suffix: '.bfly',
    );

    if (files.length == 1 && context.mounted) {
      await openFile(context, false, newFile.location);
    }
  }

  onCompleted?.call();
}

class NewNoteDialog extends StatelessWidget {
  const NewNoteDialog({super.key});

  bool _isRussian(BuildContext context) =>
      Localizations.maybeLocaleOf(context)?.languageCode == 'ru';

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final isRu = _isRussian(context);
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);

    final options = [
      (
        choice: NewNoteChoice.blank,
        key: const Key('new-note-blank'),
        label: isRu ? 'Чистая' : 'Blank',
      ),
      (
        choice: NewNoteChoice.dots,
        key: const Key('new-note-dots'),
        label: isRu ? 'Точки' : 'Dots',
      ),
      (
        choice: NewNoteChoice.grid,
        key: const Key('new-note-grid'),
        label: isRu ? 'Клетка' : 'Grid',
      ),
      (
        choice: NewNoteChoice.ruled,
        key: const Key('new-note-ruled'),
        label: isRu ? 'Линейка' : 'Ruled',
      ),
    ];

    return Dialog(
      backgroundColor: noteColors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusPanel),
        side: BorderSide(color: noteColors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(kSpace4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n?.newNote ?? (isRu ? 'Новая заметка' : 'New note'),
                      style: TextTheme.of(context).titleMedium?.copyWith(
                        color: noteColors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: PhosphorIcon(
                      PhosphorIconsLight.x,
                      size: 18,
                      color: noteColors.textSecondary,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: kSpace3),
              Row(
                children: [
                  for (var i = 0; i < options.length; i++) ...[
                    if (i > 0) const SizedBox(width: kSpace2),
                    Expanded(
                      child: _PaperOptionTile(
                        key: options[i].key,
                        choice: options[i].choice,
                        label: options[i].label,
                        onTap: () =>
                            Navigator.of(context).pop(options[i].choice),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: kSpace4),
              Divider(height: 1, color: noteColors.border),
              const SizedBox(height: kSpace3),
              Material(
                color: noteColors.surfaceSunken,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(kRadiusCard),
                  side: BorderSide(color: noteColors.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const Key('new-note-import-pdf'),
                  onTap: () =>
                      Navigator.of(context).pop(NewNoteChoice.importPdf),
                  highlightColor: noteColors.accentSoft,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: kSpace3,
                      vertical: kSpace3,
                    ),
                    child: Row(
                      children: [
                        PhosphorIcon(
                          PhosphorIconsLight.filePdf,
                          size: 20,
                          color: noteColors.accent,
                        ),
                        const SizedBox(width: kSpace3),
                        Expanded(
                          child: Text(
                            isRu ? 'Импорт PDF' : 'Import PDF',
                            style: TextTheme.of(context).labelLarge?.copyWith(
                              color: noteColors.textPrimary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        PhosphorIcon(
                          PhosphorIconsLight.caretRight,
                          size: 16,
                          color: noteColors.textTertiary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PaperOptionTile extends StatelessWidget {
  final NewNoteChoice choice;
  final String label;
  final VoidCallback onTap;

  const _PaperOptionTile({
    super.key,
    required this.choice,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(kRadiusCard),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        highlightColor: noteColors.accentSoft,
        child: Padding(
          padding: const EdgeInsets.all(kSpace1),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 3 / 4,
                child: DecoratedBox(
                  decoration: notePageDecoration(noteColors),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(kRadiusCard),
                    child: CustomPaint(
                      painter: _PaperPatternPainter(
                        choice: choice,
                        lineColor: noteColors.border,
                        dotColor: noteColors.textTertiary,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: kSpace2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextTheme.of(context).labelMedium?.copyWith(
                  color: noteColors.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PaperPatternPainter extends CustomPainter {
  final NewNoteChoice choice;
  final Color lineColor;
  final Color dotColor;

  const _PaperPatternPainter({
    required this.choice,
    required this.lineColor,
    required this.dotColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const step = 12.0;
    switch (choice) {
      case NewNoteChoice.blank:
      case NewNoteChoice.importPdf:
        return;
      case NewNoteChoice.dots:
        final paint = Paint()..color = dotColor.withValues(alpha: 0.55);
        for (var x = step; x < size.width - 4; x += step) {
          for (var y = step; y < size.height - 4; y += step) {
            canvas.drawCircle(Offset(x, y), 1.1, paint);
          }
        }
      case NewNoteChoice.grid:
        final paint = Paint()
          ..color = lineColor
          ..strokeWidth = 0.75;
        for (var x = step; x < size.width; x += step) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
        }
        for (var y = step; y < size.height; y += step) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
        }
      case NewNoteChoice.ruled:
        final paint = Paint()
          ..color = lineColor
          ..strokeWidth = 0.85;
        for (var y = step + 4; y < size.height - 4; y += step) {
          canvas.drawLine(Offset(8, y), Offset(size.width - 8, y), paint);
        }
    }
  }

  @override
  bool shouldRepaint(covariant _PaperPatternPainter oldDelegate) =>
      oldDelegate.choice != choice ||
      oldDelegate.lineColor != lineColor ||
      oldDelegate.dotColor != dotColor;
}
