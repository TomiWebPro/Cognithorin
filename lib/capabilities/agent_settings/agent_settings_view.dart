/// Renders the composed agent-settings surface.
///
/// Every field shows its value plus scope, source, apply timing and (when it
/// cannot be written) why. Only core fields the backend truly accepts render
/// an inline editor; everything else is visibly read-only rather than a
/// control that pretends to save.
library;

import 'dart:convert';

import 'package:flutter/material.dart';

import 'agent_settings_composer.dart';
import 'agent_settings_schema.dart';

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
      children.add(_groupHeader('App-contributed settings'));
      for (final section in composed.activeAppSections) {
        children.add(_section(context, section));
      }
    }
    if (composed.inactiveAppSections.isNotEmpty) {
      children.add(_groupHeader('Inactive app settings'));
      for (final section in composed.inactiveAppSections) {
        children.add(_section(context, section));
      }
    }
    if (composed.preservedFields.isNotEmpty) {
      children.add(_groupHeader('Preserved legacy values'));
      for (final field in composed.preservedFields) {
        children.add(_field(context, field));
      }
    }
    if (children.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('No agent settings declared',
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
                  if (section.section.isAppSection &&
                      !section.section.isActive)
                    const Padding(
                      padding: EdgeInsets.only(left: 6),
                      child: Text('inactive',
                          style: TextStyle(fontSize: 11, color: Colors.grey)),
                    ),
                ],
              ),
              const Divider(height: 12),
              for (final field in section.fields) _field(context, field),
            ],
          ),
        ),
      );

  Widget _scopeChip(SettingsSection section) {
    final label = section.scope == SettingsScope.core
        ? 'core'
        : 'app${section.appId == null ? '' : ': ${section.appId}'}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.blue.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text('Scope: $label',
          style: const TextStyle(fontSize: 10, color: Colors.blueGrey)),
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

  Widget _field(BuildContext context, ComposedField composed) {
    final field = composed.field;
    final legacy = composed.readOnlyReason == ReadOnlyReason.legacyValue;
    // A preserved value has no declared type, so it is rendered as raw data
    // just like an unsupported type — but it gets the legacy badge, not an
    // "unsupported type" one (the absence of a type is expected here).
    final unsupported = !legacy && !field.isSupportedType;
    final showRaw = legacy || unsupported;
    final editableBoolean =
        composed.canEdit && field.type == 'boolean' && onFieldChanged != null;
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
                if (editableBoolean)
                  Switch(
                    value: field.value == true,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onChanged: (value) => onFieldChanged!(field.key, value),
                  )
                else
                  Text(showRaw ? _rawValue(field.value) : field.displayValue,
                      style: const TextStyle(fontSize: 13)),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                Text('source: ${field.source}',
                    style: const TextStyle(fontSize: 11, color: Colors.grey)),
                if (field.apply != null)
                  Text('applies: ${field.apply}',
                      style: const TextStyle(fontSize: 11, color: Colors.grey)),
                if (composed.readOnlyReason != null)
                  Text(
                    composed.readOnlyReason == ReadOnlyReason.unsupportedType
                        ? 'Unsupported type: ${field.type} — read-only'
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
                  Text('Unsupported type: ${field.type}',
                      style: const TextStyle(
                          fontSize: 11, color: Colors.deepOrange)),
                // "Locked by policy" alone does not answer *why*. The backend's
                // locked_reason is parsed by the schema model but was dropped
                // here, leaving the user unable to explain the effective value.
                // Show it verbatim for locked fields; never invent one for the
                // rest (CAPABILITY_PLUGIN_API.md §7.1).
                if (field.locked && field.lockedReason != null)
                  Text('Reason: ${field.lockedReason}',
                      style: TextStyle(fontSize: 11, color: Colors.orange.shade800)),
                // A stored value the backend flagged invalid must stay visible
                // *with* its error, not be shown as if it were in effect. The
                // messages are backend-owned and rendered verbatim — the host
                // never invents one (VISION principle 10, ACHIEVING_VISION
                // §5.2/§5.3). Editability is unchanged: an otherwise writable
                // invalid field stays editable so the user can fix it, and the
                // backend revalidates on write.
                if (!field.valid)
                  Text('Invalid value',
                      style: TextStyle(
                          fontSize: 11, color: Theme.of(context).colorScheme.error)),
                if (!field.valid)
                  for (final problem in field.problems)
                    Text('Problem: $problem',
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
