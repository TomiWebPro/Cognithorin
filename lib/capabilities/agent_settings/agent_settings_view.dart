/// Renders the composed agent-settings surface.
///
/// Every field shows its value plus scope, source, apply timing and (when it
/// cannot be written) why. Only core fields the backend truly accepts render
/// an inline editor; everything else is visibly read-only rather than a
/// control that pretends to save.
library;

import 'dart:convert';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import 'agent_settings_composer.dart';
import 'agent_settings_schema.dart';

/// Human explanation of a backend `apply` timing, shown as a badge beside the
/// value. The raw tokens are honest but opaque; ACHIEVING_VISION.md §5.5 asks
/// for badges such as "applies next turn" or "restart required" and requires a
/// setting that is saved but inactive to say so. `restart` and `enable` values
/// are explicitly not in effect yet. An unrecognised timing is echoed verbatim
/// so a newer backend contribution is never silently relabelled (unknown-safe,
/// CAPABILITY_PLUGIN_API.md §2 rule 3).
String applyTimingExplanation(String raw) => switch (raw) {
      'immediate' => tr('Applies immediately'),
      'next_turn' => tr('Applies next turn'),
      'restart' => tr('Restart required — saved but not active yet'),
      'enable' => tr('Applies when enabled — saved but inactive'),
      'never' => tr('Never applies — read-only'),
      _ => tr('Timing: {0}', [raw]),
    };

class AgentSettingsView extends StatelessWidget {
  final ComposedAgentSettings composed;

  /// Called with the backend field key and the new value only for fields the
  /// current `PUT /agents/{id}` route honours. Null disables inline editing
  /// (read-only preview mode).
  final void Function(String key, Object? value)? onFieldChanged;

