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
          'options': [
            {'value': 'active', 'label': 'Active'},
            {'value': 'paused', 'label': 'Paused'},
            {'value': 'idle', 'label': 'Idle'},
          ],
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

/// A schema carrying field types this client does not understand. It models a
/// newer backend sending a contribution the host cannot render yet: the fields
/// must stay read-only, show an explicit unsupported badge, and keep their raw
/// values instead of being coerced into editors or On/Off strings.
const Map<String, dynamic> unsupportedTypeSchemaMap = {
  'agent_revision': 4,
  'sections': [
    {
      'id': 'core.identity',
      'scope': 'core',
      'label': 'Identity',
      'fields': [
        {
          // `name` is normally writable, but this type is unknown.
          'key': 'name',
          'type': 'vector',
          'label': 'Name',
          'value': {'dim': 3},
          'source': 'agent_override',
        },
        {
          // Not writable *and* unknown; still reports the type honestly.
          'key': 'future_flag',
          'type': 'tricolor',
          'label': 'Future flag',
          'value': true,
          'source': 'agent_override',
        },
      ],
    },
    {
      'id': 'app.future_app',
      'scope': 'app',
      'app_id': 'future_app',
      'state': 'enabled',
      'label': 'Future app',
      'fields': [
        {
          'key': 'app.future_app.payload',
          'type': 'vector',
          'label': 'Payload',
          'value': [1, 2],
          'source': 'agent_override',
        },
      ],
    },
  ],
};

/// A resolved schema with values the backend flagged invalid. The values are
/// preserved and shown with the backend's field-level reasons — never hidden,
/// coerced, or presented as if they were in effect (VISION principle 10).
/// Problems exercise both the `{code, message}` map shape and the plain string
/// shape from CAPABILITY_PLUGIN_API.md §7.1/§7.2.
const Map<String, dynamic> invalidValueSchemaMap = {
  'agent_revision': 9,
  'sections': [
    {
      'id': 'core.context_window',
      'scope': 'core',
      'label': 'Context window',
      'fields': [
        {
          'key': 'context_window',
          'type': 'integer',
          'label': 'Window size',
          'value': 1,
          'source': 'agent_override',
          'valid': false,
          'problems': [
            {
              'code': 'out_of_range',
              'message': 'Window size must be at least 256.',
            },
          ],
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
          'key': 'app.example_mail.address',
          'type': 'string',
          'label': 'Reply address',
          'value': 'not-an-address',
          'source': 'agent_override',
          'valid': false,
          'problems': ['Reply address must be a valid address.'],
          'apply': 'next_turn',
        },
      ],
    },
  ],
};

/// A resolved settings response carrying `unknown_fields`: values the backend
/// preserved after an app update removed their field declarations
/// (CAPABILITY_PLUGIN_API.md §7.1/§8, ACHIEVING_VISION.md §11). `values` sits
/// beside the schema, as it does on `GET /agents/{id}/settings`. The values
/// must survive composition and stay visible but read-only — there is no write
/// route for a key the backend no longer declares.
const Map<String, dynamic> preservedLegacyValuesSchemaMap = {
  'agent_revision': 21,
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
      ],
    },
  ],
  'values': {
    'legacy_flag': true,
    'app.old_mail.reply_to': 'old@example.test',
  },
  'unknown_fields': ['legacy_flag', 'app.old_mail.reply_to'],
};

/// A resolved schema where the backend marked fields hidden (`visible: false`).
/// Conditions are evaluated server-side; the host honours the returned boolean
/// rather than reimplementing them (CAPABILITY_PLUGIN_API.md §5.2/§7.1). A
/// hidden field must not be rendered, and a section whose fields are all hidden
/// must leave no stray empty card — while the value itself is not deleted.
const Map<String, dynamic> hiddenFieldSchemaMap = {
  'agent_revision': 7,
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
          // Derived and hidden: must not appear in the composed surface.
          'key': 'agent_id',
          'type': 'string',
          'label': 'Agent ID',
          'value': 'a1',
          'source': 'derived',
          'visible': false,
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
          // The only field of this section is hidden, so the whole section is
          // dropped — no empty "App-contributed settings" card is left.
          'key': 'app.example_mail.hidden_pref',
          'type': 'boolean',
          'label': 'Hidden preference',
          'value': true,
          'source': 'agent_override',
          'visible': false,
        },
      ],
    },
  ],
};

