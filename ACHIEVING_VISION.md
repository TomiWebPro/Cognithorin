# Achieving the Cognithorin Vision

Status: working design, not normative. [`VISION.md`](./VISION.md) wins on intent.
The plugin contract is specified in
[`CAPABILITY_PLUGIN_API.md`](./CAPABILITY_PLUGIN_API.md).

This document exists because the dynamic parts are where the vision is easiest to
fake. A hardcoded dashboard that happens to work for today's 75 apps is not the
vision. The target is a **capability host**: the backend owns plugins, and
Cognithorin renders, configures, and operates them without knowing their names.

## 1. The shift: from app switchboard to capability host

Today the backend already behaves like a plugin system:

- an app is a directory with `manifest.py` and `handler.py`;
- discovery is automatic (`scan_apps_directory`, `scan_app_handlers`);
- the catalog is global, while installation and enablement are per agent;
- each installation has its own config JSON;
- `open_app` and execute already enforce installed + enabled.

The frontend does not yet behave like a host:

- `lib/settings/settings_screen.dart` has a fixed 10-tab controller;
- `lib/settings/tabs/apps_tab.dart` is a ~1,700-line tab with a monolithic config
  dialog. It supports many field types, but has no capability descriptor model,
  conditional fields, revision/conflict handling, lifecycle state matrix, or
  secret set/clear semantics;
- the agent settings form is a fixed set of fields;
- `AgentWorldScreen` is a read-only tabs/context observer, not the composed world
  (no status/run, memory, time, alarms, installed-app, or capability panes);
- there is no capability registry, descriptor model, generic action gateway, or
  world surface composer;
- any new descriptor-driven field type, surface, action, lifecycle state, or
  permission view still requires central UI code.

The refactor is therefore not "make the apps tab prettier". It is:

1. **Descriptor layer** — normalize backend manifests into a versioned capability
   descriptor.
2. **Registry layer** — global catalog + per-agent effective state, revisions, and
   lifecycle events.
3. **Renderer layer** — generic settings forms, surfaces, and actions driven only
   by descriptors.
4. **Execution layer** — one human action gateway that reuses the agent's app path.
5. **World layer** — fixed core panes plus capability-contributed surfaces.

Backend behavior that must change for the dynamic model to be honest:

| Current behavior | Why it breaks the model | Needed behavior |
|---|---|---|
| `install_app` inserts `is_enabled = 1`. | Install silently activates an app, including one with missing required config. | Install creates a disabled/`needs_configuration` installation; enable is explicit and validated. |
| `refresh_interface` and context assembly do not filter on enablement. | A disabled app's existing tabs can remain in the rebuilt context. | Disable archives tabs and excludes them from context immediately. |
| `set_app_config` stores arbitrary JSON. | No field validation, no revisions, no conflict handling, no secret rules. | Resolved schema, atomic validation, `config_revision`, write-only secrets. |
| `scan_apps_directory` overwrites metadata on change. | A manifest change can silently invalidate stored config. | Descriptor version/hash + migrations + `needs_configuration`. |
| `_manifest_from_module` / `_manifest_to_json` use a fixed field whitelist. | New descriptor fields (`ui`, `permissions`, `migrations`, `agent_settings`) would be silently dropped. | Preserve the full descriptor JSON; validate known shape; keep a v1 adapter. |
| `POST /apps` does not copy `config_schema` from the payload. | API-registered apps lose their settings schema. | Accept and validate the full descriptor on registration. |
| `config_schema` is a flat list with minimal metadata. | No conditional fields, secret state, apply timing, groups, or UI actions. | Descriptor v2 with typed fields and host hints. |
| There are no capability lifecycle events. | The world cannot react without polling or a full refresh. | `capability.*` events with revision and effect. |
| `POST /apps` registers metadata only. | There is no real package import, validation, or quarantine. | Package import with descriptor validation, signature, dry run. |
| The runner gates installed/enabled apps, but there is no human action route. | The UI has no parity path for capability actions. | Generic action gateway through the same handler path. |

