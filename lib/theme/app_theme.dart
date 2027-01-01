import 'package:flutter/material.dart';

import 'app_spacing.dart';
import 'app_typography.dart';

export 'app_display_label.dart';
export 'app_error_message.dart';
export 'app_motion.dart';
export 'app_number_format.dart';
export 'app_spacing.dart';
export 'app_time_format.dart';
export 'app_typography.dart';

const Color _seedColor = Colors.deepPurple;

/// App-wide minimum size for labelled buttons.
///
/// Material 3 buttons default to `Size(64, 40)`, which is shorter than the
/// 48dp minimum touch target required by Material 3 and WCAG 2.5.8. Screens
/// were repeatedly asked to bolt `minimumSize: const Size(64, 48)` onto each
/// individual button; setting it once on the button themes fixes every button
/// that does not override it (and every future one) with no per-screen churn.
/// A widget that supplies its own `style:` still wins, so bespoke buttons are
/// unaffected — this is only the shared default.
const ButtonStyle _kButtonTapTarget = ButtonStyle(
  minimumSize: WidgetStatePropertyAll<Size?>(AppTheme.buttonMinimumSize),
);

/// Square 48dp minimum for icon-only buttons, which M3 defaults to 40dp.
const ButtonStyle _kIconButtonTapTarget = ButtonStyle(
  minimumSize: WidgetStatePropertyAll<Size?>(AppTheme.iconButtonMinimumSize),
);

/// The app's design system, defined once and shared by both themes.
///
/// Previously the light and dark `ThemeData` were duplicated inline in
/// `main.dart`; any change had to be made twice and there were no tokens for
/// spacing or status colours. Build UI from these tokens instead of hardcoded
/// colours, font sizes and paddings so light/dark correctness and accessibility
/// (contrast, text scaling, tap targets) become properties of the theme rather
/// than of every individual screen.
abstract final class AppTheme {
  /// Minimum size for a labelled button: Material 3's 64dp minimum width with
  /// this app's 48dp [AppSpacing.tapTarget] height.
  ///
  /// The button themes above apply this app-wide. A widget that supplies its
  /// own `style:` overrides the theme default and must re-state the minimum, so
  /// every such site references this one token instead of repeating the raw
  /// `Size(64, 48)` — a future tap-target tune is made once and reaches both the
  /// themes and every bespoke button.
  static const Size buttonMinimumSize = Size(64, AppSpacing.tapTarget);

  /// Square 48dp minimum for an icon-only button, which M3 defaults to 40dp.
  ///
  /// The counterpart of [buttonMinimumSize] for icon-only controls; shared by
  /// the theme's `iconButtonTheme` and every bespoke icon button that overrides
  /// it locally.
  static const Size iconButtonMinimumSize = Size.square(AppSpacing.tapTarget);

  /// Light theme — the former inline light theme, now sourced from tokens.
  static ThemeData get light => _build(Brightness.light);

  /// Dark theme — the former inline dark theme, now sourced from tokens.
  static ThemeData get dark => _build(Brightness.dark);

  /// Opacity of disabled *content* (label/icon glyphs) against its surface —
  /// the Material 3 "disabled content" emphasis (`onSurface` @ 38%).
  ///
  /// This was the one repeated visual constant in the design system with no
  /// token: the theme's disabled switch thumb / checkbox check and every shared
  /// control with a disabled state (`AppIconButton`, `InlineActionButton`,
  /// `AppChip`, `AppFilterChip`, `LoadingButton`, `AppSlider`) each hand-rolled
  /// `withValues(alpha: 0.38)`. Naming it here means a future contrast tune
  /// (e.g. raising disabled legibility) is made once and reaches every disabled
  /// control, instead of silently drifting between them. Visually identical to
  /// the literal it replaces.
  static const double disabledContentAlpha = 0.38;

  /// Opacity of a disabled control's *label text* against its surface.
  ///
  /// Distinct from [disabledContentAlpha]: that token is the Material 3
  /// "disabled content" emphasis for glyphs (a switch/checkbox mark, a chip or
  /// button icon) at 38%, while a disabled control's *text label* is kept a
  /// little more legible at 60% so the user can still read what the
  /// (temporarily unavailable) control does. The two are deliberately not the
  /// same value — pass 100 kept them separate when it authored
  /// [disabledContentAlpha] — but the 60% label emphasis was itself hand-rolled
  /// in three shared widgets (`SettingsSwitch`, `SettingsCheckbox` and the
  /// disabled title of `AppSlider`), so a future legibility tune would have had
  /// to be made in three places and could silently drift. Naming it here gives
  /// the disabled-label emphasis the same single source of truth every other
  /// visual primitive in this system has. Visually identical to the literal it
  /// replaces; this is a *new* token, not a change to [disabledContentAlpha].
  static const double disabledLabelAlpha = 0.6;

