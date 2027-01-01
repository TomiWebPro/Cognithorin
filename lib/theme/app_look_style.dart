import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'app_look.dart';
import 'app_theme.dart';
import 'theme_apple.dart';
import 'theme_premium.dart';

/// What each [AppLook] is called and which themes it uses.
extension AppLookStyle on AppLook {
  String get label => switch (this) {
    AppLook.standard => tr('Default'),
    AppLook.appleDefault => tr('Apple Default'),
    AppLook.defaultPremium => tr('Default Premium'),
  };

  String get description => switch (this) {
    AppLook.standard => tr('The app as it comes.'),
    AppLook.appleDefault => tr('Plain groups, blue controls, the system font.'),
    AppLook.defaultPremium => tr('The usual purple with lit edges and depth.'),
  };

  ThemeData get light => switch (this) {
    AppLook.standard => AppTheme.light,
    AppLook.appleDefault => ThemeApple.light,
    AppLook.defaultPremium => ThemePremium.light,
  };

  ThemeData get dark => switch (this) {
    AppLook.standard => AppTheme.dark,
    AppLook.appleDefault => ThemeApple.dark,
    AppLook.defaultPremium => ThemePremium.dark,
  };
}