Most of this is a capability/API layer, not app logic. It is a sanctioned
core/API exception to the backend's extension-only rule; record the exception
instead of hiding it in a series of one-off patches.

Rule of thumb: **if the string `agent_mail` or `terminal` appears in central
client code, the design has regressed.** App IDs belong in tests, fixtures, and
the backend manifest, not in `lib/`.

### Current code seams

| Current file | Limit | Target |
|---|---|---|
| `lib/settings/settings_screen.dart` | Fixed 10-tab controller; adding an app means considering a new tab. | Stable core tabs + a Capabilities browser; plugin settings live inside capability/agent detail. |
| `lib/settings/tabs/apps_tab.dart` | Monolithic config dialog with no descriptor model, conditional fields, revision/conflict handling, lifecycle state matrix, or secret set/clear semantics. | Descriptor-driven capability browser + dynamic settings form. |
| `lib/settings/tabs/agents_tab.dart` | Fixed agent fields; no plugin-contributed sections. | Composed agent settings (core + plugin contributions). |
| `lib/dashboard/dashboard_screen.dart` + `agent_world_screen.dart` | Fleet plus a read-only tabs/context observer; no status/run, memory, time, alarms, installed-app, or capability panes. | Fleet attention view + composed world shell with core and capability panes. |
| `lib/services/api_service/app_service.dart` | Typed install/enable/config calls; no descriptor/state/revision model. | `CapabilityService` plus a generic action gateway. |
| `lib/services/data_preloader.dart` | Fixed prefetch groups. | Registry-driven prefetch from capability descriptors and states. |
| `lib/services/cache_service.dart` | Session invalidation exists, but entries have no capability revision. | Cache keyed by session + descriptor/config/world revision. |
| `lib/services/api_service/models.dart` | App records mirror the current database rows only. | Descriptor, resolved settings, lifecycle state, surface, and action models. |

The network/auth/encryption layer is an asset; keep it. The refactor is about
putting a capability layer between that transport and the UI, not rewriting
`ApiClient`.

### Architecture at a glance

```text
Cognithor backend
  apps/<id>/manifest.py + handler.py
            │
            ▼
  descriptor + effective state + settings validation + action gateway
            │
            ▼   HTTP + capability events
Cognithorin host
  CapabilityRegistry ──► descriptors, states, revisions
        │                         │
        ▼                         ▼
  DynamicSettingsForm       WorldComposer / SurfaceHost
        │                         │
        └──────► ActionGateway ◄──┘
                       │
                       ▼
            same app handler path as the agent
```

### Anti-patterns

- an `if (appId == '...')` branch in `lib/`;
- a settings tab or navigation entry per app;
- a Dart model or screen per app;
- client-side defaults, validation, or permission rules;
- app-specific secret handling;
- hiding an unsupported descriptor instead of explaining it;
- silently keeping a disabled app's tabs in the agent context;
- refetching the whole capability catalog after every toggle instead of applying
  a revision/event delta;
- auto-enabling an app on install;
- dropping unknown fields during an update.

## 2. Vocabulary

| Term | Meaning |
|---|---|
| **Plugin / capability** | A backend app (`manifest.py` + `handler.py`) that contributes one or more capabilities. |
| **Catalog** | The global set of discovered or imported plugins. |
| **Installation** | The per-agent binding (`agent_apps` row) of a plugin. |
| **Enablement** | Whether the installation is active for the agent. |
| **Configuration** | Per-installation settings (`agent_apps.config`). |
| **Agent settings** | Per-agent settings, either core or contributed by an enabled plugin. |
| **Descriptor** | The versioned, declarative metadata a plugin exposes to the host. |
| **Surface** | A declarative world pane contributed by a plugin. |
| **Action** | A declarative human-invokable operation contributed by a plugin. |
| **Effective state** | The resolved result of catalog + installation + policy + runtime. |
| **Revision** | A monotonic version used to detect stale reads and concurrent writes. |

"Capability" is the product word. "App" remains the backend storage word. They
refer to the same unit.

## 3. Sources of truth

