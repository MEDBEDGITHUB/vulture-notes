part of 'page.dart';

class _NotewiseSidebar extends StatelessWidget {
  static const double expandedWidth = 220.0;
  static const double collapsedWidth = 68.0;

  final LibrarySection selectedSection;
  final bool collapsed;
  final VoidCallback onToggleCollapsed;
  final ValueChanged<LibrarySection> onSectionSelected;

  const _NotewiseSidebar({
    required this.selectedSection,
    required this.collapsed,
    required this.onToggleCollapsed,
    required this.onSectionSelected,
  });

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final isRu = Localizations.maybeLocaleOf(context)?.languageCode == 'ru';

    return AnimatedContainer(
      key: const Key('notewise-sidebar'),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      width: collapsed ? collapsedWidth : expandedWidth,
      decoration: BoxDecoration(
        color: noteColors.surface,
        border: Border(right: BorderSide(color: noteColors.border)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showLabels = !collapsed && constraints.maxWidth >= 140;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: showLabels ? kSpace4 : kSpace2,
                  vertical: kSpace3,
                ),
                child: Row(
                  mainAxisAlignment: showLabels
                      ? MainAxisAlignment.start
                      : MainAxisAlignment.center,
                  children: [
                    if (showLabels) ...[
                      Expanded(
                        child: Text(
                          shortApplicationName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextTheme.of(context).titleMedium?.copyWith(
                            color: noteColors.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: kSpace1),
                    ],
                    IconButton(
                      key: const Key('notewise-sidebar-toggle'),
                      onPressed: onToggleCollapsed,
                      tooltip: collapsed ? 'Expand' : 'Collapse',
                      icon: PhosphorIcon(
                        PhosphorIconsLight.sidebarSimple,
                        size: 20,
                        color: noteColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: noteColors.border),
              const SizedBox(height: kSpace2),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: kSpace2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _SidebarNavItem(
                      key: const Key('sidebar-nav-all'),
                      label: isRu ? 'Все заметки' : 'All Notes',
                      icon: PhosphorIconsLight.note,
                      selectedIcon: PhosphorIconsFill.note,
                      selected: selectedSection == LibrarySection.allNotes,
                      collapsed: !showLabels,
                      onTap: () => onSectionSelected(LibrarySection.allNotes),
                    ),
                    const SizedBox(height: kSpace1),
                    _SidebarNavItem(
                      key: const Key('sidebar-nav-recent'),
                      label: isRu ? 'Недавние' : 'Recent',
                      icon: PhosphorIconsLight.clock,
                      selectedIcon: PhosphorIconsFill.clock,
                      selected: selectedSection == LibrarySection.recent,
                      collapsed: !showLabels,
                      onTap: () => onSectionSelected(LibrarySection.recent),
                    ),
                    const SizedBox(height: kSpace1),
                    _SidebarNavItem(
                      key: const Key('sidebar-nav-folders'),
                      label: isRu ? 'Папки' : 'Folders',
                      icon: PhosphorIconsLight.folder,
                      selectedIcon: PhosphorIconsFill.folder,
                      selected: selectedSection == LibrarySection.folders,
                      collapsed: !showLabels,
                      onTap: () => onSectionSelected(LibrarySection.folders),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Divider(height: 1, color: noteColors.border),
              Padding(
                padding: const EdgeInsets.all(kSpace2),
                child: _SidebarNavItem(
                  key: const Key('sidebar-nav-settings'),
                  label: AppLocalizations.of(context).settings,
                  icon: PhosphorIconsLight.gear,
                  selectedIcon: PhosphorIconsFill.gear,
                  selected: selectedSection == LibrarySection.settings,
                  collapsed: !showLabels,
                  onTap: () => onSectionSelected(LibrarySection.settings),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SidebarNavItem extends StatelessWidget {
  final String label;
  final PhosphorIconData icon;
  final PhosphorIconData selectedIcon;
  final bool selected;
  final bool collapsed;
  final VoidCallback onTap;

  const _SidebarNavItem({
    super.key,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    required this.collapsed,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final foreground = selected ? noteColors.accent : noteColors.textPrimary;
    final iconColor = selected ? noteColors.accent : noteColors.textSecondary;

    final item = Material(
      color: selected ? noteColors.accentSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        highlightColor: noteColors.accentSoft,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: collapsed ? kSpace2 : kSpace3,
            vertical: 10,
          ),
          child: Row(
            mainAxisAlignment: collapsed
                ? MainAxisAlignment.center
                : MainAxisAlignment.start,
            children: [
              PhosphorIcon(
                selected ? selectedIcon : icon,
                size: 20,
                color: iconColor,
              ),
              if (!collapsed) ...[
                const SizedBox(width: kSpace3),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextTheme.of(context).labelLarge?.copyWith(
                      color: foreground,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (collapsed) {
      return Tooltip(message: label, child: item);
    }
    return item;
  }
}

class _LibraryTopBar extends StatelessWidget {
  final String title;
  final bool isMobile;
  final TextEditingController searchController;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onNewPressed;
  final VoidCallback? onNewFolderPressed;

  const _LibraryTopBar({
    required this.title,
    required this.isMobile,
    required this.searchController,
    required this.onSearchChanged,
    required this.onNewPressed,
    this.onNewFolderPressed,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => _buildContent(
        context,
        compact: isMobile || constraints.maxWidth < 540,
      ),
    );
  }

  Widget _buildContent(BuildContext context, {required bool compact}) {
    final noteColors = NoteColors.of(context);
    final isRu = Localizations.maybeLocaleOf(context)?.languageCode == 'ru';

    final searchField = Container(
      height: 40,
      decoration: BoxDecoration(
        color: noteColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: noteColors.border),
      ),
      child: TextField(
        key: const Key('library-search-input'),
        controller: searchController,
        onChanged: onSearchChanged,
        style: TextTheme.of(context).bodyMedium
            ?.copyWith(color: noteColors.textPrimary),
        decoration: InputDecoration(
          isDense: true,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          hintText: AppLocalizations.of(context).search,
          hintStyle: TextTheme.of(context).bodyMedium
              ?.copyWith(color: noteColors.textTertiary),
          prefixIcon: PhosphorIcon(
            PhosphorIconsLight.magnifyingGlass,
            size: 18,
            color: noteColors.textSecondary,
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 38,
            minHeight: 38,
          ),
          suffixIcon: searchController.text.isNotEmpty
              ? IconButton(
                  icon: PhosphorIcon(
                    PhosphorIconsLight.x,
                    size: 16,
                    color: noteColors.textSecondary,
                  ),
                  onPressed: () {
                    searchController.clear();
                    onSearchChanged('');
                  },
                )
              : null,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: kSpace3,
            vertical: 10,
          ),
        ),
      ),
    );

    final sortButton = BlocBuilder<SettingsCubit, ButterflySettings>(
      buildWhen: (previous, current) =>
          previous.sortBy != current.sortBy ||
          previous.sortOrder != current.sortOrder,
      builder: (context, settings) {
        final cubit = context.read<SettingsCubit>();
        return Container(
          height: 40,
          decoration: BoxDecoration(
            color: noteColors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: noteColors.border),
          ),
          child: PopupMenuButton<String>(
            key: const Key('library-sort-button'),
            tooltip: AppLocalizations.of(context).sortBy,
            color: noteColors.surface,
            onSelected: (value) {
              switch (value) {
                case 'modified':
                  cubit.changeSortBy(SortBy.modified);
                case 'name':
                  cubit.changeSortBy(SortBy.name);
                case 'created':
                  cubit.changeSortBy(SortBy.created);
                case 'toggle_order':
                  cubit.changeSortOrder(
                    settings.sortOrder == SortOrder.ascending
                        ? SortOrder.descending
                        : SortOrder.ascending,
                  );
              }
            },
            itemBuilder: (context) => [
              CheckedPopupMenuItem<String>(
                key: const Key('library-sort-modified'),
                value: 'modified',
                checked: settings.sortBy == SortBy.modified,
                child: Text(isRu ? 'По дате изменения' : 'By date modified'),
              ),
              CheckedPopupMenuItem<String>(
                key: const Key('library-sort-name'),
                value: 'name',
                checked: settings.sortBy == SortBy.name,
                child: Text(isRu ? 'По имени' : 'By name'),
              ),
              CheckedPopupMenuItem<String>(
                key: const Key('library-sort-created'),
                value: 'created',
                checked: settings.sortBy == SortBy.created,
                child: Text(isRu ? 'По дате создания' : 'By date created'),
              ),
              const PopupMenuDivider(),
              PopupMenuItem<String>(
                key: const Key('library-sort-order-toggle'),
                value: 'toggle_order',
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PhosphorIcon(
                      settings.sortOrder == SortOrder.ascending
                          ? PhosphorIconsLight.sortAscending
                          : PhosphorIconsLight.sortDescending,
                      size: 16,
                      color: noteColors.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      settings.sortOrder == SortOrder.ascending
                          ? (isRu ? 'По возрастанию' : 'Ascending')
                          : (isRu ? 'По убыванию' : 'Descending'),
                    ),
                  ],
                ),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PhosphorIcon(
                    settings.sortOrder == SortOrder.ascending
                        ? PhosphorIconsLight.sortAscending
                        : PhosphorIconsLight.sortDescending,
                    size: 18,
                    color: noteColors.textPrimary,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    final newFolderButton = onNewFolderPressed == null
        ? null
        : OutlinedButton.icon(
            key: const Key('library-new-folder-button'),
            onPressed: onNewFolderPressed,
            style: OutlinedButton.styleFrom(
              foregroundColor: noteColors.textPrimary,
              backgroundColor: noteColors.surface,
              side: BorderSide(color: noteColors.border),
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(
                horizontal: kSpace3,
                vertical: 10,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: PhosphorIcon(
              PhosphorIconsLight.folderPlus,
              size: 16,
              color: noteColors.textPrimary,
            ),
            label: Text(
              isRu ? 'Папка' : 'Folder',
              style: TextTheme.of(context).labelLarge?.copyWith(
                color: noteColors.textPrimary,
                fontWeight: FontWeight.w500,
              ),
            ),
          );

    final viewToggle = BlocBuilder<SettingsCubit, ButterflySettings>(
      buildWhen: (previous, current) => previous.gridView != current.gridView,
      builder: (context, settings) {
        return Container(
          height: 40,
          decoration: BoxDecoration(
            color: noteColors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: noteColors.border),
          ),
          child: IconButton(
            key: const Key('library-view-toggle'),
            onPressed: () => context.read<SettingsCubit>().toggleGridView(),
            tooltip: AppLocalizations.of(context).switchView,
            icon: PhosphorIcon(
              settings.gridView
                  ? PhosphorIconsLight.list
                  : PhosphorIconsLight.gridFour,
              size: 18,
              color: noteColors.textPrimary,
            ),
          ),
        );
      },
    );

    final newButton = FilledButton.icon(
      key: const Key('library-new-button'),
      onPressed: onNewPressed,
      style: FilledButton.styleFrom(
        backgroundColor: noteColors.accent,
        foregroundColor: noteColors.surface,
        elevation: 0,
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: kSpace4, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      icon: const PhosphorIcon(PhosphorIconsBold.plus, size: 16),
      label: Text(
        isRu ? 'Новая' : 'New',
        style: TextTheme.of(context).labelLarge
            ?.copyWith(color: noteColors.surface, fontWeight: FontWeight.w600),
      ),
    );

    if (compact) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(kSpace4, kSpace3, kSpace4, kSpace2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextTheme.of(context).titleLarge?.copyWith(
                      color: noteColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                sortButton,
                const SizedBox(width: kSpace2),
                viewToggle,
                if (newFolderButton != null) ...[
                  const SizedBox(width: kSpace2),
                  newFolderButton,
                ],
                const SizedBox(width: kSpace2),
                newButton,
              ],
            ),
            const SizedBox(height: kSpace3),
            searchField,
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(kSpace6, kSpace4, kSpace6, kSpace3),
      child: Row(
        children: [
          Text(
            title,
            style: TextTheme.of(context).headlineSmall?.copyWith(
              color: noteColors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: kSpace3),
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 280),
                child: searchField,
              ),
            ),
          ),
          const SizedBox(width: kSpace2),
          sortButton,
          const SizedBox(width: kSpace2),
          viewToggle,
          if (newFolderButton != null) ...[
            const SizedBox(width: kSpace2),
            newFolderButton,
          ],
          const SizedBox(width: kSpace3),
          newButton,
        ],
      ),
    );
  }
}
