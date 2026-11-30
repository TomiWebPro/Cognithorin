# Capability Plugin API

Status: design draft for the Cognithorin host. `VISION.md` is normative; this is
the contract we implement against. The backend app model is described in
`~/Cognithor/apps/app_requirement_explaination.md`.

## 1. Purpose

Cognithor apps are plugins. Cognithorin must host them without knowing their
names. This document defines:

- the versioned **capability descriptor** a plugin exposes;
- the lifecycle states and transitions the host must honor;
- the dynamic settings and revision rules;
- the generic action gateway for human actions;
- declarative world surfaces;
- versioning, import, and trust rules.

The plugin never supplies executable UI code. It supplies metadata and data. The
host owns rendering and transport.

## 2. Design rules

1. **Declarative, not executable.** No HTML, JavaScript, Dart, or arbitrary
   render code from a plugin. Only typed surfaces, actions, and settings.
2. **Backend-authoritative.** The backend computes effective state, validation,
   permissions, and revisions. The client renders them.
3. **Unknown-safe.** An older client must show an explicit unsupported state for
   a newer field/surface/action, not crash or silently drop it.
4. **State-aware.** Every descriptor contribution can depend on installed,
   enabled, configured, policy, or runtime state.
5. **No central app switchboard.** `lib/` must not contain app-specific IDs or
   screens.
6. **One execution path.** A human action goes through the same app handler,
   validation, caps, permissions, and audit as the agent's tool call.
7. **Versioned.** Descriptor schema, plugin API, plugin version, and host version
   are separate and negotiated.
8. **Secret-safe.** Secrets are write-only, encrypted at rest, and never returned
   in any response, event, log, or error message.

## 3. Discovery and host capabilities

`GET /capabilities` returns what the backend supports and what the client must
understand:

```json
{
  "backend_version": "0.1.0",
  "host_contract": {
    "descriptor_versions": [1, 2],
    "field_types": ["string", "secret", "integer", "number", "boolean",
                    "enum", "path", "directory", "host_list", "string_list",
                    "duration", "json"],
    "condition_ops": ["eq", "neq", "in", "not_in", "exists", "matches", "gt", "lt"],
    "surface_types": ["status", "messages", "table", "timeline", "detail"],
    "action_types": ["form", "message", "button"],
    "event_schema": 1
  },
  "features": {
    "capability_registry": true,
    "dynamic_settings": true,
    "agent_settings": false,
    "capability_events": false,
    "plugin_import": false,
    "human_actions": false
  }
}
```

The frontend uses this to hide or mark unsupported features. A backend that does
not expose a feature is a visible limitation, not a blank screen.

## 4. Descriptor

Every plugin exposes a descriptor. Current v1 manifests are adapted on read:

| v1 manifest | v2 descriptor |
|---|---|
| `app_id` | `plugin.id` |
| `name`, `description`, `version`, `author`, `icon` | `plugin.*` |
| `parameters`, `outputs` | `tool.*` |
| `config_schema` | `installation_settings.fields` |
| `requires_confirmation`, `timeout_seconds` | `tool.*` |
| — | `agent_settings`, `permissions`, `ui`, `lifecycle`, `events` |

Illustrative descriptor (not a commitment about the real `agent_mail` UI):