  static ThemeData _build(Brightness brightness) => fromScheme(
        ColorScheme.fromSeed(seedColor: _seedColor, brightness: brightness),
      );

  /// Builds the app's component themes from any [colorScheme].
  ///
  /// The default look uses the seeded scheme; the experimental 1999 look passes
  /// its own scheme and type so both share every state and tap-target rule.
  static ThemeData fromScheme(
    ColorScheme colorScheme, {
    TextTheme textTheme = AppTypography.textTheme,
  }) {
    return ThemeData(
      colorScheme: colorScheme,
      useMaterial3: true,
      cardTheme: CardThemeData(
        elevation: 0,
        // With elevation removed, a card needs another cue to read as a
        // distinct surface. The old hardcoded near-transparent brand border
        // (deepPurple 0.08 light / 0.15 dark) was indistinguishable from the
        // page background — worst in dark mode — so cards visually melted
        // together and grouping was lost for low-vision users. Derive a real,
        // contrast-safe outline from the ambient scheme instead, and give the
        // elevation-free card a slightly raised fill so it still separates
        // from the page in both light and dark schemes.
        color: colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
      ),
      // Dialogs are the app's most common modal surface: confirmations,
      // results, async form dialogs and ~20 hand-rolled variants across the
      // settings/onboarding screens. Left at the Material default they use a
      // 28dp corner radius and an elevated surface that does not match this
      // app's elevation-free, outlined cards, and a bare `Text` title/body
      // falls back to the raw Material type scale instead of the app's tokens.
      // Anchoring them here gives every dialog the same card-like surface
      // (surfaceContainerHigh + outlineVariant), a token-backed radius and
      // textTheme typography in both schemes; a dialog that supplies its own
      // shape/colour/text style still wins, so this is only the shared default.
      dialogTheme: DialogThemeData(
        backgroundColor: colorScheme.surfaceContainerHigh,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
        titleTextStyle: textTheme.titleLarge?.copyWith(
          color: colorScheme.onSurface,
        ),
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
      ),
      appBarTheme: const AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 1,
      ),
      // Tap-target accessibility is a property of the theme, not of each
      // screen: every button variant gets a 48dp minimum from these tokens.
      textButtonTheme: TextButtonThemeData(style: _kButtonTapTarget),
      filledButtonTheme: FilledButtonThemeData(style: _kButtonTapTarget),
      outlinedButtonTheme: OutlinedButtonThemeData(style: _kButtonTapTarget),
      elevatedButtonTheme: ElevatedButtonThemeData(style: _kButtonTapTarget),
      iconButtonTheme: IconButtonThemeData(style: _kIconButtonTapTarget),
      // Selection controls (Switch/Checkbox) were the last common interactive
      // family with no themed default. Bare toggles in the settings tabs fall
      // back to the framework's accent palette, whose on/off and enabled/
      // disabled states are not anchored to this app's guaranteed-contrast
      // container/foreground pairs and can read inconsistently in dark mode.
      // Resolve every state from the ambient ColorScheme so an on thumb/check
      // contrasts with its track/fill, an off control stays visible, and a
      // disabled one is unmistakably muted in both schemes. A widget that sets
      // its own colours (the shared SettingsSwitch/SettingsCheckbox, or a
      // bespoke screen) still wins — this is only the shared default.
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.disabled)) {
            return colorScheme.onSurface.withValues(alpha: disabledContentAlpha);
          }
          return states.contains(WidgetState.selected)
              ? colorScheme.onPrimary
              : colorScheme.outline;
        }),
        trackColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.disabled)) {
            return colorScheme.onSurface.withValues(alpha: 0.12);
          }
          return states.contains(WidgetState.selected)
              ? colorScheme.primary
              : colorScheme.surfaceContainerHighest;
        }),
        // A selected track's outline matches its fill so no stray ring appears;
        // an unselected one takes a visible scheme outline in both schemes. A
        // disabled control mirrors the disabled branch of thumbColor/trackColor
        // below: its outline is muted to the same 12% track fill, so a disabled
        // *selected* switch no longer keeps a full-strength `primary` ring around
        // a near-invisible track (only WidgetState.selected was checked before,
        // and it resolved identically in the enabled case — a vivid ring that
        // read as "active" and contradicted "unmistakably muted" above). Enabled
        // switches resolve byte-for-byte as before.
        trackOutlineColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.disabled)) {
            return colorScheme.onSurface.withValues(alpha: 0.12);
          }
          return states.contains(WidgetState.selected)
              ? colorScheme.primary
              : colorScheme.outline;
        }),
        overlayColor:
            WidgetStatePropertyAll(colorScheme.primary.withValues(alpha: 0.12)),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.disabled)) {
            return colorScheme.onSurface.withValues(alpha: 0.12);
          }
          return states.contains(WidgetState.selected) ? colorScheme.primary : null;
        }),
        checkColor: WidgetStateProperty.resolveWith<Color?>((states) =>
            states.contains(WidgetState.disabled)
                ? colorScheme.onSurface.withValues(alpha: disabledContentAlpha)
                : colorScheme.onPrimary),
        // A visible scheme-derived outline keeps an unchecked box legible on
        // any surface in both schemes (the disabled fill above mutes the box).
        side: BorderSide(color: colorScheme.outline),
        overlayColor:
            WidgetStatePropertyAll(colorScheme.primary.withValues(alpha: 0.12)),
      ),
      textTheme: textTheme,
      // Progress indicators inherit themed colours instead of falling back to
      // the default accent, and get a visible track in both themes.
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colorScheme.primary,
        linearTrackColor: colorScheme.surfaceContainerHighest,
        circularTrackColor: colorScheme.surfaceContainerHighest,
      ),
      // A sensible themed fallback for screens that do not set an explicit
      // SnackBar colour. Screens with bespoke feedback can still override it.
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colorScheme.inverseSurface,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: colorScheme.onInverseSurface,
        ),
        closeIconColor: colorScheme.onInverseSurface,
      ),
      // Separators are the app's most-repeated visual: lists, cards and dialogs
      // hand-roll `Divider(height: 8/16/20/24)` with a bare line colour, so the
      // spacing rhythm drifts between features and a colour chosen for light
      // mode can vanish on a dark surface. Anchoring them here gives every
      // divider a token-based default space and a contrast-safe line derived
      // from the ambient scheme; a screen that sets its own `height`/`color`
      // still wins, so this is only the shared default.
      dividerTheme: DividerThemeData(
        color: colorScheme.outlineVariant,
        thickness: 1,
        space: AppSpacing.md,
      ),
      // The Settings shell's TabBar and the app's filter/action chips were the
      // last common controls whose text fell back to the raw Material default,
      // ignoring the app's label tokens. Tab text takes its weight/tracking
      // from AppTypography (never a raw fontSize) so it scales with the OS
      // text-size setting, while selected/unselected states and decorative
      // lines take contrasting colours from the scheme for both themes. Chips
      // already inherit the same `labelLarge` token via `textTheme` above, so
      // only their selected checkmark needs an explicit on-container colour.
      tabBarTheme: TabBarThemeData(
        labelStyle: textTheme.labelLarge,
        unselectedLabelStyle: textTheme.labelLarge,
        labelColor: colorScheme.primary,
        unselectedLabelColor: colorScheme.onSurfaceVariant,
        indicatorColor: colorScheme.primary,
        dividerColor: colorScheme.outlineVariant,
      ),
      chipTheme: ChipThemeData(
        checkmarkColor: colorScheme.onSecondaryContainer,
      ),
      // Tooltips are the accessible name for the app's many icon-only actions
      // (a core part of the sub-48dp-icon findings): the label must stay
      // legible in dark mode. An inverse-surface bubble with onInverseSurface
      // text guarantees contrast in both themes, and AppSpacing tokens keep
      // its inset and corner radius consistent with the rest of the system.
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: colorScheme.inverseSurface,
          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        textStyle: textTheme.bodySmall?.copyWith(
          color: colorScheme.onInverseSurface,
        ),
      ),
      // Text fields are the other big hand-rolled pattern (35+ bare
      // `TextField`s with a copied `InputDecoration`). Just as pass 33 made
      // 48dp tap targets a theme-level default for buttons, this makes
      // token-based typography, AppSpacing geometry and ColorScheme-derived,
      // contrast-safe helper/error/border colours the default for every field
      // that does not override a decoration property. A field that supplies
      // its own `labelStyle`/`border`/`contentPadding` (e.g. AppTextField)
      // still wins, so bespoke and shared fields are unaffected.
      inputDecorationTheme: InputDecorationTheme(
        labelStyle: textTheme.bodyMedium?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
        floatingLabelStyle: textTheme.bodyMedium?.copyWith(
          color: colorScheme.primary,
        ),
        hintStyle: textTheme.bodyMedium?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
        helperStyle: textTheme.labelSmall?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
        errorStyle: textTheme.labelSmall?.copyWith(
          color: colorScheme.error,
        ),
        counterStyle: textTheme.labelSmall?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
        // Roomy inset that supports a >= 48dp target without pinning raw pixel
        // values on individual screens.
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        // State colours come from the ambient ColorScheme so outlines stay
        // legible in both light and dark schemes and the focused/disabled
        // states are distinguishable (meaning is carried by the label/helper
        // text, never by colour alone). A screen that sets a bare
        // `border: OutlineInputBorder()` still inherits these state borders.
        enabledBorder: _fieldOutline(colorScheme.outline),
        focusedBorder: _fieldOutline(colorScheme.primary, width: 2),
        errorBorder: _fieldOutline(colorScheme.error),
        focusedErrorBorder: _fieldOutline(colorScheme.error, width: 2),
        disabledBorder: _fieldOutline(
          colorScheme.onSurface.withValues(alpha: 0.12),
        ),
      ),
      // Text selection was the last common interactive affordance with no
      // themed default: buttons, icon buttons, toggles, text fields, cards,
      // dialogs, dividers, tabs, chips, tooltips, progress indicators and
      // SnackBars all had one, but the cursor, selection highlight and drag
      // handles of the app's 35+ text fields and its selectable text
      // (`AppSelectableText`, copyable key/token fields) fell back to the
      // framework's raw accent palette. That ignores this app's scheme and can
      // make the highlight vanish against a tinted card/dialog surface in dark
      // mode. Anchor all three to the ambient [ColorScheme]: the cursor and
      // handles use `primary` (a high-emphasis, guaranteed scheme role), and
      // the highlight is `primary` at a translucent alpha so the selected text
      // keeps its own `onSurface` colour and stays legible on any surface in
      // either scheme. A widget that sets its own selection colours still wins
      // — this is only the shared default.
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: colorScheme.primary,
        selectionColor: colorScheme.primary.withValues(alpha: 0.4),
        selectionHandleColor: colorScheme.primary,
      ),
    );
  }

  /// The app's shared outlined-text-field border: an [AppSpacing] radius plus a
  /// caller-supplied, theme-derived colour for the given interaction state.
  static OutlineInputBorder _fieldOutline(Color color, {double width = 1}) =>
      OutlineInputBorder(
        borderRadius: const BorderRadius.all(
          Radius.circular(AppSpacing.radiusSm),
        ),
        borderSide: BorderSide(color: color, width: width),
      );
}

