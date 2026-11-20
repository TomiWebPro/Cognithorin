# UX / app bug review (frontend test dept)

Findings observed while writing hermetic tests under `test/`. These are app
behaviours the test dept cannot fix (lib/** is read-only for this dept).
Tests lock the current, observable behaviour and reference entries here.

## 2026-11-20 — Raw backend exception strings are shown verbatim in error states

**Severity:** low  
**Location:** `lib/dashboard/dashboard_screen.dart` — `DashboardScreen._load`
(`_error = e.toString()`, line 81) and the `ErrorWithRetry` render branch
(lines 267-269); `lib/reuseable_widgets/error_with_retry.dart` — the
`Text(message)` at lines 27-31.

**Observed:** A failed `/agents/runtime` load stores the raw `e.toString()` in
`_error` and hands it straight to `ErrorWithRetry`, which renders it in a
single unbounded `Text` with no `maxLines`, `overflow` or friendly-message
formatting. For an `ApiException` the user therefore reads
`ApiException(500): <backend detail>` verbatim — including a very long detail
and embedded newlines (both confirmed to render untruncated). Other throwables
stringify raw too, so technical text can reach the screen directly. This branch
has no friendly-error layer at all (`lib/theme/app_error_message.dart` is
absent here); that work lives on the sibling `build/fe-ux` branch (commits
including `5498ae2`) and is awaiting merge into this branch.

**Expected:** Surface a clean, human-authored message for known failure classes
while keeping the full raw text available for diagnosis (e.g. in an expandable
details section) rather than as the only thing the user sees. Bound the text so
an arbitrarily long backend detail cannot blow out the error layout.

**Test impact:** `test/widget/error_message_fidelity_test.dart` locks the
current contract: a 400-character single-token detail and a multi-line detail
both render verbatim and unellipsised in the standalone widget and in the
dashboard error state, and each failed Retry re-issues the GET while keeping
the same text. When the friendly-error work merges, keep a short-summary
assertion and add an expandable-details assertion instead of the raw-verbatim
expectations.

## 2026-11-20 — A long unknown backend status overflows the dashboard agent chip

**Severity:** low  
**Location:** `lib/dashboard/agent_card.dart` — header `Row` status chip (lines
81-95) and `_statusLabel` default branch (lines 31-42).

**Observed:** The status chip is an unbounded `Container` child of the card's
header `Row` (the agent name beside it is `Expanded`). `_statusLabel` maps only
`active`/`paused`/`idle`; every other backend value is rendered verbatim. The
app talks to independently versioned self-hosted backends, so a fourth status
introduced by a version bump can be long and unbreakable (e.g. a fully-qualified
enum like `maintenance_mode_requires_an_immediate_restart_...`). Its max
intrinsic width then exceeds the `Row`, which throws a RenderFlex overflow
(a red stripe / clipped header, and a `FlutterError` in debug). Short unknown
values (e.g. `maintenance`) and long values containing spaces (which soft-wrap
to a small intrinsic width) render without overflow — so the trigger is
specifically unbreakable length, not "any unknown status". The exact full value
is still present in the widget tree in every case.

**Expected:** Bound the chip (e.g. `ConstrainedBox(maxWidth: 120)`) and give its
`Text` `maxLines: 1, overflow: TextOverflow.ellipsis` so an arbitrary backend
status can never size it past the Row; keep the full value in the detail
dialog's Status row. A fix already exists on the sibling `build/fe-flow` branch
(commit `35a67db`, "bound agent status chip against backend status drift") and
is awaiting merge into this branch.

**Test impact:** `test/widget/agent_card_status_drift_test.dart` locks the
current contract: a short unknown status and a long *breakable* one render
verbatim with no overflow, while a long unbreakable one is rendered verbatim
**and** reports a RenderFlex overflow (captured via a local `FlutterError.onError`
collector so the tripwire does not fail the suite). Once the fix is merged,
drop the captured-error assertion and assert instead that the chip is bounded
and its label ellipsised with no overflow.

## 2026-11-20 — A failed post-mutation reload leaves optimistic state with no feedback

**Severity:** medium  
**Location:** `lib/settings/tabs/notes_tab.dart` — `_createNote` (line 115),
`_viewNote` Save (line 166), `_deleteNote` (line 190);
`lib/settings/tabs/alarms_tab.dart` — `_createAlarm` (line 121),
`_cancelAlarm` (line 144); `_loadNotes` / `_loadAlarms` (lines 41-65 / 34-58).

**Observed:** After a create/edit/delete write succeeds, each tab fires a
fire-and-forget `_loadNotes()` / `_loadAlarms()` to refresh from the server.
That loader swallows every error (`catch (_) { ... setState(_loading = false) }`)
and is not awaited, so a *successful write followed by a failed reload* leaves
the optimistic state on screen with no snackbar, banner or rollback:

- Create: the dimmed `__temp_*` row stays visible (opacity 0.6) indefinitely
  and is never replaced by the real server row.
- Edit: the in-memory edited content stays on screen; the old value is not
  restored.
- Delete/cancel: the row stays removed and the empty state ("No notes" /
  "No alarms") is shown, as if confirmed.

The user cannot tell that the list is stale or that the refresh failed; the
only recovery is switching agents, which re-triggers a load. This is distinct
from the initial-load failure covered by the "Settings list tabs render a load
failure as an empty list" entry.

**Expected:** Surface the reload failure (e.g. a snackbar / error banner) and
either roll back the optimistic mutation or mark the row as unconfirmed, so a
transient backend error is not mistaken for a successfully saved change.

**Test impact:** `test/widget/optimistic_reload_failure_test.dart` locks the
current contract for both tabs: the write succeeds, the reload GET returns 500,
the optimistic state persists (dimmed temp row / edited value / removed row),
no `SnackBar` appears, and no async error escapes. Once fixed, strengthen these
to assert the visible error/retry affordance and the rolled-back or
unconfirmed row instead of the silent stale state.

## 2026-11-20 — Malformed auth response bodies have inconsistent cast edges

**Severity:** medium  
**Location:** `lib/services/api_service/auth_service.dart` — `login` (line 17)
and `getUserInfo` (line 36); `lib/services/backend_service.dart` —
`BackendConnectionService.login` (lines 380-388);
`lib/services/api_service/api_client.dart` — `_handleResponse` (line 222).

**Observed:** A 200 auth response that is well-formed JSON but the wrong
shape/type is handled three different ways, none of which is the documented
failure value:

- `AuthService.login` does `response['access_token'] as String?` but only
  catches `ApiException`. A numeric/boolean/list/object `access_token` (e.g. a
  backend regression or a proxy that returns an error object) throws a
  `TypeError` that escapes `login()` entirely — during onboarding
  `ConnectContent._login` awaits it with no try/catch, so it surfaces as an
  unhandled async error instead of "Login failed".
- `AuthService.getUserInfo` likewise only catches `ApiException`, so a 200 body
  that is a JSON array/number/string makes `ApiClient.get`'s
  `jsonDecode(...) as Map<String, dynamic>` cast throw a `TypeError` out of the
  identity probe instead of returning `null`. (An HTTP 401 with such a body is
  still collapsed to `null`, because `onUnauthorized` fires before the cast and
  the resulting `ApiException` is caught.)
- `BackendConnectionService.login` performs the same token cast inside a broad
  `catch (_)`, so the identical malformed payload is silently swallowed into a
  `null` return with no token persisted and no error surfaced to onboarding.

**Expected:** Validate the token's runtime type (or use `is String`) and return
the documented failure values — `false` from `AuthService.login`, `null` from
`getUserInfo` and `BackendConnectionService.login` — for *any* malformed body,
rather than leaking an `Error` or silently hiding it.

**Test impact:** `test/unit/auth_malformed_response_edges_test.dart` locks all
three current contracts plus two contrasts (a null token still returns `false`;
an HTTP 401 identity body still returns `null` and fires `onUnauthorized`), and
one test asserts the same `access_token: 123` payload throws from `AuthService`
but is swallowed by `BackendConnectionService`. Once fixed, flip the `throwsA`
expectations to `isFalse`/`isNull` and make the backend-login case assert an
observable error instead of a silent `null`.

## 2026-11-20 — Notes list rows are keyed by `note_id`; the tab reads `id`

**Severity:** high  
**Location:** `lib/settings/tabs/notes_tab.dart` — `_viewNote` (line 163),
`_deleteNote` (lines 184, 189, 254) and the optimistic row helpers (lines 117,
235).

**Observed:** `GET /agents/{agent_id}/notes` returns every row with a
`note_id` key and no `id` (`api_service/routers/notes_router.py` lines 34-45;
`GET /notes/{note_id}` likewise at line 80). This has been the wire shape since
2026-06-08. `NotesTab` reads `note['id']` everywhere. For a real backend note
that value is `null`, so editing interpolates the URL as `PUT /notes/null`
(wrong path, 404/422) and tapping delete evaluates `note['id'] as String`,
which throws a `TypeError` synchronously in the `onPressed` callback — no
`DELETE` is ever issued and the row stays on screen. Only the optimistic
`__temp_*` rows carry an `id`, so the existing suite (whose `noteJson()`
fixture always sets `id`) never exercises the real shape and both paths appear
to work.

**Expected:** Read the server key, e.g.
`final noteId = (note['note_id'] ?? note['id']) as String?`, and use it for the
PUT path, the DELETE path, the rollback predicate and the temp-row check.

**Test impact:** `test/widget/notes_tab_backend_contract_test.dart` feeds
backend-shaped rows (`note_id`, no `id`). It locks the current contract: an edit
PUTs to `/notes/null`, and a delete throws `TypeError` with no DELETE request.
Once fixed, invert to expect `PUT`/`DELETE /notes/n1` and no exception.

## 2026-11-20 — Note edit/delete omit the required `agent_id` query parameter

**Severity:** high  
**Location:** `lib/settings/tabs/notes_tab.dart` — `_viewNote` (line 163) and
`_deleteNote` (line 189); `lib/services/api_service/api_client.dart` — `put`
(lines 161-179) and `delete` (lines 181-197), which offer no query-parameter
argument.

**Observed:** Since commit `41e7a83` (Issue #144), the backend's bare-id note
routes `GET|PUT|DELETE /notes/{note_id}` and `POST /notes/{note_id}/extend`
declare `agent_id: str` as a **required query parameter** so row access is
scoped to the owning agent (a foreign or missing id yields 422/404). The tab
builds a path-only URL and `ApiClient.put`/`delete` have no query hook, so
every real edit or delete is rejected with FastAPI 422; the optimistic change
is rolled back and an `ApiException(422)` snackbar is shown. Notes can never be
edited or deleted against the real backend, independently of the `note_id` bug
above. The existing tab tests register routes by path only (FakeHttp ignores
the query string), so they cannot detect the omission.

**Expected:** Send the owner on every bare-id note request, e.g.
`put('/notes/$noteId?agent_id=$_selectedAgentId', ...)` and the equivalent
`delete`, or add a `queryParams` argument to `ApiClient.put`/`delete`.

**Test impact:** `test/widget/notes_tab_backend_contract_test.dart` (legacy
`id` fixtures, isolating this from the `note_id` finding) asserts the edit PUT
and delete DELETE URLs carry no `agent_id`. Once fixed, expect
`url.queryParameters['agent_id'] == 'a1'` on both.

## 2026-11-20 — Alarm cancel omits the required `agent_id` query parameter

**Severity:** high  
**Location:** `lib/settings/tabs/alarms_tab.dart` — `_cancelAlarm` (line 143);
`lib/services/api_service/api_client.dart` — `delete` (lines 181-197).

**Observed:** Since commit `75e87f5` (Issue #145), the backend's
`DELETE /alarms/{alarm_id}` declares `agent_id: str` as a required query
parameter and scopes cancellation to that owner's rows. The tab sends a bare
`/alarms/$alarmId`, so the backend answers 422; the optimistic removal at
line 146 is rolled back and an `ApiException(422)` snackbar is shown. Users can
never cancel an alarm against the real backend. `alarms_tab_test.dart`
registers `DELETE /alarms/x1` by path only, so the missing query is invisible.

**Expected:** Append the owner, e.g.
`delete('/alarms/$alarmId?agent_id=$_selectedAgentId')`, or extend
`ApiClient.delete` with a query-parameter hook.

**Test impact:** `test/widget/alarms_tab_backend_contract_test.dart` asserts
the cancel DELETE currently has no `agent_id` query parameter. Once fixed,
expect `url.queryParameters['agent_id'] == 'a1'`.

## 2026-11-20 — Password-type app config fields render unmasked

**Severity:** low  
**Location:** `lib/settings/tabs/apps_tab.dart` — `_configureApp` (lines
225-262), the config-dialog field builder.

**Observed:** The dialog special-cases only two `config_schema` types:
`boolean` becomes a `CheckboxListTile` and `integer` opts into the numeric
keyboard. Every other type — including `password` — falls through to a plain
`TextField` with no `obscureText`. The backend's data-driven apps declare real
`password` config fields (e.g. the `notify` app's `api_key`,
`apps/notify/manifest.py`), so any bearer token/secret typed there is shown in
cleartext on screen and in screenshots. `number`, `float`, `list` and `object`
fields are likewise plain text and are saved back as raw strings; that part is
benign because the handlers coerce them (`_float`, json parsing), but it means
the dialog does no client-side type validation for those fields.

**Expected:** Use `obscureText: ftype == 'password'` (ideally with a reveal
toggle) so secrets are masked, and avoid echoing an existing secret back into
the field in cleartext.

**Test impact:** `test/widget/apps_tab_config_types_test.dart` locks the real
behaviour: only `boolean` renders a checkbox, numeric keyboard is used only
for `integer`, a `password` field has `obscureText == false`, and
`number`/`list`/`object`/`password` values are saved as raw strings while
`integer`/`boolean` are typed. Once masked, invert the `obscureText`
expectation.

## 2026-11-20 — Non-object encrypted bodies leak the AES envelope to callers

**Severity:** medium  
**Location:** `lib/services/api_service/api_client.dart` — `_decryptResponse`
(lines 51-60), used by `get`, `post`, `postForm`, `put` and `delete`.

**Observed:** The plaintext is cast to `Map<String, dynamic>` inside the same
`try` that decrypts it. If a single-object endpoint ever answers with a JSON
array, scalar or `null` (a backend shape change, or a 3xx whose encrypted body
is not an object), that cast throws. Control falls into the decrypt-failure
branch, where the raw body is still a valid `{"iv","data"}` envelope — so
`_handleResponse` decodes the *envelope* and returns it as if it were the
entity. Model parsers then silently decode it into empty/default records
(e.g. `AgentRecord.fromJson(envelope)` yields `agentId == ''`, `name == ''`)
with no exception or log. This is the single-object counterpart of the
list-shape bug; `getList` at least wraps a non-list into a list, but the map
path replaces the real payload with the transport wrapper.

**Expected:** Decrypt first, keep the plaintext's runtime type, then validate
its shape *after* the status gate — throw a plain `ApiException` if a 2xx
single-object body is not a `Map`, instead of misreporting a backend contract
change as a decrypt/integrity failure. A fix exists on the sibling
`build/fe-api` branch (commit `1046461`, "report decrypted non-object bodies as
shape errors") and is awaiting merge into this branch.

**Test impact:** `test/unit/api_client_single_object_response_edges_test.dart`
locks the current contract: an encrypted array/string/null body makes `get`
return the raw iv/data map; all five single-object verbs share the fallback;
and the leaked envelope silently parses into a default `AgentRecord`. Once the
fix lands, invert those expectations to a clear `ApiException` with a
shape-error message.

## 2026-11-20 — Encrypted error statuses are accepted as data on the map path

**Severity:** high  
**Location:** `lib/services/api_service/api_client.dart` — `_decryptResponse`
(lines 51-60), contrast `getList` and `_handleResponse`.

**Observed:** `_decryptResponse` never checks `statusCode` after a successful
decryption. If an error response *is* a valid AES envelope with an object
plaintext (e.g. a 401/500 carrying `{"detail": ...}`), the decrypted map is
returned to the caller as ordinary data: no `ApiException`, no
`onUnauthorized`, and therefore no silent token recovery. This narrows the
older "Authenticated `getList` drops errors and disables 401 recovery" entry,
which states that the map path is safe because of its try/catch fallback —
that is true only for the *plaintext* error bodies the backend ships today,
not for an encrypted error envelope.

**Expected:** Run the status gate after decryption on the single-object path
too: a non-2xx body must throw `ApiException` (surfacing the decrypted
`detail`) and a 401 must fire `onUnauthorized`, regardless of whether the body
was encrypted. The status-gate work on the sibling `build/fe-api` branch
addresses this and is awaiting merge into this branch.

**Test impact:** `test/unit/api_client_single_object_response_edges_test.dart`
locks the current contract: encrypted 401/500 object bodies come back as data
with `onUnauthorized` never called, while a plaintext 401 still throws and
fires the callback. Once fixed, flip the two encrypted-error cases to expect
`ApiException` + one `onUnauthorized` call and keep the plaintext contrast as a
regression anchor.

## 2026-11-20 — Group invalidation misses the settings cache keys

**Severity:** medium  
**Location:** `lib/services/cache_service.dart` — `DataCache.invalidateGroup`
(lines 55-58), with call sites in `lib/settings/settings_screen.dart`
(lines 186, 264, 307, 470, 483, 487) and
`lib/services/data_preloader.dart` (lines 37, 44, 51).

**Observed:** Settings lists are cached under the fixed keys `settings:agents`,
`settings:providers` and `settings:apps`, each tagged with the short group name
`agents` / `providers` / `apps`. After an agent delete, provider save or app
change the shell calls `invalidateGroup('agents')` / `('providers')` expecting
the stale list to be evicted. `invalidateGroup` instead matches the literal key
prefix `'$group:'`, which none of the `settings:*` keys have, so the call is a
no-op and the stale rows stay cached for the full TTL (30 s). A freshly mounted
`SettingsScreen` then hydrates those stale rows in `_tryLoadFromCache` before
its own refresh resolves — e.g. a deleted agent briefly reappears. The same
mismatch affects `dashboard:runtimes` (group `runtimes`), which also does not
start with `runtimes:`. Today only `invalidateAll()` reliably clears these keys;
the prefix match does accidentally work for `apps:all` (group `apps`), which is
why the AppsTab's own key is not affected.

**Expected:** Store the group on each `CacheEntry` at write time and evict by
that value, so invalidation is unambiguous regardless of the key's shape. A fix
already exists on the sibling `build/fe-api` branch (commit `b9522e7`, "fix
DataCache group invalidation for endpoint data", merged into `build/frontend`)
and is awaiting merge into this branch.

**Test impact:** `test/unit/cache_group_invalidation_test.dart` locks the
current contract: a `settings:agents` / `settings:providers` / `settings:apps`
entry tagged with its short group survives every `invalidateGroup` call the
shell issues, while a `agents:*`-prefixed key is evicted and `invalidateAll()`
clears everything. Once the fix is merged, invert the "survives" expectations
to assert the settings keys are evicted by their own group invalidation.

## 2026-11-20 — A failed post-toggle encryption reload still reports success

**Severity:** medium  
**Location:** `lib/settings/tabs/security_tab.dart` — `_toggleDbEncryption`
(lines 140-153), specifically the `try { await _loadSecuritySettings(); }
catch (_) {}` at lines 145-147.

**Observed:** After the `PUT /settings/security` succeeds, `_toggleDbEncryption`
optimistically writes `_securityData['database_encryption_enabled'] = enable`
(line 144), then calls `_loadSecuritySettings()` to confirm. That call's error
is swallowed by an empty `catch`. `_loadSecuritySettings` sets `_loading =
false` and rethrows on failure (lines 51-54), so when the confirmation GET
fails the rethrow is discarded and the green "Database encryption
enabled/disabled" snackbar is shown anyway, while the Switch keeps reflecting
the locally-optimistic value. The user is told the toggle succeeded even
though the server state was never confirmed. This is distinct from a failed
*write* (which is already handled: no reload, error snackbar, rollback).

**Expected:** Do not report success when the confirmation reload fails — e.g.
surface the reload error (an error snackbar) instead of the green confirmation,
and revert the optimistic flag so the Switch reflects the last known server
state. Only enqueue the success snackbar once the confirming GET succeeds.

**Test impact:** `test/widget/security_tab_test.dart` "a failed post-toggle
reload is swallowed yet still reports success" locks the current contract via
a fake whose initial load succeeds but whose second (confirmation) load throws:
the PUT lands, the confirmation GET is attempted (`loadCalls == 2`), the
rethrow is swallowed (no error snackbar, no unhandled exception), and the
success snackbar plus the optimistic Switch-on state still appear. Once fixed,
drop the success-snackbar/optimistic-flag expectations and assert the reload
error is surfaced with the flag rolled back.

## 2026-11-20 — Renaming a model orphans its active flag

**Severity:** medium  
**Location:** `lib/settings/model_management_screen.dart` — the Model Name
field's `onChanged` (line 211), `_save` (lines 44-53), `_remove` (lines 68-74)
and `_testModel` (lines 76-87).

**Observed:** The `activeModels` map is keyed by a model's *name* (the `models`
map key), but that name is editable. `onChanged` assigns `entry.label` without
calling `setState`, so after a rename the row's active indicator is not redrawn
until some unrelated rebuild. More importantly, renaming never migrates the
active-map key:

- `_save` rebuilds `models` from the edited labels but passes `_activeModels`
  unchanged, so `onSave` and the popped snapshot carry an active flag under the
  *old* name for a model that no longer exists, while the renamed model is
  inactive;
- `_remove` deletes `_activeModels[removed.label]` using the *current* (edited)
  label, so removing a renamed-but-still-active model leaves the original key
  orphaned;
- `_testModel` reads `entry.label` consistently, so a rename followed by "Test
  model" files the probe result under the edited name — inconsistent with a
  rename followed by a plain save, which keeps the old key.

Reproducible with the hand-faked `ProviderService` in
`test/widget/model_management_active_key_test.dart`.

**Expected:** When a label changes, migrate its `activeModels` key in the same
operation (and call `setState` so the indicator redraws), so the active map keys
always mirror the `models` map keys. Deleting a row should drop the key that was
originally loaded, not only the current text.

**Test impact:** `test/widget/model_management_active_key_test.dart` locks the
current contract: a renamed active row keeps a stale check icon, and both the
`onSave` callback and the popped snapshot echo `{'gpt-4o': true}` after the row
was renamed (or renamed then deleted) even though no such model remains. Once
fixed, change those saved/popped expectations to the renamed key (or empty after
deletion) and assert the indicator redraws immediately after a rename.

## 2026-11-20 — App-root session changes do not invalidate the process-wide cache

**Severity:** medium  
**Location:** `lib/main.dart` — `MyApp` (`_init`, `_onConnected`, `_onDisconnect`,
lines 35-93) and `lib/services/cache_service.dart` (`DataCache`, a process-wide
singleton).

**Observed:** `DataCache` is keyed only by fixed names such as
`dashboard:runtimes`, `settings:providers`, `settings:agents`, `settings:apps`
and `stats:*`; it has no notion of which backend URL or login produced an
entry, and every configured TTL is 10-60 seconds. `MyApp` never calls
`DataCache.instance.invalidateAll()`: a cold connect (`_init`), a manual login
(`_onConnected`) and a disconnect (`_onDisconnect`) all set the `ApiClient`
token/base URL and (dis)connect the service but leave the cache untouched.
`SettingsScreen._tryLoadFromCache` and `DashboardScreen` hydrate from those
entries synchronously before their background fetch resolves, so:

- connecting to a different backend (or re-logging as a different user) briefly
  shows the previous session's cached agents/providers/apps/runtimes until the
  fresh responses land, and
- disconnecting leaves those rows alive for the next session entirely — the
  onboarding screen is shown but the next login inherits the old snapshots for
  up to a TTL, with no visual indication they belong to another backend.

The health monitor's silent-recovery rebuild (`onReconnected`, lines 29-31)
likewise rebuilds the root without dropping cached entries. The sibling
`build/frontend` branch already fixed this: it adds a connection-change
listener that calls `invalidateAll()` on every genuine connection flip, a
`currentUrl|token` session fingerprint check that invalidates on session
identity changes independent of the connection boolean, and a guard that drops
prefetch writes that land after the session has changed (commits around
`fe-flow` "refetch stats after background session swap" /
"guard … cache writes against mid-fetch session changes"). That fix is awaiting
merge into this branch.

**Expected:** Invalidate `DataCache.instance` whenever the session identity or
connection state changes (disconnect, connect, health drop/restore, token
rotation), and discard prefetch results that complete after the session that
started them is no longer current. This costs at most one extra fetch, since
the connect/restore paths immediately re-prime the cache via
`_prefetchDashboard`.

**Test impact:** `test/widget/app_root_session_cache_test.dart` locks the
current contract via two tripwires: a fresh cold connection hydrates rows
seeded for a previous session before its gated settings fetches resolve, and a
UI disconnect wipes the stored token while leaving the `settings:*` cache
entries intact. Once the fix is merged, invert both: assert the cache is empty
on connect/disconnect and that no stale session rows render.

## 2026-11-20 — Onboarding connect probes have no re-entry guard

**Severity:** medium  
**Location:** `lib/onboarding_screens/connect_screen.dart` — `_autoDetect`
(lines 65-88) and `_testConnection` (lines 175-214), reached from the
"Retry Auto-Detect" and "Test Connection" buttons.

**Observed:** Both entry points are wired directly to `onPressed` and flip their
busy state via `setState`, but neither carries a synchronous re-entry flag. A
second tap delivered in the same frame as the first (before the spinner rebuild
swaps the button out) calls the same callback again, so two `tryConnect` /
`autoDetect` flows run concurrently. Each mutates `BackendConnectionService`'s
shared `_status`, `_currentUrl`, `_error`, `_backendInfo` and `notifyListeners`,
so the "Backend Found" card can describe a different backend than the live
session, and `onConnected` can fire twice. The camera, file-picker and login
paths already have busy flags; these two did not.

**Expected:** Guard both entry points with one synchronous flag (as the camera
and login paths do), so a same-frame second tap is a no-op while the first flow
holds the flag. A fix already exists on the sibling `build/fe-flow` branch
(commit `79ac982`) and is awaiting merge into this branch.

**Test impact:** `test/widget/connect_screen_reentry_test.dart` locks the
current contract via gated fakes and a same-frame double invocation of
`onPressed`: two "Test Connection" taps yield two overlapping `tryConnect`
probes, and two "Retry Auto-Detect" taps yield two overlapping `autoDetect`
scans. Once the fix is merged, change both call-count expectations to `1` and
assert a single pending gate.

## 2026-11-20 — The onboarding Login button has no same-frame re-entry guard

**Severity:** medium  
**Location:** `lib/onboarding_screens/connect_screen.dart` — `_login` (lines
216-249) and its `onPressed: _isLoggingIn ? null : _login` at line 349.

**Observed:** `_isLoggingIn` is set inside `_login` with `setState`, which
schedules a rebuild but does not swap the already-built callback. A second tap
delivered before the next frame therefore still invokes `_login`, starting a
second overlapping `tryConnect`-style login against the shared
URL/token/backendInfo. Both flows can call `onConnected`, double-persist the
token/credentials and report two successful onboardings for one user action —
the same hazard the connect probes have. On success `_isLoggingIn` is never
cleared, so abandoning via "Choose Different" does not help either.

**Expected:** Guard the entry point with a synchronous flag held for the whole
login lifetime, delegating to the unguarded worker, so a same-frame second tap
is a no-op. A fix already exists on the sibling `build/fe-flow` branch (commit
`449fb51`) and is awaiting merge into this branch.

**Test impact:** `test/widget/connect_screen_reentry_test.dart` "two same-frame
taps start two logins and report connected twice" locks the current contract:
two logins issue two token writes and two `onConnected` calls. Once the fix is
merged, change the call count to `1` and assert a single token write and one
`onConnected`.

## 2026-11-20 — A malformed `http://` QR crashes onboarding with an uncaught FormatException

**Severity:** medium  
**Location:** `lib/onboarding_screens/connect_screen.dart` — `_processQrText`
(lines 90-97), reached from `_scanWithCamera` (lines 121-130) and
`_pickAndScanQr` (lines 132-151).

**Observed:** `_processQrText` decides a scan is a URL purely on the `http://` /
`https://` prefix, then calls `Uri.parse(text)` with no `try/catch`. A QR (or
picked image) that starts with `http://` but is not a valid URI — e.g.
`http://[` — throws a `FormatException` inside the async scan callback. No
error message is shown and no connection is attempted; the exception escapes
the zone and surfaces as an unhandled async error, leaving the user on the
manual-entry screen with no explanation. The ordinary non-URL path is guarded
(`OnboardingPasskey.decode` catches), and a non-decodable image is guarded, but
this prefix-but-malformed case is not.

**Expected:** Guard the `Uri.parse` call (or validate with `Uri.tryParse`) and
fall through to the same "Scanned QR does not contain a valid URL or passkey"
error used for unrecognised payloads, so a bad QR is reported rather than
crashing onboarding.

**Test impact:** `test/widget/connect_screen_qr_test.dart` "a malformed http QR
payload throws and leaves no connection side effects" locks the current contract
via a nested `runZonedGuarded`: exactly one `FormatException` escapes, no probe
or persistence happens, and manual entry stays visible. Once fixed, drop the
captured-error expectation and assert the friendly error text instead.

## 2026-11-20 — Switching a provider off "Custom Header" leaves a stale auth header name

**Severity:** low  
**Location:** `lib/settings/provider_form_screen.dart` — `_buildRecord`
(lines 134-136) and the `_authType == 'header'` field guard (lines 291-298).

**Observed:** The "Auth Header Name" field is only rendered while
`_authType == 'header'`. Selecting `none`, `basic` or `bearer` hides the field,
but `_authHeaderNameCtrl` is never cleared, and `_buildRecord` reads its text
unconditionally:

```dart
authHeaderName: _authHeaderNameCtrl.text.trim().isEmpty
    ? null
    : _authHeaderNameCtrl.text.trim(),
```

So a name typed under Custom Header is still sent on a save whose auth type is
no longer `header`. On edit, switching away from `header` cannot clear an
already-stored `authHeaderName` at all (the field disappears), so the PUT echoes
the stale value back and the backend keeps a header name that is never used.
The only in-UI workaround is to switch back to Custom Header and empty the
field before saving.

**Expected:** Clear `_authHeaderNameCtrl` when leaving the `header` option (or
gate the `authHeaderName` value in `_buildRecord` on `_authType == 'header'`),
so a non-header provider is saved without a header name.

**Test impact:** `test/widget/provider_form_auth_type_test.dart` "switching away
from Custom Header hides its field but keeps the typed header name on the saved
record" locks the current contract: `auth_type` saves as `none` while
`authHeaderName == 'x-api-key'`. Once fixed, change that assertion to `isNull`
and keep the field-visibility transition test alongside it.

## 2026-11-20 — AuthService transport failures escape login and the identity probe

**Severity:** medium  
**Location:** `lib/services/api_service/auth_service.dart` — `login` (lines
8-26) and `getUserInfo` (lines 34-40).

**Observed:** Both methods only catch `ApiException` (an HTTP-level rejection).
The http package reports an unreachable or slow backend as either an
`http.ClientException` (socket/DNS/connection failure) or a `dart:async
TimeoutException` from `ApiClient`'s `.timeout(_timeout)` wrapper. Neither is an
`ApiException`, so both escape uncaught:

- a transport failure during onboarding `POST /token` throws out of `login()`
  instead of returning `false`. Any caller that does not wrap the call in its
  own `try/catch` gets an unhandled async error and no "Login failed" feedback;
- a transport failure during `GET /users/me` throws out of `getUserInfo()`
  instead of returning `null`, so the identity probe has no graceful
  unreachable-backend path.

HTTP-level rejections (401 bad credentials, 500, …) *are* correctly collapsed
to `false`/`null` — the gap is specifically the transport layer.

**Expected:** Catch transport failures alongside `ApiException` and return the
documented failure value (`false` from `login`, `null` from `getUserInfo`) so a
slow/unreachable backend is indistinguishable from a rejected credential at the
call site. A fix already exists on the sibling `build/fe-api` branch (commits
`6b71eb2` for login and `c412d69` for getUserInfo, adding `on TimeoutException`
and `on http.ClientException` branches) and is awaiting merge into this branch.

**Test impact:** `test/unit/auth_service_transport_failure_test.dart` locks the
current contract: a `ClientException` or `TimeoutException` propagates out of
both methods (with no token installed on the login path), while 401/500 still
return `false`/`null`. Once the fix is merged, flip the four `throwsA`
expectations to `isFalse`/`isNull` and keep the HTTP-rejection anchor tests.

## 2026-11-19 — Stats "Total" token bar always renders as a full track

**Severity:** low (visual)  
**Location:** `lib/dashboard/stats_screen.dart` — `_tokenUsageCard` (lines
186-207) and `_tokenBar` (lines 217-241).

**Observed:** All three token bars are scaled against
`maxVal = max(input, output)`. The "Total" bar is drawn with
`value = input + output`, so its ratio is always `>= 1` for any non-zero
period and `_TokenBarPainter.paint` clamps it to `1.0` — a completely full
track. With `input = 1500, output = 500` the three painters get ratios
`1.0`, `0.333`, `1.333`: the Total bar conveys no comparative information and
the Input bar also looks full.

**Expected:** Scale all three bars against the total (`input + output`, with
a `>= 1` fallback for all-zero periods), so Input/Output show their share and
Total is the full-track reference. This fix already exists on the sibling
`build/fe-flow` branch (commit `bfceb1e`) and is awaiting merge into this
branch.

**Test impact:** `test/widget/stats_screen_bar_geometry_test.dart` locks the
current geometry as a tripwire (via a recording canvas and the painters'
ratio fields). Once the fix is merged, change the token-bar expectations from
`1.0 / 1/3 / 4/3` to `0.75 / 0.25 / 1.0` (for the 1500/500 fixture). The
timing-stack and all-zero-period cases in that file are unaffected by the fix.

## 2026-11-19 — A scanned `https://` QR is silently downgraded to `http://`

**Severity:** low (informational)  
**Location:** `lib/onboarding_screens/connect_screen.dart` — `_processQrText`
(lines 90-108) and `_buildUrl` (lines 167-173).

**Observed:** `_processQrText` accepts both `http://` and `https://` QR payloads
and parses the host/port into the manual-entry fields. Every connection is then
built by `_buildUrl`, which hardcodes the `http://` scheme. Scanning
`https://host:8443` therefore probes `http://host:8443` and the "Backend Found"
card shows the downgraded URL — the scanned https string is discarded. If a
backend is served over TLS, onboarding will fail against it with no indication
that the scheme changed.

**Expected:** Preserve the scanned scheme (e.g. store it alongside the host/port
and have `_buildUrl` reuse it), or intentionally reject `https://` QRs with a
clear message if the client only supports plaintext HTTP.

**Test impact:** `test/widget/connect_screen_qr_test.dart` "a scanned https URL
is probed over http and drives the found card" locks the real contract: the
probe and the connected card both carry `http://host:8443`. Once the scheme is
preserved, strengthen that test to assert `https://host:8443` instead.

## 2026-11-19 — Linking an agent model reports success even when the PUT fails

**Severity:** medium  
**Location:** `lib/settings/settings_screen.dart` — `_linkModel` (lines 385-412),
onTap closure at 399-405, and `_updateAgentField` (lines 283-312).

**Observed:** The model-picker `ListTile.onTap` pops the dialog, awaits
`_updateAgentField(...)` and then unconditionally calls
`_showSuccess('Model linked')`. `_updateAgentField` catches its own
`ApiException`, rolls the local agent record back and shows an error snackbar —
it does not rethrow. So when the `PUT /agents/{id}` fails, the user sees an
error snackbar immediately followed by a green "Model linked" success
snackbar, and the row never reflects the picked model. The final, persistent
message is a false success. Reproducible with a 500 fake in
`test/widget/settings_agent_model_linking_test.dart`.

**Expected:** Only show "Model linked" when the write actually succeeded —
e.g. have `_updateAgentField` return a `bool`, or catch the failure in the
onTap and skip the success snackbar (the error snackbar is already shown by
`_updateAgentField`).

**Test impact:** `test/widget/settings_agent_model_linking_test.dart`
"a failed link rolls the row back and does not persist the ref" locks the real
contract: after a 500 the row is rolled back (no ref persisted) and the
success snackbar is still enqueued behind the error one. Once fixed, drop the
"Model linked" assertion and assert only the error is visible.

## 2026-11-19 — Picking a TimeTab epoch does not redraw the field until the save completes

**Severity:** low  
**Location:** `lib/settings/tabs/time_tab.dart` — `_pickEpoch` (lines ~130-147),
`_buildEpochPicker` (lines ~167-190).

**Observed:** `_pickEpoch` writes the new UTC ISO string into the
`TextEditingController` but never calls `setState`. The picker's formatted label
reads `controller.text` only during `build`, so after the user accepts the date
and time dialogs the field still shows the *old* value. It only refreshes when
a later rebuild happens — the 3-second debounced `_saveConfig` sets `_saving`
and then `_silentRefresh` GETs `/time/config` again — so for ~3 seconds the UI
shows the previous epoch even though a write is pending. The slider's
`onChanged` path does call `setState`, so this delay is specific to the picker.

**Expected:** Call `setState` after assigning `controller.text` (or drive the
label from a value notifier) so the picked value is visible immediately.

**Test impact:** `test/widget/time_tab_test.dart` "TimeTab epoch picker" locks
the real contract — accepting both dialogs feeds the picked ISO into the
debounced PUT (with the other field and ratio carried) and issues no write
until the 3-second timer elapses. It deliberately does not assert an immediate
label change, since none occurs. Once fixed, add an assertion that the picked
label updates right after the time dialog is accepted.

## 2026-11-19 — Health monitor overwrites the specific API error message

**Severity:** low  
**Location:** `lib/services/backend_service.dart` — `_checkHealth` (lines
306-310) and `_setDisconnected` (lines 254-259).

**Observed:** When the authenticated `/users/me` probe returns a non-401,
non-200 status while connected, `_checkHealth` sets
`_error = 'API error: ${statusCode}'` and then calls `_setDisconnected()`,
which unconditionally overwrites `_error` with `'Connection lost'`. The
specific status code is never observable in the normal (connected) path — the
user always sees the generic message. When the connection was already down,
`_setDisconnected()` is skipped and `'API error: ...'` does remain visible.

**Expected:** Either don't overwrite an already-set, more-specific error in
`_setDisconnected()`, or set the specific message after the disconnect call.

**Test impact:** `test/unit/backend_service_health_test.dart` locks both
observable paths: the connected case asserts `'Connection lost'`, the dropped
case asserts `'API error: 500'`. Once fixed, strengthen the connected test to
assert the specific status message.

## 2026-11-19 — Saving a provider writes it twice (duplicate POST/PUT)

**Severity:** high  
**Location:** `lib/settings/provider_form_screen.dart` — `_save` (lines 152-172) and
`lib/settings/settings_screen.dart` — `_openProviderForm` / `_saveProvider`
(lines 555-568 / 478-497).

**Observed:** `ProviderFormScreen._save` already calls
`providerService.createProvider` (new) or `updateProvider` (edit) and then
`Navigator.pop(context, record)`. The only caller, `SettingsScreen._openProviderForm`,
receives that same `result` and passes it to `_saveProvider`, which calls
`createProvider`/`updateProvider` a *second* time. One "Add Provider" tap therefore
issues two POSTs, and one "Save Changes" tap issues two PUTs. The duplicate write
is wasted at best; if the backend rejects the second create (e.g. name-uniqueness),
the form reports success and the caller then shows a spurious error for a save the
user already saw succeed.

**Expected:** Save in exactly one place — either make the form pure (build and
return the record without calling the service) and keep `_saveProvider` as the sole
writer, or drop the caller's re-save; do not do both.

**Test impact:** `test/widget/provider_form_screen_test.dart` locks the form's
isolated contract (one `createProvider`/`updateProvider` call per save, popping
with the built record). The cross-widget double-save only manifests through the
full `SettingsScreen` and is not covered here. Once fixed, add an integration test
that taps save through `SettingsScreen` with a counting fake and asserts exactly
one create/update call.

## 2026-11-19 — Onboarding login errors are invisible

**Severity:** medium  
**Location:** `lib/onboarding_screens/connect_screen.dart` — `_ConnectContentState._login`,
`build`, `_buildConnectedCard`.

**Observed:** On login failure (or when username/password are empty), `_error`
is assigned `'Login failed. Check credentials.'` /
`'Username and password are required'`, but the connected ("Backend Found")
card never renders `_error`. The error banner exists only in
`_buildManualEntry`, which is not shown once `_detectedUrl != null`. The user
taps Login, the button briefly shows a spinner, then silently returns to its
idle state with no explanation.

**Expected:** Show the error message on the connected card (e.g. a banner
above the credentials fields), or return to manual entry with the error shown.

**Test impact:** `test/widget/connect_screen_test.dart` asserts the observable,
correct guarantees (no token persisted, no `onConnected`, no login call for
empty credentials) rather than asserting the missing message. Once the app
renders the error, strengthen those tests to assert the visible text.

## 2026-11-19 — Timing label/percentage mismatch (informational)

**Location:** `lib/services/api_service/models.dart` — `TimingBreakdown`.

**Observed:** `remainingMs` (and therefore `idleLabel`) subtracts only
`generatingMs + harnessMs`, while `idlePct` also subtracts `waitRequestedMs`.
With `200 + 100 + 300` of `1000` ms, `idleLabel` reads `700ms` but `idlePct`
reads `40%` (i.e. 400 ms). Both are internally consistent with their own
formulas but disagree with each other.

**Expected:** Align the label with the percentage (subtract wait time in
`remainingMs`, or document that "remaining" includes requested wait).

**Test impact:** `test/unit/models_test.dart` locks the current values and
documents the distinction in a comment.

## 2026-11-19 — Authenticated `getList` drops errors and disables 401 recovery

**Severity:** high  
**Location:** `lib/services/api_service/api_client.dart` — `getList` (lines
220-228), contrast `get`/`_decryptResponse` (lines 61-74) and
`_handleListResponse` (lines 269-289).

**Observed:** Once a token is set, `_derivedKey` is non-null. `getList` then
calls `EncryptionService.decrypt` on the response body *before* checking the
status code. Error responses are plaintext `{'detail': ...}` with no `iv`/
`data`, so `decrypt` throws a type-cast/`FormatException`. Callers get that
opaque exception instead of an `ApiException` with the server's message, and
`onUnauthorized` is never fired. Because `BackendConnectionService.setApiClient`
hooks 401 recovery to that callback, automatic token recovery is dead for every
list endpoint (`/agents`, `/providers`, `/apps/all`, `/agents/runtime`,
`/settings/users`, `/agents/{id}/apps`, …) precisely when the token expires.
The equivalent map path (`get`) is safe because `_decryptResponse` wraps
decryption in `try/catch` and falls back to `_handleResponse`.

**Expected:** Check `statusCode` first (or wrap the decrypt in `try/catch` like
`_decryptResponse`), so error list responses produce `ApiException` and fire
`onUnauthorized` on 401 regardless of whether a token is set.

**Test impact:** The existing 401 test in `test/unit/api_client_wire_test.dart`
runs with no token, so it exercises the plaintext branch and passes. No test
locks the broken token-set path; the new `test/unit/backend_service_test.dart`
covers the *service-side* recovery state machine in isolation (recovery is
invoked directly via `onUnauthorized`), not the ApiClient trigger. Once fixed,
add a token-set 4xx/5xx `getList` test asserting `ApiException` and the
`onUnauthorized` call.

## 2026-11-19 — Sidebar expansion overflows its label rows mid-animation

**Severity:** low (visual)  
**Location:** `lib/settings/settings_screen.dart` — `_buildSidebar` /
`_SidebarItem` (lines 648-709 / 733-779).

**Observed:** `_SidebarItem` chooses its `expanded ? Row(icon + label) : Center(icon)`
branch from `_sidebarExpanded`, which flips immediately on the chevron tap,
while the `AnimatedContainer` width still animates 56 → 200 over 200 ms. During
that window the label `Row` is laid out inside a ~48 px sidebar and overflows by
up to ~129 px (yellow/black stripes). Deterministically reproducible in a widget
test by tapping the chevron to expand and pumping animation frames; Flutter logs
a `RenderFlex overflowed` error on each intermediate frame.

**Expected:** Defer showing the labels until the width animation has grown enough
to fit them (e.g. drive the label's visibility off the animation's progress, or
`ClipRect`/`FittedBox` the label), so no frame overflows.

**Test impact:** `test/widget/settings_screen_test.dart` locks the collapse
direction (which renders the icon-only branch and is clean). It deliberately
does not drive the expand direction, because doing so trips real render errors.
Once fixed, extend that test to expand the sidebar again and assert no overflow.

## 2026-11-19 — `autoDetect` leaves shared connection state pointing at the last probe

**Severity:** medium  
**Location:** `lib/services/backend_service.dart` — `autoDetect` (lines
216-224) and `tryConnect` (lines 156-214).

**Observed:** `autoDetect` runs all six default-URL probes concurrently via
`Future.wait`, and every `tryConnect` call mutates the *same* `_status`,
`_currentUrl`, `_error` and `_backendInfo` and calls `notifyListeners()`.
`autoDetect` returns the first successful URL in list order, but after
`Future.wait` the shared fields reflect whichever probe finished last — often
a failing one. The connected card can therefore show a different URL than
`backendService.currentUrl`, while `ConnectContent._login` posts to
`_currentUrl/token` and separately saves `_detectedUrl` to preferences — a
"logged in but saved URL does not work on restart" failure. Deterministically
reproducible with staggered fake responses.

**Expected:** Keep per-probe results local (parse each `BackendInfo` into the
result list) and apply the winning URL/status to shared state exactly once,
after `Future.wait`.

**Test impact:** `test/unit/backend_service_test.dart` locks the reliable
contract (the first reachable default URL is returned; all six are probed) and
documents this race in a comment. It deliberately does not assert
`currentUrl == detected`, so a fix is free to align them.

## 2026-11-19 — Agent context dialog Retry can never recover

**Severity:** medium  
**Location:** `lib/dashboard/dashboard_screen.dart` — `_viewContext` (lines
143-153) and `_AgentContextDialogState._load` / retry button (lines 340-356 /
408-414).

**Observed:** `_viewContext` creates the context Future exactly once, inside
`showDialog`'s builder (`future: _runtimeService.getAgentContext(a.agentId)`),
and passes it to `_AgentContextDialog`. When that request fails, the dialog's
`ErrorWithRetry` "Retry" button resets `_loading`/`_error` and calls `_load()`
again — but `_load` simply re-awaits the *same, already-failed* Future. No new
HTTP request is issued, the error is immediately re-shown, and the user is
stuck in a retry loop that can never succeed. (A related, lower-impact point:
the same capture means reopening the dialog—if it were reachable—would reuse
the stale result too.)

**Expected:** Make retry re-create the request rather than re-await it — e.g.
pass the `agentId` (or a `Future<Map<String,dynamic>> Function()` factory) to
`_AgentContextDialog` and invoke it inside `_load()`, so each attempt issues a
fresh `GET /agents/{id}/context`.

**Test impact:** `test/widget/dashboard_dialogs_test.dart` locks the current
observable behaviour: after a 500, tapping Retry re-renders `ErrorWithRetry`
and the fake's context-endpoint call count stays at 1 (no new request). Once
fixed, strengthen that test to assert a second request and a successful load
after retry.

## 2026-11-19 — Settings list tabs render a load failure as an empty list

**Severity:** low  
**Location:** `lib/settings/tabs/alarms_tab.dart` `_loadAlarms` (lines 41-65),
`lib/settings/tabs/notes_tab.dart` `_loadNotes` (lines 41-65) and
`lib/settings/tabs/diary_tab.dart` `_loadEntries` (lines 43-69).

**Observed:** The `catch (_)` branch in each tab's load method only flips
`_loading` back to `false`; it never sets an error field and never rebuilds the
list from a prior snapshot. The build methods then see an empty list and render
the normal "No alarms" / "No notes" / "No diary entries" state. A 500, a
cancelled request that was not the active token, and a genuinely empty backend
are indistinguishable to the user, and there is no in-tab Retry. (Switching
agents does re-trigger a load, so recovery is possible but not discoverable.)

**Expected:** Surface load failures distinctly — e.g. an `ErrorWithRetry`
banner in place of the empty state (the pattern already used on the dashboard),
so a transient backend error is not read as "you have no alarms/notes".

**Test impact:** `test/widget/settings_tabs_load_edges_test.dart` locks the
current observable contract: a failed initial GET settles to the empty state
(not a spinner), and a 200 payload with a missing list key falls back to empty.
Once fixed, strengthen those cases to assert the error/retry affordance instead
of the plain empty text.

## 2026-11-19 — Invalid agent field values are rejected with no feedback

**Severity:** low  
**Location:** `lib/settings/settings_screen.dart` — `_editContextWindow` Save
(lines ~330-335) and `_editPastActions` Save (lines ~360-365).

**Observed:** Both dialogs guard their parsed input with an early `return` that
does nothing else: `if (cw == null) return;` and
`if (pa == null || pa < 3) return;`. On invalid input the Save tap is a no-op —
the dialog stays open, no error text, snackbar or field-level validation message
appears, and no request is issued. The user is given no indication of what was
wrong or that the save was refused (the "Past Actions (min 3)" hint is the only
static clue). The Context Window guard also silently accepts any integer,
including zero or negative values.

**Expected:** Show inline validation (or a snackbar) explaining the rejected
value and keep the dialog open until a valid value is entered, so the refused
save is observable.

**Test impact:** `test/widget/settings_agent_field_dialogs_test.dart` locks the
current observable behaviour: a non-numeric context window and a past-actions
value below 3 issue no PUT, leave the dialog open, and show no success message.
Once fixed, strengthen those cases to assert the visible validation feedback.

## 2026-11-19 — `testModel` mangles slash-containing model ids into extra URL segments

**Severity:** medium  
**Location:** `lib/services/api_service/provider_service.dart` — `testModel`
(line 41-43).

**Observed:** `testModel` interpolates the model id raw into
`POST /providers/{name}/test-model/{model}`. FastAPI's `{model}` path parameter
matches a single URL segment, and the shipped OpenRouter defaults use ids like
`openai/gpt-4o-mini` and `anthropic/claude-3.5-sonnet`. Percent-encoding does
not help: the ASGI server decodes `%2F` back to `/` before routing. A "Test
Model" tap on any of those providers therefore hits a 404 and the user only
sees an opaque error, even though the backend supports the model. An empty id
similarly produces a trailing-slash path instead of a useful error.

**Expected:** For ids containing `/` (or `\`), or empty ids, call the equivalent
body-based `POST /providers/{name}/test` with `{'model': ...}`; the backend
`providers_router.py` routes that to the same `endpoint_mgr.test_model` and
returns the same `{provider, model, ...result}` shape. A fix already exists on
the sibling `build/fe-api` branch (commit `171ed62`) and is awaiting merge into
this branch.

**Test impact:** `test/unit/service_response_edges_test.dart` locks the current
contract as a tripwire: a `openai/gpt-4o-mini` id produces the path
`/providers/openai/test-model/openai/gpt-4o-mini` (and no call to
`/providers/openai/test`), and an empty id yields a trailing-slash path. Once
the fix is merged, change both to assert `POST /providers/openai/test` with the
model in the JSON body. The single-segment-with-colon case is unaffected by
the fix.

## 2026-11-19 — Null settings config values become the literal string "null"

**Severity:** low  
**Location:** `lib/services/api_service/settings_service.dart` — `getSettings`
(line 8-11) and `updateSettings` (line 13-16).

**Observed:** Both methods map every value with `v.toString()`. The backend
declares config values as `str`, but `_public_config` passes unset keys through
as JSON `null`. A null therefore becomes the four-character string `"null"` in
the returned map: the Settings UI displays `null` as if it were a configured
value and a later `PUT /settings` echoes that string back, persisting a bogus
setting. Non-string scalars are also stringified with Dart's `toString`
(e.g. a nested map becomes `{a: 1}`), which is not valid JSON for round-trip.

**Expected:** Coerce null to the empty string (consistent with
`AppSettings.fromJson`), e.g. `v?.toString() ?? ''`. A fix already exists on
the sibling `build/fe-api` branch (commit `5f0406d`) and is awaiting merge into
this branch.

**Test impact:** `test/unit/service_response_edges_test.dart` locks the current
stringification: a null response value maps to `'null'` for both GET and PUT,
and a nested value maps to Dart's `{a: 1}` form. Once the fix is merged, change
the two null expectations to `''`. The non-string-scalar case is unaffected.

## 2026-11-19 — A failed AppsTab list load is silent and escapes as an unhandled error

**Severity:** medium  
**Location:** `lib/settings/tabs/apps_tab.dart` — `_fullLoad` (lines 52-59) and
`_refreshData` (lines 67-69).

**Observed:** `_fullLoad` wraps `_refreshData()` in `try/finally` but has no
`catch`. A failed `GET /apps/all` therefore propagates through the un-awaited
`_fullLoad()` call from `initState` as an unhandled async error, while the
`finally` clears `_loading` and the tab settles into the ordinary
"No apps registered" / "Apps are auto-discovered from server" empty state.
The user cannot distinguish a backend failure from a genuinely empty catalog;
there is no error text or snackbar (the Refresh button and FAB are the only
retry affordances). On a failed *reload*, previously cached rows stay on
screen, which is good, but there is still no indication the refresh failed.
The sibling alarms/notes/diary tabs have the same silent-empty shape (see the
earlier "Settings list tabs render a load failure as an empty list" entry).

**Expected:** Catch the failure in `_fullLoad`, store an error field and show
an `ErrorWithRetry` banner (or at least a snackbar) instead of the plain empty
state, while preserving cached rows when present.

**Test impact:** `test/widget/apps_tab_load_failure_test.dart` locks the real
contract: one `StateError` escapes to the test zone (captured with
`runZonedGuarded` so it does not fail the test), the empty state renders with
no spinner, Refresh/FAB re-issue `getApps`, cached rows survive a failed
reload, and a later successful retry renders the list. Once fixed, drop the
captured-error assertion and assert the visible error/retry affordance instead.

## 2026-11-20 — A rejected reconnect leaves `currentUrl` at the refused candidate

**Severity:** medium  
**Location:** `lib/services/backend_service.dart` — `tryConnect` (lines
156-214), especially the unconditional `_currentUrl = url` at line 158.

**Observed:** `tryConnect` repoints `_currentUrl` at the candidate URL before
the first probe and never restores the previously committed URL on any failure
branch (non-200 root, malformed body, failed token request, failed `/users/me`,
or a thrown transport error). A Settings → Reconnect that the backend refuses
therefore returns `false` with `status == failed` while `currentUrl` now names
the *rejected* backend and `isConnected` is false. The previous session's
`_backendInfo` is also never cleared, so the old "Connected" card details
remain. Every consumer that reads `currentUrl` — the UI's reconnect field
prefill, `_checkHealth`'s `/health` and `/users/me` probes, and the 401
`_tryRecover` chain — now targets a backend that was never committed, with no
notification that the session swap failed. This is the same shared-state
repointing pattern as the `autoDetect` entry above, but reachable through a
single deliberate reconnect rather than a concurrent probe race.

**Expected:** Keep the candidate local to the attempt and assign `_currentUrl`
(and `_backendInfo`) only on success, or restore the committed values on every
failure branch. A fix already exists on the sibling `build/fe-flow` branch
(commit `db9c582`, "recover status hand-off after a rejected reconnect") and is
awaiting merge into this branch.

**Test impact:** `test/unit/backend_service_rejected_reconnect_url_test.dart`
locks the current state: a refused root probe and a refused authenticated
channel both leave `currentUrl` at the rejected candidate with `status ==
failed`, `isConnected == false` and the stale `BackendInfo` retained. Once the
fix is merged, invert those to expect the previously committed URL and a
cleared `backendInfo`. `test/widget/connection_tab_live_test.dart` separately
locks the ConnectionTab contract that a rejected reconnect fires no
`onConnected` (so no ApiClient reconfiguration, persistence or monitoring
restart) and can be retried from the same screen.

## 2026-11-20 — `login()` has no timeout; a stalled `POST /token` hangs onboarding

**Severity:** medium  
**Location:** `lib/services/backend_service.dart` — `login` (lines 366–391), the
unbounded `http.post(Uri.parse('$_currentUrl/token'), …)` at lines 373–377.

**Observed:** Every other network call in `BackendConnectionService` is bounded
— `tryConnect`'s root probe and authenticated identity probe and `_tryRecover`
at 5 s, the health monitor at 3 s. `login()` alone passes no `Future.timeout`.
`ConnectContent._login` (`lib/onboarding_screens/connect_screen.dart:232`)
awaits it directly and holds `_isLoggingIn == true` until it settles, so a
backend that accepts the connection and then never answers `/token` leaves the
Login button spinning on "Logging in..." with no way to cancel short of
"Choose Different". The same unbounded call is reached from a credentialed
`tryConnect` (line 179), so startup restore can hang the same way.

**Expected:** Wrap the `POST /token` in the same 5-second `Future.timeout` used
by the sibling calls, letting the existing `catch (_) => null` branch treat a
stall as an authentication failure (the connect/login UI already renders its
'Login failed' / connection-failed error on a null token).

**Test impact:** `test/unit/backend_service_login_timeout_gap_test.dart` locks
the current real behavior as a tripwire: with a never-completing fake
`POST /token`, advancing fake time 30 s leaves the login future incomplete and
no token persisted. The doc comment of
`test/unit/backend_service_timeout_contracts_test.dart` currently claims every
call in the service is bounded; once the fix lands, invert the gap test to
expect a `TimeoutException` result (null token) and update that claim.

## 2026-11-20 — Scalar `config_schema` crashes the AppsTab detail/config dialogs

**Severity:** medium  
**Location:** `lib/settings/tabs/apps_tab.dart` — `_showAppDetails` (lines 114-117) and `_configureApp` (line 195).

**Observed:** Both dialogs cast `manifest['parameters']`, `['outputs']` and `['config_schema']` straight to `List<dynamic>? ?? []`. The backend normally ships lists, but a hand-edited/cached manifest with a scalar or string in any of those fields makes the cast throw a `TypeError` synchronously from the Details / Configure button's `onPressed` (it is outside the `jsonDecode` try/catch). The tap produces no dialog, no snackbar and no explanation — the splash is the only feedback.

**Expected:** Read these fields through a defensive list reader (accept a real `List`, fall back to `[]` for any other shape), so a malformed manifest opens the dialog with the base rows / a "no configurable settings" message instead of throwing.

**Test impact:** `test/widget/settings_malformed_payload_tripwires_test.dart` locks the current throw: a scalar `config_schema` produces a captured `TypeError` and opens neither the Details nor the Configure dialog, while a real boolean alarm flag is asserted as the contrast. Once the fix is merged, invert those to expect the fallback rows/message. A fix exists on the sibling `build/fe-settings` branch (commit `7825198`) and is awaiting merge into this branch.

## 2026-11-20 — Stringified alarm `triggered` flag renders a fired alarm as pending

**Severity:** low  
**Location:** `lib/settings/tabs/alarms_tab.dart` — the alarm row builder (line 190).

**Observed:** The fired state is computed as `alarm['triggered'] == true`. A cached or hand-edited payload that spells the flag as `"true"` or `1` compares false, so a fired alarm is rendered with the orange pending icon, no "Triggered" label, and a Cancel action that the backend will reject (the alarm has already fired).

**Expected:** Parse the flag defensively (bool, plus the string/int spellings the backend and caches can produce) before choosing the icon, label and action.

**Test impact:** `test/widget/settings_malformed_payload_tripwires_test.dart` locks the current contract: a string `"true"` renders the pending icon and Cancel action with no "Triggered" text, while a boolean `true` still renders the triggered state. Once the fix is merged, invert the string case to expect the fired rendering. A fix exists on the sibling `build/fe-settings` branch (commit `8bdc007`) and is awaiting merge into this branch.

## 2026-11-20 — Drifted timing payloads overflow the legend percentages and idle label

**Severity:** low  
**Location:** `lib/services/api_service/models.dart` — `TimingBreakdown` getters (lines 481-503); rendered by `lib/dashboard/stats_screen.dart` — `_timingLegend` (line 324) and `_timingCard` (line 291).

**Observed:** `generatingPct` / `harnessPct` / `waitPct` are `component / total * 100` with no clamp, so a component larger than the total renders e.g. `"200.0%"` in the legend (while the bar painter coerces the segment to full — the two contradict). An overflowing JSON number such as `1e400` decodes to `double.infinity`, yielding `"Infinity%"` and labels like `"NaNms"` / `"-Infinityms"`. `idlePct` is clamped and stays finite, but `idleLabel` (`_fmtMs(total - generating - harness)`) is not. In the infinite case the unbounded pct also breaks `_TimingStackPainter` before the legend can render.

**Expected:** Clamp every legend percentage to 0–100 and treat non-finite inputs as 0; guard `_fmtMs` against non-finite durations so the idle row shows a finite value.

**Test impact:** `test/unit/timing_nonfinite_drift_tripwires_test.dart` locks the model-layer outputs (200%, `Infinity%`, `NaNms`, `Infinitym`) and `test/widget/stats_drifted_timing_legend_test.dart` locks the rendered over-100% / negative idle label. Once the fixes land, invert these to the clamped/finite values. A fix for the legend percentages exists on the sibling `build/fe-flow` branch (commit `2c0437d`) and one for the idle duration at `93d9a99`, both awaiting merge into this branch.

## 2026-11-20 — A failing dashboard pause PUT settled after disposal calls setState on an unmounted screen

**Severity:** medium  
**Location:** `lib/dashboard/dashboard_screen.dart` — `DashboardScreen._togglePause` (catch block at lines 115-135).

**Observed:** The pause/resume action optimistically flips the agent status, awaits `AgentService.updateAgent`, and on failure rolls the status back with an unguarded `setState(() => _runtimes[idx].agent.status = oldStatus)` **before** its `if (!mounted) return;` check (line 119). The success path is correctly guarded (line 108), but the error path is not. If the user leaves the dashboard while a PUT is in flight and the backend then rejects it (e.g. a slow 500), the rollback runs against a disposed `State`: Flutter reports `"setState() called after dispose(): _DashboardScreenState ... (lifecycle state: defunct, not mounted)"` as a late async error. The rollback is pointless (the widget is gone) and the error is logged, so the failure is both harmless and noisy — but it indicates the async action is not torn down with its screen, exactly the class of bug the onboarding disposal guards already prevent.

**Expected:** Move the `if (!mounted) return;` check to the very top of the catch block (before the rollback `setState`), matching the success path. The optimistic mutation lives only in this widget, so there is nothing to roll back once it is disposed.

**Test impact:** `test/widget/dashboard_toggle_dispose_test.dart` locks the current contract as a tripwire: with the PUT gated, the dashboard is disposed while the request is in flight, then the gate completes with a 500. A guarded `Zone` captures the resulting `"setState() called after dispose()"` error so the tripwire can assert it happened without failing the suite; the control asserts a successful PUT settled after disposal produces no error. Once the guard is fixed, invert the tripwire to `expect(errors, isEmpty)` (and drop the reason string).

## 2026-11-20 — Malformed probe results crash or raw-error the four settings Test dialogs

**Severity:** medium  
**Location:** the provider/model "Test connection" result dialogs:
`lib/settings/tabs/models_tab.dart` (`_test`, casts at lines 99 and 122),
`lib/settings/tabs/providers_tab.dart` (`_testProvider`, lines 117 and 139),
`lib/settings/provider_form_screen.dart` (`_test`, lines 181 and 199), and
`lib/settings/model_management_screen.dart` (`_testModel`/`_showTestResult`,
lines 86 and 115).

**Observed:** These four widgets cast the probe response fields with strict
`result['available'] as bool? ?? false` and `(result['latency_ms'] as num)`.
The model-layer readers have strict-cast tripwires, but the widget layer had
none. A self-hosted backend that echoes a string (`"true"` / `"42"`) in either
field produces two distinct failures:

- A string `latency_ms` is cast **inside the `showDialog` builder**, i.e. on a
  later frame and outside the surrounding `try/catch`. The `TypeError` escapes
  as a framework error, the result dialog never renders its rows, and the user
  is left without a result (the probe's optimistic active-state change has
  already been applied in three of the four widgets).
- A string `available` hits the cast **inside** the `try`, so it is caught, but
  the only feedback is a raw `TypeError` snackbar (`"type 'String' is not a
  subtype of type 'bool?' in type cast"`), with no friendly message and no
  result dialog.

**Expected:** Read both fields through defensive readers (accept the expected
type, fall back for any other shape) and surface a human-authored failure
message with a usable result row, instead of escaping a `TypeError` or showing
its raw text.

**Test impact:** `test/widget/probe_result_cast_tripwires_test.dart` locks the
current widget-layer contract for all four dialogs with an in-memory
`ProviderService` fake: a string `latency_ms` reports a captured `TypeError`
and renders no result rows, while a string `available` is caught and surfaces
a snackbar (no framework error, no result dialog). These are tripwires, not an
endorsement; when a coercion/hardening fix lands, invert the latency cases to
expect a rendered (coerced or zeroed) latency row and the available cases to
expect a friendly message.