```json
{
  "schema_version": 2,
  "plugin": {
    "id": "example_mail",
    "name": "Example Mail",
    "version": "1.2.0",
    "author": "dept/mem",
    "icon": "✉️",
    "description": "Addressed messages and threads.",
    "license": "MIT-0",
    "api": 1,
    "min_host": "1.0.0"
  },
  "tool": {
    "parameters": [
      {"name": "op", "type": "string", "required": false, "default": "inbox",
       "enum": ["send", "inbox", "read", "reply"]},
      {"name": "to", "type": "string", "required": false},
      {"name": "body", "type": "string", "required": false}
    ],
    "outputs": [
      {"name": "success", "type": "boolean", "required": true},
      {"name": "messages", "type": "list", "required": false}
    ],
    "timeout_seconds": 10,
    "requires_confirmation": false
  },
  "installation_settings": {
    "fields": [
      {"key": "max_rows", "type": "integer", "label": "Max rows",
       "default": 20, "min": 1, "max": 50, "apply": "immediate"},
      {"key": "allow_external", "type": "boolean", "label": "Allow external mail",
       "default": false, "apply": "next_turn"},
      {"key": "smtp_password", "type": "secret", "label": "SMTP password",
       "required": false, "visible_when": {"field": "allow_external", "op": "eq", "value": true}}
    ]
  },
  "agent_settings": {
    "sections": [
      {
        "id": "notifications",
        "label": "Mail notifications",
        "fields": [
          {"key": "notify_on_message", "type": "boolean", "label": "Notify on new mail",
           "default": true, "apply": "next_turn"}
        ]
      }
    ]
  },
  "permissions": [
    {"id": "agent.message", "label": "Send messages",
     "reason": "Deliver a message to another agent or the owner.", "default": true},
    {"id": "net.smtp", "label": "Send external mail",
     "reason": "Only when external mail is enabled.", "default": false}
  ],
  "ui": {
    "surfaces": [
      {"id": "mailbox", "type": "messages", "label": "Mail", "order": 20,
       "visible_when": {"state": ["enabled"]},
       "data": {"op": "inbox", "max_rows": 20}}
    ],
    "actions": [
      {"id": "send", "type": "message", "label": "Send message",
       "submit_label": "Send", "wake": "if_idle",
       "visible_when": {"state": ["enabled"]},
       "params": [
         {"key": "to", "type": "string", "label": "To", "required": true},
         {"key": "subject", "type": "string", "label": "Subject", "required": true},
         {"key": "body", "type": "string", "label": "Message", "required": true,
          "multiline": true, "max_length": 4000}
       ]}
    ]
  },
  "lifecycle": {
    "auto_enable": false,
    "disable_behavior": "archive_tabs",
    "uninstall_data": "keep_history_delete_config"
  },
  "events": ["message.sent", "message.received"]
}
```

Limits: cap descriptor size, fields per section (for example 64), options per
enum (for example 64), surfaces/actions per plugin (for example 16), and string
lengths. No unbounded metadata.

## 5. Field descriptors

Common shape:

```json
{
  "key": "working_dir",
  "type": "directory",
  "label": "Working directory",
  "description": "Must be inside an allowed root.",
  "required": false,
  "default": "",
  "group": "paths",
  "order": 10,
  "advanced": false,
  "apply": "next_turn",
  "secret": false,
  "visible_when": {"state": ["enabled"]},
  "required_when": {"field": "sandbox", "op": "eq", "value": true},
  "enabled_when": {"field": "mode", "op": "neq", "value": "unrestricted"},
  "locked_by": ["global_policy"],
  "deprecated": false,
  "replaced_by": null
}
```

### 5.1 Types

| Type | Client rendering | Notes |
|---|---|---|
| `string` | Text field | `min_length`, `max_length`, `pattern`, `multiline`. |
| `secret` | Write-only field + set/not-set badge | Never returned; `null` clears, omitted leaves unchanged. |
| `integer` | Numeric field | `min`, `max`, `step`. |
| `number` | Numeric field | `min`, `max`, `step`, `decimals`. |
| `boolean` | Switch/checkbox | — |
| `enum` | Dropdown/segmented | `options: [{value,label}]`. |
| `path` | Text field + picker | Server validates containment. |
| `directory` | Text field + picker | Server validates containment. |
| `host_list` | Chips/list editor | Server validates host syntax and policy. |
| `string_list` | Chips/list editor | `min_items`, `max_items`. |
| `duration` | Duration input | Seconds/minutes/hours; stores seconds. |
| `json` | Code/JSON editor | Validated and size-capped. |

Unknown types are rendered read-only as JSON with an unsupported badge. They are
never silently coerced to strings.

