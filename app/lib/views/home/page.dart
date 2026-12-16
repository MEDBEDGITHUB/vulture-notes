import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/settings/home.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly/views/files/recent.dart';
import 'package:butterfly/views/home/new_note_dialog.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../main.dart';
import '../files/view.dart';

part 'start.dart';
part 'header.dart';

enum LibrarySection { allNotes, recent, folders, settings }

class HomePage extends StatefulWidget {
  final AssetLocation? selectedAsset;

  const HomePage({super.key, this.selectedAsset});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final GlobalKey<FilesViewState> _filesViewKey = GlobalKey();
  final TextEditingController _searchController = TextEditingController();
  ExternalStorage? _remote;
  LibrarySection _section = LibrarySection.allNotes;
  bool _sidebarCollapsed = false;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _remote = context.read<SettingsCubit>().state.getDefaultRemote();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void updateRemote(ExternalStorage? remote) {
    setState(() {
      _remote = remote;
    });
  }

  Future<void> _openNewNoteDialog() async {
    final choice = await showNewNoteDialog(context);
    if (choice == null || !mounted) return;
    await handleNewNoteChoice(
      context,
      choice,
      remote: _remote,
      directory: _filesViewKey.currentState?.currentPath ?? '',
      onCompleted: () {
        if (!mounted) return;
        _filesViewKey.currentState?.reloadFileSystem();
      },
    );
  }

  bool _isRussian(BuildContext context) =>
      Localizations.maybeLocaleOf(context)?.languageCode == 'ru';

  String _sectionTitle(BuildContext context, LibrarySection section) {
    final isRu = _isRussian(context);
    return switch (section) {
      LibrarySection.allNotes => isRu ? 'Все заметки' : 'All Notes',
      LibrarySection.recent => isRu ? 'Недавние' : 'Recent',
      LibrarySection.folders => isRu ? 'Папки' : 'Folders',
      LibrarySection.settings => AppLocalizations.of(context).settings,
    };
  }

  Widget _buildMainContent(BuildContext context, {required bool isMobile}) {
    return switch (_section) {
      LibrarySection.allNotes => SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          horizontal: isMobile ? kSpace4 : kSpace6,
          vertical: kSpace2,
        ),
        child: FilesView(
          key: _filesViewKey,
          activeAsset: widget.selectedAsset,
          remote: _remote,
          isMobile: isMobile,
          embeddedInLibrary: true,
          externalSearch: _searchQuery,
          showLocationBar: false,
          onNewNote: _openNewNoteDialog,
          onRemoteChanged: updateRemote,
        ),
      ),
      LibrarySection.recent => _RecentLibraryView(
        isMobile: isMobile,
        onNewNote: _openNewNoteDialog,
      ),
      LibrarySection.folders => SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          horizontal: isMobile ? kSpace4 : kSpace6,
          vertical: kSpace2,
        ),
        child: FilesView(
          key: _filesViewKey,
          activeAsset: widget.selectedAsset,
          remote: _remote,
          isMobile: isMobile,
          embeddedInLibrary: true,
          externalSearch: _searchQuery,
          showLocationBar: true,
          onNewNote: _openNewNoteDialog,
          onRemoteChanged: updateRemote,
        ),
      ),
      LibrarySection.settings => SettingsPage(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isTabletOrDesktop = size.width >= 600;
    final noteColors = NoteColors.of(context);
    final isRu = _isRussian(context);

    final mainColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_section != LibrarySection.settings)
          _LibraryTopBar(
            title: _sectionTitle(context, _section),
            isMobile: !isTabletOrDesktop,
            searchController: _searchController,
            onSearchChanged: (value) => setState(() => _searchQuery = value),
            onNewPressed: _openNewNoteDialog,
            onNewFolderPressed: _section == LibrarySection.folders
                ? () => _filesViewKey.currentState?.createFolderDialog()
                : null,
          ),
        Expanded(
          child: _buildMainContent(context, isMobile: !isTabletOrDesktop),
        ),
      ],
    );

    if (isTabletOrDesktop) {
      return Scaffold(
        backgroundColor: noteColors.canvasBg,
        body: SafeArea(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _NotewiseSidebar(
                selectedSection: _section,
                collapsed: _sidebarCollapsed,
                onToggleCollapsed: () =>
                    setState(() => _sidebarCollapsed = !_sidebarCollapsed),
                onSectionSelected: (section) =>
                    setState(() => _section = section),
              ),
              Expanded(child: mainColumn),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: noteColors.canvasBg,
      bottomNavigationBar: NavigationBar(
        backgroundColor: noteColors.surface,
        indicatorColor: noteColors.accentSoft,
        selectedIndex: _section.index,
        onDestinationSelected: (index) {
          setState(() {
            _section = LibrarySection.values[index];
          });
        },
        destinations: [
          NavigationDestination(
            icon: const PhosphorIcon(PhosphorIconsLight.note),
            selectedIcon: PhosphorIcon(
              PhosphorIconsFill.note,
              color: noteColors.accent,
            ),
            label: isRu ? 'Все заметки' : 'All Notes',
          ),
          NavigationDestination(
            icon: const PhosphorIcon(PhosphorIconsLight.clock),
            selectedIcon: PhosphorIcon(
              PhosphorIconsFill.clock,
              color: noteColors.accent,
            ),
            label: isRu ? 'Недавние' : 'Recent',
          ),
          NavigationDestination(
            icon: const PhosphorIcon(
              PhosphorIconsLight.folder,
              textDirection: TextDirection.ltr,
            ),
            selectedIcon: PhosphorIcon(
              PhosphorIconsFill.folder,
              color: noteColors.accent,
              textDirection: TextDirection.ltr,
            ),
            label: isRu ? 'Папки' : 'Folders',
          ),
          NavigationDestination(
            icon: const PhosphorIcon(PhosphorIconsLight.gear),
            selectedIcon: PhosphorIcon(
              PhosphorIconsFill.gear,
              color: noteColors.accent,
            ),
            label: AppLocalizations.of(context).settings,
          ),
        ],
      ),
      body: SafeArea(child: mainColumn),
    );
  }
}
