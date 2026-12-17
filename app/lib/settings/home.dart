import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:butterfly/actions/shortcuts.dart';
import 'package:butterfly/api/connection_icon.dart';
import 'package:butterfly/api/file_system.dart';
import 'package:butterfly/api/open.dart';
import 'package:butterfly/cubits/settings.dart';
import 'package:butterfly/dialogs/input.dart';
import 'package:butterfly/dialogs/collaboration/options.dart';
import 'package:butterfly/main.dart';
import 'package:butterfly_api/butterfly_api.dart';
import 'package:butterfly/services/document_state.dart';
import 'package:butterfly/services/logger.dart';
import 'package:butterfly/services/wakelock_service.dart';
import 'package:butterfly/settings/data.dart';
import 'package:butterfly/settings/display_calibration.dart';
import 'package:butterfly/settings/backup.dart';
import 'package:butterfly/settings/connection.dart';
import 'package:butterfly/settings/plain_settings_rows.dart';
import 'package:butterfly/theme.dart';
import 'package:butterfly/visualizer/connection.dart';
import 'package:butterfly/widgets/connection_icon_field.dart';
import 'package:lw_sysapi/lw_sysapi.dart' show SystemFileDialogs;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:butterfly/src/generated/i18n/app_localizations.dart';
import 'package:flutter_localized_locales/flutter_localized_locales.dart';
import 'package:go_router/go_router.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:intl/intl.dart' show DateFormat;
import 'package:keybinder/keybinder.dart';
import 'package:lw_file_system/lw_file_system.dart';
import 'package:material_leap/material_leap.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:settings_leap/settings_leap.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:http/http.dart' as http;

part 'pages/behaviors/home.dart';
part 'pages/behaviors/persistence.dart';
part 'pages/connections.dart';
part 'pages/data.dart';
part 'pages/experiments.dart';
part 'pages/general.dart';
part 'pages/inputs.dart';
part 'pages/logs.dart';
part 'pages/personalization.dart';
part 'pages/view.dart';

final settingsTree = SettingsLeapTree<ButterflySettings>({
  'general': _generalSettingsPage,
  'data': _dataSettingsPage,
  'behaviors': _behaviorsSettingsPage,
  'inputs': _inputsSettingsPage,
  'personalization': _personalizationSettingsPage,
  'view': _viewSettingsPage,
  'connections': _connectionsSettingsPage,
  'experiments': _experimentsSettingsPage,
  'logs': _logsSettingsPage,
});

void _resetSettingsPage(
  BuildContext context,
  ButterflySettings Function(
    ButterflySettings current,
    ButterflySettings defaults,
  )
  reset,
) {
  context.read<SettingsCubit>().resetSettings(reset);
}

void openSettingsPage(BuildContext context, String id) {
  if (!SettingsLeapDialogNavigator.maybePush(
    context,
    SettingsDetailsPage(id: id, inView: true),
  )) {
    context.push('/settings/${id.replaceAll('.', '/')}');
  }
}

void openConnectionSettings(BuildContext context, String remote) {
  if (!SettingsLeapDialogNavigator.maybePush(
    context,
    ConnectionSettingsPage(remote: remote, inView: true),
  )) {
    context.pushNamed('connection', pathParameters: {'id': remote});
  }
}

class SettingsPage extends StatelessWidget {
  final bool inView;
  const SettingsPage({super.key, this.inView = false});

  ThemeData _flatSettingsTheme(BuildContext context, NoteColors noteColors) {
    final base = Theme.of(context);
    return base.copyWith(
      scaffoldBackgroundColor: noteColors.surface,
      cardTheme: const CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(),
      ),
      dividerTheme: DividerThemeData(
        color: noteColors.border,
        thickness: 1,
        space: 1,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final child = Theme(
      data: _flatSettingsTheme(context, noteColors),
      child: Material(
        color: noteColors.surface,
        child: Column(
          children: [
            if (!inView) ...[
              const PlainSettingsList(),
              Divider(height: 1, thickness: 1, color: noteColors.border),
            ],
            const _KeepScreenAwakeSettingRow(),
            Divider(height: 1, thickness: 1, color: noteColors.border),
            Expanded(
              child: BlocBuilder<SettingsCubit, ButterflySettings>(
                builder: (context, state) =>
                    SettingsLeapView<ButterflySettings>(
                      tree: settingsTree,
                      state: state,
                      title: (context) => AppLocalizations.of(context).settings,
                      searchHint: (context) =>
                          AppLocalizations.of(context).search,
                      isDialog: inView,
                      compactWidth: inView ? 800 : LeapBreakpoints.compact,
                      onOpenPage: inView
                          ? null
                          : (context, id, page, focusedId) {
                              context.go(
                                '/settings/${id.replaceAll('.', '/')}',
                                extra: focusedId,
                              );
                            },
                      closeButton: IconButton.outlined(
                        icon: const PhosphorIcon(PhosphorIconsLight.x),
                        onPressed: () {
                          final navigator = Navigator.of(
                            context,
                            rootNavigator: inView,
                          );
                          if (inView) {
                            navigator.pop();
                          } else {
                            navigator.maybePop();
                          }
                        },
                        tooltip: MaterialLocalizations.of(context)
                            .closeButtonTooltip,
                      ),
                    ),
              ),
            ),
          ],
        ),
      ),
    );

    if (inView) return child;

    return Scaffold(
      backgroundColor: noteColors.surface,
      appBar: WindowTitleBar<SettingsCubit, ButterflySettings>(
        title: Text(AppLocalizations.of(context).settings),
        inView: inView,
      ),
      body: child,
    );
  }
}

class SettingsDetailsPage extends StatelessWidget {
  final String id;
  final String? focusedId;
  final bool inView;

