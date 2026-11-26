/// Declared agent-settings schema fixture.
///
/// There is no backend endpoint for this yet; this map is the contract the
/// composer is built against. It mirrors `CAPABILITY_PLUGIN_API.md` §8 plus the
/// resolved-field metadata (source/locked/derived/apply) the host renders.
/// App IDs live only in fixtures like this one, never in `lib/`.
const Map<String, dynamic> composedAgentSchemaMap = {
  'agent_revision': 12,
  'sections': [
    {
      'id': 'core.identity',
      'scope': 'core',
      'label': 'Identity',
      'fields': [
        {
          'key': 'name',
          'type': 'string',
          'label': 'Name',
          'value': 'Alpha',
          'source': 'agent_override',
        },
        {
          'key': 'agent_id',
          'type': 'string',
          'label': 'Agent ID',
          'value': 'a1',
          'source': 'derived',
        },
        {
          'key': 'api_token',
          'type': 'secret',
          'label': 'API token',
          'value': null,
          'source': 'agent_override',
        },
        // A set secret also has a null value: only `is_set` can tell the two
        // states apart (CAPABILITY_PLUGIN_API.md §7.1).
        {
          'key': 'notify_token',
          'type': 'secret',
          'label': 'Notify token',
          'value': null,
          'is_set': true,
          'source': 'agent_override',
        },
      ],
    },
    {
      'id': 'core.model',
      'scope': 'core',
      'label': 'Model',
      'fields': [
        {
          'key': 'model_ref',
          'type': 'string',
          'label': 'Primary model',
          'value': 'gpt-4o',
          'source': 'agent_override',
        },
        {
          'key': 'effective_model',
          'type': 'string',
          'label': 'Effective model',
          'value': 'gpt-4o',
          'source': 'derived',
        },
      ],
    },
    {
      'id': 'core.context_window',
      'scope': 'core',
      'label': 'Context window',
      'fields': [
        {
          'key': 'context_window',
          'type': 'integer',
          'label': 'Window size',
          'value': 4096,
          'source': 'agent_override',
        },
        {
          'key': 'max_past_actions',
          'type': 'integer',
          'label': 'Past actions',
          'value': 15,
          'source': 'global_policy',
          'locked': true,
          'locked_reason': 'pinned by global policy',
        },
      ],
    },
    {
      'id': 'core.memory_visibility',
      'scope': 'core',
      'label': 'Memory visibility',
      'fields': [
        {
          'key': 'show_notes',
          'type': 'boolean',
          'label': 'Notes tab',
          'value': true,
          'source': 'manifest_default',
        },
        {
          'key': 'show_diary',
          'type': 'boolean',
          'label': 'Diary tab',
          'value': true,
          'source': 'manifest_default',
        },
        {
          'key': 'show_context_window',
          'type': 'boolean',
          'label': 'Context window tab',
          'value': true,
          'source': 'manifest_default',
        },
      ],
    },
    {
      'id': 'core.status',
      'scope': 'core',
      'label': 'Status',
      'fields': [
        {
          'key': 'status',
          'type': 'enum',
          'label': 'Agent status',
          'value': 'active',
          'source': 'agent_override',
        },
        {
          'key': 'show_time',
          'type': 'boolean',
          'label': 'Time tab',
          'value': true,
          'source': 'agent_override',
        },
        {
          'key': 'agent_can_change_max_past_actions',
          'type': 'boolean',
          'label': 'Agent may edit past actions',
          'value': false,
          'source': 'agent_override',
        },
      ],
    },
    {
      'id': 'app.example_mail',
      'scope': 'app',
      'app_id': 'example_mail',
      'state': 'enabled',
      'label': 'Mail notifications',
      'fields': [
        {
          'key': 'app.example_mail.notify_on_message',
          'type': 'boolean',
          'label': 'Notify on new mail',
          'value': true,
          'source': 'agent_override',
          'apply': 'next_turn',
        },
      ],
    },
    {
      'id': 'app.legacy_notes',
      'scope': 'app',
      'app_id': 'legacy_notes',
      'state': 'disabled',
      'label': 'Legacy notes',
      'fields': [
        {
          'key': 'app.legacy_notes.digest',
          'type': 'boolean',
          'label': 'Daily digest',
          'value': false,
          'source': 'agent_override',
        },
      ],
    },
  ],
};

/// Test helper: the fixture with one section's `state` overridden.
Map<String, dynamic> schemaMapWithAppState(String sectionId, String state) {
  final sections = (composedAgentSchemaMap['sections'] as List)
      .map((section) => Map<String, dynamic>.from(section as Map))
      .toList();
  for (final section in sections) {
    if (section['id'] == sectionId) section['state'] = state;
  }
  return {
    'agent_revision': composedAgentSchemaMap['agent_revision'],
    'sections': sections,
  };
}
