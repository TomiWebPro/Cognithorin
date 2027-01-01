// Descriptor-driven settings renderer. It only reads a SettingsFormController;
// it contains no app identifiers, no HTTP calls and no business rules.

import 'dart:convert';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import 'settings_schema.dart';

/// A reusable form for capability installation settings.
///
/// The caller owns the [SettingsFormController] (build one from descriptor JSON
/// with [SettingsFormController.fromDescriptor]) so it can read the typed
/// [SettingsSnapshot] and dirty state before/after submission. The widget owns
/// only transient UI state (text controllers, reveal state, busy/error).
class DynamicSettingsForm extends StatefulWidget {
  final SettingsFormController controller;
  final Future<void> Function(SettingsSnapshot snapshot)? onSubmit;
  final String submitLabel;
  final bool showSubmitButton;

  const DynamicSettingsForm({
    super.key,
    required this.controller,
    this.onSubmit,
    this.submitLabel = 'Apply settings',
    this.showSubmitButton = true,
  });

  @override
  State<DynamicSettingsForm> createState() => _DynamicSettingsFormState();
}

/// A run of consecutive fields that share a descriptor `group`. A null group
/// holds the ungrouped fields, which render before any named section.
class _FieldSection {
  final String? group;
  final List<SettingsFieldSpec> fields;

  const _FieldSection(this.group, this.fields);
}

class _DynamicSettingsFormState extends State<DynamicSettingsForm> {
  final _formKey = GlobalKey<FormState>();
  final _textControllers = <String, TextEditingController>{};
  final _obscured = <String, bool>{};
  final _lastKnownValues = <String, Object?>{};
  bool _busy = false;
  String? _submitError;

  /// Whether a submit has run validation at least once. A FormField caches the
  /// error text its validator returned; `didChange` does not clear it and a
  /// rebuilt validator closure is ignored unless `forceErrorText` changed. The
  /// form therefore revalidates on edits only after the first submit: before
  /// that, stay passive so typing does not surface errors on untouched fields.
  bool _hasValidated = false;

  /// True while an edit is being forwarded from an input to the controller.
  /// The text box is the source of truth during a keystroke: re-encoding the
  /// just-typed value back into it would replace partial input (a half-typed
  /// JSON document becomes invalid and would be erased, a trailing comma on a
  /// list would disappear, and the caret would jump). Only changes that did
  /// not originate in this form are mirrored into the editors.
  bool _applyingUiEdit = false;

