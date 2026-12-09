part of 'page.dart';

PhosphorIconData _getIconOfBannerVisibility(BannerVisibility visibility) =>
    switch (visibility) {
      .always => PhosphorIconsLight.caretDown,
      .never => PhosphorIconsLight.caretUp,
      .onlyOnUpdates => PhosphorIconsLight.caretRight,
    };

String _getLocalizedNameOfBannerVisibility(
  BuildContext context,
  BannerVisibility visibility,
) => switch (visibility) {
  .always => AppLocalizations.of(context).always,
  .never => AppLocalizations.of(context).never,
  .onlyOnUpdates => AppLocalizations.of(context).onlyOnUpdates,
};

Widget _getBannerVisibilityWidget(
  BuildContext context,
  ButterflySettings settings,
) {
  return MenuAnchor(
    builder: defaultMenuButton(
      tooltip: AppLocalizations.of(context).visibility,
      icon: PhosphorIcon(_getIconOfBannerVisibility(settings.bannerVisibility)),
    ),
    menuChildren: BannerVisibility.values
        .map(
          (e) => MenuItemButton(
            leadingIcon: Icon(_getIconOfBannerVisibility(e)),
            onPressed: () {
              context.read<SettingsCubit>().changeBannerVisibility(e);
            },
            child: Text(_getLocalizedNameOfBannerVisibility(context, e)),
          ),
        )
        .toList(),
  );
}

class _HeaderHomeView extends StatefulWidget {
  final bool hasNewerVersion, isDesktop, showBanner;
  final VoidCallback onNewNote;
  const _HeaderHomeView({
    this.hasNewerVersion = false,
    required this.isDesktop,
    required this.showBanner,
    required this.onNewNote,
  });

  @override
  State<_HeaderHomeView> createState() => _HeaderHomeViewState();
}

class _HeaderHomeViewState extends State<_HeaderHomeView>
    with TickerProviderStateMixin {
  late final AnimationController _expandController;
  late final Animation<double> _animation;
  late final SettingsCubit _settingsCubit;

  @override
  void initState() {
    super.initState();
    _settingsCubit = context.read<SettingsCubit>();
    _expandController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      value: widget.showBanner ? 1 : 0,
    );
    _animation = CurvedAnimation(
      parent: _expandController,
      curve: Curves.fastOutSlowIn,
    );
  }

  @override
  void didUpdateWidget(_HeaderHomeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.showBanner) {
      _expandController.forward(
        from: oldWidget.isDesktop != widget.isDesktop ? 0 : null,
      );
    } else {
      _expandController.reverse();
    }
  }

  @override
  void dispose() {
    _expandController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    void openNew() {
      openReleaseNotes();
      _settingsCubit.updateLastVersion();
    }

    final newNoteButton = FilledButton.icon(
      onPressed: widget.onNewNote,
      icon: const PhosphorIcon(PhosphorIconsLight.filePlus),
      label: Text(l10n.newNote),
    );

    final secondaryActions = Wrap(
      spacing: kHomeSpacingXs,
      runSpacing: kHomeSpacingXs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (widget.hasNewerVersion)
          FilledButton.tonal(onPressed: openNew, child: Text(l10n.whatsNew))
        else
          TextButton(onPressed: openNew, child: Text(l10n.whatsNew)),
        TextButton.icon(
          onPressed: () => openHelp(['intro']),
          icon: const PhosphorIcon(PhosphorIconsLight.bookOpen),
          label: Text(l10n.documentation),
        ),
        IconButton(
          onPressed: () => openSettings(context),
          icon: const PhosphorIcon(PhosphorIconsLight.gear),
          tooltip: l10n.settings,
        ),
        _getBannerVisibilityWidget(
          context,
          context.read<SettingsCubit>().state,
        ),
      ],
    );

    final brand = Row(
      mainAxisSize: .min,
      spacing: kHomeSpacingSm,
      children: [
        Image.asset(logoAsset, width: 36, height: 36),
        Flexible(
          child: Column(
            crossAxisAlignment: .start,
            mainAxisSize: .min,
            children: [
              Text(
                shortApplicationName,
                style: homeTitleStyle(context),
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                applicationVersionName,
                style: homeSubtitleStyle(context),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );

    final headerBar = Padding(
      padding: kHomeHeaderPadding,
      child: widget.isDesktop
          ? Row(
              spacing: kHomeSpacingMd,
              children: [
                Expanded(child: brand),
                newNoteButton,
                secondaryActions,
              ],
            )
          : Wrap(
              spacing: kHomeSpacingMd,
              runSpacing: kHomeSpacingSm,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [brand, newNoteButton, secondaryActions],
            ),
    );

    return Column(
      crossAxisAlignment: .stretch,
      children: [
        SizeTransition(
          sizeFactor: _animation,
          child: Padding(
            padding: const EdgeInsets.only(top: kHomeSpacingSm),
            child: headerBar,
          ),
        ),
        if (!widget.showBanner)
          Padding(
            padding: const EdgeInsets.only(top: kHomeSpacingSm),
            child: Align(
              alignment: Alignment.centerRight,
              child: newNoteButton,
            ),
          ),
      ],
    );
  }
}