| Fact | Owner | Notes |
|---|---|---|
| Plugin exists and is available | Backend catalog | Never inferred from the client's app list. |
| Plugin installed for agent | `agent_apps` | Per agent. |
| Plugin enabled | `agent_apps.is_enabled` | Distinct from installed. |
| Installation config | `agent_apps.config` | JSON, validated against the descriptor. |
| Agent core settings | `agents` table | Fixed core schema. |
| Agent app-contributed settings | Backend settings composition | Namespaced by app. |
| Global policy / locks | Backend policy | May tighten, never loosen. |
| Runtime state | Runner/services | Read-only and time-sensitive. |
| UI preferences (pins, layout) | Client | Never capability truth. |

The client may cache, but every cache entry is keyed by the session and a
revision. A stale entry must be visibly stale or refreshed, never silently
authoritative.

## 4. Lifecycle and world effects

### 4.1 States

| State | In catalog | Installed | In agent context | Can execute | Settings |
|---|---|---|---|---|---|
| Available | yes | no | no | no | catalog preview only |
| Installed, disabled | yes | yes | no | no | inspect + edit |
| Needs configuration | yes | yes | no | no | inspect + edit |
| Enabled | yes | yes | yes | yes | inspect + edit |
| Unavailable | yes | yes/no | no | no | inspect, read-only |
| Updating | yes | yes | previous state until reconciled | no during migration | migration view |
| Error / quarantined | yes | yes/no | no | no | inspect + repair |

### 4.2 Transitions and effects

| Transition | Effect on agent context | Effect on open tabs | Effect on settings | Event |
|---|---|---|---|---|
| Install | none until enabled | none | defaults created | `capability.installed` |
| Enable | included on next rebuild | none | revalidated first | `capability.enabled` |
| Disable | excluded on next rebuild; in-flight call may finish | archived read-only, excluded from context | preserved, marked inactive | `capability.disabled` |
| Configure | applies per field (`immediate`, `next_turn`, `restart`) | existing tabs may need refresh | revision increments | `capability.settings_changed` |
| Update manifest | blocked until reconciled | archived if schema-breaking | migrated or `needs_configuration` | `capability.updated` |
| Uninstall | excluded immediately | archived; user chooses keep/close | deleted after confirmation | `capability.uninstalled` |
| Source missing / global disable | excluded | archived | read-only | `capability.unavailable` |
| Re-enable | included after validation | archived tabs stay archived unless the user reopens | revalidated | `capability.enabled` |

Decisions to keep consistent:

- **Install is not enable.** A new installation starts disabled unless the plugin
  is zero-config and policy explicitly allows auto-enable.
- **Disable is not delete.** History, settings, and audit remain.
- **Disable is immediate for new calls.** A currently executing call may finish;
  the host must not start another. Cancellation is a separate explicit action.
- **Archived tabs are visible but inert.** They are excluded from the agent's
  rebuilt context and cannot execute; the user can inspect or close them.
- **Re-enable does not resurrect old tabs automatically.** The user reopens what
  they need; this avoids surprising context growth.

## 5. Dynamic settings

### 5.1 What makes a setting dynamic

A setting is dynamic when any of these can change without a frontend release:

- the field exists or is visible;
- the field is required;
- the field's type, options, range, or pattern;
- the field's default;
- the field's effective value;
- the field is locked by policy;
- the field is secret and only its set/unset state is readable;
- when the value applies;
- whether the stored value is valid for the current plugin version.

The host must not evaluate business rules locally. The backend returns a
**resolved schema** for the current agent, plugin state, and policy. The client
renders it.

### 5.2 Resolution order

For installation settings:

1. plugin manifest default;
2. global policy (may lock or tighten);
3. per-agent installation override;
4. temporary runtime override (if supported, never persisted).

For agent settings:

1. core default;
2. plugin-contributed default;
3. global policy;
4. agent override;
5. runtime/derived value (read-only).

Every resolved field carries `value`, `source`, `locked`, `locked_reason`,
`visible`, `required`, `valid`, `apply`, and `is_set` for secrets. "Effective
value" without "where it came from" is not enough.

### 5.3 Validation