  SettingsFormController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.addListener(_onControllerChanged);
    for (final spec in _orderedFields) {
      if (_isTextual(spec)) {
        _textControllers[spec.key] = TextEditingController(
          text: SettingsValueCodec.encode(spec, _c.value(spec.key)),
        );
      }
      if (spec.isSecret) _obscured[spec.key] = true;
      _lastKnownValues[spec.key] = _c.value(spec.key);
    }
  }

  @override
  void dispose() {
    _c.removeListener(_onControllerChanged);
    for (final controller in _textControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    // Remember what changed in this notification before folding it into the
    // baseline, so a change to one field never rewrites another field the user
    // is still correcting (invalid text has no typed value to mirror).
    final changed = <String>{};
    for (final spec in _c.fields) {
      final value = _c.value(spec.key);
      if (!_sameValue(value, _lastKnownValues[spec.key])) {
        changed.add(spec.key);
      }
      _lastKnownValues[spec.key] = value;
    }
    if (!_applyingUiEdit) _syncTextControllers(changed);
    // A secret's editor is a staging area, never a store: the only text allowed
    // to remain in it is a draft the controller still holds. A successful save
    // consumes that draft and flips the badge to "Set", so leaving the typed
    // credential on screen would show a value the form no longer owns, with no
    // "Will be set on save" hint to explain it. Erasing the box or clicking
    // Clear likewise leaves no draft. A newer draft typed while the write was
    // in flight is still in the controller, so it survives — only consumed
    // drafts are discarded. Backend values are never prefilled into this editor.
    for (final spec in _c.fields) {
      if (!spec.isSecret) continue;
      final editor = _textControllers[spec.key];
      if (editor == null || editor.text.isEmpty) continue;
      if (_c.secretDraft(spec.key) == null && !_c.hasSecretClear(spec.key)) {
        editor.clear();
      }
    }
    setState(() {});
    // A corrected value removes the controller's local/server error, and
    // setValue/setSecretValue clear a stale backend rejection. The FormField
    // still holds the error text from the last validate(), so refresh it now
    // instead of leaving a message on a field this form already accepts.
    // All-or-nothing fields that are still invalid keep their own messages.
    if (_hasValidated) _formKey.currentState?.validate();
  }

  /// Forward a user edit to the controller without treating it as an external
  /// value change. See [_applyingUiEdit].
  void _runUiEdit(void Function() edit) {
    _applyingUiEdit = true;
    try {
      edit();
    } finally {
      _applyingUiEdit = false;
    }
  }

  /// Keep the visible text equal to the typed state the form submits. The
  /// controller is a public ChangeNotifier, so a caller may replace a value
  /// after the form was built (merge a resolved read, apply a policy update,
  /// resolve a conflict). Text controllers are seeded only in initState, so
  /// without this the user would see the old value while [SettingsSnapshot]
  /// carried the new one — a silent divergence between the form and its result.
  /// Secrets are skipped: their editor is always empty and only explicit user
  /// input is ever written back to the backend.
  void _syncTextControllers(Set<String> changedKeys) {
    for (final key in changedKeys) {
      final spec = _c.spec(key);
      if (spec == null || !_isTextual(spec)) continue;
      final controller = _textControllers[key];
      if (controller == null) continue;
      final encoded = SettingsValueCodec.encode(spec, _c.value(key));
      if (controller.text != encoded) controller.text = encoded;
    }
  }

  List<SettingsFieldSpec> get _orderedFields {
    final indexed = _c.fields.asMap().entries.toList();
    indexed.sort((a, b) {
      final ao = a.value.order ?? 1 << 30;
      final bo = b.value.order ?? 1 << 30;
      final cmp = ao.compareTo(bo);
      return cmp != 0 ? cmp : a.key.compareTo(b.key);
    });
    return indexed.map((e) => e.value).toList();
  }

  /// Descriptor `group` drives section headers; no client-side field list is
  /// involved. Order follows the already-sorted fields (first appearance of a
  /// group wins), ungrouped fields come first, and empty sections are omitted
  /// so a group whose fields are all hidden never leaves a stray header.
  List<_FieldSection> get _sections {
    final ungrouped = <SettingsFieldSpec>[];
    final grouped = <String, List<SettingsFieldSpec>>{};
    for (final spec in _orderedFields) {
      if (!_c.isVisible(spec.key)) continue;
      final group = spec.group;
      if (group == null || group.trim().isEmpty) {
        ungrouped.add(spec);
      } else {
        grouped.putIfAbsent(group, () => []).add(spec);
      }
    }
    final sections = <_FieldSection>[];
    if (ungrouped.isNotEmpty) sections.add(_FieldSection(null, ungrouped));
    for (final entry in grouped.entries) {
      sections.add(_FieldSection(entry.key, entry.value));
    }
    return sections;
  }

  /// Descriptor group keys are machine identifiers; turn them into a readable
  /// header without losing information when they are already human text.
  String _groupLabel(String group) {
    final words = group.replaceAll(RegExp(r'[_-]+'), ' ').trim();
    if (words.isEmpty) return group;
    return words[0].toUpperCase() + words.substring(1);
  }

  bool _isTextual(SettingsFieldSpec spec) {
    // An unsupported contribution (unknown type, or an enum with no choices)
    // has no editor and must never be seeded with a text controller — its value
    // is shown read-only and is never written back.
    if (spec.isUnsupported || spec.isSecret ||
        spec.type == SettingsFieldType.boolean) {
      return false;
    }
    if (spec.type == SettingsFieldType.enumType && spec.options.isNotEmpty) {
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_c.hasChanges)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                tr('Unsaved changes'),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.tertiary,
                ),
              ),
            ),
          for (final section in _sections) ...[
            if (section.group != null)
              Padding(
                key: ValueKey('dynamic-group-${section.group}'),
                padding: const EdgeInsets.only(top: 6, bottom: 2),
                child: Text(
                  _groupLabel(section.group!),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            for (final spec in section.fields) _buildField(context, spec),
          ],
          if (_c.preservedFieldNames.isNotEmpty)
            Padding(
              key: const ValueKey('dynamic-preserved-fields'),
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                tr('Preserved by backend (not editable): {0}. These fields are no longer in the descriptor but are kept on the server and are never written back by this form.', [_c.preservedFieldNames.join(', ')]),
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
            ),
          if (_submitError != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                tr('Failed to save: {0}', [_submitError]),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          if (widget.showSubmitButton && widget.onSubmit != null) ...[
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(tr(widget.submitLabel)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildField(BuildContext context, SettingsFieldSpec spec) {
    final required = _c.isEffectivelyRequired(spec.key);
    final label = '${spec.label}${required ? ' *' : ''}';
    final dirty = _c.isDirty(spec.key);
    final source = settingsSourceLabel(_c.source(spec.key));
    final needsAttention = _c.isValid(spec.key) == false;
    final locked = _c.isLocked(spec.key);
    final lockedReason =
        _c.resolvedField(spec.key)?.lockedReason ?? spec.lockedReason;

    return Padding(
      key: ValueKey('dynamic-field-${spec.key}'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              if (dirty)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: Icon(Icons.edit, size: 12),
                ),
              Text(
                applyTimingLabel(_c.applyTiming(spec.key)),
                style: TextStyle(
                  fontSize: 10,
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
            ],
          ),
          if (spec.description.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 4),
              child: Text(spec.description,
                  style: const TextStyle(fontSize: 11)),
            ),
          if (source.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                tr('Source: {0}', [source]),
                style: TextStyle(
                    fontSize: 11, color: Theme.of(context).colorScheme.outline),
              ),
            ),
          // A write-only secret never returns its value, so the backend's
          // timestamp plus is_set is the only honest answer to "set, and when?"
          // — including when another device set it (ACHIEVING_VISION.md §11,
          // CAPABILITY_PLUGIN_API.md §7.1). Echo it verbatim; never reformat or
          // invent a date, and never pull a secret value into this text.
          if (_c.lastChangedAt(spec.key) case final String changedAt)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                tr('Changed: {0}', [changedAt]),
                style: TextStyle(
                    fontSize: 11, color: Theme.of(context).colorScheme.outline),
              ),
            ),
          // Deprecation is backend-declared state about a still-effective value
          // (CAPABILITY_PLUGIN_API.md §5/§12), not a local decision. Report both
          // declarations verbatim on the exact field so the user can explain why
          // a setting is on its way out and which key replaces it. Nothing here
          // edits, hides or locks the field: only the backend decides when the
          // value stops applying, so the submission payload is unchanged. The
          // agent settings surface renders the same two declarations.
          if (spec.deprecated)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                tr('Deprecated'),
                style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.tertiary),
              ),
            ),
          if (spec.replacedBy != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                tr('Replaced by: {0}', [spec.replacedBy]),
                style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.tertiary),
              ),
            ),
          if (needsAttention)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                tr('Saved value needs attention'),
                style: TextStyle(
                    fontSize: 11, color: Theme.of(context).colorScheme.error),
              ),
            ),
          // A resolved read sends the exact reason in `problems`/`warnings`.
          // Dropping it leaves an invalid stored value as a dead end: the user
          // cannot tell what to fix. Render the backend messages verbatim on
          // the exact field (the agent settings surface does the same). Never
          // invent a reason or change editability — the backend revalidates on
          // write, so these explain rather than block. Only an invalid field
          // shows them: a stale problem list on a now-valid field is noise.
          if (needsAttention)
            for (final problem in _c.fieldProblems(spec.key))
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  tr('Problem: {0}', [problem]),
                  style: TextStyle(
                      fontSize: 11, color: Theme.of(context).colorScheme.error),
                ),
              ),
          if (locked && lockedReason != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                tr('Locked: {0}', [lockedReason]),
                style: TextStyle(
                    fontSize: 11, color: Theme.of(context).colorScheme.error),
              ),
            ),
          // A descriptor may declare the locking layer(s) without prose. Name
          // them so a policy-locked value explains who locked it instead of
          // showing an inert control with no reason (VISION principle 10).
          if (spec.lockedBy.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                tr('Locked by: {0}', [spec.lockedBy.join(', ')]),
                style: TextStyle(
                    fontSize: 11, color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (_c.isDisabledByCondition(spec.key))
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                tr('Disabled by current settings'),
                style: TextStyle(
                    fontSize: 11, color: Theme.of(context).colorScheme.outline),
              ),
            ),
          const SizedBox(height: 4),
          _buildInput(context, spec),
        ],
      ),
    );
  }

  Widget _buildInput(BuildContext context, SettingsFieldSpec spec) {
    return KeyedSubtree(
      key: ValueKey('dynamic-setting-${spec.key}'),
      child: _buildInputBody(context, spec),
    );
  }

  Widget _buildInputBody(BuildContext context, SettingsFieldSpec spec) {
    if (spec.isUnsupported) {
      return _unsupportedField(spec);
    }
    if (spec.isSecret) return _secretField(context, spec);
    if (spec.type == SettingsFieldType.boolean) return _booleanField(spec);
    if (spec.type == SettingsFieldType.enumType && spec.options.isNotEmpty) {
      return _enumField(context, spec);
    }
    return _textField(context, spec);
  }

  Widget _booleanField(SettingsFieldSpec spec) {
    return CheckboxListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(spec.label, style: const TextStyle(fontSize: 12)),
      value: _c.value(spec.key) == true,
      onChanged: _c.isReadOnly(spec.key)
          ? null
          : (value) => _runUiEdit(() => _c.setValue(spec.key, value ?? false)),
    );
  }

  Widget _enumField(BuildContext context, SettingsFieldSpec spec) {
    // DropdownButtonFormField asserts when its value is not among its items; a
    // stored value from an older manifest must be normalised like apps_tab did.
    Object? current = _c.value(spec.key);
    if (!spec.options.any((o) => _sameValue(o.value, current))) {
      current = spec.options.first.value;
    }
    return DropdownButtonFormField<Object?>(
      initialValue: current,
      decoration: _decoration(spec),
      isDense: true,
      items: [
        for (final option in spec.options)
          DropdownMenuItem<Object?>(
            value: option.value,
            child: Text(option.label, style: const TextStyle(fontSize: 13)),
          ),
      ],
      // Validate the controller value, not just the displayed selection: a
      // stale/out-of-schema value must surface inline and block the save rather
      // than being silently written back after the dropdown normalised itself.
      // Go through the controller so this field gets the same defensiveness as
      // every other type — backend rejections surface here, and a field the
      // user cannot correct does not fail the whole all-or-nothing save.
      validator: (_) => _c.validateValue(spec.key),
      onChanged: _c.isReadOnly(spec.key)
          ? null
          : (value) => _runUiEdit(() => _c.setValue(spec.key, value)),
    );
  }

  Widget _secretField(BuildContext context, SettingsFieldSpec spec) {
    final hidden = _obscured[spec.key] ?? true;
    final isSet = _c.isSecretSet(spec.key);
    // The badge below is backend state, which cannot change until the write
    // succeeds. A queued clear or a typed value is a *pending* change: the
    // payload the save will send differs from the badge. Show that difference
    // explicitly instead of leaving the user looking at a "Set" chip while a
    // null write is staged (VISION: never hide state, and secrets stay honest
    // about set/clear semantics). Only one of these can be true: typing a new
    // value replaces a pending clear in the controller.
    final pendingClear = _c.hasSecretClear(spec.key);
    final pendingSet = _c.secretDraft(spec.key)?.trim().isNotEmpty ?? false;
    final controller = _textControllers.putIfAbsent(
      spec.key,
      () => TextEditingController(), // always empty — never prefilled
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Chip(
              label: Text(isSet ? tr('Set') : tr('Not set')),
              visualDensity: VisualDensity.compact,
              labelStyle: const TextStyle(fontSize: 11),
            ),
            if (isSet)
              TextButton(
                onPressed: _c.isReadOnly(spec.key)
                    ? null
                    : () => _runUiEdit(() {
                        controller.clear();
                        _c.clearSecret(spec.key);
                      }),
                child: Text(tr('Clear')),
              ),
          ],
        ),
        if (pendingClear || pendingSet)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              pendingClear ? tr('Will be cleared on save') : tr('Will be set on save'),
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.tertiary,
              ),
            ),
          ),
        TextFormField(
          controller: controller,
          obscureText: hidden,
          readOnly: _c.isReadOnly(spec.key),
          // Secrets must arrive byte-for-byte. The keyboard's default
          // sentence capitalisation and autocorrect would silently rewrite a
          // typed credential (`hunter2` -> `Hunter2`) and could leak it into a
          // learned dictionary — the same defensiveness PasswordField applies.
          textCapitalization: TextCapitalization.none,
          autocorrect: false,
          enableSuggestions: false,
          validator: (value) => _c.validateSecret(spec.key, value ?? ''),
          onChanged: (value) =>
              _runUiEdit(() => _c.setSecretValue(spec.key, value)),
          decoration: _decoration(spec).copyWith(
            suffixIcon: IconButton(
              icon: Icon(hidden ? Icons.visibility : Icons.visibility_off,
                  size: 18),
              tooltip: hidden ? tr('Show value') : tr('Hide value'),
              onPressed: () =>
                  setState(() => _obscured[spec.key] = !hidden),
            ),
          ),
          keyboardType: TextInputType.visiblePassword,
          style: const TextStyle(fontSize: 13),
        ),
      ],
    );
  }

  Widget _textField(BuildContext context, SettingsFieldSpec spec) {
    final controller = _textControllers[spec.key]!;
    final structured = spec.isStructured;
    return TextFormField(
      controller: controller,
      readOnly: _c.isReadOnly(spec.key),
      // Settings values are technical identifiers — URLs, paths, host lists,
      // enum keys, JSON. A keyboard's default sentence casing and autocorrect
      // would rewrite the first character (`https://` -> `Https://`) and fail
      // the descriptor's own pattern, so request byte-for-byte input like the
      // shared AppTextField primitive does.
      textCapitalization: TextCapitalization.none,
      autocorrect: false,
      enableSuggestions: false,
      maxLines: structured || spec.type == SettingsFieldType.json
          ? 3
          : (spec.multiline ? 3 : 1),
      keyboardType: _keyboardType(spec),
      validator: (value) => _c.validateText(spec.key, value ?? ''),
      onChanged: (value) => _runUiEdit(() => _c.setText(spec.key, value)),
      decoration: _decoration(spec).copyWith(
        helperText: structured
            ? (spec.type == SettingsFieldType.object
                ? tr('JSON object, e.g. {"key": "value"}')
                : tr('JSON list, e.g. ["a", "b"]'))
            : (spec.isStringList ? tr('Comma-separated values') : null),
        helperMaxLines: 2,
      ),
      style: const TextStyle(fontSize: 13),
    );
  }

  InputDecoration _decoration(SettingsFieldSpec spec) {
    return InputDecoration(
      labelText: spec.label,
      hintText: spec.description.isEmpty ? null : spec.description,
      border: const OutlineInputBorder(),
      isDense: true,
    );
  }

  TextInputType? _keyboardType(SettingsFieldSpec spec) {
    if (spec.type == SettingsFieldType.integer) return TextInputType.number;
    if (spec.type == SettingsFieldType.number ||
        spec.type == SettingsFieldType.duration) {
      return const TextInputType.numberWithOptions(decimal: true);
    }
    return null;
  }

  Widget _unsupportedField(SettingsFieldSpec spec) {
    // Name the reason so an enum with no options is not mistaken for a newer
    // type the host has never heard of. Either way the value is preserved and
    // explained, never silently coerced into an editable string.
    final reason = spec.type == SettingsFieldType.enumType
        ? tr('Enum has no declared choices')
        : tr('Unsupported field type ({0})', [spec.type.name]);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Text(
          tr('{0}. Value preserved: {1}', [reason, jsonEncode(_c.value(spec.key))]),
          style: const TextStyle(fontSize: 11),
        ),
      ),
    );
  }

  bool _sameValue(Object? a, Object? b) =>
      a == b || (a != null && b != null && a.toString() == b.toString());

  Future<void> _submit() async {
    // Any submit attempt — including one rejected by local validation — has
    // shown the user inline feedback, so later edits must keep every field's
    // message in step with the controller (see _onControllerChanged).
    _hasValidated = true;
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _submitError = null;
    });
    // Paired with the snapshot below: if the backend rejects a value the user
    // has already corrected while the write was in flight, that stale reason
    // must not be applied to the corrected field (see applyServerErrors).
    Map<String, int> submittedVersions = const <String, int>{};
    try {
      // Capture the exact edit set handed to the writer. A value changed while
      // the request is in flight is not in this snapshot and must stay dirty
      // after success — markSaved reconciles against it, not current state.
      final submitted = _c.snapshot;
      submittedVersions = _c.editVersions;
      await widget.onSubmit!(submitted);
      if (mounted) {
        _c.markSaved(submitted);
        // FormField caches its errorText; clearing the controller's server
        // errors alone does not redraw the old inline messages. Revalidate so
        // a retry that succeeded actually shows a clean form.
        _formKey.currentState?.validate();
      }
    } on SettingsSaveException catch (e) {
      if (!mounted) return;
      _c.applyServerErrors(e.fieldErrors, submittedVersions);
      // Applying errors updates controller state, but FormField keeps its old
      // errorText until validate() runs. Surface the backend's reasons on the
      // exact fields now instead of leaving only a generic banner.
      _formKey.currentState?.validate();
      // A conflict is a form-level failure with no bad field of its own. Show
      // which fields changed meanwhile rather than a generic rejection: the
      // caller keeps the draft and can let the user merge/reload, then rebase
      // the revision explicitly before retrying.
      final conflict = e is SettingsRevisionConflict ? e : null;
      final changed = conflict?.changedFields ?? const <String>[];
      setState(() => _submitError = changed.isEmpty
          ? e.message
          : tr('{0}. Changed on server: {1}. Review before retrying.', [e.message, changed.join(', ')]));
    } catch (e) {
      if (mounted) setState(() => _submitError = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
