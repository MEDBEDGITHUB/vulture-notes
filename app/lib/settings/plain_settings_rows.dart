import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:butterfly/theme_design.dart';
import 'package:butterfly/theme_tokens.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

/// Plain, cardless settings rows separated by `NoteColors.border`:
/// - Theme (light / dark)
/// - Font size (14 / 16 / 18 mapped to compact / standard / comfortable)
/// - Accent (amber accent switcher — never slate)
///
/// No cards inside cards, no grouped panels with headers (`AGY_BRIEF.md` PR 5 §3).
class PlainSettingsList extends StatelessWidget {
  const PlainSettingsList({super.key});

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final loc = AppLocalizations.of(context);
    return BlocBuilder<SettingsCubit, ButterflySettings>(
      buildWhen: (previous, current) =>
          previous.theme != current.theme ||
          previous.density != current.density ||
          previous.design != current.design,
      builder: (context, state) {
        final cubit = context.read<SettingsCubit>();
        final isDark =
            state.theme == ThemeMode.dark ||
            (state.theme == ThemeMode.system &&
                Theme.of(context).brightness == Brightness.dark);
        final activeSize = switch (state.density) {
          ThemeDensity.compact => 14,
          ThemeDensity.comfortable => 18,
          _ => 16,
        };
        return Material(
          key: const Key('plain-settings-list'),
          color: noteColors.surface,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PlainSettingRow(
                key: const Key('settings-row-theme'),
                label: loc.theme,
                noteColors: noteColors,
                control: Wrap(
                  spacing: kSpace2,
                  runSpacing: kSpace1,
                  alignment: WrapAlignment.end,
                  children: [
                    _SettingChoiceChip(
                      label: loc.lightTheme,
                      selected: !isDark,
                      noteColors: noteColors,
                      onTap: () => cubit.changeTheme(ThemeMode.light, context),
                    ),
                    _SettingChoiceChip(
                      label: loc.darkTheme,
                      selected: isDark,
                      noteColors: noteColors,
                      onTap: () => cubit.changeTheme(ThemeMode.dark, context),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, thickness: 1, color: noteColors.border),
              _PlainSettingRow(
                key: const Key('settings-row-font-size'),
                label: 'Font size',
                noteColors: noteColors,
                control: Wrap(
                  spacing: kSpace2,
                  runSpacing: kSpace1,
                  alignment: WrapAlignment.end,
                  children: [
                    _SettingChoiceChip(
                      label: '14',
                      selected: activeSize == 14,
                      noteColors: noteColors,
                      onTap: () => cubit.changeDensity(ThemeDensity.compact),
                    ),
                    _SettingChoiceChip(
                      label: '16',
                      selected: activeSize == 16,
                      noteColors: noteColors,
                      onTap: () => cubit.changeDensity(ThemeDensity.standard),
                    ),
                    _SettingChoiceChip(
                      label: '18',
                      selected: activeSize == 18,
                      noteColors: noteColors,
                      onTap: () =>
                          cubit.changeDensity(ThemeDensity.comfortable),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, thickness: 1, color: noteColors.border),
              _PlainSettingRow(
                key: const Key('settings-row-accent'),
                label: 'Accent',
                noteColors: noteColors,
                control: _SettingChoiceChip(
                  label: 'Amber',
                  selected: state.design.isEmpty || state.design == 'Classic',
                  noteColors: noteColors,
                  leadingDotColor: noteColors.accent,
                  onTap: () => cubit.changeDesign('Classic'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PlainSettingRow extends StatelessWidget {
  final String label;
  final Widget control;
  final NoteColors noteColors;

  const _PlainSettingRow({
    super.key,
    required this.label,
    required this.control,
    required this.noteColors,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: kSpace4,
        vertical: kSpace3,
      ),
      child: Row(
        children: [
          Flexible(
            fit: FlexFit.tight,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                height: kReadingUiLineHeight,
                color: noteColors.textPrimary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: kSpace3),
          Flexible(
            flex: 2,
            child: Align(alignment: Alignment.centerRight, child: control),
          ),
        ],
      ),
    );
  }
}

class _SettingChoiceChip extends StatelessWidget {
  final String label;
  final bool selected;
  final NoteColors noteColors;
  final Color? leadingDotColor;
  final VoidCallback onTap;

  const _SettingChoiceChip({
    required this.label,
    required this.selected,
    required this.noteColors,
    this.leadingDotColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(kRadiusChip),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: kSpace3,
          vertical: kSpace1,
        ),
        decoration: BoxDecoration(
          color: selected ? noteColors.accentSoft : noteColors.surfaceSunken,
          borderRadius: BorderRadius.circular(kRadiusChip),
          border: Border.all(
            color: selected ? noteColors.accent : noteColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leadingDotColor != null) ...[
              Container(
                width: kSpace2,
                height: kSpace2,
                decoration: BoxDecoration(
                  color: leadingDotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: kSpace2),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                height: kReadingUiLineHeight,
                fontWeight: selected ? FontWeight.w500 : FontWeight.normal,
                color: selected ? noteColors.accent : noteColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