- Server-side validation is authoritative.
- Validation is all-or-nothing: one invalid field means no partial save.
- Errors identify the field key and a human-readable reason.
- Cross-field validation is a backend concern (for example, a working directory
  must be inside an allowed root).
- Unknown fields from older versions are preserved and reported, never silently
  dropped.
- A type change that cannot be migrated moves the plugin to **needs
  configuration**; it does not coerce silently.
- Secret fields are validated for presence/length but never echoed.

### 5.4 Revisions and concurrency

- Every installation has a `config_revision`.
- Every agent has an `agent_settings_revision`.
- Every world snapshot has a `world_revision` and `last_event_seq`.
- Writes carry `expected_revision`; a mismatch returns `409` with the current
  revision and field-level differences (never secret values).
- The client never resolves a conflict by silently overwriting. It shows what
  changed and lets the user merge, reload, or retry.

### 5.5 Apply timing

Each field or plugin declares one of:

- `immediate` — next action sees it;
- `next_turn` — next rebuilt context sees it;
- `restart` — plugin/host reload required;
- `enable` — stored now, applied only when enabled;
- `never` — read-only/derived.

The UI shows a badge such as "applies next turn" or "restart required". A setting
that is saved but inactive must say so.

## 6. Agent settings are composed

Agent settings have two layers:

1. **Core sections** — identity, model, context window, memory visibility, status.
   Fixed and versioned by the backend.
2. **Plugin contributions** — optional sections declared by installed plugins.
   Namespaced as `app.<plugin_id>.<field>`.

Rules:

- A contribution appears only when its plugin is installed. When disabled, its
  section is collapsed under "inactive app settings" so values remain inspectable
  but clearly do not apply.
- Core keys are reserved; a plugin cannot shadow them.
- Derived values (effective model, context usage, capability availability) are
  read-only and labeled.
- Uninstalling a plugin asks before deleting its contributed values.
- The settings screen is composed from the backend schema, not a fixed set of
  tabs per app.

## 7. World composition and navigation

### 7.1 Fixed core, dynamic edges

Core panes keep stable positions:

- Overview / current run;
- Live lane;
- Tabs and rebuilt context;
- Memory (notes, diary, past actions);
- Time and schedule (core clock + alarms);
- Capabilities (installed/enabled/available);
- History.

Capability panes are additions, not replacements. They appear only while their
plugin is enabled. A stable "Capabilities" shelf lists all installed plugins and
their states, so nothing silently disappears.

### 7.2 Surface and action types

Start with a small declarative vocabulary:

| Type | Use |
|---|---|
| `status` | Key/value health or summary cards. |
| `messages` | Threaded mailbox/list with read state. |
| `table` | Capped rows/columns, sorting/filtering by host. |
| `timeline` | Ordered events with timestamps and actors. |
| `detail` | Sections of labeled values. |
| `form` | Generic action parameters. |
| `message` | Composer action for communication plugins. |
| `button` | Single confirmed action. |

Unknown surface or action types produce an explicit "unsupported by this client"
state with the required host version, not a crash and not a blank pane. Plugins
never ship arbitrary HTML, JavaScript, or executable UI.

### 7.3 Navigation is dynamic but predictable

- Core navigation is fixed.
- Capability surfaces use a stable order from the descriptor, falling back to
  plugin ID.
- Pinned surfaces persist per user and agent.
- Enabling a plugin may reveal a pinned placeholder; disabling it leaves a
  disabled placeholder only if the user pinned it. Otherwise it disappears with a
  one-time notice and a history entry.
- There is no top-level settings tab per app. Plugins live under a Capabilities
  browser and inside the Agent World; agent-contributed settings appear in the
  agent settings composer.

## 8. Backend API shape (sketch)

See `CAPABILITY_PLUGIN_API.md` for payloads. The minimum surface:

| Endpoint | Purpose |
|---|---|
| `GET /capabilities` | Host contract versions, supported field/surface/action types. |
| `GET /apps/{app_id}/descriptor` | Versioned capability descriptor. |
| `GET /agents/{agent_id}/capabilities` | Catalog + installation + effective state. |
| `GET /agents/{agent_id}/capabilities/{app_id}/settings` | Resolved schema + effective values + revision. |
| `PUT /agents/{agent_id}/capabilities/{app_id}/settings` | Validate + save with `expected_revision`. |
| `POST /agents/{agent_id}/capabilities/{app_id}/enable` | Validate then enable. |
| `POST /agents/{agent_id}/capabilities/{app_id}/disable` | Disable and archive tabs. |
| `POST /agents/{agent_id}/capabilities/{app_id}/uninstall` | Uninstall with retention choice. |
| `POST /agents/{agent_id}/capabilities/{app_id}/reconcile` | Resolve an update/schema change. |
| `GET /agents/{agent_id}/settings/schema` | Composed core + plugin sections. |
| `GET/PUT /agents/{agent_id}/settings` | Agent settings with revision. |
| `POST /agents/{agent_id}/capabilities/{app_id}/actions/{action_id}` | Human action through the same app path. |
| `POST /capabilities/import` | Future: admin-only plugin import with validation/quarantine. |

Capability lifecycle and settings changes must appear in the event stream with
actor, revision, and effect. A UI that learns about a disable only on the next
manual refresh is not the vision.

## 9. Frontend refactor map

Suggested modules:

```text
lib/capabilities/
  models/capability_descriptor.dart
  models/capability_state.dart
  models/settings_schema.dart
  capability_registry.dart
  capability_events.dart
  settings/dynamic_settings_form.dart
  actions/action_gateway.dart
  actions/action_form.dart
  world/world_composer.dart
  world/surfaces/status_surface.dart
  world/surfaces/messages_surface.dart
  world/surfaces/table_surface.dart
  world/surfaces/timeline_surface.dart
  world/surfaces/detail_surface.dart
  widgets/disabled_state.dart
  widgets/unsupported_state.dart
```

Migration order:

1. Add descriptor/state models and a registry fed by existing `/apps` and
   `/agents/{id}/apps` endpoints.
2. Replace `apps_tab.dart`'s per-field form with a generic renderer; keep the old
   behavior behind the new renderer until parity is proven.
3. Add a Capabilities browser with states, settings, and "why inactive" reasons.
4. Compose agent settings from a backend schema; fall back to the current fixed
   form if the endpoint is unavailable.
5. Add the world shell and capability surfaces.
6. Add the action gateway for communication capabilities first.
7. Delete app-specific code paths and add a test that fails if central code
   references a plugin ID.

Caching:

- cache descriptors by `(app_id, version, descriptor_hash)`;
- cache effective states by `(session, agent_id, world_revision)`;
- invalidate on capability events and session changes;
- never cache a secret value because it is never sent.

## 10. The dynamics checklist

Every dynamic value, state, or surface must answer these before it is built:

1. **Truth** — what is the single source of truth?
2. **States** — what states can it be in, and are they all renderable?
3. **Authority** — who may change it (owner, admin, policy, nobody)?
4. **Trigger** — what causes recomputation?
5. **Apply** — immediate, next turn, restart, or only when enabled?
6. **Blast radius** — what happens to context, tabs, settings, history, and
   in-flight work?
7. **Propagation** — how does the client learn (event, revision, capability
   descriptor, poll fallback)?
8. **Staleness** — what if the client is offline or the event was missed?
9. **Concurrency** — what if two users or two devices edit at once?
10. **Evolution** — what if the schema or plugin version changes underneath it?
11. **Validation** — where is it enforced, and is it atomic?
12. **Secrecy** — what must never cross the API, and how is redaction shown?
13. **Audit** — who did what, to which scope, and when?
14. **Fallback** — what if the client does not understand the type or version?
15. **Explanation** — what does the user see when it is unavailable, locked, or
    inactive?
16. **Test** — how is this proven without the old app-specific code?

If a dynamic feature cannot answer these, it is not ready to be built.

## 11. Edge cases to decide explicitly

- **Install with missing required config**: create installation in
  `needs_configuration`, do not enable, show exact missing fields.
- **Disable during a run**: current call may finish; no new calls; context
  rebuild excludes it; event records the transition.