/// A schema where the backend hid every field of one CORE section while another
/// core section still has a visible field, and an app section is also fully
/// hidden. Core sections are always present (VISION §6 "Agent settings are
/// dynamic too"), so the empty core section must stay as a stable placeholder
/// with an honest reason, while the empty app contribution is still dropped
/// (it genuinely does not apply). Hidden values stay in the schema, untouched.
const Map<String, dynamic> allHiddenCoreSectionSchemaMap = {
  'agent_revision': 8,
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
      ],
    },
    {
      'id': 'core.memory_visibility',
      'scope': 'core',
      'label': 'Memory visibility',
      'fields': [
        {
          // The backend hid this core section's only field.
          'key': 'show_notes',
          'type': 'boolean',
          'label': 'Notes tab',
          'value': true,
          'source': 'manifest_default',
          'visible': false,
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
          'key': 'app.example_mail.hidden_pref',
          'type': 'boolean',
          'label': 'Hidden preference',
          'value': true,
          'source': 'agent_override',
          'visible': false,
        },
      ],
    },
  ],
};

/// A resolved schema carrying the backend's `required` metadata on core and
/// app-contributed fields. Required-ness is part of the resolved-field contract
/// (ACHIEVING_VISION.md §5.2) and must survive composition into the view. The
/// client reports it verbatim and never validates locally — the `name` field's
/// empty value is intentional: a required-but-empty value is surfaced as such,
/// not turned into a client-side error the backend did not declare.
const Map<String, dynamic> requiredFieldSchemaMap = {
  'agent_revision': 6,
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
          'value': '',
          'source': 'manifest_default',
          'required': true,
        },
        {
          // No `required` flag: absence means optional, like `valid`/`visible`.
          'key': 'agent_id',
          'type': 'string',
          'label': 'Agent ID',
          'value': 'a1',
          'source': 'derived',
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
          'key': 'app.example_mail.address',
          'type': 'string',
          'label': 'Reply address',
          'value': 'a@b.test',
          'source': 'agent_override',
          'required': true,
          'apply': 'next_turn',
        },
      ],
    },
  ],
};

/// A resolved schema where a normally-writable core key is declared `apply:
/// "never"` — the backend's explicit read-only/derived timing
/// (ACHIEVING_VISION.md §5.5). A "save" here would be a lie: the backend says
/// the value never applies, so the host must not offer an editor. A second
/// writable key carries a normal timing and must stay editable, proving the
/// rule is about the declared timing, not about disabling editing wholesale.
const Map<String, dynamic> neverApplySchemaMap = {
  'agent_revision': 5,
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
          'apply': 'never',
        },
      ],
    },
    {
      'id': 'core.status',
      'scope': 'core',
      'label': 'Status',
      'fields': [
        {
          'key': 'show_time',
          'type': 'boolean',
          'label': 'Time tab',
          'value': true,
          'source': 'agent_override',
          'apply': 'immediate',
        },
      ],
    },
  ],
};

/// A resolved schema where writable core keys declare apply timings that delay
/// effect. ACHIEVING_VISION.md §5.5 requires the host to explain these as saved
/// but not yet in effect, while still accepting the write for keys `PUT
/// /agents/{id}` honours. `future_timing` models a newer backend timing token:
/// it must be echoed verbatim, never silently relabelled.
const Map<String, dynamic> delayedApplySchemaMap = {
  'agent_revision': 8,
  'sections': [
    {
      'id': 'core.status',
      'scope': 'core',
      'label': 'Status',
      'fields': [
        {
          'key': 'show_time',
          'type': 'boolean',
          'label': 'Time tab',
          'value': true,
          'source': 'agent_override',
          'apply': 'restart',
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
          'apply': 'enable',
        },
        {
          'key': 'name',
          'type': 'string',
          'label': 'Name',
          'value': 'Alpha',
          'source': 'agent_override',
          'apply': 'future_timing',
        },
      ],
    },
  ],
};

/// A resolved schema carrying backend deprecation metadata on core and
/// app-contributed fields. CAPABILITY_PLUGIN_API.md §5/§12 declares
/// `deprecated`, `replaced_by` and `sunset_at` on field descriptors; a host
/// that drops them hides why a still-effective value is on its way out. The
/// deprecated `name` stays writable (the backend decides when it stops
/// applying) while the control field carries no deprecation at all.
const Map<String, dynamic> deprecatedFieldSchemaMap = {
  'agent_revision': 10,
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
          'deprecated': true,
          'replaced_by': 'display_name',
          'sunset_at': '2026-12-31',
        },
        {
          'key': 'agent_id',
          'type': 'string',
          'label': 'Agent ID',
          'value': 'a1',
          'source': 'derived',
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
          'deprecated': true,
        },
      ],
    },
  ],
};

