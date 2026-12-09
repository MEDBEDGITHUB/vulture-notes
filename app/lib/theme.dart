import 'package:dart_leap/dart_leap.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';

import 'cubits/settings.dart';
import 'main.dart';

const kDefaultInkColorLight = SRGBColor(0xFF1A1D23);
const kDefaultInkColorDark = SRGBColor(0xFFF2F4F8);

const kClassicFirstColor = Color(0xFFc4840d);
const kClassicSecondColor = Color(0xFF7b8f96);
const kClassicThemePrimary = isNightly
    ? kClassicSecondColor
    : kClassicFirstColor;
const kClassicThemeSecondary = isNightly
    ? kClassicFirstColor
    : kClassicSecondColor;
const kClassicTheme = FlexSchemeColor(
  primary: kClassicThemePrimary,
  secondary: kClassicThemeSecondary,
);
const kClassicThemeData = FlexSchemeData(
  name: '',
  description: '',
  light: kClassicTheme,
  dark: kClassicTheme,
);

const EdgeInsets settingsCardMargin = .all(8);
const EdgeInsets settingsCardPadding = .all(16);
const EdgeInsets settingsCardTitlePadding = .only(left: 12, top: 8, right: 12);

const double kHomeSpacingXs = 8;
const double kHomeSpacingSm = 12;
const double kHomeSpacingMd = 16;
const double kHomeSpacingLg = 24;
const double kHomeMaxWidth = 1400;
const EdgeInsets kHomeHorizontalMargin = EdgeInsets.symmetric(
  horizontal: kHomeSpacingMd,
);
const EdgeInsets kHomeHeaderPadding = EdgeInsets.symmetric(
  horizontal: kHomeSpacingMd,
  vertical: kHomeSpacingSm,
);
const EdgeInsets kHomeEmptyStatePadding = EdgeInsets.symmetric(
  horizontal: kHomeSpacingLg,
  vertical: kHomeSpacingLg,
);
const BorderRadius kHomeCardRadius = BorderRadius.all(Radius.circular(16));

TextStyle? homeTitleStyle(BuildContext context) =>
    Theme.of(context).textTheme.headlineSmall;

TextStyle? homeSectionHeadingStyle(BuildContext context) =>
    Theme.of(context).textTheme.titleLarge;

TextStyle? homeSubtitleStyle(BuildContext context) =>
    Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);

ThemeData getThemeData(
  String name,
  bool dark, [
  VisualDensity? density,
  ColorScheme? overridden,
  bool highContrast = false,
  AppFont appFont = AppFont.comfortaa,
]) {
  final color = getFlexThemeColor(name, dark);
  final override = overridden != null && name.isEmpty;
  final fontFamily = appFont.family;
  final fontFamilyFallback = [
    'Noto Sans Arabic',
    if (appFont != AppFont.roboto) AppFont.roboto.family,
  ];
  ThemeData theme;
  if (dark) {
    theme = FlexThemeData.dark(
      colors: override ? null : color,
      colorScheme: override ? overridden : null,
      useMaterial3: true,
      appBarElevation: 2,
      fontFamily: fontFamily,
      visualDensity: density,
      darkIsTrueBlack: highContrast,
      fontFamilyFallback: fontFamilyFallback,
    );
  } else {
    theme = FlexThemeData.light(
      colors: override ? null : color,
      colorScheme: override ? overridden : null,
      useMaterial3: true,
      appBarElevation: 0.5,
      fontFamily: fontFamily,
      visualDensity: density,
      lightIsWhite: highContrast,
      fontFamilyFallback: fontFamilyFallback,
    );
  }
  return theme.copyWith(
    tabBarTheme: const TabBarThemeData(tabAlignment: TabAlignment.center),
    dropdownMenuTheme: DropdownMenuThemeData(
      inputDecorationTheme: defaultDropdownInputDecorationTheme(),
    ),
    // Let mouse drags grab the thumb at the edge of a desktop viewport.
    scrollbarTheme: switch (theme.platform) {
      TargetPlatform.linux || TargetPlatform.macOS || TargetPlatform.windows =>
        theme.scrollbarTheme.copyWith(crossAxisMargin: 0),
      _ => null,
    },
    sliderTheme: theme.sliderTheme.copyWith(year2023: false),
    progressIndicatorTheme: theme.progressIndicatorTheme.copyWith(
      year2023: false,
    ),
  );
}

InputDecorationTheme defaultDropdownInputDecorationTheme() {
  return const InputDecorationTheme(filled: true);
}

FlexSchemeColor getFlexThemeColor(String name, bool dark) {
  final color = FlexColor.schemesList.firstWhere(
    (scheme) => scheme.name == name,
    orElse: () => kClassicThemeData,
  );
  if (dark) return color.dark;
  return color.light;
}

List<String> getThemes() {
  return ['Classic', ...FlexColor.schemesList.map((e) => e.name)];
}