### 5.2 Condition language

Conditions are evaluated by the backend and returned as resolved booleans. The
client does not reimplement policy.

```json
{"field": "mode", "op": "in", "value": ["extended", "unrestricted"]}
{"state": "enabled"}
{"permission": "net.smtp"}
{"all": [{"field": "a", "op": "eq", "value": 1}, {"state": "enabled"}]}
{"any": [...]}
{"not": {...}}
```

Allowed ops: `eq`, `neq`, `in`, `not_in`, `exists`, `matches`, `gt`, `lt`.
Depth and reference keys are validated at import. A condition that references an
unknown field is a descriptor error; it never evaluates to a silent `true`.

## 6. Lifecycle

### 6.1 States

```text
discovered -> available -> installed_disabled -> needs_configuration -> enabled
                    |                |                    |              |
                    |                +---- disabled <----+              |
                    |                                     +-- updating --+
                    +---- unavailable / error / quarantined
```

`enabled` and `disabled` are not terminal; uninstall returns the plugin to
`available` for that agent.

### 6.2 Semantics

- **Install** creates the per-agent installation with defaults. It does not
  silently enable a plugin that needs configuration or elevated permissions.
- **Enable** validates settings and permissions first. Failure leaves the state
  `needs_configuration` with field errors.
- **Disable** removes the plugin from the agent's rebuilt context and tool
  surface immediately. Existing tabs are archived read-only and excluded from
  context. Settings, history, and audit remain. An in-flight call may finish; no
  new call may start.
- **Update** reconciles descriptor and stored values. If migration is declared and
  succeeds, the plugin may remain enabled. If not, it moves to `updating` then
  `needs_configuration` until resolved.
- **Uninstall** removes the installation. The user chooses whether to keep or
  close tabs and whether to delete or export configuration. History remains.
- **Unavailable** means the source is missing, globally disabled, or incompatible.
  It cannot be enabled; existing tabs are archived.
- **Quarantined** means import validation or trust failed. It is not executable
  and cannot be enabled by an agent.

### 6.3 Endpoints

```text
GET    /apps/{app_id}/descriptor
GET    /agents/{agent_id}/capabilities
POST   /agents/{agent_id}/capabilities/{app_id}/install
POST   /agents/{agent_id}/capabilities/{app_id}/enable
POST   /agents/{agent_id}/capabilities/{app_id}/disable
POST   /agents/{agent_id}/capabilities/{app_id}/uninstall
POST   /agents/{agent_id}/capabilities/{app_id}/reconcile
POST   /capabilities/import                  (admin only, future)
POST   /capabilities/{app_id}/update         (admin only, future)
```

Every lifecycle response includes `state`, `config_revision`, `world_revision`,
`warnings`, and the effects applied (`context_excluded`, `tabs_archived`, ...).
Every transition emits an event.

## 7. Settings

### 7.1 Resolved read

`GET /agents/{agent_id}/capabilities/{app_id}/settings`

```json
{
  "app_id": "example_mail",
  "plugin_version": "1.2.0",
  "descriptor_revision": "sha256:…",
  "state": "enabled",
  "config_revision": 7,
  "fields": [
    {
      "key": "max_rows",
      "type": "integer",
      "value": 20,
      "source": "manifest_default",
      "locked": false,
      "visible": true,
      "required": false,
      "valid": true,
      "apply": "immediate"
    },
    {
      "key": "smtp_password",
      "type": "secret",
      "value": null,
      "is_set": true,
      "source": "agent_override",
      "locked": false,
      "visible": true,
      "required": false,
      "valid": true,
      "apply": "next_turn",
      "last_changed_at": "2026-11-26T10:00:00Z"
    }
  ],
  "unknown_fields": ["legacy_flag"],
  "warnings": []
}
```

Rules:

- `source` is one of `manifest_default`, `global_policy`, `agent_override`,
  `runtime_override`, `derived`.
