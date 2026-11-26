/// Renders the composed agent-settings surface.
///
/// Every field shows its value plus scope, source, apply timing and (when it
/// cannot be written) why. Only core fields the backend truly accepts render
/// an inline editor; everything else is visibly read-only rather than a
/// control that pretends to save.
library;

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

  Widget _field(BuildContext context, ComposedField composed) {
    final field = composed.field;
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
                  Text(field.displayValue,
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
                    composed.readOnlyReason!.label,
                    style: TextStyle(
                        fontSize: 11,
                        color: composed.readOnlyReason == ReadOnlyReason.inactiveApp
                            ? Colors.grey
                            : Colors.orange.shade800),
                  ),
                // "Locked by policy" alone does not answer *why*. The backend's
                // locked_reason is parsed by the schema model but was dropped
                // here, leaving the user unable to explain the effective value.
                // Show it verbatim for locked fields; never invent one for the
                // rest (CAPABILITY_PLUGIN_API.md §7.1).
                if (field.locked && field.lockedReason != null)
                  Text('Reason: ${field.lockedReason}',
                      style: TextStyle(fontSize: 11, color: Colors.orange.shade800)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