  const AgentSettingsView({
    super.key,
    required this.composed,
    this.onFieldChanged,
  });

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (final section in composed.coreSections) {
      children.add(_section(context, section));
    }
    if (composed.activeAppSections.isNotEmpty) {
      children.add(_groupHeader(tr('App-contributed settings')));
      for (final section in composed.activeAppSections) {
        children.add(_section(context, section));
      }
    }
    if (composed.inactiveAppSections.isNotEmpty) {
      children.add(_groupHeader(tr('Inactive app settings')));
      for (final section in composed.inactiveAppSections) {
        children.add(_section(context, section));
      }
    }
    if (composed.unsupportedSections.isNotEmpty) {
      children.add(_groupHeader(tr('Unsupported settings sections')));
      for (final section in composed.unsupportedSections) {
        children.add(_section(context, section));
      }
    }
    if (composed.preservedFields.isNotEmpty) {
      children.add(_groupHeader(tr('Preserved legacy values')));
      for (final field in composed.preservedFields) {
        children.add(_field(context, field));
      }
    }
    if (children.isEmpty) {
      return Padding(
        padding: EdgeInsets.all(16),
        child: Text(tr('No agent settings declared'),
            style: TextStyle(fontSize: 13, color: Colors.grey)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _groupHeader(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
        child: Text(
          title,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
      );

  Widget _section(BuildContext context, ComposedSection section) => Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      section.section.label,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                  ),
                  _scopeChip(section.section),
                ],
              ),
              // State why an app section is present but not in effect, on its
              // own wrapping line so a long reason never clips the header.
              // The explanation comes from the backend's declared lifecycle
              // state; the client invents no reason of its own and echoes an
              // unknown state verbatim.
              // A newer scope this host does not understand is stated
              // explicitly, with the backend's own string echoed verbatim.
              // It is neither relabelled as core/app nor silently dropped;
              // each field's read-only badge explains why nothing here can be
              // saved (CAPABILITY_PLUGIN_API.md §2 rule 3).
              if (section.section.scope == SettingsScope.unsupported)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    tr('Unsupported scope: {0} — ignored by this client', [section.section.declaredScope]),
                    style: const TextStyle(fontSize: 11, color: Colors.deepOrange),
                  ),
                ),
              if (section.section.isAppSection && !section.section.isActive)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(section.section.inactiveExplanation,
                      style: const TextStyle(fontSize: 11, color: Colors.grey)),
                ),
              const Divider(height: 12),
              // A core section is always present (VISION §6), but the backend
              // may resolve all of its fields as hidden (§5.2/§7.1). Keep the
              // stable header and say why it is empty instead of showing a
              // bare card or silently dropping the section. The two cases are
              // distinguished honestly: a schema that declared no fields is
              // not the same as one whose fields were hidden by policy. No
              // value is invented or rendered here — a hidden field's value
              // stays in the backend-owned schema, not in this surface.
              if (section.fields.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    section.section.fields.isEmpty
                        ? tr('No fields declared in this section')
                        : tr('All fields hidden by the backend'),
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ),
              for (final field in section.fields) _field(context, field),
            ],
          ),
        ),
      );

  Widget _scopeChip(SettingsSection section) {
    final unsupported = section.scope == SettingsScope.unsupported;
    final label = switch (section.scope) {
      SettingsScope.core => 'core',
      SettingsScope.app => tr('app{0}', [section.appId == null ? '' : ': ${section.appId}']),
      // Echo the backend's own scope string: a newer contribution must never
      // be silently shown as one of the scopes this host understands.
      SettingsScope.unsupported => tr('unsupported: {0}', [section.declaredScope]),
    };
    final chipColor = unsupported ? Colors.deepOrange : Colors.blue;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: chipColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(tr('Scope: {0}', [label]),
          style: TextStyle(fontSize: 10, color: chipColor.shade900)),
    );
  }

  /// An unknown type or a preserved legacy value is shown as its raw value
  /// (JSON for structured data), not run through
  /// [ResolvedSettingsField.displayValue]'s On/Off/list coercion — that would
  /// present a value this client cannot interpret as a valid one.
  String _rawValue(Object? value) {
    if (value == null) return '-';
    if (value is Map || value is List) {
      try {
        return jsonEncode(value);
      } catch (_) {
        return value.toString();
      }
    }
    return value.toString();
  }

  /// Types with an honest inline editor in this client. `secret`, `json`,
  /// lists and `duration` are deliberately absent: a writable key declaring
  /// one of those must stay read-only instead of getting a text box that
  /// corrupts it (CAPABILITY_PLUGIN_API.md §5.1/§11).
  static const Set<String> _editorTypes = <String>{
    'string',
    'path',
    'directory',
    'integer',
    'number',
    'boolean',
    'enum',
  };

  /// Builds an editor only for a field the composer marked writable (so the
  /// current `PUT /agents/{id}` route honours its key) when a write callback
  /// exists. Returns null for every read-only path, including a writable key
  /// whose declared type has no honest editor here.
  Widget? _editorFor(ResolvedSettingsField field) {
    final change = onFieldChanged!;
    if (!_editorTypes.contains(field.type)) return null;
    switch (field.type) {
      case 'boolean':
        return Switch(
          key: const ValueKey('agent-field-editor'),
          value: field.value == true,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onChanged: (value) => change(field.key, value),
        );
      case 'string':
      case 'path':
      case 'directory':
        return _TextValueEditor(
          key: const ValueKey('agent-field-editor'),
          initialValue: field.value?.toString() ?? '',
          keyboardType: TextInputType.text,
          onSubmit: (text) => change(field.key, text),
        );
      case 'integer':
        return _TextValueEditor(
          key: const ValueKey('agent-field-editor'),
          initialValue: field.value?.toString() ?? '',
          keyboardType: TextInputType.number,
          onSubmit: (text) {
            final parsed = int.tryParse(text.trim());
            if (parsed != null) change(field.key, parsed);
          },
        );
      case 'number':
        return _TextValueEditor(
          key: const ValueKey('agent-field-editor'),
          initialValue: field.value?.toString() ?? '',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onSubmit: (text) {
            final parsed = double.tryParse(text.trim());
            if (parsed != null) change(field.key, parsed);
          },
        );
      case 'enum':
        final selected = field.optionForValue();
        if (selected == null) return null;
        return DropdownButton<String>(
          key: const ValueKey('agent-field-editor'),
          value: selected.valueText,
          items: [
            for (final option in field.options)
              DropdownMenuItem<String>(
                value: option.valueText,
                child: Text(option.label),
              ),
          ],
          onChanged: (value) {
            if (value == null) return;
            // Send the declared value (which may be non-string), never the
            // display key — the backend validates the typed value.
            change(
              field.key,
              field.options.firstWhere((option) => option.valueText == value).value,
            );
          },
        );
      default:
        return null;
    }
  }

  Widget _field(BuildContext context, ComposedField composed) {
    final field = composed.field;
    // A backend-declared description explains what a field means or what
    // constrains its value (CAPABILITY_PLUGIN_API.md §5). It is echoed verbatim
    // like every other backend-owned string; a field that omits it gets no
    // invented help text. VISION principle 10 asks that each effective value be
    // explainable without guessing.
    final description = field.description;
    final legacy = composed.readOnlyReason == ReadOnlyReason.legacyValue;
    // A preserved value has no declared type, so it is rendered as raw data
    // just like an unsupported type — but it gets the legacy badge, not an
    // "unsupported type" one (the absence of a type is expected here).
    final unsupported = !legacy && !field.isSupportedType;
    final showRaw = legacy || unsupported;
    final canWrite = composed.canEdit && onFieldChanged != null;
    final editor = canWrite ? _editorFor(field) : null;
    return KeyedSubtree(
      key: ValueKey<String>('agent-field-${field.key}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(field.label,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 13)),
                ),
                if (editor != null)
                  Flexible(child: editor)
                else
                  Text(showRaw ? _rawValue(field.value) : field.displayValue,
                      style: const TextStyle(fontSize: 13)),
              ],
            ),
            if (description != null && description.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(description,
                    style: const TextStyle(fontSize: 11, color: Colors.grey)),
              ),
            Wrap(
              spacing: 8,
              children: [
                Text(tr('source: {0}', [field.source]),
                    style: const TextStyle(fontSize: 11, color: Colors.grey)),
                // A write-only secret never returns its value, so this
                // backend-supplied timestamp is the only honest answer to
                // "set, and when?" — including when another device set it
                // (ACHIEVING_VISION.md §11). Echo it verbatim; fields that
                // omit it get no fabricated date.
                if (field.lastChangedAt != null)
                  Text(tr('Changed: {0}', [field.lastChangedAt]),
                      style: const TextStyle(fontSize: 11, color: Colors.grey)),
                if (field.apply != null)
                  Text(
                    applyTimingExplanation(field.apply!),
                    // A saved-but-inactive value is more than a neutral timing
                    // note: emphasise it so the user cannot mistake the edit
                    // for something already in effect.
                    style: TextStyle(
                        fontSize: 11,
                        color: field.apply == 'restart' || field.apply == 'enable'
                            ? Colors.orange.shade800
                            : Colors.grey),
                  ),
                // Required-ness is part of the resolved-field contract. Show it
                // verbatim from the backend so the user can explain which
                // values must be supplied; the client never validates locally
                // (ACHIEVING_VISION.md §5.2/§5.3).
                if (field.required)
                  Text(tr('Required'),
                      style: TextStyle(
                          fontSize: 11, color: Colors.orange.shade800)),
                // Deprecation is backend-declared state about a still-effective
                // value (CAPABILITY_PLUGIN_API.md §5/§12), not a local decision:
                // report it verbatim so the user can see the field is on its way
                // out and which key replaces it. Editability is unchanged — the
                // backend, not the host, decides when the value stops applying.
                if (field.deprecated)
                  Text(tr('Deprecated'),
                      style: TextStyle(
                          fontSize: 11, color: Colors.orange.shade800)),
                if (field.replacedBy != null)
                  Text(tr('Replaced by: {0}', [field.replacedBy]),
                      style: TextStyle(
                          fontSize: 11, color: Colors.orange.shade800)),
                if (field.sunsetAt != null)
                  Text(tr('Sunset: {0}', [field.sunsetAt]),
                      style: TextStyle(
                          fontSize: 11, color: Colors.orange.shade800)),
                if (composed.readOnlyReason != null)
                  Text(
                    composed.readOnlyReason == ReadOnlyReason.unsupportedType
                        ? tr('Unsupported type: {0} — read-only', [field.type])
                        : composed.readOnlyReason!.label,
                    style: TextStyle(
                        fontSize: 11,
                        color: composed.readOnlyReason == ReadOnlyReason.inactiveApp
                            ? Colors.grey
                            : Colors.orange.shade800),
                  ),
                // A derived/locked/inactive field reports that more specific
                // reason above, but an unknown type still needs its own honest
                // badge so the value is never mistaken for a supported one.
                if (unsupported &&
                    composed.readOnlyReason != ReadOnlyReason.unsupportedType)
                  Text(tr('Unsupported type: {0}', [field.type]),
                      style: const TextStyle(
                          fontSize: 11, color: Colors.deepOrange)),
                // The backend accepts this key but the client has no honest
                // control for its type (e.g. an enum without declared options,
                // or a write-only secret). Say so rather than showing a static
                // value that looks editable but cannot be saved.
                if (canWrite && editor == null)
                  Text(tr('No editor for {0} — read-only', [field.type]),
                      style: TextStyle(
                          fontSize: 11, color: Colors.orange.shade800)),
                // "Locked by policy" alone does not answer *why*. The backend's
                // locked_reason is parsed by the schema model but was dropped
                // here, leaving the user unable to explain the effective value.
                // Show it verbatim for locked fields; never invent one for the
                // rest (CAPABILITY_PLUGIN_API.md §7.1).
                if (field.locked && field.lockedReason != null)
                  Text(tr('Reason: {0}', [field.lockedReason]),
                      style: TextStyle(fontSize: 11, color: Colors.orange.shade800)),
                // Prose alone does not say *which* layer tightened the value.
                // `locked_by` (CAPABILITY_PLUGIN_API.md §5) is echoed verbatim
                // so the user can explain the lock without guessing. Never
                // invent a layer for an unlocked field or one that omitted it.
                if (field.locked && field.lockedBy.isNotEmpty)
                  Text(tr('Locked by: {0}', [field.lockedBy.join(', ')]),
                      style: TextStyle(fontSize: 11, color: Colors.orange.shade800)),
                // A stored value the backend flagged invalid must stay visible
                // *with* its error, not be shown as if it were in effect. The
                // messages are backend-owned and rendered verbatim — the host
                // never invents one (VISION principle 10, ACHIEVING_VISION
                // §5.2/§5.3). Editability is unchanged: an otherwise writable
                // invalid field stays editable so the user can fix it, and the
                // backend revalidates on write.
                if (!field.valid)
                  Text(tr('Invalid value'),
                      style: TextStyle(
                          fontSize: 11, color: Theme.of(context).colorScheme.error)),
                if (!field.valid)
                  for (final problem in field.problems)
                    Text(tr('Problem: {0}', [problem]),
                        style: TextStyle(
                            fontSize: 11,
                            color: Theme.of(context).colorScheme.error)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A bounded single-line editor for the primitive field types the backend
/// accepts. It commits on the keyboard's done action rather than on every
/// keystroke, so typing does not fire a PUT per character; parse failures are
/// ignored rather than sent as a fabricated value (the backend validates).
class _TextValueEditor extends StatefulWidget {
  final String initialValue;
  final TextInputType keyboardType;
  final ValueChanged<String> onSubmit;

  const _TextValueEditor({
    super.key,
    required this.initialValue,
    required this.keyboardType,
    required this.onSubmit,
  });

  @override
  State<_TextValueEditor> createState() => _TextValueEditorState();
}

class _TextValueEditorState extends State<_TextValueEditor> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 180,
        child: TextField(
          key: const ValueKey('agent-text-editor'),
          controller: _controller,
          keyboardType: widget.keyboardType,
          textInputAction: TextInputAction.done,
          onSubmitted: widget.onSubmit,
          decoration: const InputDecoration(
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          ),
        ),
      );
}
