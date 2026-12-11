part of 'page.dart';

class _RecentLibraryView extends StatelessWidget {
  final bool isMobile;
  final VoidCallback onNewNote;

  const _RecentLibraryView({required this.isMobile, required this.onNewNote});

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final isRu = Localizations.maybeLocaleOf(context)?.languageCode == 'ru';

    return BlocBuilder<SettingsCubit, ButterflySettings>(
      buildWhen: (previous, current) => previous.history != current.history,
      builder: (context, settings) {
        if (settings.history.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(kSpace6),
              child: Column(
                key: const Key('recent-empty-state'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    isRu
                        ? 'Недавних заметок пока нет. Создайте новую, чтобы начать.'
                        : 'No recent notes yet. Tap + New to start writing.',
                    style: TextTheme.of(context).bodyLarge
                        ?.copyWith(color: noteColors.textSecondary),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: kSpace4),
                  FilledButton.icon(
                    onPressed: onNewNote,
                    style: FilledButton.styleFrom(
                      backgroundColor: noteColors.accent,
                      foregroundColor: noteColors.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(kRadiusCard),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: kSpace4,
                        vertical: kSpace3,
                      ),
                    ),
                    icon: const PhosphorIcon(PhosphorIconsBold.plus, size: 16),
                    label: Text(isRu ? 'Новая' : 'New'),
                  ),
                ],
              ),
            ),
          );
        }

        return SingleChildScrollView(
          padding: EdgeInsets.symmetric(
            horizontal: isMobile ? kSpace4 : kSpace6,
            vertical: kSpace2,
          ),
          child: const RecentFilesView(replace: false, asGrid: true),
        );
      },
    );
  }
}
