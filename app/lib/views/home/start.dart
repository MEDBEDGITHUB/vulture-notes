part of 'page.dart';

class _QuickstartHomeView extends StatefulWidget {
  final ExternalStorage? remote;
  final bool isMobile;
  final VoidCallback onReload;
  final VoidCallback? onNewNote;

  const _QuickstartHomeView({
    this.remote,
    required this.onReload,
    required this.isMobile,
    this.onNewNote,
  });

  @override
  State<_QuickstartHomeView> createState() => _QuickstartHomeViewState();
}

class _QuickstartHomeViewState extends State<_QuickstartHomeView> {
  Future<({NoteData file, String remote})?>? _exampleTemplateFuture;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _exampleTemplateFuture = _fetchExampleTemplate();
      });
    });
  }

  @override
  void didUpdateWidget(covariant _QuickstartHomeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.remote != widget.remote) {
      setState(() {
        _exampleTemplateFuture = _fetchExampleTemplate();
      });
    }
  }

  Future<({NoteData file, String remote})?> _fetchExampleTemplate() async {
    if (!mounted) return null;
    final settings = context.read<SettingsCubit>().state;
    final favorites = settings.favoriteTemplates;
    final fileSystem = context.read<ButterflyFileSystem>();
    final coreTemplates = await DocumentDefaults.getCoreTemplates(context);

    for (final location in favorites) {
      final remote = location.remote;
      if (remote == null) {
        final template = coreTemplates.firstWhereOrNull(
          (e) => e.name == location.path,
        );
        if (template != null) {
          return (file: template, remote: settings.defaultRemote);
        }
        continue;
      }
      final templateSystem = fileSystem.buildTemplateSystem(
        settings.getRemote(remote),
      );
      final file = await templateSystem.getFile(location.path);
      if (file != null) {
        return (file: file, remote: remote);
      }
    }

    final firstCore = coreTemplates.firstOrNull;
    if (firstCore != null) {
      return (file: firstCore, remote: settings.defaultRemote);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Card.outlined(
      shape: const RoundedRectangleBorder(borderRadius: kHomeCardRadius),
      child: Padding(
        padding: kHomeEmptyStatePadding,
        child: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .center,
          children: [
            Text(
              l10n.welcomeContent,
              style: homeSectionHeadingStyle(context),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: kHomeSpacingMd),
            FutureBuilder<({NoteData file, String remote})?>(
              future: _exampleTemplateFuture,
              builder: (context, snapshot) {
                final example = snapshot.data;
                final exampleName = example?.file.getMetadata()?.name;
                return Wrap(
                  spacing: kHomeSpacingSm,
                  runSpacing: kHomeSpacingXs,
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (widget.onNewNote != null)
                      FilledButton.icon(
                        onPressed: widget.onNewNote,
                        icon: const PhosphorIcon(PhosphorIconsLight.filePlus),
                        label: Text(l10n.newNote),
                      ),
                    if (example != null &&
                        exampleName != null &&
                        exampleName.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: () async {
                          await openNewDocument(
                            context,
                            false,
                            template: example.file,
                            remote: example.remote,
                            autoSave: false,
                          );
                          widget.onReload();
                        },
                        icon: const PhosphorIcon(PhosphorIconsLight.file),
                        label: Text(exampleName),
                      ),
                    IconButton(
                      icon: const PhosphorIcon(PhosphorIconsLight.wrench),
                      tooltip: l10n.templates,
                      onPressed: () => showDialog(
                        context: context,
                        builder: (ctx) => const TemplateDialog(),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