/// A resolved schema carrying the backend's change timestamps on write-only
/// secrets. The value is never returned (`null`), so `is_set` plus
/// `last_changed_at` (CAPABILITY_PLUGIN_API.md §7.1) / `updated_at`
/// (ACHIEVING_VISION.md §11) are the only honest signals of when a secret was
/// set — including by another device. A field that omits the timestamp must
/// not get one invented for it.
const Map<String, dynamic> changedAtSchemaMap = {
  'agent_revision': 13,
  'sections': [
    {
      'id': 'core.identity',
      'scope': 'core',
      'label': 'Identity',
      'fields': [
        {
          'key': 'notify_token',
          'type': 'secret',
          'label': 'Notify token',
          'value': null,
          'is_set': true,
          'source': 'agent_override',
          'last_changed_at': '2026-11-26T10:00:00Z',
        },
        {
          'key': 'api_token',
          'type': 'secret',
          'label': 'API token',
          'value': null,
          'source': 'agent_override',
          'updated_at': '2026-11-20T08:30:00Z',
        },
        {
          // No timestamp declared: the host must not fabricate one.
          'key': 'name',
          'type': 'string',
          'label': 'Name',
          'value': 'Alpha',
          'source': 'agent_override',
        },
      ],
    },
  ],
};

/// A resolved schema carrying the backend's field `description`
/// (CAPABILITY_PLUGIN_API.md §5: a field descriptor's human-readable purpose /
/// constraint, e.g. "Must be inside an allowed root."). VISION principle 10
/// requires every effective value to be explainable; a host that parses the
/// description but drops it hides this backend-owned explanation. Descriptions
/// must be echoed verbatim, and a field that omits one must not get a fabricated
/// help string.
const Map<String, dynamic> describedFieldSchemaMap = {
  'agent_revision': 14,
  'sections': [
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
          'description': 'Maximum tokens kept in the rebuilt context.',
        },
        {
          // No description: the host must not invent help text for it.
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
      'id': 'app.example_mail',
      'scope': 'app',
      'app_id': 'example_mail',
      'state': 'enabled',
      'label': 'Mail notifications',
      'fields': [
        {
          'key': 'app.example_mail.address',
          'type': 'string',
          'label': 'Reply address',
          'value': 'a@b.test',
          'source': 'agent_override',
          'description': 'Replies are sent from this address.',
        },
      ],
    },
  ],
};

/// A resolved schema exercising the backend-declared field `order` host hint
/// (CAPABILITY_PLUGIN_API.md §5 `order`, §7.3 "stable order from the
/// descriptor"). Fields are deliberately declared out of order so the composer
/// must use the declaration instead of map insertion order:
///
///  - `backup_model_ref` declares 10 but comes second → renders first;
///  - `name` and `context_window` both declare 20 → declaration order breaks
///    the tie (`name` first);
///  - `model_ref` omits `order` and `status` declares a non-numeric one → both
///    sort after declared fields, keeping declaration order between them;
///  - the app-contributed section is scrambled too, proving contributions obey
///    the same descriptor order as core fields.
const Map<String, dynamic> declaredOrderSchemaMap = {
  'agent_revision': 15,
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
          'order': 20,
        },
        {
          'key': 'backup_model_ref',
          'type': 'string',
          'label': 'Backup model',
          'value': 'gpt-4o-mini',
          'source': 'agent_override',
          'order': 10,
        },
        {
          // No declared order: sorts after every field that has one.
          'key': 'model_ref',
          'type': 'string',
          'label': 'Primary model',
          'value': 'gpt-4o',
          'source': 'agent_override',
        },
        {
          // A non-numeric order is not an order; never fabricate one from it.
          'key': 'status',
          'type': 'string',
          'label': 'Status',
          'value': 'active',
          'source': 'derived',
          'order': 'first',
        },
        {
          'key': 'context_window',
          'type': 'integer',
          'label': 'Window size',
          'value': 4096,
          'source': 'agent_override',
          'order': 20,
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
          'key': 'app.example_mail.second',
          'type': 'boolean',
          'label': 'Second',
          'value': false,
          'source': 'agent_override',
          'order': 20,
        },
        {
          'key': 'app.example_mail.first',
          'type': 'boolean',
          'label': 'First',
          'value': true,
          'source': 'agent_override',
          'order': 10,
        },
      ],
    },
  ],
};

