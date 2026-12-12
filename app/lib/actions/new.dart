import 'dart:async';

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/api/save.dart';
import 'package:butterfly/bloc/document_bloc.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/models/defaults.dart';
import 'package:butterfly/services/logger.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:keybinder/keybinder.dart';

import '../dialogs/template.dart';

class NewIntent extends Intent {
  final bool fromTemplate;

  const NewIntent({this.fromTemplate = false});
}

const newShortcut = ShortcutDefinition(
  id: 'new',
  intent: NewIntent(fromTemplate: false),
  defaultActivator: SingleActivator(LogicalKeyboardKey.keyN, control: true),
);

const newFromTemplateShortcut = ShortcutDefinition(
  id: 'new_from_template',
  intent: NewIntent(fromTemplate: true),
  defaultActivator: SingleActivator(
    LogicalKeyboardKey.keyN,
    control: true,
    shift: true,
  ),
);

class NewAction extends Action<NewIntent> {
  final BuildContext context;

  NewAction(this.context);

  @override
  Future<void> invoke(NewIntent intent) async {
    final bloc = context.read<DocumentBloc>();
    final settingsCubit = context.read<SettingsCubit>();
    final settings = settingsCubit.state;
    if (intent.fromTemplate && context.mounted) {
      await showDialog(
        context: context,
        builder: (context) => TemplateDialog(bloc: bloc),
      );
      return;
    }
    final templateSystem = context
        .read<ButterflyFileSystem>()
        .buildDefaultTemplateSystem();
    final template = await templateSystem.getDefaultFile(
      templateSystem.storage?.defaults['template'] ?? settings.defaultTemplate,
    );
    await openNewDocument(context, true, template: template, autoSave: false);
  }
}

Future<void> openNewDocument(
  BuildContext context,
  bool replace, {
  NoteData? template,
  String? remote,
  String? directory,
  Area? initialArea,
  bool autoSave = true,
}) async {
  NoteData? document;
  String? path;
  String? targetDirectory = (directory?.isNotEmpty ?? false) ? directory : null;
  var targetRemote = remote;
  if (template != null) {
    final settingsCubit = context.read<SettingsCubit>();
    final settings = settingsCubit.state;
    final metadata = template.getMetadata();
    final templatePattern = metadata?.fileName.trim() ?? '';
    var documentName = '';
    var shouldAutoSave = autoSave;
    if (templatePattern.isNotEmpty) {
      try {
        documentName = resolveTemplateFileName(templatePattern, DateTime.now());
      } on FormatException {
        shouldAutoSave = false;
      }
    }
    document = template.createDocument(name: documentName);
    if (initialArea != null) {
      final page = document.getPage() ?? DocumentDefaults.createPage();
      document = document
          .setPage(page.copyWith(areas: [...page.areas, initialArea]))
          .$1;
    }
    if (metadata != null || shouldAutoSave || targetDirectory != null) {
      targetDirectory ??= metadata?.directory;
      final storage = settings.getRemote(targetRemote);
      document = addConnectionPasswordToNoteData(storage, document);
      if (shouldAutoSave) {
        final fileSystem = context
            .read<ButterflyFileSystem>()
            .buildDocumentSystem(storage);
        try {
          final created = await fileSystem.createFileWithName(
            directory: targetDirectory ?? '',
            name: document.name,
            suffix: '.bfly',
            document.toFile(),
          );
          path = created.path;
          targetDirectory = null;
          targetRemote = storage?.identifier ?? '';
          try {
            unawaited(settingsCubit.addRecentHistory(created.location));
          } catch (_) {
            // Ignore in tests where SettingsCubit is a mock without stubbing.
          }
        } catch (error, stackTrace) {
          talker.warning(
            'Failed to create document from filename pattern',
            error,
            stackTrace,
          );
        }
      }
    }
  }
  if (!context.mounted) return;
  final queryParams = <String, String>{
    'path': ?path,
    'directory': ?targetDirectory,
    'remote': ?targetRemote,
  };
  if (replace) {
    GoRouter.of(context)
        .goNamed('new', queryParameters: queryParams, extra: document);
    return;
  } else {
    await GoRouter.of(context)
        .pushNamed('new', queryParameters: queryParams, extra: document);
  }
}