/// Semantic status colours derived from the ambient [ColorScheme].
///
/// The app repeatedly uses bare `Colors.green/red/orange/grey` for status,
/// which ignores dark mode and often fails contrast. These roles map each
/// meaning onto a matching Material 3 container/foreground pair so every state
/// adapts to the active theme and keeps guaranteed contrast. Import via
/// `package:cognithor_frontend/theme/app_theme.dart` and use as
/// `Theme.of(context).colorScheme.success` (etc.).
extension AppStatusColors on ColorScheme {
  /// Positive state: connected, saved, passkey loaded, test succeeded.
  Color get success => tertiary;
  Color get onSuccess => onTertiary;
  Color get successContainer => tertiaryContainer;
  Color get onSuccessContainer => onTertiaryContainer;

  /// Attention / warning state (replaces the legacy amber banners).
  Color get warning => primary;
  Color get onWarning => onPrimary;
  Color get warningContainer => primaryContainer;
  Color get onWarningContainer => onPrimaryContainer;

  /// Negative / destructive state: disconnected, save failed, delete.
  Color get danger => error;
  Color get onDanger => onError;
  Color get dangerContainer => errorContainer;
  Color get onDangerContainer => onErrorContainer;

  /// Neutral informational state (replaces legacy `Colors.grey` metadata).
  Color get info => secondary;
  Color get onInfo => onSecondary;
  Color get infoContainer => secondaryContainer;
  Color get onInfoContainer => onSecondaryContainer;

  /// Low-emphasis metadata text that must stay legible on any surface.
  Color get muted => onSurfaceVariant;
}