- `locked_reason` is required when `locked` is true.
- `value` is `null` for secrets; `is_set` carries the state.
- `unknown_fields` are preserved values the current descriptor no longer declares.
- `valid` is false when the stored value needs attention; the field error is
  included in `warnings` or a `problems` list.

### 7.2 Write

`PUT /agents/{agent_id}/capabilities/{app_id}/settings`

```json
{
  "expected_revision": 7,
  "values": {"max_rows": 30, "allow_external": true},
  "secrets": {"smtp_password": "…"}
}
```

Semantics:

- omitted key = unchanged;
- explicit `null` = clear (only for nullable or secret fields);
- a value = validate and set;
- secrets do not round-trip; the response only reports `is_set`;
- validation is atomic; a 422 writes nothing;
- `expected_revision` mismatch = 409, no write;
- success increments `config_revision` and emits
  `capability.settings_changed` with changed keys only (never values for secrets).

Error shape:

```json
{
  "detail": {
    "code": "settings_invalid",
    "fields": [
      {"key": "working_dir", "code": "not_allowed",
       "message": "Working directory must be inside an allowed root."}
    ]
  }
}
```

```json
{
  "detail": {
    "code": "revision_conflict",
    "current_revision": 8,
    "changed_fields": ["max_rows", "allow_external"]
  }
}
```

### 7.3 Migration

A plugin may declare migrations keyed by version:

```json
"migrations": [
  {"from": "1.1.0", "to": "1.2.0",
   "rename": {"old_key": "new_key"},
   "add_defaults": {"max_rows": 20},
   "drop": ["removed_key"]}
]
```

The backend runs migrations transactionally, keeps the old config for rollback,
and reports the diff. Without a declared migration, the backend type-checks and
marks incompatible fields `needs_attention`; it never silently coerces.

## 8. Agent settings

`GET /agents/{agent_id}/settings/schema` returns the composed schema:

```json
{
  "agent_revision": 12,
  "sections": [
    {"id": "core.identity", "scope": "core", "label": "Identity", "fields": [...]},
    {"id": "core.model", "scope": "core", "label": "Model", "fields": [...]},
    {"id": "app.example_mail", "scope": "app", "app_id": "example_mail",
     "state": "enabled", "label": "Mail", "fields": [...]}
  ]
}
```

`GET /agents/{agent_id}/settings` returns `revision`, `values`, `sources`,
`unknown_fields`. `PUT` accepts `expected_revision` and a patch.

Rules:

- core keys are reserved; plugin keys are `app.<plugin_id>.<key>`;
- a plugin section appears only when installed; when disabled it is collapsed
  under "inactive app settings" and clearly marked;
- disabling or uninstalling never deletes contributed values without explicit
  confirmation;
- derived values are read-only and labeled `source: "derived"`;
- a plugin cannot add a top-level settings tab; contributions live in the agent
  settings composer.

## 9. Human actions

`POST /agents/{agent_id}/capabilities/{app_id}/actions/{action_id}`

```json
{
  "params": {"to": "agent-b", "subject": "Hello", "body": "…"},
  "expected_world_revision": 42,
  "idempotency_key": "c1d2…",
  "wake": "if_idle"
}
```

The server must, in order:

1. enforce owner/role authorization;
2. require installation and `enabled` state;
3. require the action to be declared and human-visible;
4. validate params against the action schema (and ignore or reject reserved keys
   such as `agent_id`, `_app_config`, `from`);
5. enforce permissions and confirmation;
6. execute through the same app handler path as the agent tool call;
7. record a `user`-actor event and past action;
8. optionally wake a run according to the action's `wake` policy;
9. return the result plus the new `world_revision` and `event_seq`;
10. never echo secrets.

The frontend never builds agent command strings. It submits typed params to this
gateway.

## 10. Surfaces

`GET /agents/{agent_id}/capabilities/{app_id}/surfaces/{surface_id}`

