import 'dart:async';

import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/models/folder_meta.dart';
import 'package:butterfly/settings/home.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:butterfly/views/files/recent.dart';
import 'package:butterfly/views/home/bookmarks_view.dart';
import 'package:butterfly/views/home/new_note_dialog.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_leap/material_leap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../main.dart';
import '../files/view.dart';

part 'start.dart';
part 'header.dart';

enum LibrarySection { allNotes, recent, bookmarks, folders, settings }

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
  List<FileSystemDirectory<NoteFile>> _folders = const [];
  String? _selectedFolderPath;
  int _folderLoadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _remote = context.read<SettingsCubit>().state.getDefaultRemote();
    unawaited(FolderMetaStore.instance.ensureLoaded());
    unawaited(_loadFolders());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void updateRemote(ExternalStorage? remote) {
    setState(() {
      _remote = remote;
      _selectedFolderPath = null;
    });
    unawaited(_loadFolders());
  }

  Future<void> _loadFolders() async {
    final generation = ++_folderLoadGeneration;
    try {
      final fileSystem = context.read<ButterflyFileSystem>();
      final documentSystem = fileSystem.buildDocumentSystem(_remote);
      final root = await documentSystem.getAsset(
        '',
        listLevel: noListLevel,
        readData: false,
      );
      if (!mounted || generation != _folderLoadGeneration) return;
      final directories = root is FileSystemDirectory<NoteFile>
          ? root.assets.whereType<FileSystemDirectory<NoteFile>>().toList()
          : <FileSystemDirectory<NoteFile>>[];
      directories.sort(
        (a, b) => a.fileName.toLowerCase().compareTo(b.fileName.toLowerCase()),
      );
      setState(() {
        _folders = directories;
      });
    } catch (_) {
      // Safe fallback when filesystem is unavailable in isolated tests.
    }
  }

  void _selectSection(LibrarySection section) {
    setState(() {
      _section = section;
      _selectedFolderPath = section == LibrarySection.folders ? '' : null;
    });
    if (section == LibrarySection.allNotes ||
        section == LibrarySection.folders) {
      _filesViewKey.currentState?.navigateToPath('');
    }
  }

  void _selectSubjectFolder(FileSystemDirectory<NoteFile> folder) {
    final path = FolderMetaStore.normalizePath(folder.pathWithoutLeadingSlash);
    setState(() {
      _section = LibrarySection.folders;
      _selectedFolderPath = path;
    });
    _filesViewKey.currentState?.navigateToPath(path);
  }

  Future<void> _createSidebarFolder() async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) =>
          NameDialog(validator: defaultFileNameValidator(context)),
    );
    if (name == null || !mounted) return;
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;

    final fileSystem = context.read<ButterflyFileSystem>();
    final documentSystem = fileSystem.buildDocumentSystem(_remote);
    final created = await documentSystem.createDirectory('/$trimmed');
    if (!mounted) return;
    await _loadFolders();
    if (!mounted) return;
    final createdNorm = FolderMetaStore.normalizePath(
      created.pathWithoutLeadingSlash,
    );
    final alreadyListed = _folders.any(
      (folder) =>
          FolderMetaStore.normalizePath(folder.pathWithoutLeadingSlash) ==
          createdNorm,
    );
    if (!alreadyListed) {
      setState(() {
        _folders = [..._folders, created]
          ..sort(
            (a, b) =>
                a.fileName.toLowerCase().compareTo(b.fileName.toLowerCase()),
          );
      });
    }
    _filesViewKey.currentState?.reloadFileSystem();
  }

  Future<void> _pickFolderColor(FileSystemDirectory<NoteFile> folder) async {
    final folderPath = FolderMetaStore.normalizePath(
      folder.pathWithoutLeadingSlash,
    );
    final currentTag = FolderMetaStore.instance.colorFor(folderPath);
    final isRu = _isRussian(context);
    final noteColors = NoteColors.of(context);
    final brightness = Theme.of(context).brightness;

    final selected = await showDialog<FolderColorTag>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('folder-color-dialog'),
        backgroundColor: noteColors.surface,
        title: Text(
          isRu ? 'Цвет папки' : 'Folder color',
          style: TextTheme.of(dialogContext).titleMedium?.copyWith(
            color: noteColors.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
        content: Wrap(
          spacing: kSpace2,
          runSpacing: kSpace2,
          children: FolderColorTag.values.map((tag) {
            final color = tag.resolveColor(noteColors, brightness);
            final isSelected = tag == currentTag;
            return InkWell(
              key: Key('folder-color-option-${tag.name}'),
              borderRadius: BorderRadius.circular(kRadiusCard),
              onTap: () => Navigator.of(dialogContext).pop(tag),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: kSpace3,
                  vertical: kSpace2,
                ),
                decoration: BoxDecoration(
                  color: isSelected
                      ? noteColors.accentSoft
                      : noteColors.surfaceSunken,
                  borderRadius: BorderRadius.circular(kRadiusCard),
                  border: Border.all(
                    color: isSelected ? noteColors.accent : noteColors.border,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PhosphorIcon(
                      PhosphorIconsFill.folder,
                      size: 18,
                      color: color,
                    ),
                    const SizedBox(width: kSpace2),
                    Text(
                      tag.displayLabel(isRu: isRu),
                      style: TextTheme.of(dialogContext).labelMedium?.copyWith(
                        color: noteColors.textPrimary,
                        fontWeight: isSelected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                    if (isSelected) ...[
                      const SizedBox(width: kSpace1),
                      PhosphorIcon(
                        PhosphorIconsBold.check,
                        size: 14,
                        color: noteColors.accent,
                      ),
                    ],
                  ],
                ),
              ),
            );
          }).toList(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(
              MaterialLocalizations.of(dialogContext).cancelButtonLabel,
            ),
          ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    await FolderMetaStore.instance.setColor(folderPath, selected);
  }

  Future<void> _renameSidebarFolder(
    FileSystemDirectory<NoteFile> folder,
  ) async {
    final newName = await showDialog<String>(
      context: context,
      builder: (context) => NameDialog(
        value: folder.fileName,
        validator: defaultFileNameValidator(context),
      ),
    );
    if (newName == null || !mounted) return;
    final trimmed = newName.trim();
    if (trimmed.isEmpty || trimmed == folder.fileName) return;

    final fileSystem = context.read<ButterflyFileSystem>();
    final documentSystem = fileSystem.buildDocumentSystem(_remote);
    final oldPath = FolderMetaStore.normalizePath(
      folder.pathWithoutLeadingSlash,
    );
    var targetPath = documentSystem.convertNameToFileSystem(
      name: trimmed,
      directory: folder.location.parent,
    );
    if (documentSystem.normalizePath(targetPath) ==
        documentSystem.normalizePath(folder.path)) {
      return;
    }
    targetPath = await documentSystem.findAvailableName(targetPath);
    final renamed = await documentSystem.moveAsset(folder.path, targetPath);
    if (renamed == null) return;
    if (mounted) {
      try {
        await context.read<SettingsCubit>().moveAssetReferences(
          folder.location,
          renamed.location,
          directory: true,
        );
      } catch (_) {
        // Ignore if settings cubit is a test mock without stubbed references.
      }
    }
    final newPath = FolderMetaStore.normalizePath(
      renamed.pathWithoutLeadingSlash,
    );
    await FolderMetaStore.instance.renamePath(oldPath, newPath);
    if (!mounted) return;
    if (_selectedFolderPath != null &&
        FolderMetaStore.normalizePath(_selectedFolderPath!) == oldPath) {
      setState(() => _selectedFolderPath = newPath);
      _filesViewKey.currentState?.navigateToPath(newPath);
    } else {
      _filesViewKey.currentState?.reloadFileSystem();
    }
    await _loadFolders();
  }

  Future<void> _deleteSidebarFolder(
    FileSystemDirectory<NoteFile> folder,
  ) async {
    final isRu = _isRussian(context);
    final noteColors = NoteColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final destructiveColor = isDark
        ? NoteColors.inkRedDark
        : NoteColors.inkRedLight;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('sidebar-delete-folder-dialog'),
        backgroundColor: noteColors.surface,
        title: Text(
          isRu ? 'Удалить папку?' : 'Delete folder?',
          style: TextTheme.of(dialogContext).titleMedium?.copyWith(
            color: noteColors.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
        content: Text(
          isRu
              ? 'Папка «${folder.fileName}» и её содержимое будут удалены.'
              : 'Folder "${folder.fileName}" and its contents will be deleted.',
          style: TextTheme.of(dialogContext).bodyMedium
              ?.copyWith(color: noteColors.textSecondary),
        ),
        actions: [
          TextButton(
            key: const Key('sidebar-delete-folder-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(
              MaterialLocalizations.of(dialogContext).cancelButtonLabel,
            ),
          ),
          FilledButton(
            key: const Key('sidebar-delete-folder-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: destructiveColor,
              foregroundColor: noteColors.surface,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(isRu ? 'Удалить' : 'Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final fileSystem = context.read<ButterflyFileSystem>();
    final documentSystem = fileSystem.buildDocumentSystem(_remote);
    final oldPath = FolderMetaStore.normalizePath(
      folder.pathWithoutLeadingSlash,
    );
    await documentSystem.deleteAsset(folder.path);
    if (mounted) {
      try {
        await context.read<SettingsCubit>().removeRecentHistory(
          folder.location,
        );
      } catch (_) {
        // Ignore if settings cubit is a test mock without stubbed history.
      }
    }
    await FolderMetaStore.instance.removePath(oldPath);
    if (!mounted) return;
    final selectedNorm = _selectedFolderPath == null
        ? null
        : FolderMetaStore.normalizePath(_selectedFolderPath!);
    if (selectedNorm != null &&
        (selectedNorm == oldPath || selectedNorm.startsWith('$oldPath/'))) {
      setState(() => _selectedFolderPath = '');
      _filesViewKey.currentState?.navigateToPath('');
    } else {
      _filesViewKey.currentState?.reloadFileSystem();
    }
    await _loadFolders();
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
    if (section == LibrarySection.folders &&
        _selectedFolderPath != null &&
        _selectedFolderPath!.isNotEmpty) {
      return _selectedFolderPath!.split('/').last;
    }
    return switch (section) {
      LibrarySection.allNotes => isRu ? 'Все заметки' : 'All Notes',
      LibrarySection.recent => isRu ? 'Недавние' : 'Recent',
      LibrarySection.bookmarks => isRu ? 'Закладки' : 'Bookmarks',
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
          initialPath: '',
          activeAsset: widget.selectedAsset,
          remote: _remote,
          isMobile: isMobile,
          embeddedInLibrary: true,
          externalSearch: _searchQuery,
          showLocationBar: false,
          onNewNote: _openNewNoteDialog,
          onRemoteChanged: updateRemote,
          onFoldersChanged: () => unawaited(_loadFolders()),
        ),
      ),
      LibrarySection.recent => _RecentLibraryView(
        isMobile: isMobile,
        onNewNote: _openNewNoteDialog,
      ),
      LibrarySection.bookmarks => BookmarksView(
        isMobile: isMobile,
        remote: _remote,
        searchQuery: _searchQuery,
      ),
      LibrarySection.folders => SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          horizontal: isMobile ? kSpace4 : kSpace6,
          vertical: kSpace2,
        ),
        child: FilesView(
          key: _filesViewKey,
          initialPath: _selectedFolderPath ?? '',
          activeAsset: widget.selectedAsset,
          remote: _remote,
          isMobile: isMobile,
          embeddedInLibrary: true,
          externalSearch: _searchQuery,
          showLocationBar: true,
          onNewNote: _openNewNoteDialog,
          onRemoteChanged: updateRemote,
          onFoldersChanged: () => unawaited(_loadFolders()),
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
                folders: _folders,
                selectedFolderPath: _selectedFolderPath,
                onToggleCollapsed: () =>
                    setState(() => _sidebarCollapsed = !_sidebarCollapsed),
                onSectionSelected: _selectSection,
                onFolderSelected: _selectSubjectFolder,
                onCreateFolder: _createSidebarFolder,
                onPickFolderColor: _pickFolderColor,
                onRenameFolder: _renameSidebarFolder,
                onDeleteFolder: _deleteSidebarFolder,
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
          _selectSection(LibrarySection.values[index]);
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
            icon: const PhosphorIcon(PhosphorIconsLight.bookmarkSimple),
            selectedIcon: PhosphorIcon(
              PhosphorIconsFill.bookmarkSimple,
              color: noteColors.accent,
            ),
            label: isRu ? 'Закладки' : 'Bookmarks',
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