/// A resolved schema carrying the backend's `locked_by` layers beside the
/// prose `locked_reason` (CAPABILITY_PLUGIN_API.md §5 field descriptor). A
/// reason alone cannot tell the user *which* layer tightened the value; the
/// layer names are backend-owned and must survive composition verbatim. Core
/// and app-contributed fields both declare them; a writable, unlocked field
/// declares none so the host cannot fabricate one.
const Map<String, dynamic> lockedBySchemaMap = {
  'agent_revision': 16,
  'sections': [
    {
      'id': 'core.context_window',
      'scope': 'core',
      'label': 'Context window',
      'fields': [
        {
          'key': 'max_past_actions',
          'type': 'integer',
          'label': 'Past actions',
          'value': 15,
          'source': 'global_policy',
          'locked': true,
          'locked_reason': 'pinned by global policy',
          'locked_by': ['global_policy'],
        },
        {
          // A writable, unlocked field must not be given a lock layer.
          'key': 'context_window',
          'type': 'integer',
          'label': 'Window size',
          'value': 4096,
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
          'key': 'app.example_mail.address',
          'type': 'string',
          'label': 'Reply address',
          'value': 'a@b.test',
          'source': 'global_policy',
          'locked': true,
          'locked_reason': 'org policy',
          'locked_by': ['global_policy', 'runtime_override'],
        },
      ],
    },
  ],
};

/// A resolved schema carrying a section scope this client does not understand.
/// CAPABILITY_PLUGIN_API.md §2 rule 3/§7.3 require an explicit unsupported
/// state rather than a crash, a silent drop, or a silent relabel: the host must
/// not turn a future scope into `core` (which could expose an editor for the
/// writable `name` key inside it). A normal core section is kept alongside it
/// to prove the unsupported section does not leak into the core group.
const Map<String, dynamic> unsupportedScopeSchemaMap = {
  'agent_revision': 17,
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
      ],
    },
    {
      'id': 'runtime.future',
      'scope': 'runtime',
      'label': 'Future runtime',
      'fields': [
        {
          // A writable core key under an unknown scope must NOT be editable.
          'key': 'name',
          'type': 'string',
          'label': 'Future name',
          'value': 'Beta',
          'source': 'agent_override',
        },
        {
          'key': 'runtime.mode',
          'type': 'boolean',
          'label': 'Future mode',
          'value': true,
          'source': 'agent_override',
        },
      ],
    },
  ],
};

/// A resolved schema carrying backend-declared `options: [{value,label}]` on
/// `enum` fields (CAPABILITY_PLUGIN_API.md §5.1). The label is the human-readable
/// name of the effective value and must be shown on read-only enums too: a
/// derived value and an app-contributed value would otherwise be opaque tokens
/// like `fast`/`weekly`, which the user cannot explain without guessing
/// (VISION "Effective settings are explainable"). A value outside the declared
/// options keeps its raw text — the host never invents a label.
const Map<String, dynamic> enumLabelSchemaMap = {
  'agent_revision': 18,
  'sections': [
    {
      'id': 'core.model',
      'scope': 'core',
      'label': 'Model',
      'fields': [
        {
          // Derived → read-only, but still carries declared labels.
          'key': 'effective_mode',
          'type': 'enum',
          'label': 'Effective mode',
          'value': 'fast',
          'source': 'derived',
          'options': [
            {'value': 'fast', 'label': 'Fast'},
            {'value': 'safe', 'label': 'Safe'},
          ],
        },
      ],
    },
    {
      'id': 'core.status',
      'scope': 'core',
      'label': 'Status',
      'fields': [
        {
          // A writable key whose current value is not among its declared
          // options: no label may be fabricated for it.
          'key': 'status',
          'type': 'enum',
          'label': 'Agent status',
          'value': 'future_mode',
          'source': 'agent_override',
          'options': [
            {'value': 'active', 'label': 'Active'},
            {'value': 'paused', 'label': 'Paused'},
          ],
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
          // Every app-contributed field is read-only; its declared label must
          // still reach the contributed surface.
          'key': 'app.example_mail.digest',
          'type': 'enum',
          'label': 'Digest cadence',
          'value': 'weekly',
          'source': 'agent_override',
          'options': [
            {'value': 'daily', 'label': 'Daily'},
            {'value': 'weekly', 'label': 'Weekly'},
          ],
        },
      ],
    },
  ],
};

/// A resolved schema where the backend supplies effective values from a
/// temporary runtime layer (`source: runtime_override`, one of the sources in
/// CAPABILITY_PLUGIN_API.md §7.1). ACHIEVING_VISION.md §5.2 places the runtime
/// layer *after* the agent override and marks it read-only: a PUT writes the
/// agent record, which cannot change a value the runtime keeps overriding. The
/// writable `context_window` is a control — the rule is about the resolved
/// source, not about disabling editing wholesale. An app-contributed runtime
/// value proves the same rule reaches contributed sections.
const Map<String, dynamic> runtimeOverrideSchemaMap = {
  'agent_revision': 19,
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
          'value': 'Alpha (runtime)',
          'source': 'runtime_override',
          'apply': 'immediate',
        },
        {
          'key': 'context_window',
          'type': 'integer',
          'label': 'Window size',
          'value': 4096,
          'source': 'agent_override',
          'apply': 'immediate',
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
          'source': 'runtime_override',
          'apply': 'next_turn',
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
