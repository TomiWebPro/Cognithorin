import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';

/// A themed secret input with an accessible show/hide toggle.
///
/// Secret fields in this app are hand-rolled as a bare
/// `TextField(obscureText: true)` / `TextFormField(obscureText: true)` with no
/// way to reveal what was typed — the API-key field in `provider_form_screen`
/// and the password field in `connect_screen` (pass-2 finding). A long,
/// obscured key is easy to mistype with no way to verify it, and the bare field
/// ignores the ambient text theme and OS text scaling.
///
/// [PasswordField] fixes this in one place:
///
///  * a trailing visibility `IconButton` toggles obscuring. Its [Tooltip]
///    message changes with state ('Show password' / 'Hide password') and is
///    announced by assistive technology as the button's label, so the control
///    is discoverable and meaningful to screen readers; it keeps a full
///    [AppSpacing.tapTarget] so it is easy to hit on touch;
///  * the icon is decorative — Material's button semantics provide the label,
///    so screen readers announce one clear control rather than a stray graphic;
///  * colours, typography and spacing come from the ambient [Theme],
///    [ColorScheme] and [AppSpacing], so the field reads correctly in both
///    light and dark schemes and honours the OS text-scaling setting;
///  * autocorrect and suggestions are disabled and [textCapitalization]
///    defaults to [TextCapitalization.none], which is appropriate for secrets:
///    it avoids leaking them to the keyboard's learned dictionary and stops the
///    keyboard's default sentence capitalisation from silently rewriting the
///    first character of a password, API key or passkey (e.g. `hunter2` becoming
///    `Hunter2`, which then fails authentication with no hint that the input was
///    altered — #486). Override [textCapitalization] only for a secret whose
///    format genuinely requires it.
///
/// Use [secretLabel] to tailor the announcement (e.g. `'API key'` or
/// `'passkey'`) so the toggle says 'Show API key' / 'Hide API key'.
class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    this.controller,
    this.labelText = 'Password',
    this.hintText,
    this.validator,
    this.onChanged,
    this.onFieldSubmitted,
    this.onSaved,
    this.textInputAction,
    this.textCapitalization = TextCapitalization.none,
    this.autofillHints,
    this.enabled = true,
    this.readOnly = false,
    this.prefixIcon,
    this.secretLabel = 'password',
    this.obscuringCharacter = '\u2022',
  });

  /// Controls the text being edited. When omitted the field manages its own
  /// controller internally (a [TextFormField] may be used without one).
  final TextEditingController? controller;

  /// The floating/decorative label, e.g. 'Password' or 'API key'.
  final String labelText;

  final String? hintText;

  /// Form validation callback, mirroring `TextFormField.validator`.
  final String? Function(String?)? validator;

  final ValueChanged<String>? onChanged;

  final ValueChanged<String>? onFieldSubmitted;

  final FormFieldSetter<String>? onSaved;

  final TextInputAction? textInputAction;

  /// How the keyboard capitalises typed text. Defaults to
  /// [TextCapitalization.none] so a secret is never silently rewritten by the
  /// keyboard's sentence-case default (see the class doc and #486).
  final TextCapitalization textCapitalization;

  /// Typically `[AutofillHints.password]` for a password manager integration.
  final Iterable<String>? autofillHints;

  final bool enabled;

  final bool readOnly;

  /// Optional leading icon. It is excluded from the semantics tree because the
  /// [labelText] already names the field for screen readers.
  final IconData? prefixIcon;

  /// The noun used in the reveal toggle's label, e.g. `'password'`,
  /// `'API key'` or `'passkey'`.
  final String secretLabel;

  /// The character drawn in place of each obscured glyph.
  final String obscuringCharacter;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _obscured = true;

  void _toggleObscuring() => setState(() => _obscured = !_obscured);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    // The tooltip doubles as the button's semantics label on Material's
    // IconButton, and is the only label this control needs — so the icon itself
    // is excluded from the semantics tree to avoid a duplicate read-out.
    final toggleLabel = _obscured
        ? tr('Show {0}', [tr(widget.secretLabel)])
        : tr('Hide {0}', [tr(widget.secretLabel)]);

    return TextFormField(
      controller: widget.controller,
      obscureText: _obscured,
      obscuringCharacter: widget.obscuringCharacter,
      autocorrect: false,
      enableSuggestions: false,
      textCapitalization: widget.textCapitalization,
      validator: widget.validator,
      onChanged: widget.onChanged,
      onFieldSubmitted: widget.onFieldSubmitted,
      onSaved: widget.onSaved,
      textInputAction: widget.textInputAction,
      autofillHints: widget.autofillHints,
      enabled: widget.enabled,
      readOnly: widget.readOnly,
      style: theme.textTheme.bodyLarge,
      decoration: InputDecoration(
        labelText: tr(widget.labelText),
        hintText: widget.hintText,
        prefixIcon: widget.prefixIcon == null
            ? null
            : ExcludeSemantics(child: Icon(widget.prefixIcon)),
        suffixIcon: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: AppSpacing.tapTarget,
            minHeight: AppSpacing.tapTarget,
          ),
          child: IconButton(
            tooltip: toggleLabel,
            color: colors.onSurfaceVariant,
            icon: ExcludeSemantics(
              child: Icon(
                _obscured ? Icons.visibility_outlined : Icons.visibility_off_outlined,
              ),
            ),
            onPressed: _toggleObscuring,
          ),
        ),
        border: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppSpacing.radiusSm)),
        ),
      ),
    );
  }
}
