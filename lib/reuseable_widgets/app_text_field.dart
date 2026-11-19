import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show TextInputFormatter;

import '../theme/theme.dart';

/// A themed, accessible text/number input for forms and dialogs.
///
/// Nearly every screen hand-rolls its text inputs as a raw `TextField` or
/// `TextFormField` with the same ad-hoc decoration lifted from a dozen files:
///
/// ```dart
/// TextField(
///   decoration: const InputDecoration(
///     labelText: 'Username',
///     border: OutlineInputBorder(),
///     isDense: true,
///     contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
///   ),
///   style: const TextStyle(fontSize: 14),
/// )
/// ```
///
/// Across the audits that pattern has recurred with the same defects:
///
///  * the input text pins `fontSize: 14/13`, so it ignores the app's
///    [AppTypography.textTheme] and the OS text-scaling accessibility setting;
///  * `isDense: true` plus a tight `contentPadding` produces a sub-48dp touch
///    target, failing Material 3 / WCAG 2.5.8;
///  * the outline border, label and helper/error colours are re-derived by hand
///    in every field, so they drift between screens and some fail contrast in
///    dark mode;
///  * `keyboardType` is set but `textInputAction` / `onFieldSubmitted` are not,
///    so the keyboard's action/done key never commits the value (e.g. the
///    provider form, the connect screen and the Settings dialogs);
///  * `textCapitalization`, `autocorrect` and `enableSuggestions` are left at
///    their Flutter defaults, so the on-screen keyboard silently rewrites
///    technical identifiers and secrets — sentence-casing and autocorrecting
///    `https://…` into `Https://…`, a header `x-api-key` into `X-api-key`, or a
///    password `hunter2` into `Hunter2` — with no hint that the value changed
///    (the recurring keyboard-rewriting finding class, e.g. #483/#486/#491).
///
/// [AppTextField] fixes all of these in one place:
///
///  * the input text inherits the themed `bodyLarge` style (so it scales),
///    instead of pinning a raw `fontSize: 14`;
///  * a [ConstrainedBox] guarantees a >= [AppSpacing.tapTarget] touch target,
///    and the decoration uses [AppSpacing] padding and [AppSpacing.radiusSm];
///  * every colour comes from the ambient [Theme]/[ColorScheme], so the field
///    reads correctly in both light and dark schemes;
///  * [textInputAction] and [onFieldSubmitted] are first-class so the keyboard
///    action can commit the value;
///  * [textCapitalization], [autocorrect] and [enableSuggestions] all default to
///    "do not rewrite" (`none` / `false` / `false`), so a value reaches the
///    caller byte-for-byte — this is what makes adopting this widget a complete
///    fix for the keyboard-rewriting findings rather than a partial one. Each is
///    still overridable for a field whose content genuinely needs autocorrect
///    (e.g. a free-text note);
///  * the visible [label] doubles as the field's accessible name, and helper /
///    error text stay connected to the field for screen readers — the built-in
///    [TextFormField] semantics are deliberately preserved rather than
///    replaced with a duplicate outer label.
///
/// Use [PasswordField] instead when a secret needs a show/hide reveal toggle,
/// and [CopyableValueField] for values that must be shown in a cross-platform
/// monospace face (editable M3 input styles set a default font family that a
/// `fontFamilyFallback` list cannot override).
///
/// Per-screen adoption remains with each owning dept.
class AppTextField extends StatelessWidget {
  const AppTextField({
    super.key,
    required this.label,
    this.controller,
    this.initialValue,
    this.hintText,
    this.helperText,
    this.errorText,
    this.keyboardType,
    this.textInputAction,
    this.onFieldSubmitted,
    this.onChanged,
    this.onSaved,
    this.validator,
    this.prefixIcon,
    this.suffixIcon,
    this.obscureText = false,
    this.maxLines = 1,
    this.minLines,
    this.maxLength,
    this.readOnly = false,
    this.enabled = true,
    this.autofocus = false,
    this.focusNode,
    this.autofillHints,
    this.textCapitalization = TextCapitalization.none,
    this.autocorrect = false,
    this.enableSuggestions = false,
    this.inputFormatters,
  }) : assert(label != '', 'label must not be empty');

  /// The visible label, which is also the field's accessible name, e.g.
  /// 'Username' or 'Base URL'.
  final String label;

  /// Controls the text being edited. When omitted the field manages its own
  /// controller (or uses [initialValue] in a [Form]).
  final TextEditingController? controller;

  /// Initial value used when no [controller] is supplied.
  final String? initialValue;

  final String? hintText;

  /// Secondary guidance shown beneath the field and announced as its help text.
  final String? helperText;

  /// Validation message shown beneath the field and announced as its error.
  final String? errorText;

  final TextInputType? keyboardType;

  /// The keyboard's action key. Set this together with [onFieldSubmitted] so
  /// the done/next key commits or advances the field.
  final TextInputAction? textInputAction;

  final ValueChanged<String>? onFieldSubmitted;

  final ValueChanged<String>? onChanged;

  final FormFieldSetter<String>? onSaved;

  final String? Function(String?)? validator;

  /// Optional decorative leading icon. Excluded from the semantics tree
  /// because [label] already names the field.
  final IconData? prefixIcon;

  /// Optional trailing widget (e.g. a unit label). Its own semantics are kept.
  final Widget? suffixIcon;

  final bool obscureText;

  final int maxLines;

  final int? minLines;

  final int? maxLength;

  final bool readOnly;

  final bool enabled;

  final bool autofocus;

  final FocusNode? focusNode;

  final Iterable<String>? autofillHints;

  final TextCapitalization textCapitalization;

  /// Whether the platform keyboard may autocorrect typed input. Defaults to
  /// false so technical identifiers and secrets are not silently rewritten;
  /// set true for a genuine free-text field.
  final bool autocorrect;

  /// Whether the platform keyboard may offer word substitutions. Defaults to
  /// false for the same reason as [autocorrect].
  final bool enableSuggestions;

  final List<TextInputFormatter>? inputFormatters;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    // Inherit the themed bodyLarge style so the input honours the text theme
    // and OS text scaling, unlike the hardcoded `fontSize: 14` it replaces.
    // Leaving `style` null would also inherit it, but passing it explicitly
    // keeps the widget's intent clear and self-documenting.
    final textStyle = theme.textTheme.bodyLarge;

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
      // the ConstrainedBox below guarantees the 48dp target even at small
      // text scales.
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
      suffixIcon: suffixIcon,
    );

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: AppSpacing.tapTarget),
      child: TextFormField(
        controller: controller,
        initialValue: controller == null ? initialValue : null,
        decoration: decoration,
        style: textStyle,
        keyboardType: keyboardType,
        textInputAction: textInputAction,
        onFieldSubmitted: onFieldSubmitted,
        onChanged: onChanged,
        onSaved: onSaved,
        validator: validator,
        obscureText: obscureText,
        maxLines: maxLines,
        minLines: minLines,
        maxLength: maxLength,
        readOnly: readOnly,
        enabled: enabled,
        autofocus: autofocus,
        focusNode: focusNode,
        autofillHints: autofillHints,
        textCapitalization: textCapitalization,
        autocorrect: autocorrect,
        enableSuggestions: enableSuggestions,
        inputFormatters: inputFormatters,
      ),
    );
  }
}
