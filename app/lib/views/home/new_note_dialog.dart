import 'package:butterfly/actions/new.dart';
import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/api/open.dart';
import 'package:butterfly/api/save.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/models/paper_settings.dart';
import 'package:butterfly/services/import.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly/views/home/paper_settings_sheet.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// User selection in the compact Notewise paper-style / PDF import dialog.
enum NewNoteChoice { blank, dots, grid, ruled, importPdf }

/// Stores the most recent [PaperSettings] confirmed in [NewNoteDialog] so
/// callers using the backward-compatible `showNewNoteDialog` ->
/// `handleNewNoteChoice` flow automatically apply the chosen layout mode,
/// cell size, paper color, and grid color.
PaperSettings? _pendingPaperSettings;

/// Maps a [PaperPattern] to its corresponding [NewNoteChoice].
NewNoteChoice _choiceForPattern(PaperPattern pattern) => switch (pattern) {
  PaperPattern.blank => NewNoteChoice.blank,
  PaperPattern.dots => NewNoteChoice.dots,
  PaperPattern.grid => NewNoteChoice.grid,
  PaperPattern.ruled => NewNoteChoice.ruled,
};

/// Maps a [NewNoteChoice] to its corresponding [PaperPattern].
PaperPattern _patternForChoice(NewNoteChoice choice) => switch (choice) {
  NewNoteChoice.blank => PaperPattern.blank,
  NewNoteChoice.dots => PaperPattern.dots,
  NewNoteChoice.grid => PaperPattern.grid,
  NewNoteChoice.ruled => PaperPattern.ruled,
  NewNoteChoice.importPdf => PaperPattern.blank,
};

/// Opens the Notewise paper-chooser / PDF-import dialog and returns the
/// selected [NewNoteChoice], or `null` if dismissed.
Future<NewNoteChoice?> showNewNoteDialog(
  BuildContext context, {
  PaperSettings initialSettings = const PaperSettings(),
}) {
  return showDialog<NewNoteChoice>(
    context: context,
    builder: (context) => NewNoteDialog(initialSettings: initialSettings),
  );
}

/// Builds a [NoteData] template for the given paper [choice] and optional
/// [settings].
Future<NoteData> createPaperTemplate(
  NewNoteChoice choice, {
  PaperSettings? settings,
}) async {
  final effective =
      settings ?? PaperSettings(pattern: _patternForChoice(choice));
  final background = effective.toBackground();
  var template = await DocumentDefaults.createTemplate(
    backgrounds: [background],
  );
  final page = template.getPage();
  if (page != null) {
    final updatedPage = page.copyWith(
      backgrounds: [background],
      extra: effective.applyToExtra(page.extra),
      areas: effective.layoutMode == CanvasLayoutMode.paged
          ? PaperSettings.ensureInitialPagedAreas(page.areas)
          : const [],
    );
    template = template.setPage(updatedPage).$1;
  }
  return template;
}

/// Handles a [NewNoteChoice]: either creates & immediately opens a new note
/// with the chosen paper settings, or launches the existing PDF/file import
/// flow into [directory] on [remote].
Future<void> handleNewNoteChoice(
  BuildContext context,
  NewNoteChoice choice, {
  PaperSettings? settings,
  ExternalStorage? remote,
  String directory = '',
  VoidCallback? onCompleted,
}) async {
  final pending = _pendingPaperSettings;
  _pendingPaperSettings = null;

  if (choice == NewNoteChoice.importPdf) {
    await _importPdfOrFile(
      context,
      remote: remote,
      directory: directory,
      onCompleted: onCompleted,
    );
    return;
  }

  final effectiveSettings =
      settings ??
      (pending != null && _choiceForPattern(pending.pattern) == choice
          ? pending
          : null);
  final template = await createPaperTemplate(
    choice,
    settings: effectiveSettings,
  );
  if (!context.mounted) return;
  await openNewDocument(
    context,
    false,
    template: template,
    remote: remote?.identifier,
    directory: directory,
    autoSave: true,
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

class NewNoteDialog extends StatefulWidget {
  final PaperSettings initialSettings;

  const NewNoteDialog({
    super.key,
    this.initialSettings = const PaperSettings(),
  });

  /// Returns the most recently confirmed [PaperSettings] from [NewNoteDialog],
  /// useful for inspection in tests.
  static PaperSettings? get lastConfirmedSettings => _pendingPaperSettings;

  @override
  State<NewNoteDialog> createState() => _NewNoteDialogState();
}

class _NewNoteDialogState extends State<NewNoteDialog> {
  late PaperSettings _settings = widget.initialSettings;

  bool _isRussian(BuildContext context) =>
      Localizations.maybeLocaleOf(context)?.languageCode == 'ru';

  void _confirmCreate() {
    _pendingPaperSettings = _settings;
    Navigator.of(context).pop(_choiceForPattern(_settings.pattern));
  }

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final isRu = _isRussian(context);
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);

    return Dialog(
      backgroundColor: noteColors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusPanel),
        side: BorderSide(color: noteColors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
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
              PaperSettingsControls(
                value: _settings,
                onChanged: (next) => setState(() => _settings = next),
                patternItemKeys: const {
                  PaperPattern.blank: Key('new-note-blank'),
                  PaperPattern.dots: Key('new-note-dots'),
                  PaperPattern.grid: Key('new-note-grid'),
                  PaperPattern.ruled: Key('new-note-ruled'),
                },
              ),
              const SizedBox(height: kSpace4),
              FilledButton.icon(
                key: const Key('new-note-create'),
                style: FilledButton.styleFrom(
                  backgroundColor: noteColors.accent,
                  foregroundColor: NoteColors.dark.textPrimary,
                  padding: const EdgeInsets.symmetric(vertical: kSpace3),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(kRadiusCard),
                  ),
                ),
                onPressed: _confirmCreate,
                icon: const PhosphorIcon(PhosphorIconsLight.plus, size: 18),
                label: Text(
                  isRu ? 'Создать заметку' : 'Create note',
                  style: TextTheme.of(context).labelLarge?.copyWith(
                    color: NoteColors.dark.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: kSpace3),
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