  const SettingsDetailsPage({
    super.key,
    required this.id,
    this.focusedId,
    this.inView = false,
  });

  @override
  Widget build(BuildContext context) {
    // Search whole tree for page with id
    SettingsLeapPage<ButterflySettings>? findPage(
      Map<String, SettingsLeapPage<ButterflySettings>> tree,
      String id,
    ) {
      for (final entry in tree.entries) {
        if (entry.key == id) return entry.value;
        final page = findPage(entry.value.children, id);
        if (page != null) return page;
      }
      return null;
    }

    final page = settingsTree.pageById(id) ?? findPage(settingsTree.pages, id);
    if (page == null) {
      return Scaffold(
        appBar: inView
            ? AppBar(title: Text(AppLocalizations.of(context).settings))
            : WindowTitleBar<SettingsCubit, ButterflySettings>(
                title: Text(AppLocalizations.of(context).settings),
              ),
        body: Center(child: Text(AppLocalizations.of(context).error)),
      );
    }
    final noteColors = NoteColors.of(context);
    return Theme(
      data: Theme.of(context).copyWith(
        scaffoldBackgroundColor: noteColors.surface,
        cardTheme: const CardThemeData(
          elevation: 0,
          margin: EdgeInsets.zero,
          color: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(),
        ),
        dividerTheme: DividerThemeData(
          color: noteColors.border,
          thickness: 1,
          space: 1,
        ),
      ),
      child: BlocBuilder<SettingsCubit, ButterflySettings>(
        builder: (context, state) =>
            SettingsLeapGeneratedPage<ButterflySettings>(
              page: page,
              pageId: id,
              focusedId: focusedId,
              state: state,
              inView: inView,
              cardMargin: EdgeInsets.zero,
              cardPadding: const EdgeInsets.symmetric(horizontal: kSpace2),
              sectionTitlePadding: const EdgeInsets.fromLTRB(
                kSpace4,
                kSpace3,
                kSpace4,
                kSpace1,
              ),
            ),
      ),
    );
  }
}

PreferredSizeWidget _butterflyAppBar(
  BuildContext context,
  ButterflySettings state,
  bool inView,
  Widget title,
  List<Widget>? actions,
) => inView
    ? AppBar(
        title: title,
        backgroundColor: Colors.transparent,
        actions: actions ?? const [],
      )
    : WindowTitleBar<SettingsCubit, ButterflySettings>(
        title: title,
        actions: actions ?? const [],
      );

class _KeepScreenAwakeSettingRow extends StatefulWidget {
  const _KeepScreenAwakeSettingRow();

  @override
  State<_KeepScreenAwakeSettingRow> createState() =>
      _KeepScreenAwakeSettingRowState();
}

class _KeepScreenAwakeSettingRowState
    extends State<_KeepScreenAwakeSettingRow> {
  @override
  void initState() {
    super.initState();
    unawaited(WakelockService.instance.isPreferenceEnabled());
  }

  @override
  Widget build(BuildContext context) {
    final noteColors = NoteColors.of(context);
    final isRu =
        Localizations.maybeLocaleOf(context)?.languageCode.toLowerCase() ==
        'ru';
    final label = isRu
        ? 'Не гасить экран в заметке'
        : 'Keep screen awake in notes';
    return ListenableBuilder(
      listenable: WakelockService.instance,
      builder: (context, _) {
        final enabled = WakelockService.instance.preferenceEnabled;
        return InkWell(
          key: const Key('settings-row-keep-screen-awake'),
          onTap: () => unawaited(
            WakelockService.instance.setPreferenceEnabled(!enabled),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace4,
              vertical: kSpace2,
            ),
            child: Row(
              children: [
                PhosphorIcon(
                  enabled ? PhosphorIconsFill.sun : PhosphorIconsLight.sun,
                  size: 18,
                  color: enabled ? noteColors.accent : noteColors.textSecondary,
                ),
                const SizedBox(width: kSpace3),
                Expanded(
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
                Switch(
                  key: const Key('settings-switch-keep-screen-awake'),
                  value: enabled,
                  onChanged: (next) => unawaited(
                    WakelockService.instance.setPreferenceEnabled(next),
                  ),
                  activeThumbColor: noteColors.surface,
                  activeTrackColor: noteColors.accent,
                  inactiveThumbColor: noteColors.surface,
                  inactiveTrackColor: noteColors.border,
                  trackOutlineColor: WidgetStatePropertyAll(
                    enabled ? noteColors.accent : noteColors.border,
                  ),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
