import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// The `textTheme` body role an [AppSelectableText] uses for running content.
///
/// These mirror the three body roles in [AppTypography.textTheme]. Naming the
/// role (instead of letting callers pass a raw `TextStyle(fontSize: …)`) keeps
/// long-form content on the app's single text scale, so it honours the OS
/// text-scaling setting.
enum AppSelectableTextRole {
  /// Large body copy (`textTheme.bodyLarge`).
  bodyLarge,

  /// Default body copy (`textTheme.bodyMedium`).
  bodyMedium,

  /// Compact/dense body copy (`textTheme.bodySmall`).
  bodySmall,
}

/// A themed, selectable run of user-generated long-form text.
///
/// Diary entry bodies, the dashboard's "Latest Diary" excerpt and the
/// agent-context body were repeatedly rendered as a plain, non-selectable
/// `Text` with a raw `TextStyle(fontSize: 13/14)` literal:
///
///  * the content could not be selected or copied, even though the project
///    already treats long-form diary/context text as intentionally selectable
///    (findings #427 dashboard excerpt, #472 diary_tab body, #479 the Settings
///    `_viewDiary` dialog);
///  * the pinned pixel size ignored the theme and the OS text-scaling setting
///    and the colour was re-derived per screen (#80's hardcoded `fontSize: 13,
///    height: 1.5`, #322/#479's `fontSize: 13`);
///  * screens had no single place to fix the whole class of bug, so it kept
///    recurring in every new detail view.
///
/// [AppSelectableText] fixes all of these in one place:
///
///  * it is a [SelectableText], so users can select and copy the content with
///    the platform's standard selection handles and context menu;
///  * typography always comes from a `textTheme` body token chosen by [role]
///    (never a raw `fontSize`), so it scales with the OS text-size setting;
///  * the default colour comes from the ambient [ColorScheme]'s `onSurface`,
///    so it reads correctly in light and dark themes;
///  * an optional [semanticLabel] overrides the spoken text via
///    [SelectableText.semanticsLabel] without adding a second semantics node,
///    and [maxLines] lets a dense excerpt ellipsise instead of overflowing.
///
/// This is a non-interactive display widget, so it carries no tap target.
class AppSelectableText extends StatelessWidget {
  const AppSelectableText(
    this.text, {
    super.key,
    this.role = AppSelectableTextRole.bodyMedium,
    this.color,
    this.maxLines,
    this.textAlign,
    this.semanticLabel,
    this.showCursor = false,
    this.autofocus = false,
  }) : assert(maxLines == null || maxLines > 0, 'maxLines must be positive');

  /// The content to display and allow the user to select/copy.
  final String text;

  /// Which body `textTheme` role to use. Defaults to
  /// [AppSelectableTextRole.bodyMedium].
  final AppSelectableTextRole role;

  /// Overrides the resolved text colour. Defaults to [ColorScheme.onSurface]
  /// of the ambient theme.
  final Color? color;

  /// Optional maximum number of lines before the text is clipped. Leave null
  /// for full, wrapping content such as a diary entry body.
  final int? maxLines;

  /// Optional text alignment for the content.
  final TextAlign? textAlign;

  /// Optional spoken label that overrides the raw content for assistive tech.
  /// Prefer leaving this null so screen readers read the actual text.
  final String? semanticLabel;

  /// Whether to show the selection cursor when the text is not focused.
  final bool showCursor;

  /// Whether the text should request keyboard focus on the first frame.
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final TextStyle? baseStyle = switch (role) {
      AppSelectableTextRole.bodyLarge => theme.textTheme.bodyLarge,
      AppSelectableTextRole.bodyMedium => theme.textTheme.bodyMedium,
      AppSelectableTextRole.bodySmall => theme.textTheme.bodySmall,
    };

    return SelectableText(
      text,
      style: (baseStyle ?? const TextStyle()).copyWith(
        color: color ?? theme.colorScheme.onSurface,
      ),
      maxLines: maxLines,
      textAlign: textAlign,
      semanticsLabel: semanticLabel,
      showCursor: showCursor,
      autofocus: autofocus,
    );
  }
}