- **Delete an app source while installed**: mark `unavailable`, keep installation
  and history, disable execution, allow uninstall.
- **Plugin update adds a required field**: `needs_configuration`; do not enable
  until supplied.
- **Plugin update removes a field**: preserve the old value in a legacy section,
  show it read-only, offer prune.
- **Plugin update changes a field type**: migrate if declared; otherwise
  `needs_configuration` with a field-level error.
- **Two users edit the same config**: 409 with revision, no silent overwrite.
- **Unknown surface type**: render `unsupported_state` with the host version
  requirement; do not blank the world.
- **Unknown field type**: render read-only JSON, not a text box that corrupts data.
- **Global policy locks a field**: show the effective value and lock reason.
- **Secret is set by another device**: show `is_set` and `updated_at`, never the
  value.
- **Agent is deleted**: uninstall bindings, archive audit; confirm before deleting
  plugin-contributed values.
- **Per-agent plugin version** (future): decide global-version-with-staged-rollout
  versus per-agent pinning before importing third-party plugins.

## 12. Delivery phases

### P0 — capability registry and dynamic settings

- descriptor adapter for current v1 manifests;
- resolved settings schema with field metadata, validation, revisions;
- generic settings renderer (all current field types);
- capability browser with install/enable/disable/configure;
- disabled/unavailable state rendering;
- tests: synthetic descriptor with a new field renders without frontend code.

### P1 — lifecycle semantics and agent settings

- disable archives tabs and excludes context; re-enable revalidates;
- update/reconcile flow and legacy fields;
- composed agent settings (core + plugin contributions);
- capability lifecycle events + cache invalidation.

### P2 — world surfaces and human actions

- world composer and stable navigation;
- surface renderers (`status`, `messages`, `table`, `timeline`, `detail`);
- generic action gateway and communication composer;
- action audit as user-role events.

### P3 — plugin packages and trust

- import/update/rollback with descriptor validation;
- signature/checksum, quarantine, admin approval;
- dependency/conflict checks;
- contract tests for host/plugin version negotiation.

## 13. Test matrix

- v1 manifest → v2 descriptor adaptation;
- every field type and condition renders and validates;
- secret value never appears in any response or log;
- required field blocks enable; valid save enables;
- revision conflict returns 409 and a merge view;
- disable excludes context and archives tabs;
- re-enable revalidates and does not silently restore invalid config;
- update add/remove/retype field flows;
- unknown field/surface/action falls back safely;
- capability lifecycle events update the registry without full refresh;
- new plugin fixture works with zero frontend changes;
- human message action and agent tool call produce the same app state;
- two-user owner isolation on every capability route;
- import rejects invalid, unsigned, or quarantined packages;
- world snapshot + event replay converge without duplicate surfaces.

## 14. Open decisions

1. **Declarative UI only, or plugin-supplied UI code?** Recommendation: declarative
   only. It is portable, safe on mobile/web, and keeps the host in control.
2. **One plugin version globally, or per agent?** Recommendation: one active
   version with staged rollout; per-agent pinning only if third-party plugins
   require it.
3. **Auto-enable on install?** Recommendation: no, unless zero-config and policy
   allows it.
4. **Disabled tabs: archive or close?** Recommendation: archive read-only,
   excluded from context.
5. **In-flight call on disable: finish or cancel?** Recommendation: finish the
   current call, block new ones, expose explicit cancel.
6. **Who may import plugins?** Recommendation: admin only, signed/checksummed,
   quarantined until approved.
7. **Do plugins get top-level navigation?** Recommendation: no. Capabilities live
   in a shelf and in the world; top-level navigation stays stable.
8. **How much agent-level contribution is allowed?** Recommendation: opt-in
   `agent_settings` block with host validation and reserved core keys.
9. **What happens to plugin data on uninstall?** Recommendation: export/delete
   choice, history retained.
10. **Unknown fields: preserve or drop?** Recommendation: preserve and surface;
    dropping data on upgrade is a trust violation.

The point of this document is not to freeze every answer now. It is to make the
dynamic behavior explicit enough that "we added an app" never again means "we
edited the central UI".
