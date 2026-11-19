import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// A themed, accessible single-selection (dropdown) form field.
///
/// Selects were the last common form control with no shared wrapper in this
/// dept: buttons, text fields, switches, checkboxes, sliders and chips all have
/// one, but the agent / auth-type pickers in the settings tabs hand-roll a bare
/// `DropdownButtonFormField` with the same defects recurring across files:
///
///  * `isExpanded` is left at its default `false`, so the closed field lays the
///    selected item out in an unconstrained `Row` and throws a `RenderFlex`
///    overflow (or clips) at narrow widths and large OS text-scaling — a long
///    `'<name> (<uuid>)'` label leaves the current agent unreadable (finding
///    #480, and the same class as #139/#207);
///  * the outline border, label and helper/error colours are re-derived by hand
///    in every file, so they drift between screens and can fail contrast in
///    dark mode;
///  * the item text pins a raw `fontSize: 13/14`, ignoring the app's
///    [AppTypography.textTheme] and the OS text-scaling setting;
///  * `isDense: true` with a tight padding gives a sub-[AppSpacing.tapTarget]
///    touch target;
///  * helpers/errors are detached from the field or never announced.
///
/// [AppSelectField] fixes all of these in one place:
///
///  * it forces [DropdownButtonFormField.isExpanded] so the selected value is
///    constrained to the field's width and clipped, instead of overflowing its
///    `Row` with a `RenderFlex` error at narrow widths / large text scales;
///  * a [ConstrainedBox] guarantees a >= [AppSpacing.tapTarget] target, and the
///    decoration uses [AppSpacing] padding and [AppSpacing.radiusSm];
///  * every colour comes from the ambient [Theme]/[ColorScheme] and typography
///    from a `textTheme` body token, so the field reads correctly in both light
///    and dark schemes and scales with the OS text-size setting;
///  * [helperText]/[errorText] stay connected to the field through its
///    [InputDecoration], and the built-in `DropdownButtonFormField` label/value
///    semantics are preserved rather than replaced with a duplicate outer node.
///
/// Put the human-readable label in each [DropdownMenuItem]'s `child` and the
/// internal id (e.g. `agentId`) in its `value`. Keeping the raw id out of the
/// visible `child` avoids leaking meaningless UUIDs to users (findings #326,
/// #354, #356, #442) while still giving the caller a stable selection value.
///
/// Per-screen adoption remains with each owning dept.
class AppSelectField<T> extends StatelessWidget {
  const AppSelectField({
    super.key,
    required this.label,
    required this.initialValue,
    required this.items,
    required this.onChanged,
    this.hintText,
    this.helperText,
    this.errorText,
    this.prefixIcon,
    this.icon,
    this.validator,
    this.onSaved,
    this.enabled = true,
    this.autofocus = false,
    this.focusNode,
  }) : assert(label != '', 'label must not be empty');

  /// The visible field label, which is also the field's accessible name, e.g.
  /// 'Agent' or 'Auth type'.
  final String label;

  /// The initial selection, or null when nothing is selected. As with a bare
  /// [DropdownButtonFormField], this seeds the field's state; the caller's
  /// `onChanged` keeps it in sync afterwards. Pass a `Key` tied to this value
  /// if a selection must be pushed in from outside after the field is mounted.
  final T? initialValue;

  /// The selectable options. Each item's `child` should be its friendly label
  /// and its `value` the stable id, as described in the class documentation.
  final List<DropdownMenuItem<T>> items;

  /// Called with the newly selected value. Pass null for a disabled field.
  final ValueChanged<T?>? onChanged;

  final String? hintText;

  /// Secondary guidance shown beneath the field and connected to its semantics.
  final String? helperText;

  /// Validation message shown beneath the field and announced as its error.
  final String? errorText;

  /// Optional decorative leading icon, excluded from the semantics tree
  /// because [label] already names the field.
  final IconData? prefixIcon;

  /// Optional trailing dropdown arrow override. The default icon is decorative.
  final IconData? icon;

  /// Form validator, called with the current value.
  final FormFieldValidator<T>? validator;

  final FormFieldSetter<T>? onSaved;

  /// When false, the field is disabled and [onChanged] is not called.
  final bool enabled;

  final bool autofocus;

  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final decoration = InputDecoration(
      labelText: label,
      hintText: hintText,
      helperText: helperText,
      errorText: errorText,
      helperStyle: theme.textTheme.bodySmall?.copyWith(
        color: colors.onSurfaceVariant,
      ),
      errorStyle: theme.textTheme.bodySmall?.copyWith(color: colors.error),
      // AppSpacing/token geometry instead of a hardcoded 12px vertical inset;
      // the ConstrainedBox below guarantees the 48dp target even at small text
      // scales. The field keeps the compact DropdownButtonFormField density
      // that the other app form fields use.
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      border: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppSpacing.radiusSm)),
      ),
      prefixIcon: prefixIcon == null
          ? null
          : ExcludeSemantics(child: Icon(prefixIcon)),
    );

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: AppSpacing.tapTarget),
      child: DropdownButtonFormField<T>(
        initialValue: initialValue,
        items: items,
        onChanged: enabled ? onChanged : null,
        decoration: decoration,
        // Force the selected item into an Expanded so a long value is clipped
        // to the field width instead of throwing a RenderFlex overflow at
        // narrow widths / large OS text-scaling (finding #480). This is the
        // whole reason to prefer this widget over a bare DropdownButtonFormField.
        isExpanded: true,
        style: theme.textTheme.bodyLarge,
        icon: icon == null ? null : ExcludeSemantics(child: Icon(icon)),
        validator: validator,
        onSaved: onSaved,
        autofocus: autofocus,
        focusNode: focusNode,
      ),
    );
  }
}