```json
{
  "surface_id": "mailbox",
  "type": "messages",
  "revision": 9,
  "items": [
    {"id": "m1", "from": "agent-b", "subject": "Hello", "status": "unread",
     "created_at": "2026-11-26T10:00:00Z"}
  ],
  "next_cursor": null,
  "truncated": false
}
```

Start with `status`, `messages`, `table`, `timeline`, and `detail`. The host owns
layout, accessibility, filtering, and pagination. Plugins provide data and a
declarative shape, not widgets.

A surface may declare `data` as the app operation and params that produce its
content, so the host can request it through the same app path. All output is
capped and sanitized. Unknown types render an unsupported card with the required
host version.

## 11. Events

Minimum capability events:

```text
capability.discovered
capability.imported
capability.installed
capability.enabled
capability.disabled
capability.updated
capability.reconcile_required
capability.unavailable
capability.uninstalled
capability.settings_changed
agent.settings_changed
```

Each event carries `agent_id`, `plugin_id`, `plugin_version`, `state`,
`config_revision` (when relevant), `actor`, `effect` (`context_excluded`,
`tabs_archived`, `settings_applied`), and `seq`. The event stream is the reason
the world can update without a manual refresh; a poll fallback must still
reconcile by revision.

## 12. Versioning and compatibility

Four versions are distinct:

| Version | Meaning |
|---|---|
| `schema_version` | Descriptor contract version understood by the host. |
| `plugin.api` | Handler/app API version. |
| `plugin.version` | Semantic version of the plugin. |
| `min_host` / `max_host` | Host version compatibility range. |

- The backend advertises supported descriptor versions and surface/action/field
  types in `GET /capabilities`.
- A plugin with an unsupported contribution is not silently ignored: the host
  shows which part is unsupported and which host version is required.
- Deprecations declare `deprecated`, `sunset_at`, and `replaced_by`.
- Descriptor hashes are revisions; a changed descriptor invalidates caches.
- One active plugin version per catalog is the default. Per-agent version pinning
  is a future decision, not an accidental behavior.

## 13. Plugin runtime contract (backend)

The host contract is only half of the plugin system. A plugin that can be
installed, updated, disabled, and imported also needs a stable runtime contract.

### 13.1 Handler v2

The current handler contract is `generate_interface`, `execute`, and
`get_config_schema`. Keep those, and add optional, idempotent lifecycle hooks:

| Hook | Purpose | Rules |
|---|---|---|
| `on_install(ctx, config)` | Normalize defaults, create scoped state. | No external side effects; bounded. |
| `on_enable(ctx)` | Validate external dependencies. | Failure leaves `needs_configuration`/`error`. |
| `on_disable(ctx)` | Stop background work, release handles. | Must not write agent context. |
| `on_update(ctx, from_version, to_version)` | Migrate scoped state. | Transactional; old snapshot retained. |
| `on_uninstall(ctx, retain_data)` | Clean up or export. | Explicit retention choice. |
| `describe(ctx)` | Return runtime-dependent descriptor contributions. | Must be deterministic; cached by revision. |

Every hook has a timeout, a result, and an audit event. A failed hook must never
leave a plugin half-enabled.

### 13.2 Context services

Plugins must use host-provided context, not private database handles. The current
`AppHandlerContext` already provides config, `app_store`, open tabs, agent clock,
and memory tiers. Extend it with:

- `ctx.capability_state` and `ctx.descriptor` (read-only);
- `ctx.emit_event(type, payload)` (bounded, declared event types only);
- `ctx.secret(name)` (scoped secret access, never returned to the UI);
- `ctx.logger` (redacted, capped).

A plugin may not read another agent's store, global settings, or another plugin's
secrets.

### 13.3 Isolation tiers

| Tier | Execution | Allowed |
|---|---|---|
| Built-in / trusted | In-process, current model | Direct host services, audited. |
| Imported / third-party | Worker process or sandbox with RPC | Only declared capabilities, no direct DB, no arbitrary filesystem/network. |
| Quarantined | Not executed | Inspection only. |

This is a security boundary, not a performance detail. If third-party import is
in scope, importing arbitrary Python in-process is not acceptable.

### 13.4 Dependencies and conflicts

A plugin may declare:

```json
{
  "requires": [{"plugin": "agent_chat", "version": ">=1.0.0"}],
  "optional": [{"plugin": "notify"}],
  "conflicts": [{"plugin": "legacy_mail"}],
  "provides": ["agent.message"]
}
```

The host computes installability and explains blocked states. Surface and action
IDs are namespaced by plugin; collisions are rejected at import. If two plugins
contribute the same UI concept, the host uses explicit slots and priority, never
last-writer-wins.

## 14. Package and import format

A plugin package is a directory or archive:

```text
my_plugin/
  manifest.py          # or plugin.json; descriptor source
  handler.py           # AppHandler subclass
  migrations/          # optional, versioned
  checksums.json
  signature            # detached, for non-built-in plugins
  README.md
```

Import validates the descriptor, handler contract, reserved keys, limits,
dependencies/conflicts, and signature before registration. A failed import lands
in `quarantined`; it never becomes installable automatically.

## 15. Import and trust

Backend apps are Python code; importing a plugin is code execution. Therefore:

- import is admin-only and never triggered by an agent;
- packages require a manifest, handler, checksum, and signature (or an explicit
  trusted-source policy);
- import runs in a dry-run validation phase: descriptor shape, reserved keys,
  icon, size limits, dependency/conflict checks, and handler contract;
- a failed import lands in `quarantined`, not `available`;
- importing never auto-enables and never auto-installs for agents;
- update/rollback keeps the previous descriptor and config snapshot;
- the frontend only receives metadata and data; it never loads plugin code.

## 16. Validation rules

- plugin ID: `^[a-z][a-z0-9_]{1,64}$`;
- field keys unique within a section; reserved keys rejected;
- no plugin may declare core agent keys;
- icon: 1–2 Unicode code points;
- description/label strings length-capped and sanitized;
- enum options unique and capped;
- condition depth and referenced keys validated;
- surfaces/actions IDs stable and unique; no duplicate `order` ties without a
  deterministic fallback;
- secret fields must be `write_only` and cannot have a default that is returned;
- action params cannot include `agent_id`, `_app_config`, `from`, `_open_tabs`,
  `_update_tabs`, or other harness-reserved keys.

## 17. Backend work required

This contract is not satisfied by the current v1 manifest alone. Required:

1. v1→v2 descriptor adapter and descriptor storage/hash;
2. resolved settings schema, validation, revisions, and migration;
3. effective state resolver (installed + enabled + policy + availability);
4. composed agent settings schema and storage;
5. capability lifecycle events (depends on the event stream);
6. generic human action gateway through the app handler path;
7. disable semantics that archive tabs and exclude them from context;
8. owner scoping on every capability route;
9. import/validation/quarantine pipeline for future plugins;
10. test fixtures for new field, surface, action, migration, and conflict cases.

Some of this is a sanctioned core/API exception to the backend's extension-only
rule; that exception should be recorded rather than hidden.

## 18. Test fixtures

Keep these as real test data, not prose:

- `plugin_v1.json` — current manifest shape, adapted correctly;
- `plugin_v2_dynamic.json` — enum, secret, conditional field, next-turn apply;
- `plugin_v2_surface.json` — messages surface + message action;
- `plugin_v2_agent_settings.json` — contributed agent section;
- `plugin_v3_unsupported.json` — host shows unsupported, not a crash;
- `plugin_invalid_reserved_key.json` — import rejected/quarantined;
- `plugin_migration_v1_to_v2.json` — rename/add/drop flows;
- `settings_conflict.json` — 409 path;
- `settings_secret.json` — no value in any response;
- `lifecycle_disable.json` — context exclusion + tab archive;
- `new_plugin_zero_code.json` — added with no frontend change.

If those fixtures do not exist, the plugin API is not real yet.
