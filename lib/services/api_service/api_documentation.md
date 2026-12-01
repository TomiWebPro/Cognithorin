# Cognithor Frontend — API Service Documentation

## Overview

This document describes the frontend API service layer for communicating with the Cognithor backend. The service implements a three-tier security model:

1. **Public** — health check, server info (plain HTTP)
2. **Login** — credentials exchanged for JWT (plain HTTP)
3. **Encrypted** — all authenticated payloads encrypted with AES-256-GCM using key derived from JWT
4. **Onboarding (plain-authenticated)** — `/onboarding/*` requires a JWT Bearer header but the backend explicitly excludes it from the encryption middleware, so requests/responses are plain JSON or raw PNG bytes (not the AES envelope). See `OnboardingService`.

## Security Architecture

```
Flutter App                    Cognithor Backend
┌──────────────┐               ┌──────────────────┐
│              │   GET /        │                  │
│  Connect     │──────────────→│  Public routes    │
│  Screen      │←──────────────│  (plain JSON)     │
│              │   server info  │                  │
├──────────────┤               ├──────────────────┤
│              │   POST /token  │                  │
│  Login       │──────────────→│  Login route     │
│  Form        │←──────────────│  (plain JSON)     │
│              │   JWT          │                  │
├──────────────┤               ├──────────────────┤
│              │   Encrypted    │                  │
│  ApiClient   │──────────────→│  Middleware       │
│  (AES-256-   │←──────────────│  (decrypt/encrypt)│
│   GCM)       │   Encrypted    │                  │
└──────────────┘               └──────────────────┘
```

### Encryption Flow

1. Client obtains JWT via `POST /token`
2. `ApiClient.setToken(jwt)` derives AES-256 key: `SHA-256(JWT)` → 32 bytes
3. All subsequent requests: the JSON body is encrypted with AES-256-GCM and sent as an `{"iv": "...", "data": "..."}` envelope; the JWT itself travels in the `Authorization: Bearer` header (no `_token`/`_body` wrapper)
4. All responses: received as `{"iv": "...", "data": "..."}`, decrypted using same key
5. When JWT expires → re-login → new JWT → new key automatically
6. **Single-session**: each login increments a `token_version` (embedded as `ver` in JWT). If someone else logs in as the same user, the old JWT gets `401 Token superseded by another login` on next use. The client distinguishes this from an ordinary expired-token `401 Could not validate credentials` (see the `onUnauthorized` handling below): on supersession it **disconnects** and clears the JWT instead of silently re-logging in. A silent re-login would mint a fresh JWT and increment `token_version` again, evicting the session that legitimately replaced this one — the two sessions would keep superseding each other on every request/health probe (login ping-pong) and the backend's single-session guarantee could never hold. Expiry/invalid-token 401s still trigger transparent session recovery. The supersession is **latched** in `BackendConnectionService._superseded`: once seen, no background 401 may start a silent recovery login until the user explicitly reconnects (`tryConnect()`/`login()`) or `disconnect()` is called. Without the latch, clearing the JWT was insufficient — the mounted UI keeps calling authenticated endpoints, whose unauthenticated 401s re-fire `onUnauthorized` and mint a fresh login, restarting the ping-pong.
7. **Refresh**: `POST /settings/token/refresh` issues a new JWT; `SettingsService.refreshToken()` installs it via `setToken`, re-deriving the AES key so the encrypted channel keeps working with the fresh token. `ApiClient.onTokenChanged` notifies `BackendConnectionService` of every such rotation so its cached token (used by the `/users/me` health probes) is updated too. Without this the monitor would keep probing with the stale, near-expiry token, 401 once it expires, and trigger a recovery re-login that bumps `token_version` — superseding the freshly refreshed token.
8. **Integrity guard**: if a 2xx response *is* an `{"iv","data"}` envelope but cannot be decrypted with the current JWT-derived key (token rotated or superseded mid-flight), `ApiClient` throws an `ApiIntegrityException` (a dedicated `ApiException` subtype) rather than handing the raw envelope to model parsers, which would silently decode it into empty/default fields. The distinct type marks it as a client-side integrity failure, not an auth rejection — so `AuthService.getUserInfo()`, which deliberately collapses real auth rejections to `null`, rethrows it instead of reporting "no user" for a key mismatch. The same guard applies when there is **no key installed at all**: an authenticated request that is still in flight when the JWT is cleared (logout or supersession calling `setToken(null)`) can return an envelope keyed to the token that was valid when it was sent, so `_decryptResponse()` also throws `ApiIntegrityException` for an envelope on the no-key branch instead of returning it as a plain successful map. Plain `{"detail": ...}` error bodies and encryption-excluded routes still fall back to plain status handling as before.
9. **Status gate after decryption**: decrypting a body successfully does not by itself make the response a success. The backend encrypts every 2xx **and 3xx** body, so `ApiClient` runs both the single-object (`get`/`post`/`put`/`patch`/`delete`) and list (`getList`) paths through the same HTTP status check *after* decryption. Without this, an encrypted redirect/error payload would be handed to a model parser as if it were a valid entity and an encrypted 401 would never fire `onUnauthorized` to trigger session recovery. The status check lives after decryption so it cannot swallow the dedicated "token/key mismatch" `ApiIntegrityException` raised when an envelope fails to decrypt.
10. **Response-shape guards**: every backend list endpoint returns a JSON array and every single-object endpoint returns a JSON object. `ApiClient` throws a plain `ApiException` when a 2xx decrypted body has the wrong shape. Previously a non-array list payload was silently wrapped as `[payload]`, which would hand a foreign object to each list model parser and quietly produce empty/default records — the same silent-decode failure the integrity and status guards prevent for single-object responses. `getList()` checks the decrypted body, and `_handleListResponse()` applies the same check to plain/encryption-excluded and no-key responses, so all list tiers are validated at a single choke point. The single-object tier has the matching check on both paths: `_handleResponse()` validates plain 2xx bodies (the `/`, `/health`, `/token` and `/onboarding/*` routes plus every decrypt fallback), so an object-route body that is an array/scalar fails with the same clear `ApiException` rather than an opaque `TypeError`; `_decryptResponse()` applies it *after* decryption and the status gate. There, decrypting and casting inside one `try` used to drop a successfully decrypted non-object body into the decrypt-failure branch, where the raw `{"iv","data"}` body still looked like an envelope and was misreported as an `ApiIntegrityException` (token/key mismatch). Since callers such as `AuthService.getUserInfo()` deliberately rethrow that type, a backend shape change must never be dressed up as a client-side integrity failure. This keeps any backend shape change detectable instead of corrupting list or object parsing in the UI.

## Classes

### ApiClient

**File:** `api_client.dart`

Base HTTP client. When a token is set, all request bodies are encrypted and all responses decrypted automatically.

```dart
final client = ApiClient(baseUrl: 'http://localhost:4464');
```

**Methods:**

| Method | Description |
|---|---|
| `setBaseUrl(url)` | Change backend URL — trims whitespace and strips trailing slashes so `/token`, `/health`, etc. are not addressed as `//token`, `//health` (which the backend 404s) |
| `setToken(token?)` | Set/clear JWT — derives AES key automatically and notifies `onTokenChanged` so the connection layer's cached token stays in sync |
| `get(path)` | GET with encrypted response; for encryption-excluded paths (the exact-excluded set plus `/onboarding/*`) it returns the plain response directly instead of attempting decryption |
| `post(path, body)` | POST with encrypted body + decrypted response (plain for encryption-excluded paths) |
| `put(path, body)` | PUT with encrypted body + decrypted response (plain for encryption-excluded paths) |
| `patch(path, body)` | PATCH with encrypted body + decrypted response (plain for encryption-excluded paths) |
| `delete(path)` | DELETE with encrypted response (plain for encryption-excluded paths) |
| `postForm(path, fields)` | POST form-urlencoded (not encrypted); plain response for encryption-excluded paths |
| `getList(path)` | GET expecting JSON array response (plain for encryption-excluded paths) |
| `getPlain(path)` | Authenticated GET returning plain JSON (no decryption) — used for `/onboarding/passkey`, which requires a JWT but is excluded from the encryption middleware |
| `getBytes(path)` | Authenticated GET returning raw bytes (no decryption) — used for the onboarding QR PNG |

The encryption-exclusion rule (backend `EXACT_EXCLUDED` + `/onboarding/*`) is
enforced at the transport layer for **every** verb: `post`, `put`, `patch`,
`delete` and `postForm` send plain bodies and read plain responses for excluded
paths, just like `get`/`getList`. No current write route is excluded, so this is
a defensive guarantee — it keeps the three-tier model correct if a write route
is later moved under an excluded prefix (or the login tier is routed through
`post`), instead of silently emitting an AES envelope the backend would not
unwrap.

`ApiClient._isEncryptionExcluded` mirrors the backend's `_is_excluded` prefix
check **exactly**: the excluded prefix matches `/onboarding/...` (and the
legacy `/onboarding?...` spelling), but not the bare `/onboarding` path. That
keeps the plain tier limited to the routes the backend actually excludes — if
an authenticated route were ever mounted at exactly `/onboarding`, the client
would still send the encrypted envelope the middleware expects.

### AuthService

**File:** `auth_service.dart`

```dart
final auth = AuthService(client);
bool ok = await auth.login('admin', 'admin');
// Token stored in ApiClient, encryption key derived automatically

// Typed variant: parse the POST /token response into LoginResult
// (access_token + token_type) while still installing the token:
final result = await auth.authenticate('admin', 'admin');
print(result?.accessToken); // JWT
print(result?.tokenType);   // 'bearer'

// Public (plain) server info — unauthenticated root probe:
final serverInfo = await auth.getServerInfo(); // -> BackendInfo

// Public (plain) heartbeat — server liveness, no JWT/AES:
final publicHealth = await auth.getPublicHealth(); // -> PublicHealthStatus

// Authenticated (encrypted) health probe — verifies JWT + AES channel:
final health = await auth.getSecuredHealth(); // -> SecuredHealthStatus
```

`login()` uses `ApiClient.postRaw()` so the credentials are sent as **plain JSON**
(the **login** tier). `/token` is in the backend's `EXACT_EXCLUDED` set and is
not part of the encryption middleware; sending the body through `post()` would
wrap it in the AES envelope whenever a JWT is already installed on the client
(re-auth with a stale/expired token), which the backend parses as an empty
username and rejects with 401. A 401 from `postRaw()` is a rejected credential
pair, not a lost session, so it does **not** fire `ApiClient.onUnauthorized`
(the recovery hook for authenticated calls) — doing so would silently re-login
with the stored credentials behind the login form's back and burn an extra
attempt against the backend's login rate limiter. `getPublicHealth()` reads the
plain `GET /health` heartbeat (public tier — no JWT/AES) into a
`PublicHealthStatus`. `getUserInfo()` and `getSecuredHealth()` are authenticated
(encrypted) calls.

### NotesService

**File:** `note_service.dart`

CRUD service for the authenticated agent-notes endpoints. Bare-id routes require
the owning `agent_id` as a query parameter (backend Issues #144/#145); the
service always supplies it so requests are correctly scoped.

```dart
final notes = NotesService(client);
final list = await notes.getNotes('agent-1');
final created = await notes.createNote(
  'agent-1', title: 'Todo', content: '...', maxInteractions: 10);
final one = await notes.getNote(created.noteId, agentId: 'agent-1');
await notes.updateNote(created.noteId, agentId: 'agent-1', content: 'updated');
await notes.extendNote(created.noteId, agentId: 'agent-1', maxInteractions: 20);
await notes.deleteNote(created.noteId, agentId: 'agent-1');
```

### EncryptionService

**File:** `encryption_service.dart`

```dart
// Derive AES-256 key from JWT
Uint8List key = EncryptionService.deriveKey(jwt);

// Encrypt/decrypt with raw key bytes
Map<String, String> enc = EncryptionService.encrypt(plaintext, key);
String plain = EncryptionService.decrypt(enc, key);
```

Uses AES-256-GCM via PointyCastle. IV is 12 random bytes per call.

### TimeService

**File:** `time_service.dart`

Simulated-clock configuration (`GET`/`PUT /time/config`), authenticated and encrypted. Responses/requests parse to `TimeConfig` (`real_epoch`, `agent_epoch`, `ratio`).

```dart
final time = TimeService(client);
final cfg = await time.getConfig();
final updated = await time.updateConfig(ratio: 2.0);
await time.setConfig(cfg);
```

### BackendConnectionService

**File:** `backend_service.dart`

Manages connection lifecycle:

1. `loadSavedUrl()` — load previously saved URL from SharedPreferences
2. `tryConnect(url)` — ping server root endpoint
3. `autoDetect()` — try common ports (4464, 8000, 8080). The probes run
   concurrently, so after they all finish it re-applies the winning URL to
   `_currentUrl`/`_status` — otherwise the last probe to complete would leave
   the connection state pointing at an unreachable address and the next
   `login()` would send `POST /token` to the wrong backend.
4. `login(username, password)` — plain POST to `/token` → returns JWT and installs it on `ApiClient` via `setToken`, deriving the AES-256-GCM key so the authenticated tier is ready immediately (idempotent for callers that also call `setToken`). Like silent recovery, it captures the session generation at entry and re-checks it after the POST await: an explicit `disconnect()`/`tryConnect()` during the in-flight login aborts it (returns `null`, installs no token), so a stale 200 cannot reinstall a JWT, re-derive the AES key, restart monitoring and re-save credentials on top of the newer session state (which would also bump backend `token_version` and supersede a newer session). Both callers already treat `null` as a login failure.
5. `startMonitoring()` — heartbeat every 5s via `/health` + `/users/me`
6. `disconnect()` — clear state, stop monitoring

`ApiClient.onTokenChanged` keeps the cached token in sync with every rotation
that goes through `ApiClient.setToken` (login, token refresh, session recovery),
so the 5s `/users/me` health probe never sends an outdated JWT — notably after
`SettingsService.refreshToken()`, which would otherwise be undone by a recovery
login that bumps the backend's `token_version`.

On a 401 from any authenticated call, `ApiClient.onUnauthorized(String message,
String? token)` receives the backend `detail` and the JWT that request was sent
with. A 401 whose token no longer matches the client's current JWT is ignored:
several authenticated calls can be in flight when a token is rotated (recovery,
refresh, re-login), and a late 401 from the superseded token would otherwise
spawn a duplicate recovery (bumping `token_version` and evicting the fresh JWT)
or clear a valid session on a stale supersession detail. This mirrors the
`/users/me` health probe's `probeToken` guard. An ordinary expired/invalid-token 401
(`Could not validate credentials`) triggers `_tryRecover()` (re-login with stored
credentials). A single-session supersession 401 (`Token superseded by another
login`) instead disconnects and clears the JWT — no silent re-login — because a
fresh login would bump `token_version` and kick out the session that replaced
this one. The `/users/me` health monitor parses the same plaintext `detail` and
applies the same rule. `_handleSupersession()` also advances `_sessionGeneration`
(like `disconnect()`/`tryConnect()`/`login()`), so an explicit `login()` or a
silent recovery whose awaited `POST /token` is still in flight detects the
transition on its post-await generation check and discards the freshly minted JWT
instead of reinstalling it on top of a latched, recovery-disabled session.
`login()` additionally re-checks `_superseded` after its await (as
`_recoverSession` already did), so a supersession latched mid-`POST` can never
leave a "connected" client whose latch silently blocks all future recovery. A re-entrancy guard (`_isRecovering`) prevents the
recovery's own `/users/me` verification probe — which also travels through
`ApiClient` — from firing `onUnauthorized` again and spawning a nested
recovery/login loop (and clobbering the in-flight recovery's connection state).
While a recovery is running, further 401 callbacks are ignored. The 5s `/users/me`
health monitor likewise bails out while `_isRecovering` is set: its timer keeps
firing while recovery's credential load and `POST /token` are in flight, and the
cached `_token` still holds the old (401-ing) JWT, so an unguarded probe would
disconnect with "Authentication lost" — or clear the JWT on a supersession
detail — underneath the recovery, only for the recovering call to flip the state
back to connected (or mint a fresh login that evicts the session which legitimately
replaced this one). Supersession during recovery is already detected by the
recovery's own verification probe via `onUnauthorized`, so skipping the parallel
probe loses no signal.

The base URL is normalized (whitespace trimmed, trailing slashes stripped) in
`tryConnect()`/`saveUrl()` and in `ApiClient.setBaseUrl()` before any endpoint
path is appended, so a pasted `http://host:8000/` cannot turn the login, health
and `/users/me` probes into double-slash paths that the backend rejects with 404.

### OnboardingPasskey

**File:** `backend_service.dart`

Carries initial connection credentials from backend QR/passkey:

```dart
OnboardingPasskey {
  String host,       // e.g. "192.168.1.100"
  int port,         // e.g. 8000
  String username,  // e.g. "admin"
  String password,  // e.g. "admin"
  bool encryptionAvailable,  // backend-reported cipher availability (may be false)
}
```

Decoded from base64. Used to auto-fill connection form.

## Connection Flow

```
┌─────────────────────────────────────────────────────┐
│ 1. App starts                                        │
│    ├─ Load saved URL from SharedPreferences          │
│    └─ If found → tryConnect() → if OK → monitor     │
│                                                      │
│ 2. Connect Screen                                    │
│    ├─ Auto-detect on common ports                    │
│    ├─ Manual entry (host + port)                     │
│    ├─ QR scan (URL or passkey)                       │
│    └─ Paste passkey                                  │
│                                                      │
│ 3. Connection Verified                               │
│    ├─ Show server info (name, version, status)       │
│    └─ Show login form (username + password)          │
│                                                      │
│ 4. Login                                             │
│    ├─ POST /token with credentials (plain HTTP)      │
│    ├─ On success → JWT stored                        │
│    ├─ ApiClient.setToken(jwt) → AES key derived      │
│    └─ Navigate to settings screen                    │
│                                                      │
│ 5. Normal Operation                                  │
│    ├─ All API calls encrypted with AES-256-GCM       │
│    ├─ JWT in Authorization: Bearer header            │
│    ├─ Health monitor runs every 5s                   │
│    ├─ On 401 "Token superseded by another login" →   │
│    │  another session logged in: DISCONNECT (no      │
│    │  silent re-login — that would evict that session)│
│    └─ On 401 "Could not validate credentials" →      │
│       transparent recovery re-login                  │
└─────────────────────────────────────────────────────┘
```

## Endpoint Coverage

### Complete endpoint → service matrix

The authoritative cross-check against the backend (`api_service/routers/*.py`).
Every FastAPI route is listed with its HTTP method, path and the service method
that calls it. Tiers: **P** = public plain, **L** = login plain, **A** =
authenticated AES-256-GCM, **A-plain** = authenticated but encryption-excluded
(plain JSON / raw bytes). Keeping this matrix complete makes any future backend
route addition or removal detectable as a drift in one place.

> **Audit baseline — 2026-11-21, backend HEAD `7b34f7b`.** Verified line-by-line
> against `api_service/routers/*.py` (all 13 mounted routers, 65 routes): every
> route has a matching service method below with the correct HTTP verb,
> path/query params, request payload keys, response model and security tier.
> The backend's `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` match
> `ApiClient._isEncryptionExcluded` byte-for-byte, and the AES-256-GCM wire
> format matches `api_service/encryption.py` (SHA-256(JWT) key, 12-byte IV,
> 128-bit tag, no AAD, base64 `iv`/`data`; the middleware encrypts every 2xx
> **and 3xx** body and leaves 4xx plaintext). Pass-through core-service shapes
> (notes/alarms/diary rows and the tracker token/timing/idle maps) were traced
> against their `fromJson()` shapes. The per-endpoint sections below document the
> normalize-on-write registries, `NotesService` partial-row backfills and the
> runtime alarm-backfill workaround in detail.
>
> HEAD history: baseline `c7e663c` → `c517b82` → `f823563` → `1fff956` →
> `61520e6` → `de4e556` → `5e2739a` → `7666d56` → `c943961` → `0d4e357` → `b7a2fb2` → `b7ec4b0` → `49e50a3` → `c0b6439` → `43d6e0a` → `bf6c609` → `7b34f7b`. `c517b82`/`1fff956` touched only `apps/`,
> `proposals/` and `tests/`; `f823563` touched only `README.md`, `BATCH-QUEUE.md`
> and `queues/media.md`; `61520e6` touched only `README.md` and `BATCH-QUEUE.md`;
> `de4e556` touched only `apps/parallel_planner`, `apps/plan_validate` and
> `apps/step_orderer` (manifest/handler churn); `5e2739a` touched only
> `README.md` and `BATCH-QUEUE.md`; `7666d56` touched only
> `proposals/merge/preflight.md` and `tests/sim_observe.py`; `c943961` touched only
> `apps/*` (removed `evidence_saturation`/`evidence_sufficiency`/`fetch_queue`/
> `query_planner`/`question_intake`, reworked `research_loop`),
> `proposals/merge/research_loop.md` and `tests/sim_observe.py`; `0d4e357` touched only
> `README.md` and `BATCH-QUEUE.md` (doc-only); `b7a2fb2` touched only
> `proposals/merge/run_control.md`, `run_compose.md` and `run_diagnose.md` (spec-doc-only);
> `b7ec4b0` is app-catalogue churn — adds `apps/run_compose`, removes eight apps
> (`branch_gate`/`branch_merge`/`capability_match`/`goal_decompose`/`loop_control`/
> `recipe_capture`/`recipe_match`/`task_board`) and touches
> `proposals/merge/run_compose.md` + `tests/sim_observe.py`; `49e50a3` touched only
> `README.md` and `BATCH-QUEUE.md` (doc-only — refreshes the app table for the
> merged `run_compose` cluster). `git diff b7ec4b0..HEAD -- api_service/` (and
> therefore `git diff b7a2fb2..HEAD -- api_service/`) is empty, so no API router,
> middleware or response emitter changed. `c0b6439` is a later `merge-spec`
> SPEC-only commit. `43d6e0a` is a later `gate` commit touching only
> `README.md`/`BATCH-QUEUE.md` (doc-only — refreshes the app table for the
> merged `run_control` cluster). `bf6c609` is app-catalogue churn (adds
> `apps/run_diagnose`, removes eight research/report apps) plus spec/test
> changes; `7b34f7b` is a `merge-spec` SPEC-only commit (`split source_hygiene
> cluster SPEC`, touching only `proposals/merge/source_hygiene.md` and
> `proposals/merge/source_judgment.md`). `git diff 43d6e0a..HEAD -- api_service/`
> is empty (routers, middleware and encryption byte-identical), so the
> 65-route matrix is still unchanged at the current HEAD.
> None changed an API router or middleware
> file (`git diff f823563..HEAD -- api_service/` is empty,
> `git diff 1fff956..HEAD -- api_service/` touches neither routers nor
> middleware, and `git diff 61520e6..HEAD -- api_service/`,
> `git diff de4e556..HEAD -- api_service/` and
> `git diff 5e2739a..HEAD -- api_service/` are all empty), so the 65-route
> matrix below is unchanged. App catalogue churn (adding
> `launch_decision`/`plan_rehearsal`, removing `change_scorecard`/`goal_gate`/
> `parallel_planner`/`step_orderer`, reworking `plan_validate`) changes the
> *contents* of `GET /apps`, not the endpoint contract. The reworked
> `plan_validate` manifest declares `config_schema` entries with `label` and
> numeric/boolean/list/object `default` values, all of which
> `AppConfigField.fromJson()` parses through its coercion helpers. The later
> `c943961` churn (reworking `research_loop`, removing the five research apps)
> likewise only changes `GET /apps` *contents*: the reworked `research_loop`
> manifest's `parameters`/`outputs`/`config_schema` entries use `name`/`type`/
> `label`/`description`/`required`/`default`/`enum` field shapes already covered
> by `AppParameter.fromJson()`/`AppConfigField.fromJson()` coercion, so no
> endpoint contract or model parsing changed. The `b7ec4b0` churn likewise only
> changes `GET /apps` *contents*: the added `run_compose` manifest's
> `parameters`/`outputs`/`config_schema` entries use `name`/`type`/`label`/
> `description`/`required`/`default`/`enum` shapes already covered by those
> coercion helpers — including polymorphic `default` values (`[]`, `{}`, ints,
> strings), boolean `required` flags and the string-list `enum`.
> **To re-audit, compare the backend HEAD to `7b34f7b` first**; if it changed,
> re-check the routers before trusting the matrix.
>
> Verification log (all `flutter analyze` clean / `flutter test` pass — 2 tests
> — unless noted):
>
> | Date | Backend HEAD | Scope | Result |
> |---|---|---|---|
> | 2026-11-21 | `7b34f7b` | Fresh independent audit at unchanged backend HEAD (`git rev-parse --short HEAD` = `7b34f7b`; `git log 7b34f7b..HEAD` empty, `git diff 7b34f7b..HEAD -- api_service/` empty, backend tree clean). Mechanical 65-route decorator scrape across all 13 mounted routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time) matched row-for-row; **three parallel read-only source-level slice audits** (routers↔services verb/path/query/payload/tier for all 65 routes; every `models.dart` `fromJson()` ↔ backend emitter/dataclass — 44 factories + 2 onboarding factories; transport/encryption/auth/connection ↔ `middleware.py`/`encryption.py`/`auth.py` + the raw `GET /` probe) re-read actual source rather than prior doc claims | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`. The backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains (already backfilled by `RuntimeService` in both runtime methods). Endpoint usage unchanged, so no service code change was needed; this run instead **refreshed the stale audit baseline header/re-audit instruction from `43d6e0a` to the current backend HEAD `7b34f7b`** and appended the two post-baseline commits (`bf6c609`, `7b34f7b`) to the HEAD history. Out-of-scope `analysis_options.yaml` edit left untouched; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-21 | `7b34f7b` | Fresh independent audit at advanced backend HEAD (`git rev-parse --short HEAD` = `7b34f7b`; the only post-`bf6c609` commit is `merge-spec` SPEC churn — `split source_hygiene cluster SPEC` — touching only `proposals/merge/source_hygiene.md` and `proposals/merge/source_judgment.md`; `git diff bf6c609..HEAD -- api_service/` empty, backend tree clean). Mechanical 65-route decorator scrape across all 13 mounted routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time) matched row-for-row against the service matrix; **three parallel read-only source-level slice audits** (routers↔services verb/path/query/payload/tier for all 65 routes; every `models.dart` `fromJson()` ↔ backend emitter/dataclass — 44 factories + 2 onboarding factories; transport/encryption/auth/connection ↔ `middleware.py`/`encryption.py`/`auth.py`) re-read actual source rather than prior doc claims | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`. The backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains (already backfilled by `RuntimeService` in both runtime methods); the app-SPEC churn changes only proposal docs, not `GET /apps` contents or any endpoint contract. Endpoint usage unchanged, so this run's only change is this documentation verification-log row. Out-of-scope `analysis_options.yaml` edit left untouched; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-21 | `bf6c609` | Fresh independent audit at advanced backend HEAD (`git rev-parse --short HEAD` = `bf6c609`; the only post-`43d6e0a` commit is app-catalogue churn adding `apps/run_diagnose` and removing `contract_diff`/`contract_ledger`/`criterion_trace`/`param_bridge`/`plan_drift`/`replan`/`run_report`/`step_check`/`value_provenance`, plus spec/test changes; `git diff 43d6e0a..HEAD -- api_service/` empty, `api_service/` router+middleware+encryption checksums byte-identical to `43d6e0a`, backend tree clean). Mechanical scrape of all 65 `@router.*` decorators across the 13 mounted routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time) matched row-for-row against the service matrix and every API path literal in `lib/services/`; three parallel read-only source-level slice audits (routers↔services verb/path/query/payload/tier for all 65 routes; every `models.dart` `fromJson()` ↔ backend emitter/dataclass; transport/encryption/auth/connection ↔ `middleware.py`/`encryption.py`/`auth.py`) re-read actual source rather than prior doc claims, plus a personal full read of `api_client.dart` | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`. The backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains (already backfilled by `RuntimeService` in both runtime methods); the app-catalogue churn only changes `GET /apps` contents (the added `run_diagnose` manifest's `parameters`/`outputs`/`config_schema` entries use field shapes already covered by `AppParameter.fromJson()`/`AppConfigField.fromJson()` coercion), not the endpoint contract. Endpoint usage unchanged, so this run's only change is this documentation verification-log row. Out-of-scope `analysis_options.yaml` edit left untouched; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-20 | `43d6e0a` | Fresh independent audit at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `43d6e0a`; `git log 43d6e0a..HEAD` empty, `git diff 43d6e0a..HEAD -- api_service/` empty, backend tree clean). Mechanical 65-route decorator scrape across all 13 mounted routers matched row-for-row; **three parallel source-level slice audits** (routers↔services verb/path/query/payload/tier; every `models.dart` `fromJson()` ↔ backend emitter/dataclass; transport/encryption/auth/connection ↔ `middleware.py`/`encryption.py`/`auth.py`) re-read actual source rather than prior doc claims | 65 = 65 in every pass; zero uncovered endpoints or stale/wrong models. **Fix (in-scope auth bug):** `_handleSupersession()` latched `_superseded` and cleared the JWT but did **not** advance `_sessionGeneration` (unlike `disconnect`/`tryConnect`/`login`). An explicit `login()` captures the generation at entry and re-checks it only after its awaited `POST /token`; a `401 Token superseded by another login` latched mid-POST (e.g. a mounted dashboard widget's in-flight request during a reconnect-over-dashboard) left the generation unchanged, so login's post-await check passed, reinstalled the freshly minted JWT and reported "connected" — but with `_superseded == true`, permanently disabling all silent recovery, while that POST had bumped backend `token_version` and evicted the legitimate session that replaced us. `_handleSupersession()` now advances `_sessionGeneration` so any in-flight login/recovery aborts, and `login()` additionally re-checks `_superseded` after its await (matching `_recoverSession`). Endpoint usage unchanged; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-20 | `43d6e0a` | Fresh independent 3-slice source audit at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `43d6e0a`; `git log 43d6e0a..HEAD` empty, `git diff 43d6e0a..HEAD -- api_service/` empty, backend tree clean). Mechanical scrape of all 65 `@router.*` decorators across the 13 mounted routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time) matched row-for-row against the 65-row service matrix and every API path literal in `lib/services/`; **three parallel source-level slice audits** (routers↔services verb/path/query/payload/tier for all 65 routes; every `models.dart` `fromJson()` ↔ backend emitter/dataclass — 44 factories; transport/encryption/auth/connection ↔ `middleware.py`/`encryption.py`/`auth.py`) re-read actual source rather than prior doc claims. Spot-checks: owner-scoped bare-id note/alarm `agent_id` query params, stats `periods`/`agent_id`, payload keys, AES-256-GCM wire format + exclusion set byte-for-byte, all coercion helpers | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or transport/encryption defects. **Fix (in-scope auth bug):** `BackendConnectionService.login()` advanced `_sessionGeneration` at entry but never re-checked it after its in-flight `POST /token` — unlike `_recoverSession`, which re-checks after every await. An explicit `disconnect()`/`tryConnect()` during that POST would advance the generation, yet the old 200 response still reinstalled its JWT via `setToken` (re-deriving the AES key, overwriting cached `_token`) and returned it, so both callers (`tryConnect`, `connect_screen._login`) wrote the stale token back, re-saved credentials and restarted monitoring — undoing the disconnect and bumping backend `token_version` (superseding any newer session). It now captures the generation at entry and returns `null` without installing the token if it changed across the await; both callers already treat `null` as login failure. Endpoint usage unchanged; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-20 | `43d6e0a` | Fresh independent 3-slice source audit at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `43d6e0a`; `git diff 43d6e0a..HEAD -- api_service/` empty, backend tree clean): all 65 `@router.*` routes matched against service verb/path/query/payload/tier; every `fromJson()` checked against backend emitters/dataclasses; AES-256-GCM wire format, exclusion set and session/connection lifecycle re-read from source | 65 = 65 in every slice; zero uncovered endpoints or stale/wrong models. **Fix (in-scope auth bug):** an explicit `disconnect()` during an in-flight silent recovery was not cancelled — the recovery could reinstall the freshly minted JWT (bumping backend `token_version`) and flip status back to `connected` while monitoring was stopped and credentials cleared, and its two result handlers could write a stale disconnect error over the new session. Added a monotonic `_sessionGeneration` bumped by `disconnect()`/`tryConnect()`/`login()`, captured at recovery entry and re-checked after every await, plus generation guards in both recovery result handlers. Endpoint usage unchanged; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-20 | `43d6e0a` | Fresh independent audit at unchanged backend HEAD (`git rev-parse --short HEAD` = `43d6e0a`; backend tree clean; `git diff 43d6e0a..HEAD -- api_service/` empty). Mechanical scrape of all 65 `@router.*` decorators across the 13 mounted routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time; no `APIRouter` prefix or `include_router` prefix) plus a full enumeration of every API path literal under `lib/services/`, matched row-for-row. Three parallel read-only source audits (routers↔services verb/path/query/payload/tier for all 65 routes; every `models.dart` `fromJson()` ↔ backend emitter/dataclass; transport/encryption/auth/connection ↔ `middleware.py`/`encryption.py`/`auth.py`) re-read actual source rather than prior doc claims, plus a personal full read of `api_client.dart` and every service file. Spot-checks: middleware `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` mirrored byte-for-byte in `ApiClient._isEncryptionExcluded` (incl. bare `/onboarding` not excluded); `alarm_service`/`alarm_svc` runtime backfill still needed at this HEAD; `AppRecord.manifest`/`AgentAppRecord.config` declared `Optional[str]` in `apps_service/models.py`, justifying their strict casts; `generate_agent_id()` emits 6 URL-safe alphanumerics, so raw `agentId` interpolation cannot truncate a path; bare-id note/alarm routes still take a mandatory `agent_id` query param supplied by the services | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or in-scope auth/encryption defects. Endpoint usage unchanged, so this run's only change is this documentation verification-log row. Out-of-scope `analysis_options.yaml` edit and `lib/settings/**` caller bugs left untouched per ownership; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-20 | `43d6e0a` | Fresh independent audit at unchanged backend HEAD (`git rev-parse --short HEAD` = `43d6e0a`; `git log 43d6e0a..HEAD` empty, `git diff 43d6e0a..HEAD -- api_service/` empty, backend tree clean). Mechanical scrape of all 65 `@router.*` decorators across the 13 mounted routers matched row-for-row against the service matrix and every API path literal in `lib/services/`; three parallel read-only source audits (routers↔services verb/path/query/payload/tier for all 65 routes; every `models.dart` `fromJson()` ↔ backend emitter/dataclass for agents/apps/notes/alarms/diary and stats/time/security/settings/auth/base/providers/onboarding; transport/encryption/auth/connection ↔ `middleware.py`/`encryption.py`/`auth.py`) re-read actual source rather than prior doc claims, plus a personal full read of `api_client.dart`, `backend_service.dart`, every service file and the agents/apps/providers/notes/alarms/diary routers. Spot-checks: alarm row emitters (`id`/`alarm_time`/`time_type`/`triggered`/`created_at`) ↔ `AlarmRecord`, bare-id `agent_id` query scoping (#144/#145), AES-256-GCM wire format and exclusion set byte-for-byte, onboarding passkey `qr_code` base64 alphabet | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or in-scope auth/encryption defects. Real caller bugs found in out-of-scope `lib/settings/tabs/` (bare-id note/alarm deletes omit `agent_id` and read `id` instead of `note_id`; `connection_tab.dart` decodes the URL-safe passkey with standard base64) were left untouched per ownership. Endpoint usage unchanged, so this run's only change is this documentation verification-log row. Out-of-scope `analysis_options.yaml` edit left untouched; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-20 | `43d6e0a` | Fresh independent audit at unchanged backend HEAD (`git rev-parse --short HEAD` = `43d6e0a`; backend tree clean; `api_service/` unchanged). Mechanical scrape of all 65 `@router.*` decorators across the 13 mounted routers matched row-for-row against the service paths; three parallel source-level slice audits (routers↔services verb/path/query/payload/tier for all 65 routes; every `models.dart` `fromJson()` ↔ backend emitter/dataclass; transport/encryption/auth/connection ↔ `middleware.py`/`encryption.py`/`auth.py`) re-read source rather than prior doc claims. Personal spot-checks: stats `int()`/`float()` emitters justify the strict casts, AES-GCM wire format + exclusion set byte-for-byte, onboarding QR is standard-base64 (matching `qrCodeBytes`), app-config payload accepts a Map, refresh route needs no body | 65 = 65 in every pass; zero uncovered endpoints or stale/wrong models. **Fix (in-scope auth bug):** `BackendConnectionService._checkHealth()` built its `GET /users/me` Bearer header from `_token` before the await, but only bailed on a 401 if a recovery was *still in flight* when the response was processed. If a UI 401 started a recovery that finished before this stale probe's 401 arrived, the guard saw `_isRecovering == false` and started a *second* recovery — another `POST /token` bumped `token_version` and superseded the JWT the first recovery had just installed (login ping-pong / spurious disconnect). The probe now captures the JWT it was sent with and ignores any response once `onTokenChanged` has rotated `_token` (recovery, token refresh, or supersession), so a 401 on an old token can never mint a new one. Endpoint usage unchanged; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-20 | `43d6e0a` | Fresh independent re-audit at unchanged backend HEAD (`git rev-parse --short HEAD` = `43d6e0a`; `git diff 43d6e0a..HEAD -- api_service/` empty and routers byte-identical to `c0b6439`; clean tree apart from the pre-existing out-of-scope `analysis_options.yaml` edit). Mechanical scrape of all 65 `@router.*` decorators across the 13 mounted routers matched the 65-row service matrix and every API path literal in `lib/services/` row-for-row. Fresh source-level slice checks (not prior doc claims): onboarding passkey `{passkey,qr_code}` + lenient base64 (url-safe/standard) decode, stats `periods`/`agents` envelope unwrapping and `idle` extraction, apps write payload keys (`app_id`/`config`/`persistent`), notes + alarm bare-id routes' mandatory `agent_id` query param, provider-test `model` payload key, the SHA-256(JWT)/12-byte-IV/128-bit-tag/empty-AAD/base64 AES-GCM wire format, the `EXACT_EXCLUDED`/`/onboarding/*` exclusion set in both tiers, and the connection layer's supersession latch/recovery/token-rotation paths. Also re-checked the remaining strict casts in `models.dart` against the backend emitters (`AppRecord` string columns are SQLite TEXT-affinity and its flags pass through `bool()`, so the strict casts are safe; `id` columns are INTEGER PRIMARY KEY) | 65 = 65; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains (backfilled by `RuntimeService` in both runtime methods); out-of-scope `analysis_options.yaml` edit left untouched; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests); no in-scope code change |
> | 2026-11-20 | `43d6e0a` | Fresh independent audit at the advanced backend HEAD (`git rev-parse --short HEAD` = `43d6e0a`; the only post-`c0b6439` commit is `43d6e0a`, a `gate` commit touching only `README.md`/`BATCH-QUEUE.md`; `git diff c0b6439..HEAD -- api_service/` empty, backend tree clean): mechanical 65-route decorator scrape across all 13 mounted routers matched row-for-row; **three parallel source-level slice audits** (services↔routers verb/path/query/payload/tier for all 65 routes; every `models.dart` `fromJson()` ↔ backend emitter/dataclass; transport/encryption/auth/connection ↔ `middleware.py`/`encryption.py`/`auth.py`) re-read actual source rather than prior doc claims | 65 = 65 in every pass; zero uncovered endpoints or stale/wrong models; the backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains (backfilled by `RuntimeService` in both runtime methods); out-of-scope `analysis_options.yaml` edit left untouched. **Fix (in-scope model-parsing hardening):** `AppConfigSchema.fromJson()` used a strict `json['config_schema'] as List<dynamic>?` cast on the top-level array even though the entry-level already went through the hardened `_parseObjectList()` path; because `GET /apps/{app_id}/config-schema` passes the stored manifest's `config_schema` through verbatim, a malformed scalar/object value would throw a `TypeError` and take down the whole schema decode. It now delegates the container to the same `_parseObjectList()` helper so both the array and its entries are validated, degrading to an empty field list instead of crashing. Endpoint usage unchanged; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-20 | `c0b6439` | Fresh independent verification at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `c0b6439`; `git log c0b6439..HEAD` empty, `git diff c0b6439..HEAD -- api_service/` empty, backend tree clean): mechanical `@router.*` scrape of all 65 routes across the 13 mounted routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time) matched row-for-row against the 65-row service matrix and every API path literal in `lib/services/`; **three parallel source-level slice audits** (services↔routers verb/path/query/payload/tier; every `models.dart` `fromJson()` ↔ backend emitters/dataclasses; transport/encryption/auth/connection ↔ `middleware.py`/`encryption.py`/`auth.py`) re-read actual source rather than prior doc claims, plus personal spot-checks of the exclusion set (`middleware.py` `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` vs `ApiClient._isEncryptionExcluded` byte-for-byte, incl. bare `/onboarding` not excluded), `stats_service.dart` `periods`/`agent_id` query construction, and the AES-256-GCM wire format | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains (backfilled by `RuntimeService` in both runtime methods); pre-existing out-of-scope `analysis_options.yaml` edit left untouched; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests); no in-scope code change |
> | 2026-11-20 | `c0b6439` | Fresh independent verification at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `c0b6439`; `git log c0b6439..HEAD` empty, `git diff c0b6439..HEAD -- api_service/` empty, backend tree clean): mechanical 65-route decorator scrape across all 13 mounted routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time) matched row-for-row against the 65-row service matrix and every API path literal in `lib/services/`; **three parallel source-level slice audits** (models `fromJson()` ↔ backend emitters/dataclasses; service methods ↔ routers verb/path/query/payload/tier; transport/encryption/auth/connection ↔ `middleware.py`/`encryption.py`/`auth.py`) re-read actual source rather than prior doc claims, plus focused personal checks of the shared `_coerce*` helpers, `alarm_service.set_alarm()` returning an `Optional[str]` (so `AlarmCreateResult`/`AlarmCancelResult` id casts are safe), `apps_router.py` install/config payload keys, `notes_router.py` owner-scoped bare-id routes, `stats_router.py` `periods`/`agent_id` query params and the `middleware.py` exclusion set vs `ApiClient._isEncryptionExcluded` | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains (backfilled by `RuntimeService` in both runtime methods); pre-existing out-of-scope `analysis_options.yaml` edit left untouched; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests); no in-scope code change |
> | 2026-11-20 | `c0b6439` | Fresh independent verification at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `c0b6439`; `git log c0b6439..HEAD` empty, `git diff c0b6439..HEAD -- api_service/` empty, backend tree clean): mechanical scrape of all 65 `@router.*` decorators across the 13 mounted routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time); **three parallel source-level slice audits** (services↔routers verb/path/query/payload/tier for agents/apps/tabs/notes/alarms/diary/time; every `models.dart` `fromJson()` ↔ backend emitter/dataclass; transport/encryption/auth/connection ↔ `middleware.py`/`encryption.py`/`auth.py`) re-read source (not prior doc claims), plus a personal full read of `backend_service.dart`'s supersession/recovery lifecycle and the `/onboarding/passkey` emitter vs `OnboardingPasskey.fromJson()` | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the known backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains (already backfilled by `RuntimeService` in both runtime methods); the pre-existing out-of-scope `analysis_options.yaml` edit was left untouched; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests); no in-scope code change |
> | 2026-11-20 | `c0b6439` | Fresh independent 3-slice source audit (routers↔services verb/path/query/payload/tier across all 65 routes; every Dart `fromJson()` ↔ backend emitter; AES-GCM wire format/exclusion set/auth↔session lifecycle) at advanced backend HEAD (`git rev-parse --short HEAD` = `c0b6439`; the only post-`49e50a3` commit is `c0b6439`, a `merge-spec` SPEC-only change with `git diff 49e50a3..HEAD -- api_service/` empty; backend tree clean). Route scrape = 65/65 | 65 = 65 in every pass; zero uncovered endpoints or stale/wrong models. **Fix (in-scope auth bug):** `_recoverSession()`'s verification probe `_apiClient.get('/users/me')` can throw `TimeoutException`/`ClientException` on a transient network blip. Those fell through to the recovery's outer `catch`, reporting a failed recovery even though `POST /token` had just succeeded and a valid JWT was installed — the caller disconnected with "Authentication failed"/"Authentication lost" until the next 5s probe self-healed. Transport errors on the verification probe are now caught separately and treated as inconclusive (the minted token is valid); genuine `ApiException` rejections (incl. supersession) still fail recovery. Endpoint usage unchanged; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-20 | `49e50a3` | Fresh independent verification at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `49e50a3`; `git log 49e50a3..HEAD` empty, `git diff 49e50a3..HEAD -- api_service/` empty, backend tree clean): mechanical scrape of all 65 `@router.*` decorators across the 13 mounted routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time) matched against every API path literal in `lib/services/`; three parallel read-only source-level slice audits (transport/encryption/auth/connection; every `fromJson()` in `models.dart` vs backend emitters/dataclasses; every service method vs its router verb/path/query/payload/tier) re-read the actual source (not prior doc claims); AES-256-GCM wire format, exclusion set and 2xx/3xx encrypt gate re-checked against `encryption.py`/`middleware.py`; supersession latch/recovery and login-tier `postRaw` path re-traced | 65 = 65 in every pass; zero uncovered endpoints or stale/wrong models in `lib/services/`. **Fix (in-scope auth bug):** `BackendConnectionService._checkHealth()` checked `_isRecovering` only *before* its awaited `GET /users/me` probe. A recovery started by another in-flight call during that await minted a new JWT (bumping `token_version`), so this probe's stale-token Bearer header got a 401; `_tryRecover()` returned false on the re-entrancy guard and the probe overwrote connection state with "Authentication lost" while the real recovery was still running — a disconnect flash (and a wrong reason on a concurrent supersession). It now re-checks `_isRecovering`/`_superseded` immediately after the probe and lets the recovery/supersession owner resolve state. Endpoint usage unchanged; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-20 | `49e50a3` | Fresh independent verification at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `49e50a3`; `git log 49e50a3..HEAD` empty, `git diff 49e50a3..HEAD -- api_service/` empty, backend tree clean): mechanical scrape of all 65 `@router.*` decorators across the 13 mounted routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time) and an independent enumeration of every API path literal in `lib/services/` — one-to-one match, no uncovered route; three parallel read-only source-level slice audits (transport/encryption/auth/connection; every `fromJson()` in `models.dart` vs backend emitters/dataclasses; every service method vs its router verb/path/query/payload/tier) re-read the actual source (not prior doc claims); AES-256-GCM wire format (SHA-256(JWT) key, 12-byte IV, 128-bit tag, empty AAD, base64 `iv`/`data`), exact + `/onboarding/*` exclusion set and 2xx/3xx encrypt gate re-checked against `encryption.py`/`middleware.py`; supersession latch/recovery and login-tier `postRaw` path re-traced | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the only backend-side defect remains `agents_router.py`'s `alarm_service` vs `alarm_svc` state-key mismatch, already backfilled by `RuntimeService` in both runtime methods; pre-existing out-of-scope `analysis_options.yaml` edit left untouched; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests); no in-scope code change |
> | 2026-11-20 | `49e50a3` | Fresh independent verification at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `49e50a3`; `git log 49e50a3..HEAD` empty, `git diff 49e50a3..HEAD -- api_service/` empty, backend tree clean): mechanical 65-route decorator scrape across all 13 mounted routers (34 GET / 13 POST / 11 PUT / 6 DELETE / 1 PATCH); three parallel read-only source-level slice audits (transport/encryption/connection; services↔routers; models↔emitters) re-read every router, response builder and Dart `fromJson()` from source (not prior doc claims) checking verb/path/query/payload keys, every emitted field and the three-tier mapping; AES-256-GCM wire format, exclusion set and 2xx/3xx encrypt gate re-checked against `encryption.py`/`middleware.py` | 65 = 65; zero uncovered endpoints or stale/wrong models in `lib/services/`. **Fix (in-scope encryption/auth bug):** in `ApiClient._decryptResponse()` and `getList()`, `jsonDecode(plaintext)` shared the integrity-guard `try` with `EncryptionService.decrypt`; a successfully decrypted non-JSON body (plain-text/redirect body, backend shape change) threw a `FormatException` caught as a token/key mismatch and reported as `ApiIntegrityException` — which callers like `AuthService.getUserInfo()` deliberately rethrow. Decryption is now the only operation in that guard's `try`; the plaintext is JSON-decoded in a separate step that raises a plain `ApiException` on failure, preserving `ApiIntegrityException` strictly for genuine key mismatches. Status/shape/integrity guards unchanged; endpoint usage unchanged; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-20 | `49e50a3` | Fresh independent verification at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `49e50a3`, `git log 49e50a3..HEAD` empty, `git diff 49e50a3..HEAD -- api_service/` empty, tree clean): robust scrape confirmed 65 `@router.*` decorators across all 13 mounted routers (34 GET / 13 POST / 11 PUT / 6 DELETE / 1 PATCH; no routes outside `routers/*.py`, no multiline/prefixed decorators missed) and matched the 65-row matrix row-for-row; three parallel source-level slice audits (transport/auth/encryption/connection; stats/providers/time/settings/security models; agents/apps/tabs/notes/alarms/diary/runtime/onboarding) re-read every router, response builder and Dart `fromJson()` from source (not prior doc claims) checking verb/path/query/payload keys, every emitted field and the three-tier mapping; re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` byte-for-byte against `middleware.py` and the SHA-256(JWT)/12-byte-IV/128-bit-tag/empty-AAD/base64 `iv`/`data` AES-GCM wire format against `encryption.py` (empirically cross-checked with a Dart/Python interoperability probe); personally verified strict-cast emitters (`endpoint/database.py` `int()`/`float()`-cast stats fields), the app-register payload keys against `apps_router.py:83-110`, and the supersession latch/recovery/refresh paths in `backend_service.dart` | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains, already backfilled by `RuntimeService` in both runtime methods; the pre-existing out-of-scope `analysis_options.yaml` edit was left untouched; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests); no in-scope code change |
> | 2026-11-20 | `49e50a3` | Independent 3-slice source audit at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `49e50a3`, `git log 49e50a3..HEAD` empty, `git diff 49e50a3..HEAD -- api_service/` empty, tree clean): route scrape = 65/65; agents/apps/runtime/notes/alarms/diary/stats/time, providers/settings/security/auth/base/diary/onboarding, and transport/encryption/connection slices re-read from source | 65 = 65; no uncovered endpoints or stale models. **Fix (in-scope auth bug):** `BackendConnectionService._recoverSession()` installed the freshly minted JWT and flipped to `connected` without re-checking the `_superseded`/`_supersededDuringRecovery` latch after its async `loadCredentials()`/`POST /token` — other call sites check the latch, so a supersession observed mid-recovery was ignored, bumping `token_version` and restarting the login ping-pong the latch exists to prevent. It now re-checks the latch both after minting the token (discarding it, leaving the disconnect intact) and after the `/users/me` verification probe before reconnecting. Endpoint usage unchanged; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-20 | `49e50a3` | Fresh independent verification at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `49e50a3`; `git log 49e50a3..HEAD` empty, `git diff 49e50a3..HEAD -- api_service/` empty, backend tree clean): mechanical 65-route decorator scrape across all 13 mounted routers (34 GET / 13 POST / 11 PUT / 6 DELETE / 1 PATCH) matched against every API path literal in `lib/services/`; three parallel source-level slice audits (stats/time/providers; agents/runtime/apps/tabs/notes/alarms/diary; settings/security/auth/base/onboarding + transport/encryption/connection) re-read every router, emitter and Dart `fromJson()` from source (not prior doc claims) checking verb/path/query/payload keys, every emitted response field and the three-tier mapping; re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` byte-for-byte against `middleware.py` and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD/base64 `iv`/`data` AES-GCM wire format against `encryption.py`. **New this run:** mechanical sweep of all 68 documented `Service.method()` references against actual Dart definitions — zero stale | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains, already backfilled by `RuntimeService` in both runtime methods; out-of-scope `analysis_options.yaml` (analyzer excludes) and `lib/settings/**` untouched; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests); no in-scope code change |
> | 2026-11-20 | `49e50a3` | Fresh independent verification at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `49e50a3`; `git log b7ec4b0..HEAD` empty, `git diff b7ec4b0..HEAD -- api_service/` empty, backend tree clean): mechanical 65-route decorator scrape across all 13 mounted routers (34 GET / 13 POST / 11 PUT / 6 DELETE / 1 PATCH; no APIRouter prefixes and no routes outside `routers/*.py`); an independent source-level audit re-read every router, emitter, response builder and Dart `fromJson()` from source (not prior doc claims) checking verb/path/query/payload keys, every emitted response field and the three-tier mapping; re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` byte-for-byte against `middleware.py` and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD/base64 `iv`/`data` AES-GCM wire format against `encryption.py`. **Focused transport check this run:** confirmed the login tier contract — `auth_router.py:39` reads the body via `await request.json()` and `AuthService.authenticate()` sends a plain JSON body through `ApiClient.postRaw` (never the AES envelope), with `postRaw` deliberately suppressing `onUnauthorized` for a rejected credential pair | 65 = 65; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains, already backfilled by `RuntimeService` in both runtime methods; out-of-scope `lib/settings/**` items unchanged; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests); no code change |
> | 2026-11-20 | `49e50a3` | Fresh independent audit at the advanced backend HEAD (`git rev-parse --short HEAD` = `49e50a3`; `git log b7ec4b0..HEAD` = one commit, `49e50a3`, touching only `README.md`/`BATCH-QUEUE.md`; `git diff b7ec4b0..HEAD -- api_service/` empty, backend tree clean): re-scraped all 65 decorated routes across the 13 mounted routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time) and matched every `lib/services/` API path literal row-for-row; three parallel source-level slice audits (stats/time/providers; apps/notes/alarms/diary/onboarding; settings/security/auth/base + transport/encryption/connection) re-read every router, emitter, response builder and Dart `fromJson()` from source (not prior doc claims) checking verb/path/query/payload keys, every emitted response field, the three-tier mapping and the AES-256-GCM wire format + exclusion set; personally re-verified the strict `as bool?`/`as int?` casts on `AppRecord`/`AgentAppRecord` against `apps_service/database.py` row converters (`bool(row[...])` flags, `timeout_seconds` via `_coerceInt`) | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the only backend-side defect remains `agents_router.py`'s `alarm_service` vs `alarm_svc` key, already backfilled by `RuntimeService` in both runtime methods; out-of-scope `lib/settings/**` items unchanged; refreshed this document's audit baseline `b7ec4b0` → `49e50a3` (doc-only backend commit, matrix unchanged); `flutter analyze` clean, `flutter test` pass (2 tests); no in-scope code change |
> | 2026-11-20 | `b7ec4b0` | Independent audit at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `b7ec4b0`, `git log b7ec4b0..HEAD` empty, `git diff b7ec4b0..HEAD -- api_service/` empty, backend tree clean): re-scraped all 65 decorated routes across the 13 mounted routers and matched every `lib/services/` API path literal; re-verified the three tiers, the `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` set against `middleware.py` and the AES-256-GCM wire format against `encryption.py`, and every backend-emitted response field against its Dart `fromJson()` | 65 = 65; zero uncovered endpoints or auth/encryption defects. **Fix (in-scope model-parsing hardening):** `AgentRuntime.fromJson()` still used a strict `e as Map<String, dynamic>` cast on each entry of the four arrays the runtime routers assemble from other services (`recent_actions`, `notes`, `alarms`, `open_tabs`); a non-list value or single scalar/null entry — especially in the already-broken backend alarms path — would throw a `TypeError` and take down the whole `/agents/runtime` + `/agents/{id}/runtime` decode. All four now parse through a shared `_parseObjectList()` helper that skips non-object entries and normalises maps before the model parser runs, matching `AppConfigSchema`. Endpoint usage unchanged; Agent Runtime section updated; `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `b7ec4b0` | Fresh independent audit at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `b7ec4b0`, `git log b7ec4b0..HEAD` empty, `git diff b7ec4b0..HEAD -- api_service/` empty, backend tree clean): mechanical 65-route decorator scrape across all 13 mounted routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time); primary source-to-source pass plus two parallel independent slice audits (transport/auth/encryption/connection; models + service request/response shapes) re-read every router, response builder and Dart `fromJson()` from source (not prior doc claims) checking verb/path/query param/payload keys, every emitted response field and the three-tier mapping; re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` byte-for-byte against `middleware.py` (bare `/onboarding` not excluded) and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD/base64 `iv`/`data` AES-256-GCM wire format against `encryption.py`/`encryption_service.dart`; traced the supersession detail string, `onTokenChanged` rotation and 401 recovery/latch paths; confirmed the stats emitters (`endpoint/database.py`) `int()`/`float()`-cast every token/timing/idle field, the dataclass field names (`endpoint/apps_service/agents_service/models.py`) and the alarm list-row shape (`core/time/alarm_service.py`) match their Dart parsers | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the only backend-side defect remains `agents_router.py`'s `alarm_service` vs `alarm_svc` state-key mismatch, already backfilled by `RuntimeService` in both runtime methods; out-of-scope `lib/settings/**` items unchanged; `flutter analyze` clean, `flutter test` pass (2 tests); no in-scope code change |
> | 2026-11-20 | `b7ec4b0` | Fresh independent verification at the advanced backend HEAD (`git rev-parse --short HEAD` = `b7ec4b0`; `git diff b7a2fb2..HEAD -- api_service/` empty — the only post-baseline commit is app-catalogue churn adding `apps/run_compose` and removing eight apps, plus spec/test changes). Re-scraped all 65 decorated routes across the 13 mounted routers and matched the matrix row-for-row; four parallel source-level slice audits (providers/settings/security/auth/base; agents/runtime/stats/time; apps/tabs/notes/alarms/diary/onboarding; transport/encryption/connection) re-read every router, response builder and Dart `fromJson()` from source (not prior doc claims) checking verb/path/query/payload keys, every emitted field and the three-tier mapping; re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` byte-for-byte against `middleware.py` and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD/base64 `iv`/`data` AES-GCM wire format against `encryption.py`. **New this run:** verified the added `run_compose` manifest's `parameters`/`outputs`/`config_schema` entries — including polymorphic `default` values (`[]`, `{}`, ints, strings), boolean `required` flags and the string-list `enum` — all parse through existing `AppParameter.fromJson()`/`AppConfigField.fromJson()` coercion, so the `GET /apps` catalogue change breaks no model | 65 = 65; zero uncovered endpoints, stale/wrong models or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service`/`alarm_svc` mismatch remains, already backfilled by `RuntimeService` in both runtime methods; out-of-scope `lib/settings/**` items unchanged; refreshed the audit baseline `b7a2fb2` → `b7ec4b0` (app-catalogue churn only, API matrix unchanged); `flutter analyze` clean, `flutter test` pass (2 tests); no service code change |
> | 2026-11-20 | `b7a2fb2` | Fresh independent verification at unchanged backend HEAD (`git log b7a2fb2..HEAD` empty, `git diff b7a2fb2..HEAD -- api_service/` empty): re-scraped all 65 decorated routes across the 13 mounted routers and matched the matrix; re-checked the three-tier mapping, the AES-256-GCM wire format / exclusion set against `middleware.py`/`encryption.py`, and every backend-emitted response field against its Dart `fromJson()`. Found one stale model: `AlarmRecord.fromJson()` was the only record parser still using strict `as String?`/`as bool?` casts even though `POST /agents/{agent_id}/alarms` echoes unvalidated `time`/`message` and the model accepts the create-style `time` alias | **Fix:** `AlarmRecord.fromJson()` now coerces every field through the shared helpers (`_coerceString`/`_coerceBool`/`_coerceStringOrNull`), matching `AgentRecord`/`NoteRecord`/`AppRecord`, so a scalar/stringified echo cannot throw and take down the alarms list or `RuntimeService`'s alarm backfill. Endpoint usage unchanged; `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `0d4e357` | Independent verification at unchanged, clean backend HEAD (`git log 0d4e357..HEAD` empty, backend tree clean, `git diff 0d4e357..HEAD -- api_service/` empty): mechanical 65-route path sweep across all 13 mounted routers (no APIRouter prefixes) matched every API path literal in `lib/services/`; four parallel source-level slice audits (agents/runtime/stats; apps/tabs; providers/settings/security/auth/base; notes/alarms/diary/time/onboarding) re-read each router, its response builders and the Dart `fromJson()` factories from source (not prior doc claims); transport/wire-format re-check of `api_client.dart` against `middleware.py`/`encryption.py` (SHA-256(JWT) key, 12-byte IV, 128-bit tag, no AAD, base64 `iv`/`data`, exact + `/onboarding` prefix exclusion set, 2xx decrypt gate); connection/session-recovery review of `backend_service.dart`; new path-ID safety check confirming `agent_id`/`note_id`/`alarm_id` are generated from alphanumeric charsets, so raw interpolation (vs `_pathSegment`) cannot truncate a URL | 65 = 65; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains, already backfilled by `RuntimeService` in both runtime methods; no in-scope code change; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-20 | `c7e663c` | Initial baseline: 13 routers / 65 routes + wire format | 65/65 covered; no drift |
> | 2026-11-20 | `f823563` | Full route + wire-format audit; response dataclasses re-parsed against `fromJson()` | 65/65; no drift; no code change |
> | 2026-11-20 | `f823563` | Mechanical (verb, path) set diff: scraped routes vs. matrix | 65 = 65, zero missing/extra/duplicate; all 13 routers accounted for |
> | 2026-11-20 | `1fff956` | Fresh 13-router scrape + middleware/exclusion/wire-format re-check | 65 = 65; no drift; no code change |
> | 2026-11-20 | `1fff956` | Independent slice audits (apps/tabs, providers/settings/security, agents/runtime/stats) plus the connection/onboarding layer | No discrepancies in any slice; no code change needed |
> | 2026-11-20 | `1fff956` | Fresh field-by-field re-check of every backend response builder against its `fromJson()` across all 13 routers, an empirical parse probe of every typed model, and a stale-doc sweep of all 88 documented service-method references | 65 = 65; every model parses every emitted field; no drift; no code change needed |
> | 2026-11-20 | `61520e6` | Re-audit at the new backend HEAD: full 13-router route scrape (62 router + 3 base.py), middleware/exclusion and AES-GCM wire-format re-check, and step-through of providers/settings/security, stats, agents/runtime, apps/tabs, notes/alarms/diary/time services against their routers | 65 = 65; no drift; the only commit since `1fff956` is doc-only (README.md/BATCH-QUEUE.md); no code change |
> | 2026-11-20 | `61520e6` | Independent re-verification of all 13 routers against every service + model, the three-tier exclusion set, the AES-GCM wire format, and the #153 redaction handling; confirmed `git diff 1fff956..61520e6 -- api_service/` is empty and the backend tree is clean | 65 = 65; no drift; fixed a stale doc reference in the settings table (it now lists `getSecuritySettingsTyped()` alongside the raw method, matching the master matrix) |
> | 2026-11-20 | `61520e6` | Re-audit at unchanged backend HEAD: confirmed backend tree clean and `git log 61520e6..HEAD` empty, mechanical scrape (verb, path) of all 13 routers = 65 = 65 matrix rows, exclusion set + SHA-256/JWT 12-byte-IV/128-bit-tag AES-GCM wire format re-checked against `middleware.py`/`encryption.py`, and response shapes/dataclasses (agents, apps/manifests, providers, settings/security, stats tracking, notes/alarms/diary/time, onboarding) re-compared to every `fromJson()` | 65 = 65, zero missing/extra; no backend drift; no stale/wrong models or auth/encryption defects found; no code change |
> | 2026-11-20 | `61520e6` | Fresh independent re-verification: backend HEAD/trees confirmed unchanged from baseline (`git log 61520e6..HEAD` empty, `git diff 61520e6..HEAD -- api_service/` empty, clean tree); three parallel full-slice audits (providers/settings/security; agents/runtime/stats; apps/tabs/notes/alarms/diary/time/onboarding/auth/base) checked every verb/path/payload/query param, every emitted response field vs. its `fromJson()`, and the security tier; primary pass re-scraped all 65 decorated routes, re-checked the AES wire format against `encryption.py`/`middleware.py`, and enumerated every API path literal in the services | 65 = 65 in all four passes; no uncovered endpoint, stale/wrong model, or encryption/auth defect; the only backend-side defect found is `agents_router.py`'s `alarm_service` vs `alarm_svc` key, which `RuntimeService` already backfills; no code change |
> | 2026-11-20 | `61520e6` | Independent full re-audit at unchanged backend HEAD: `git log 61520e6..HEAD` empty and tree clean; full 13-router scrape (62 router + 3 base.py) = 65 = 65 matrix rows with correct three-tier mapping; AES-GCM wire format (SHA-256(JWT) key, 12-byte IV, 128-bit tag, no AAD, base64 iv/data) and the exact/prefix exclusion set re-checked against `encryption.py`/`middleware.py`; every response builder re-compared to its `fromJson()`; **new mechanical sweep of all 99 documented `Service.method()` references against the actual service definitions — zero stale/wrong references** | 65 = 65; zero uncovered endpoints, stale/wrong models, or auth/encryption defects; zero stale doc references; `flutter analyze` clean, `flutter test` pass (2 tests); no code change |
> | 2026-11-20 | `61520e6` | Fresh independent re-verification at unchanged backend HEAD: confirmed `git log 61520e6..HEAD` empty and backend tree clean; re-scraped all 65 decorated routes (62 router + 3 base.py) and confirmed every row of the matrix; **three parallel full-slice audits** (providers/settings/security/auth; agents/runtime/stats/time; apps/tabs/notes/alarms/diary/onboarding/base) re-checked every verb/path/payload key/query param, every backend-emitted response field vs. its Dart `fromJson()`, and the three-tier mapping; re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` and the AES-256-GCM wire format against `middleware.py`/`encryption.py` | 65 = 65 in every pass; no uncovered endpoint, stale/wrong model, or encryption/auth defect; the only backend-side defect found is the `agents_router.py` `alarm_service` vs `alarm_svc` key, which `RuntimeService` already backfills; `flutter analyze` clean, `flutter test` pass (2 tests); no code change |
> | 2026-11-20 | `61520e6` | Independent re-audit at unchanged backend HEAD: `git log 61520e6..HEAD` empty and backend tree clean; fresh 65-route scrape (verb + path, all 13 routers) matched the matrix row-for-row; three parallel slice audits (providers/settings/security/auth; agents/runtime/stats/time; apps/tabs/notes/alarms/diary/onboarding) independently verified every verb/path/payload key/query param, every backend-emitted response field vs. its Dart `fromJson()`, and the three-tier mapping against source (not the doc's prior "no drift" claims); exclusion set and AES-256-GCM wire format re-checked | 65 = 65 in every pass; no uncovered endpoint, stale/wrong model, or encryption/auth defect; the only backend-side defect remains `agents_router.py`'s `alarm_service` vs `alarm_svc` key, which `RuntimeService` already backfills; no code change |
> | 2026-11-20 | `61520e6` | Fresh independent verification at unchanged, clean backend HEAD (`git log 61520e6..HEAD` empty, `git diff 61520e6..HEAD -- api_service/` empty): re-scraped all 65 decorated routes (62 router + 3 `base.py`) row-for-row against the matrix; three parallel source-level slice audits (apps/notes/alarms/diary/time; providers/settings/security/stats; agents/runtime/auth/onboarding) re-checked every verb/path/payload key/query param and every backend-emitted response field vs. its Dart `fromJson()`; re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` and the AES-256-GCM wire format against `middleware.py`/`encryption.py`; **mechanical sweep of all 91 documented `Service.method()` references — zero stale**; confirmed all 65 routes mounted via `include_router` in `main.py` (no endpoint outside `routers/*.py`) | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects; the only backend-side defect remains `agents_router.py`'s `alarm_service` vs `alarm_svc` key, which `RuntimeService` already backfills; reviewed the provider model-test fallback shape (generic-exception branch omits `output_tokens`, which `EndpointStatus.fromJson` already parses nullable) — no runtime defect; `flutter analyze` clean, `flutter test` pass (2 tests); no code change |
> | 2026-11-20 | `61520e6` | Independent verification at unchanged, clean backend HEAD (`git log 61520e6..HEAD` empty, `git diff 61520e6..HEAD -- api_service/` empty, backend tree clean): mechanical route scrape = 65 decorated routes (34 GET / 13 POST / 11 PUT / 6 DELETE / 1 PATCH), matching the matrix row-for-row; three parallel source-level slice audits (providers/settings/stats; agents/runtime/apps/tabs; notes/alarms/diary/time/onboarding/auth/base) re-checked every verb/path/payload key/query param, every backend-emitted response field vs. its Dart `fromJson()`, and the security tier; re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD AES-GCM wire format against `middleware.py`/`encryption.py` | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects; the only defect found is on the read-only backend (`agents_router.py` reads a nonexistent `alarm_service` state key, which `RuntimeService` already backfills from the working alarms route); `flutter analyze` clean, `flutter test` pass (2 tests); no code change |
> | 2026-11-20 | `61520e6` | Independent verification at unchanged, clean backend HEAD (`git log 61520e6..HEAD` empty and tree clean): full 65-route decorator scrape matched the matrix row-for-row; four parallel source-level slice audits (auth/crypto + wire format, stats/settings, agents/apps/notes/alarms/diary/time, providers) re-checked every verb/path/query param/payload key and every backend-emitted response field vs. its Dart `fromJson()`, plus a direct transport-layer review of `api_client.dart` (URI/query encoding, exclusion set, plain/bytes tiers); AES-GCM wire format re-checked against `encryption.py`/`middleware.py` | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects; the only backend-side defect remains `agents_router.py`'s `alarm_service` state-key mismatch, already backfilled by `RuntimeService`; `flutter analyze` clean, `flutter test` pass (2 tests); no code change |
> | 2026-11-20 | `de4e556` | Fresh audit at the new backend HEAD: confirmed clean tree and `git diff 61520e6..HEAD -- api_service/` empty (the only post-baseline commit touches `apps/*` manifests only); re-scraped all 65 decorated routes (62 router + 3 `base.py`) — mechanical verb+path diff vs. the matrix is 65 = 65, zero missing/extra; four parallel source-level slice audits (providers/settings/security/auth; agents/runtime/stats/time; apps/tabs; notes/alarms/diary/onboarding) re-checked every verb/path/payload key/query param and every emitted response field vs. its Dart `fromJson()`, plus direct reviews of the AES-256-GCM wire format and exclusion set against `encryption.py`/`middleware.py` and the connection layer in `backend_service.dart` | 65 = 65 in every pass; no uncovered endpoint, stale/wrong model, or encryption/auth defect; the reworked `plan_validate` manifest's `label` and typed `default` values are covered by `AppConfigField.fromJson()` coercion; the only backend-side defect remains `agents_router.py`'s `alarm_service` state-key mismatch, already backfilled by `RuntimeService`; `flutter analyze` clean, `flutter test` pass (2 tests); no code change |
> | 2026-11-20 | `de4e556` | Fresh independent audit at unchanged, clean backend HEAD (`git log de4e556..HEAD` empty, `git diff de4e556..HEAD -- api_service/` empty, backend tree clean): re-scraped all 65 decorated routes across all 13 routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time) and matched the matrix row-for-row; re-checked `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD AES-GCM wire format against `middleware.py`/`encryption.py` and the Dart `EncryptionService`/`ApiClient` transport; source-level field-by-field re-check of every response builder against its Dart `fromJson()` for base/auth/agents/alarms/diary/notes/apps/settings/security/stats/providers/onboarding; mechanical sweep of all 91 documented `Service.method()` references (zero stale) and every API path literal in the services | 65 = 65; zero uncovered endpoints, stale/wrong models, or auth/encryption defects; the only backend-side defect remains `agents_router.py`'s `alarm_service` state-key mismatch, already backfilled by `RuntimeService`; `flutter analyze` clean, `flutter test` pass (2 tests); no code change |
> | 2026-11-20 | `5e2739a` | Fresh re-audit at the new backend HEAD: confirmed clean tree and `git diff de4e556..HEAD -- api_service/` empty (the only post-baseline commit, `5e2739a`, touches `README.md`/`BATCH-QUEUE.md` only); re-scraped all 65 decorated routes across all 13 routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time) — mechanical verb+path diff vs. the matrix is 65 = 65, zero missing/extra; source-level re-check of every verb/path/payload key/query param and every backend-emitted response field vs. its Dart `fromJson()` across all services and models, plus a direct review of `api_client.dart`/`encryption_service.dart`; re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD AES-GCM wire format against `middleware.py`/`encryption.py`, and the connection layer in `backend_service.dart` | 65 = 65; zero uncovered endpoints, stale/wrong models, or auth/encryption defects; the only backend-side defect remains `agents_router.py`'s `alarm_service` state-key mismatch, already backfilled by `RuntimeService`; refreshed this document's audit baseline from `de4e556` to `5e2739a` (the matrix itself is unchanged); `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `5e2739a` | Focused follow-up at unchanged backend HEAD: verified all 65 routes still map 1:1 and re-read `agents_router.py` `create_agent`/`update_agent` payload handling; found the only record model still using strict `as` casts (`AgentRecord`) while those routers echo `name`/`model_ref`/`backup_model_ref`/`agent_can_change_max_past_actions`/`show_time`/`status` verbatim (no type validation) | Hardened `AgentRecord.fromJson()` to coerce every field through the shared helpers (new `_coerceStringOrNull` / `_coerceBoolOrDefault`), preventing a scalar echo or SQLite REAL from throwing a `TypeError` and taking down the agents list/runtime parse; documented in the Agents section; `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `5e2739a` | Fresh independent re-audit at unchanged, clean backend HEAD (`git log 5e2739a..HEAD` empty, tree clean): re-scraped all 65 decorated routes across all 13 routers and confirmed row-for-row matrix coverage; three parallel source-level slice audits (apps/tabs/providers/settings/security; agents/runtime/stats/auth/time; notes/alarms/diary/onboarding/transport) re-checked every verb/path/query param/payload key and every backend-emitted response field vs. its Dart `fromJson()`, plus the connection/login/monitoring layer; re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD AES-GCM wire format against `middleware.py`/`encryption.py` | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects; the only issue found is out of ownership (`lib/settings/**` decodes the URL-safe onboarding passkey with standard base64) and does not affect the service layer; `flutter analyze` clean, `flutter test` pass (2 tests); no code change |
> | 2026-11-20 | `5e2739a` | Fresh independent audit at unchanged, clean backend HEAD (`git log 5e2739a..HEAD` empty, backend tree clean, no routes defined outside `routers/*.py`): re-scraped all 65 decorated routes across all 13 routers (62 router + 3 `base.py`) and matched the matrix row-for-row; four parallel source-level slice audits (agents/runtime; apps/tabs; providers/settings/security/auth/base; stats/time/alarms/diary/onboarding) re-checked every verb/path/payload key/query param, every emitted response field vs. its Dart `fromJson()`, and the three-tier mapping; re-compared the `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` set and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD AES-GCM wire format against `middleware.py`/`encryption.py`; mechanical sweep of every API path literal in `lib/services/` (all 65 routes present, none extra); reviewed the connection/login/monitoring layer in `backend_service.dart` | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; no in-scope code change; one out-of-ownership defect found for the owner — `lib/settings/tabs/alarms_tab.dart:143` calls `DELETE /alarms/{id}` directly without the backend-required `agent_id` query param (422) instead of using the correct `AlarmService.cancelAlarm(id, agentId:)`; `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `5e2739a` | Fresh independent audit at unchanged, clean backend HEAD (`git log 5e2739a..HEAD` empty, `git diff 5e2739a..HEAD -- api_service/` empty, tree clean): re-scraped all 65 decorated routes across all 13 routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time) and matched the matrix row-for-row; re-checked the three-tier mapping and `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD/base64 `iv`/`data` AES-GCM wire format against `middleware.py`/`encryption.py` and the Dart `ApiClient`/`EncryptionService` transport (incl. the 2xx/3xx status gate, integrity guard and shape guards); source-level re-check of every response builder vs. its Dart `fromJson()` for the stats tracker shapes (`input_tokens`/`output_tokens`/`cost`/`runs`, timing ms fields, `idle_ms`/`waiting_ms`/`total_gap_ms`, per-agent `_name`), notes/alarms/diary/time, agents/runtime (`alarm_service` backfill), apps/tabs, providers (#153 redaction + polymorphic coercion), settings/security, auth/base and onboarding; enumerated every API path literal under `lib/services/` and confirmed all 65 routes present with none extra | 65 = 65; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the only out-of-scope item remains `lib/settings/tabs/alarms_tab.dart` calling `DELETE /alarms/{id}` without `agent_id` (reported to owner); `flutter analyze` clean, `flutter test` pass (2 tests); no code change |
> | 2026-11-20 | `5e2739a` | Independent re-audit at unchanged, clean backend HEAD (`git log 5e2739a..HEAD` empty, tree clean): re-scraped all 65 decorated routes and mechanically matched every API path literal in `lib/services/` (65 = 65; no route outside `routers/*.py` — `main.py` only `include_router`s plus the DB-connection middleware); re-verified the `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` set in `api_client.dart` byte-for-byte against `middleware.py` and the AES-256-GCM envelope against `encryption.py`; focused source-level checks of the fragile response shapes: shipped manifest `config_schema` entries (`name`/`type`/`label`/`description`/`required`/`default`) vs. `AppConfigField.fromJson()` coercion, note/alarm IDs confirmed `str` from `notes_handler._generate_note_id`, `POST /agents/{id}/diary` ack (`success`/`date`/`type`/`past_action_summary`) vs. `DiaryAppendResult`, and the partial note/agent write echoes vs. their coercion helpers | 65 = 65; no uncovered endpoint, stale/wrong model, or auth/encryption defect in `lib/services/`; the only out-of-scope item remains `lib/settings/tabs/alarms_tab.dart` calling `DELETE /alarms/{id}` without `agent_id`; `flutter analyze` clean, `flutter test` pass (2 tests); no code change |
> | 2026-11-20 | `5e2739a` | Four parallel source-level slice audits at unchanged backend HEAD (agents/runtime/stats/time; apps/settings/security/auth; providers/notes/alarms/diary/onboarding; transport/encryption/auth) re-checked every verb/path/query param/payload key and every emitted response field vs. its Dart `fromJson()`, plus the AES-GCM wire format, exclusion set and connection layer; all 65 routes and all three tiers match | 65 = 65 in every slice; no uncovered endpoint or auth/encryption defect. Found one stale model: `AgentRuntime.fromJson()` read the top-level `context_window` with a strict `as int?` cast while the nested `AgentRecord` already coerces the identical raw SQLite value via `_coerceInt()`; **hardened it to `_coerceInt()`** so a fractional REAL / numeric string cannot throw and take down the `/agents/runtime` + `/agents/{id}/runtime` decode; `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `7666d56` | Fresh re-audit at the new backend HEAD: confirmed the only post-baseline commit (`7666d56`) touches `proposals/merge/preflight.md` and `tests/sim_observe.py` (`git diff 5e2739a..HEAD -- api_service/` empty, backend tree clean); re-scraped all 65 decorated routes across all 13 routers (62 router + 3 `base.py`) — mechanical verb+path diff vs. the matrix is 65 = 65, zero missing/extra; re-checked the three-tier mapping, the `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` set and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD AES-256-GCM wire format against `middleware.py`/`encryption.py`, the pass-through core response shapes (alarm/diary rows and the stats token/timing/idle maps) against every Dart `fromJson()`, and the generated agent/note/alarm id shapes (URL-safe alphanumerics) | 65 = 65; zero uncovered endpoints, stale/wrong models, or auth/encryption defects; no code change needed; refreshed this document's audit baseline from `5e2739a` to `7666d56` (the matrix itself is unchanged) |
> | 2026-11-20 | `7666d56` | Fresh 65-route scrape + four parallel source-level slice audits (providers/settings/security/auth; agents/runtime/stats/time; apps/tabs/notes/alarms/diary/onboarding; transport/encryption/connection) at unchanged, clean backend HEAD. Route/path/payload/model/tier coverage remains 1:1. Found an auth defect in the connection layer: **every** authenticated 401 fired `onUnauthorized` → silent re-login, defeating the backend's single-session `token_version` contract — a superseded session (`401 Token superseded by another login`) revived and evicted the session that replaced it, then got evicted again in a loop | **Fix:** `ApiClient.onUnauthorized` now carries the backend `detail`; `BackendConnectionService` (both the callback and the `/users/me` health-monitor branch) disconnects and clears the JWT on `Token superseded by another login` (no re-login), while ordinary `Could not validate credentials` 401s still recover transparently. Documented in the Encryption Flow / Connection sections; `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `7666d56` | Fresh independent audit at unchanged, clean backend HEAD (`git log 7666d56..HEAD` empty, `git diff 7666d56..HEAD -- api_service/` empty): re-scraped all 65 decorated routes across all 13 routers and ran three parallel source-level slice audits (agents/runtime/stats/time; apps/tabs/notes/alarms/diary/onboarding; providers/settings/security/auth/transport) checking every verb/path/payload key/query param, every backend-emitted response field vs. its Dart `fromJson()`, and the AES-256-GCM wire format + exclusion set. Route/model/tier coverage remains 1:1. Found a stale response-shape doc: the model branch of `POST /providers/{name}/test` (`providers_router.py:152` → `manager.py:212-224`) returns `{provider, model, available, latency_ms, output_tokens, last_checked}` with `error` only on failure, but the docs claimed "the same shape plus `model` and `output_tokens`" (implying `error` always present) | **Fix:** corrected the `/test` response-shape description in `provider_service.dart` (`testProvider`/`testModelStatus` doc comments) and the endpoint-coverage matrix here to reflect that `error` is absent on model-test success (present only on failure). `EndpointStatus.fromJson` already parses `error` as nullable, so no runtime defect; doc-only change. `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `7666d56` | Fresh independent re-audit at unchanged, clean backend HEAD (`git log 7666d56..HEAD` empty, `git diff 7666d56..HEAD -- api_service/` empty, clean tree): re-scraped all 65 decorated routes across all 13 routers (62 router + 3 `base.py`) and ran three parallel source-level slice audits (providers/settings/security/auth/base; agents/runtime/stats/apps/tabs/time; notes/alarms/diary/onboarding + transport/encryption/connection) re-checking every verb/path/query param/payload key, every backend-emitted response field vs. its Dart `fromJson()`, and the three-tier mapping. Re-verified the `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` set byte-for-byte against `middleware.py` and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD/base64 `iv`/`data` AES-256-GCM wire format against `encryption.py`, plus a direct transport review of `api_client.dart`/`encryption_service.dart`/`backend_service.dart` | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend's `agents_router.py` `alarm_service` vs `alarm_svc` state-key mismatch remains, already backfilled by `RuntimeService`; also re-confirmed the `/providers/{name}/test` model-test success shape lacks `error` (parsed nullable) — no code change; `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `7666d56` | Fresh independent full re-audit at unchanged, clean backend HEAD (`git log 7666d56..HEAD` empty, `git diff 7666d56..HEAD -- api_service/` empty, clean tree): re-scraped all 65 decorated routes across all 13 routers and matched them to the matrix row-for-row; source-level re-check of every verb/path/payload key/query param across every service, and of every backend-emitted response field vs. its Dart `fromJson()` for the pass-through core shapes (stats tracker token/timing/idle maps, diary-append ack, alarm list rows, runtime `notes`/`open_tabs` key aliases) and dataclass echoes (AgentRecord, SecuritySettings, agent write payloads); re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` and the AES-256-GCM wire format against `middleware.py`/`encryption.py`; confirmed no routes are defined outside `routers/*.py` (`main.py` only `include_router`s all 13) and swept all documented `Service.method()` references against their definitions | 65 = 65; zero uncovered endpoints, stale/wrong models, or auth/encryption defects; the only backend-side defect remains the `alarm_service`/`alarm_svc` state-key mismatch, already backfilled by `RuntimeService`; updated this verification log to record the run — no service code change; `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `7666d56` | Fresh independent re-audit at unchanged backend HEAD (`git log 7666d56..HEAD` empty; backend tree clean apart from untracked `apps/research_loop/` — an app-catalogue addition, no router/middleware change): mechanical 65-route decorator scrape across all 13 mounted routers = 65 (34 GET / 13 POST / 11 PUT / 6 DELETE / 1 PATCH), matching the matrix row-for-row; full source-level audit of every service/model slice (apps/tabs, agents/runtime, notes/alarms/diary, providers, settings/security, stats/time, onboarding/transport/auth) re-checking verb/path/query/payload keys and every backend-emitted response field vs. its Dart `fromJson()`; re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` byte-for-byte against `middleware.py` and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD/base64 `iv`/`data` AES-256-GCM wire format against `encryption.py` + `encryption_service.dart`; verified the new `research_loop` manifest's `parameters`/`config_schema`/`outputs` entries use only field shapes already covered by `AppParameter`/`AppConfigField` coercion (no endpoint-contract change) | 65 = 65; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service` vs `alarm_svc` state-key mismatch remains, already backfilled by `RuntimeService`; `flutter analyze` clean, `flutter test` pass (2 tests); no code change |
> | 2026-11-20 | `c943961` | Fresh audit at the new backend HEAD: confirmed the only post-baseline commit (`c943961`) touches `apps/*`, `proposals/merge/research_loop.md` and `tests/sim_observe.py` (`git diff 7666d56..HEAD -- api_service/` empty, backend tree clean); re-scraped all 65 decorated routes across all 13 mounted routers (62 router + 3 `base.py`) with no APIRouter prefix or multiline decorator hiding extra paths — mechanical verb+path diff vs. the matrix is 65 = 65, zero missing/extra; four parallel source-level slice audits (providers/settings/security; agents/runtime/stats; apps/tabs/notes/alarms/diary/time/onboarding; transport/encryption/auth/connection) re-checked every verb/path/payload key/query param, every backend-emitted response field vs. its Dart `fromJson()`, and the three-tier mapping; re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` byte-for-byte against `middleware.py` and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD/base64 `iv`/`data` AES-256-GCM wire format against `encryption.py`; verified the reworked `research_loop` manifest's `parameters`/`outputs`/`config_schema` field shapes all parse through existing `AppParameter`/`AppConfigField` coercion | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the only backend-side defect remains the `agents_router.py` `alarm_service` vs `alarm_svc` state-key mismatch, already backfilled by `RuntimeService`; refreshed this document's audit baseline from `7666d56` to `c943961` (the matrix itself is unchanged); `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `c943961` | Fresh independent re-audit at unchanged backend HEAD (`git log c943961..HEAD` empty, `git diff c943961..HEAD -- api_service/` empty, backend tree clean): re-scraped all 65 decorated routes across the 13 mounted routers and matched them to the matrix row-for-row; three parallel source-level slice audits (providers/settings/security/auth/base; agents/runtime/alarms/notes/diary/stats/time; apps/tabs/onboarding/transport) re-checked every verb/path/query param/payload key and every backend-emitted response field vs. its Dart `fromJson()`, plus a manual review of the `_coerce*` helpers, the `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` set in `api_client.dart`, the AES-256-GCM wire format in `encryption_service.dart` vs `encryption.py`, and the 401 supersession/recovery + `onTokenChanged` paths in `backend_service.dart` | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; stats pass-through fields confirmed explicitly cast to `int`/`float` in `endpoint/database.py`, so the strict Dart casts are safe; the backend's `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains, already backfilled by `RuntimeService`; no code change this run; `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `c943961` | Independent re-verification at unchanged, clean backend HEAD (`git log c943961..HEAD` empty, backend tree clean): mechanical scrape of all 65 decorated routes across the 13 mounted routers (62 router + 3 `base.py`, no prefix or multiline decorator hiding extra paths) plus four parallel source-level slice audits (stats/time; providers; apps/notes/alarms/diary; agents/runtime/auth/settings/security) re-checking every verb/path/payload key/query param and every backend-emitted response field vs. its Dart `fromJson()`; personally re-compared the three-tier exclusion set in `api_client.dart` byte-for-byte against `middleware.py`, the AES-256-GCM wire format in `encryption_service.dart` against `encryption.py`, and the connection/login/monitoring layer in `backend_service.dart` | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; strict-cast models re-confirmed safe against backend emission types (e.g. `AlarmRecord.triggered` is `bool(...)`-converted, runtime counts are `len()` ints); the backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains, already backfilled by `RuntimeService`; no in-scope code change this run; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-20 | `c943961` | Fresh independent verification at unchanged, clean backend HEAD (`git log c943961..HEAD` empty, `git diff c943961..HEAD -- api_service/` empty, backend tree clean): mechanical 65-route decorator scrape (verb + path) diffed as normalized sets against the matrix row-for-row (65 = 65, zero missing/extra), backed by three parallel source-level slice audits that did not rely on prior doc claims — (1) every model `fromJson()` field name/type vs. its backend emitter, (2) every service method's verb/path/query param/payload key/tier and ApiClient helper vs. the router, (3) the AES-256-GCM wire format, exclusion set, status/shape/integrity guards and session-recovery paths; systematic scan confirmed zero strict non-nullable casts remain in `models.dart` | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the only backend-side defect remains `agents_router.py`'s `alarm_service` vs `alarm_svc` state-key mismatch, already backfilled by `RuntimeService` in **both** runtime methods; out-of-scope: `lib/settings/tabs/alarms_tab.dart` still calls `DELETE /alarms/{id}` without the required `agent_id`; no in-scope code change |
> | 2026-11-20 | `0d4e357` | Fresh audit at advanced backend HEAD (`git log c943961..HEAD` = one commit, `0d4e357`, touching only `README.md`+`BATCH-QUEUE.md`; `git diff c943961..HEAD -- api_service/` empty, backend tree clean): 65-route decorator scrape matches the matrix row-for-row; four parallel source-level slice audits (service↔router, model↔emitter, transport/encryption, auth/session) found no endpoint-coverage, model, or wire-format defects — the `alarm_service`/`alarm_svc` backend mismatch remains and is still backfilled by `RuntimeService` | **Fix (in-scope auth bug):** a `401 Token superseded by another login` arriving during session recovery's `GET /users/me` verification probe was discarded by the `_isRecovering` guard, leaving the just-minted (now superseded) JWT installed and reporting a generic failure — the exact login ping-pong that guard exists to prevent. `BackendConnectionService.onUnauthorized` now classifies supersession before the recovery guard, records `_supersededDuringRecovery`, clears the JWT and disconnects via `_setDisconnected()` (also clearing stale `backendInfo`, matching the health-probe path); both recovery result handlers skip their generic messages when the supersession was already handled. Endpoint usage unchanged; `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `0d4e357` | Follow-up at unchanged backend HEAD (`git diff c943961..HEAD -- api_service/` empty): focused source-level re-audit of the connection/session layer, confirming route/model/wire coverage remains 1:1 (65 = 65). Found two auth defects in `BackendConnectionService._checkHealth()`: a parallel 5s `/users/me` probe could fire while recovery's credential load/`POST /token` was in flight using the stale 401-ing JWT and disconnect with "Authentication lost" (or clear the JWT on a supersession detail) underneath the recovery, and the failed-recovery error path skipped `notifyListeners()` when already disconnected | **Fix:** `_checkHealth()` now bails out while `_isRecovering` is set (supersession during recovery is already caught by the recovery's own `/users/me` probe via `onUnauthorized`), and sets `_status = disconnected` + notifies unconditionally on failed recovery (matching the `onUnauthorized` handler) so listeners see "Authentication lost". Endpoint usage unchanged; `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `0d4e357` | Fresh independent re-audit at unchanged, clean backend HEAD (`git log 0d4e357..HEAD` empty; `git diff c943961..HEAD -- api_service/` empty, backend tree clean): mechanical 65-route scrape across all 13 mounted routers; three parallel source-level slice audits (notes/alarms/diary/time; providers/settings/security/auth; agents/runtime/stats) plus a direct review of the apps/tabs slice and the `api_client.dart`/encryption/connection transport re-checked every verb/path/payload key/query param, every backend-emitted response field vs. its Dart `fromJson()`, and the AES-256-GCM wire format + exclusion set | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `alarm_service`/`alarm_svc` mismatch remains, already backfilled by `RuntimeService`; the only discrepancies found are out of ownership (`lib/settings/tabs/notes_tab.dart` PUT/DELETE without `agent_id` and `alarms_tab.dart` DELETE without `agent_id`) — reported to owner; refreshed the audit baseline from `c943961` to `0d4e357` (doc-only backend commit, matrix unchanged); `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `0d4e357` | Fresh independent re-audit at unchanged, clean backend HEAD (`git log 0d4e357..HEAD` empty, backend tree clean): mechanical scrape of all 65 decorated routes (62 router + 3 `base.py`, no APIRouter prefixes or multiline decorators) matched the matrix row-for-row; four parallel source-level slice audits (providers/settings/security/auth/base; agents/runtime/stats/time; apps/tabs/notes/alarms/diary/onboarding; transport/encryption/auth/connection) independently re-checked every verb/path/query param/payload key and every backend-emitted response field vs. its Dart `fromJson()`, plus the `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` set and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD/base64 AES-GCM wire format | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains, already backfilled by `RuntimeService`; out-of-scope items under `lib/settings/**` remain (alarms_tab DELETE without `agent_id`, connection_tab standard-base64 passkey decode) — reported to owner; no in-scope code change; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-20 | `0d4e357` | Fresh independent verification at unchanged, clean backend HEAD (`git log 0d4e357..HEAD` empty, `git diff c943961..HEAD -- api_service/` empty, backend tree clean): all 65 decorated routes (62 router + 3 `base.py`) scraped and matched row-for-row; three parallel source-level slice audits (providers/settings/security/auth/base; agents/runtime/stats/apps/tabs; notes/alarms/diary/time/onboarding + transport/encryption/connection) read routers/services/models from source (not prior doc claims) and re-checked every verb/path/query param/payload key, every backend-emitted response field vs. its Dart `fromJson()`, and the three-tier mapping; direct re-check of the `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` set and the AES-256-GCM wire format against `middleware.py`/`encryption.py`, plus a focused stats-cast check confirming `endpoint/database.py` explicitly `int()`/`float()`-casts every token/timing field so the strict `PeriodTokenUsage`/`TimingBreakdown` casts are safe | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains, already backfilled by `RuntimeService`; out-of-scope items under `lib/settings/**` remain (notes_tab PUT/DELETE and alarms_tab DELETE without `agent_id`, connection_tab standard-base64 passkey decode) — reported to owner; no in-scope code change |
> | 2026-11-20 | `0d4e357` | Fresh independent verification at unchanged, clean backend HEAD (`git log 0d4e357..HEAD` empty, backend tree clean): mechanical 65-route decorator scrape across all 13 mounted routers (62 router + 3 `base.py`; no APIRouter prefixes, multiline decorators, or routes defined outside `routers/*.py`) matched the matrix row-for-row; **four parallel source-level slice audits** (providers/settings/security; agents/runtime/stats; apps/tabs/notes/alarms/diary/time; transport/encryption/auth/onboarding) read routers/services/models from source (not prior doc claims) and re-checked every verb/path/payload key/query param and every backend-emitted response field vs. its Dart `fromJson()`, plus the three-tier mapping; re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD/base64 AES-GCM wire format against `middleware.py`/`encryption.py`; swept every API path literal under `lib/services/` for stale/extra routes | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains, already backfilled by `RuntimeService` in both runtime methods; the only client-vs-backend difference is the deliberate 2xx-only client decrypt gate vs. the backend's 2xx–3xx encryption range (no route emits an observable 3xx body); out-of-scope items under `lib/settings/**` (notes_tab/alarms_tab missing `agent_id`, connection_tab standard-base64 passkey decode) remain — reported to owner; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests); no code change |
> | 2026-11-20 | `0d4e357` | Fresh independent verification at unchanged, clean backend HEAD (`git log 0d4e357..HEAD` empty, `git diff 0d4e357..HEAD -- api_service/` empty, backend tree clean): mechanical 65-route decorator scrape across all 13 mounted routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time) matched the matrix row-for-row; **four parallel source-level slice audits** (providers/settings/security/auth/base/onboarding; agents/runtime/stats/time; apps/tabs/notes/alarms/diary; transport/encryption/connection) re-read every router, response builder and Dart `fromJson()` from source (not prior doc claims) checking verb/path/query param/payload key, every backend-emitted response field and the three-tier mapping; re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD/base64 AES-GCM wire format against `middleware.py`/`encryption.py`; mechanical sweep of every `ApiClient` call path under `lib/services/`; spot-checked strict-cast models (`UsageInfo`, stats token/timing `int()`/`float()` emitters) against their backend builders | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains, already backfilled by `RuntimeService`; out-of-scope `lib/settings/**` items unchanged; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests); no code change; audit logged |
> | 2026-11-20 | `0d4e357` | Independent re-audit at unchanged, clean backend HEAD (`git log 0d4e357..HEAD` empty; backend tree clean): 65-route scrape across all 13 routers matched the matrix row-for-row. Fresh source-to-source slice checks (not prior doc claims): stats emitters in `endpoint/database.py` (`int()`/`float()`-cast token/timing/idle maps, `_name` alias) vs `PeriodTokenUsage`/`TimingBreakdown`/`IdleBreakdown`/`Agent*Summary.fromJson()` and both envelope wrappers in `StatsService`; `security_router.py`/`settings_router.py` emitters (#153 redaction) vs `SecuritySettings`/`TokenRefreshResult`/`UserRecord`/`AppSettings.fromJson()` + `toUpdateBody()` redacted round-trip; `middleware.py`/`encryption.py` exclusion set and AES-GCM wire format vs `ApiClient._isEncryptionExcluded` and `EncryptionService`; `agents_router.py` runtime alarm keys vs `RuntimeService._withAlarms` backfill in **both** runtime methods; `AppParameter`/`AppConfigField` polymorphic `default` coercion vs shipped manifests; `providers_router.py` `/test` + `/test-model/{model}` shapes vs `ProviderService`/`EndpointStatus`; `onboarding_router.py` `{passkey,qr_code}` + decoded passkey shape | 65 = 65; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `alarm_service`/`alarm_svc` state-key mismatch remains (backfilled by `RuntimeService`); out-of-scope `lib/settings/**` items unchanged; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests); no in-scope code change |
> | 2026-11-20 | `0d4e357` | Fresh independent verification at unchanged, clean backend HEAD (`git log 0d4e357..HEAD` empty, `git diff c943961..HEAD -- api_service/` empty, backend tree clean): mechanical 65-route decorator scrape across all 13 mounted routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time) matched the matrix row-for-row; **three parallel source-level slice audits** (stats/settings/security/auth/base/time; agents/runtime/apps/tabs; providers/notes/alarms/diary/onboarding + transport/encryption/connection) re-read every router, response builder and Dart `fromJson()` from source (not prior doc claims) checking verb/path/query param/payload key, every emitted response field, and the three-tier mapping; personally re-verified `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` byte-for-byte against `api_client.dart::_isEncryptionExcluded` (incl. bare `/onboarding` not excluded), the SHA-256(JWT)/12-byte-IV/128-bit-tag/empty-AAD/base64 AES-GCM wire format against `encryption_service.dart`, and the supersession detail string (`auth.py:79` `"Token superseded by another login"`) against `backend_service.dart::_supersededDetail`; confirmed `agent_id` is a `required` named arg on every bare-id note/alarm route | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `alarm_service`/`alarm_svc` state-key mismatch remains, already backfilled by `RuntimeService` in both runtime methods; out-of-scope `lib/settings/**` consumers remain (connection_tab standard-base64 passkey decode, notes_tab/alarms_tab missing `agent_id`) — reported to owner; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests); no in-scope code change this run |
> | 2026-11-20 | `b7a2fb2` | Fresh independent verification at advanced backend HEAD (`git log 0d4e357..HEAD` = one commit, `b7a2fb2`, touching only the three spec docs `proposals/merge/run_control.md`, `run_compose.md`, `run_diagnose.md`; `git diff 0d4e357..HEAD -- api_service/` empty, backend tree clean): mechanical 65-route decorator scrape across all 13 mounted routers; **four parallel source-level slice audits** (transport/auth/onboarding/base; agents/runtime/stats; apps/tabs/providers/settings/security/time; notes/alarms/diary) read every router, response builder and Dart `fromJson()` from source (not prior doc claims) checking verb/path/query param/payload key, every emitted response field and the three-tier mapping; re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` byte-for-byte against `middleware.py` and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD/base64 `iv`/`data` AES-GCM wire format against `encryption.py` | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains, already backfilled by `RuntimeService` in both runtime methods; out-of-scope `lib/settings/**` items unchanged; refreshed this document's audit baseline from `0d4e357` to `b7a2fb2` (spec-doc-only backend commit, matrix unchanged); `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests); no service code change |
> | 2026-11-20 | `b7a2fb2` | Fresh independent verification at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `b7a2fb2`, `git log b7a2fb2..HEAD` empty, `git diff b7a2fb2..HEAD -- api_service/` empty, backend tree clean): mechanical 65-route decorator scrape across all 13 mounted routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time) matched the matrix row-for-row; swept every API path literal under `lib/services/` (all 65 present, none extra — `postForm` remains an unused transport helper); **three parallel source-level slice audits** (providers/settings/security/auth/base; agents/runtime/stats/time/apps/tabs; notes/alarms/diary/onboarding) re-read every router, response builder and Dart `fromJson()` from source (not prior doc claims) checking verb/path/query param/payload key, every emitted response field and the three-tier mapping; personally re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` byte-for-byte against `middleware.py` (`_is_excluded` matches `/onboarding/` and `/onboarding?` but not bare `/onboarding`), the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD/base64 `iv`/`data` AES-GCM wire format against `encryption.py`/`encryption_service.dart`, the 2xx/3xx encryption range and transport status/shape/integrity gates, and scanned every remaining strict cast in `models.dart` (runtime `*_count` fields are Python `len()`/`sum()` ints; `context_window` is already `_coerceInt`-hardened) | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains, already backfilled by `RuntimeService` in both runtime methods; out-of-scope `lib/settings/**` items unchanged (reported to owner); `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests); no in-scope code change this run |
> | 2026-11-20 | `b7a2fb2` | Fresh independent verification at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `b7a2fb2`, `git log b7a2fb2..HEAD` empty, `git diff b7a2fb2..HEAD -- api_service/` empty): 65-route scrape across all 13 mounted routers (no prefixes / multiline decorators / routes outside `routers/`) matched the matrix row-for-row; four parallel source-level slice audits (agents/runtime; apps/notes/alarms/diary/time; providers/settings/security/auth/stats/base; transport/encryption/connection) re-read every router, response builder and Dart `fromJson()` from source checking verb/path/query/payload keys, every emitted field and the three-tier mapping; AES-GCM wire format, exclusion set and `onTokenChanged` rotation re-checked against `middleware.py`/`encryption.py`/`auth.py` | 65 = 65 in every pass; zero uncovered endpoints or stale models. **Fix (in-scope auth bug):** a single-session supersession 401 cleared the JWT but did not latch the "do not re-login" decision, so a background 401 from the still-mounted UI (`main.dart` only sets `onReconnected`, never `addListener`) re-ran recovery, minted a fresh JWT, bumped `token_version` and re-superseded the legitimate session — the login ping-pong this path exists to prevent. `BackendConnectionService` now latches `_superseded` on supersession (both the `onUnauthorized` and health-probe paths via `_handleSupersession()`); `_tryRecover()` and both 401 handlers refuse silent recovery while latched, and the specific "Logged in from another session" error can no longer be overwritten by a generic one. Latch clears only on explicit `tryConnect()`/`login()`/`disconnect()`. Endpoint usage unchanged; Encryption Flow point 6 updated; `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `b7a2fb2` | Independent verification at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `b7a2fb2`, `git log b7a2fb2..HEAD` empty, `git diff b7a2fb2..HEAD -- api_service/` empty, backend tree clean): mechanical 65-route decorator scrape across all 13 mounted routers (8 agents / 3 alarms / 18 apps / 2 auth / 3 base / 2 diary / 6 notes / 2 onboarding / 7 providers / 3 security / 5 settings / 4 stats / 2 time) matched the matrix row-for-row; **four parallel source-level slice audits** (providers/settings/security/auth/base/onboarding; agents/runtime/stats/time; apps/tabs/notes/alarms/diary; transport/encryption/auth/connection) re-read every router, response builder and Dart `fromJson()` from source (not prior doc claims) checking verb/path/query param/payload key, every emitted response field and the three-tier mapping; direct spot-checks confirmed the stats emitters (`endpoint/database.py`) explicitly `int()`/`float()`-cast every token/timing field (so the strict `as int?` casts are safe), the `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` set and SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD/base64 `iv`/`data` AES-GCM wire format match `middleware.py`/`encryption.py`, and the single-session supersession detail string matches `auth.py` | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service`/`alarm_svc` state-key mismatch remains, already backfilled by `RuntimeService` in both runtime methods; out-of-scope `lib/settings/**` items unchanged; no code change needed this run; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |
> | 2026-11-20 | `b7a2fb2` | Fresh independent verification at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `b7a2fb2`, `git log b7a2fb2..HEAD` empty, `git diff b7a2fb2..HEAD -- api_service/` empty, backend tree clean): mechanical 65-route decorator scrape (verb + path, all 13 routers — 34 GET / 13 POST / 11 PUT / 6 DELETE / 1 PATCH) diffed as normalized sets against every API path literal in `lib/services/` (the five variable-built paths — `/`, `/apps`, `/apps/all`, `/agents/{id}/apps`, `/agents/{id}/apps/enabled` — confirmed in `AppService`/`AuthService`); **three parallel read-only slice audits** (agents/runtime/stats/diary/alarms/time; providers/settings/security/auth/base; apps/notes/onboarding + transport/encryption/connection) re-read every router, response builder and Dart `fromJson()` from source checking verb/path/query param/payload key, every backend-emitted field vs. its Dart cast and the three-tier mapping; personally re-reviewed `api_client.dart` (envelope/integrity/status/shape guards, 401 routing), `backend_service.dart` (supersession latch, recovery re-entrancy/health-probe guards), `runtime_service.dart` (alarm backfill in both methods) and the remaining strict casts in `models.dart` against their emitters | 65 = 65; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the only client-vs-backend differences remain the documented deliberate ones (2xx-only client decrypt gate vs. backend 2xx–3xx encryption range; `agents_router.py` `alarm_service`/`alarm_svc` mismatch, backfilled by `RuntimeService`); out-of-scope `lib/settings/**` items unchanged; no in-scope code change; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |

> | 2026-11-20 | `b7a2fb2` | Fresh independent verification at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `b7a2fb2`, `git log b7a2fb2..HEAD` empty, `git diff b7a2fb2..HEAD -- api_service/` empty, backend tree clean): backend-wide scrape confirmed all 65 routes live in the 13 mounted `routers/*.py` (none in `main.py` or elsewhere); three parallel source-level slice audits (providers/settings/security/auth/base/onboarding; agents/runtime/stats/time/apps/tabs; notes/alarms/diary + transport/encryption/connection) plus a cross-cutting cast sweep re-read every router, response builder and Dart `fromJson()` from source checking verb/path/query/payload keys, every emitted field and the three-tier mapping; personally re-checked the AES-GCM wire format, exclusion set, supersession latch and the only backend defect (`agents_router.py` `alarm_service`/`alarm_svc`, backfilled by `RuntimeService`) | 65 = 65; zero uncovered endpoints, stale/wrong models or auth/encryption defects. **Fix (in-scope model-parsing bug):** `AppConfigSchema.fromJson` hardened every field *inside* each `config_schema` entry against the backend's verbatim echo but still used a strict `e as Map<String, dynamic>` cast on the entry itself — a single scalar entry from a stored manifest would throw a `TypeError` and take down `GET /apps/{app_id}/config-schema`. It is now the only remaining strict list-element cast on a verbatim-echoed array (the four `RuntimeOverview` list casts operate on fixed-shape dicts the backend constructs itself). Entries are filtered to maps and normalised via `Map<String, dynamic>.from` before parsing. Endpoint usage unchanged; AppConfigSchema section updated; `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `49e50a3` | Fresh independent verification at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `49e50a3`, `git log 49e50a3..HEAD` empty, `git diff 49e50a3..HEAD -- api_service/` empty, backend tree clean): mechanical 65-route decorator scrape across all 13 mounted routers matched against every API path literal in `lib/services/` (65 = 65); **four parallel source-level slice audits** (stats/providers/settings/security/auth/base/time; agents/alarms/notes/diary/onboarding; apps/tabs; transport/encryption/auth/cache/preloader) re-read every router, response builder and Dart `fromJson()` from source (not prior doc claims) checking verb/path/query/payload key, every emitted field and the three-tier mapping; re-compared `EXACT_EXCLUDED`/`EXCLUDED_PREFIXES` byte-for-byte against `middleware.py` and the SHA-256(JWT)/12-byte-IV/128-bit-tag/no-AAD/base64 `iv`/`data` AES-GCM wire format against `encryption.py` | 65 = 65 in every pass; zero uncovered endpoints, stale/wrong models, or auth/encryption defects in `lib/services/`; the backend `agents_router.py` `alarm_service`/`alarm_svc` mismatch remains (backfilled by `RuntimeService` in both runtime methods); out-of-scope `lib/settings/tabs/**` endpoint-usage defects (notes_tab PUT/DELETE missing `agent_id` and reading `note['id']` instead of `note_id`, alarms_tab DELETE missing `agent_id`, connection_tab standard-base64 passkey decode) remain already logged to the owner — no in-scope code change; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests); audit logged |
> | 2026-11-20 | `49e50a3` | Independent re-audit at unchanged backend HEAD (`git rev-parse --short HEAD` = `49e50a3`, `git log 49e50a3..HEAD` empty; backend tree clean apart from untracked `apps/run_control/`, an app-catalogue addition with no router/middleware change): mechanical 65-route decorator scrape across all 13 mounted routers matched every API path literal in `lib/services/` (65 = 65); three parallel source-level slice audits (models↔emitters; services↔routers; transport/encryption/connection) re-read every router, response builder and Dart `fromJson()` from source (not prior doc claims) checking verb/path/query/payload keys, every emitted field and the three-tier mapping, plus a live Python↔Dart AES-GCM interop test (key derivation, 12-byte IV, 128-bit tag, empty AAD, base64 `iv`/`data`) | 65 = 65 in every pass; zero uncovered endpoints or stale/wrong models in `lib/services/`. **Fix (in-scope encryption/auth bug):** `ApiClient._decryptResponse()`'s no-key branch returned a raw 2xx `{"iv","data"}` envelope as a *successful* plain map when the JWT was cleared mid-flight (logout/supersession `setToken(null)`) while an authenticated request was still in flight, letting model parsers silently decode absent fields into empty/default records — the exact silent-decode failure the `_isEnvelope` integrity guard exists to prevent. That branch now throws `ApiIntegrityException` for an envelope (from `get`/`post`/`put`/`patch`/`delete`); plain error bodies and excluded routes still fall back to status handling. The `getList()` no-key path was already protected by its `decoded is! List` shape guard. Encryption Flow point 8 updated; endpoint usage unchanged; `flutter analyze` clean, `flutter test` pass (2 tests) |
> | 2026-11-20 | `43d6e0a` | Fresh independent audit at unchanged, clean backend HEAD (`git rev-parse --short HEAD` = `43d6e0a`; `git diff 43d6e0a..HEAD -- api_service/` empty, backend tree clean): mechanical 65-route decorator scrape across all 13 mounted routers matched every API path literal in `lib/services/` row-for-row; two parallel source-level slice audits (services↔models↔routers verb/path/query/payload/tier and response emitters; transport/encryption/auth/connection) re-read actual source rather than prior doc claims | 65 = 65; zero uncovered endpoints, stale/wrong models or wire-format defects. **Fix (in-scope auth bug):** `ApiClient.onUnauthorized` fired for *every* authenticated 401 with only the backend `detail`, so a late 401 from a JWT that had since been rotated (recovery / token refresh / explicit re-login) was treated as a current-session event. With several authenticated calls in flight (dashboard prefetch, 60s client timeout), one request's 401 could start a recovery that minted `T_B` before a second request's stale 401 from `T_A` arrived and started another `POST /token` — bumping `token_version` and superseding `T_B`, producing a self-inflicted login ping-pong; a stale supersession 401 after an explicit re-login could clear the fresh session. `onUnauthorized` now also carries the JWT the *request* was sent with (recovered from `Response.request`'s Bearer header), and `BackendConnectionService` ignores any 401 whose token no longer matches `_token` — the same per-token guard the `/users/me` health probe uses via `probeToken`. Connection section + callback signature updated; endpoint usage unchanged; `flutter analyze` clean (`No issues found!`), `flutter test` pass (2 tests) |

| Tier | Method | Backend path | Service method |
|---|---|---|---|
| P | GET | `/` | `AuthService.getServerInfo()` / `BackendConnectionService.tryConnect()` |
| P | GET | `/health` | `AuthService.getPublicHealth()` / `BackendConnectionService._checkHealth()` |
| A | GET | `/health/secured` | `AuthService.getSecuredHealth()` |
| L | POST | `/token` | `AuthService.login()` / `authenticate()` / `BackendConnectionService.login()` |
| A | GET | `/users/me` | `AuthService.getUserInfo()` / `getUserInfoTyped()` |
| A | GET | `/providers` | `ProviderService.getProviders()` |
| A | GET | `/providers/{name}` | `ProviderService.getProvider(name)` |
| A | POST | `/providers` | `ProviderService.createProvider(record)` |
| A | PUT | `/providers/{name}` | `ProviderService.updateProvider(name, record)` |
| A | DELETE | `/providers/{name}` | `ProviderService.deleteProvider(name)` |
| A | POST | `/providers/{name}/test` | `ProviderService.testProvider(name, {model})` / `testProviderStatus()` |
| A | POST | `/providers/{name}/test-model/{model}` | `ProviderService.testModel(provider, model)` / `testModelStatus()` |
| A | GET | `/apps` | `AppService.getApps()` (`all: false`) |
| A | GET | `/apps/all` | `AppService.getApps(all: true)` |
| A | GET | `/apps/{app_id}` | `AppService.getApp(appId)` |
| A | GET | `/apps/{app_id}/config-schema` | `AppService.getAppConfigSchema(appId)` |
| A | POST | `/apps` | `AppService.registerApp()` / `registerAppManifest()` |
| A | PUT | `/apps/{app_id}` | `AppService.updateApp()` / `updateAppTyped()` |
| A | DELETE | `/apps/{app_id}` | `AppService.unregisterApp(appId)` |
| A | GET | `/agents/{agent_id}/apps` | `AppService.getAgentApps()` (`enabledOnly: false`) |
| A | GET | `/agents/{agent_id}/apps/enabled` | `AppService.getAgentApps(enabledOnly: true)` |
| A | POST | `/agents/{agent_id}/apps` | `AppService.installApp()` |
| A | GET | `/agents/{agent_id}/apps/{app_id}` | `AppService.getAgentApp()` |
| A | DELETE | `/agents/{agent_id}/apps/{app_id}` | `AppService.uninstallApp()` |
| A | PUT | `/agents/{agent_id}/apps/{app_id}/enable` | `AppService.enableApp()` |
| A | PUT | `/agents/{agent_id}/apps/{app_id}/disable` | `AppService.disableApp()` |
| A | PUT | `/agents/{agent_id}/apps/{app_id}/config` | `AppService.setAppConfig()` |
| A | POST | `/agents/{agent_id}/apps/{app_id}/actions/{action}` | `AppService.runHumanAction()` | Body: `params`; #354 human-action gateway (allowlist: `agent_mail` inbox/sent/read/ack/send/reply, `agent_chat` poll/send) |
| A | PATCH | `/tabs/{tab_id}/persist` | `AppService.toggleTabPersistence()` |
| A | GET | `/tabs` | `AppService.getTabsInfo()` / `getTabsInfoTyped()` |
| A | GET | `/agents/{agent_id}/tabs` | `AppService.getAgentTabs(agentId)` |
| A | GET | `/agents` | `AgentService.getAgents()` |
| A | GET | `/agents/runtime` | `RuntimeService.getAllRuntimes()` |
| A | GET | `/agents/{agent_id}/runtime` | `RuntimeService.getAgentRuntime(agentId)` |
| A | GET | `/agents/{agent_id}/context` | `RuntimeService.getAgentContext()` / `getAgentContextTyped()` |
| A | GET | `/agents/{agent_id}` | `AgentService.getAgent(agentId)` |
| A | POST | `/agents` | `AgentService.createAgent()` / `createAgentTyped()` |
| A | PUT | `/agents/{agent_id}` | `AgentService.updateAgent()` / `updateAgentTyped()` |
| A | DELETE | `/agents/{agent_id}` | `AgentService.deleteAgent(agentId)` |
| A | POST | `/agents/{agent_id}/runs` | `RunService.startRun(agentId, goal: ...)` |
| A | GET | `/agents/{agent_id}/runs/{run_id}` | `RunService.getRun(agentId, runId)` |
| A | POST | `/agents/{agent_id}/runs/{run_id}/cancel` | `RunService.cancelRun(agentId, runId)` |
| A | GET | `/settings` | `SettingsService.getSettings()` / `getSettingsTyped()` |
| A | PUT | `/settings` | `SettingsService.updateSettings()` / `updateSettingsTyped()` |
| A | GET | `/settings/users` | `SettingsService.getUsers()` / `getUsersTyped()` |
| A | POST | `/settings/users` | `SettingsService.createUser()` / `createUserTyped()` |
| A | PUT | `/settings/users/me/password` | `SettingsService.changePassword()` / `changePasswordTyped()` |
| A | GET | `/settings/security` | `SettingsService.getSecuritySettings()` / `getSecuritySettingsTyped()` |
| A | PUT | `/settings/security` | `SettingsService.updateSecuritySettings()` / `updateSecuritySettingsTyped()` |
| A | POST | `/settings/token/refresh` | `SettingsService.refreshToken()` / `refreshTokenTyped()` |
| A | GET | `/stats/tokens` | `StatsService.getTokenUsage()` / `getTokenUsageByPeriod()` |
| A | GET | `/stats/tokens/by-agent` | `StatsService.getTokenUsageByAgent()` / `getTokenUsagePerAgent()` |
| A | GET | `/stats/timing` | `StatsService.getTiming()` / `getTimingByPeriod()` |
| A | GET | `/stats/timing/by-agent` | `StatsService.getTimingByAgent()` / `getTimingPerAgent()` |
| A | GET | `/time/config` | `TimeService.getConfig()` |
| A | PUT | `/time/config` | `TimeService.updateConfig()` / `setConfig()` |
| A | GET | `/agents/{agent_id}/notes` | `NotesService.getNotes(agentId)` |
| A | POST | `/agents/{agent_id}/notes` | `NotesService.createNote()` |
| A | GET | `/notes/{note_id}` | `NotesService.getNote()` (`agent_id` query param) |
| A | PUT | `/notes/{note_id}` | `NotesService.updateNote()` (`agent_id` query param) |
| A | DELETE | `/notes/{note_id}` | `NotesService.deleteNote()` (`agent_id` query param) |
| A | POST | `/notes/{note_id}/extend` | `NotesService.extendNote()` (`agent_id` query param) |
| A | GET | `/agents/{agent_id}/diary` | `DiaryService.getDiary()` |
| A | POST | `/agents/{agent_id}/diary` | `DiaryService.appendDiary()` |
| A | GET | `/agents/{agent_id}/alarms` | `AlarmService.getAlarms(agentId)` |
| A | POST | `/agents/{agent_id}/alarms` | `AlarmService.createAlarm()` |
| A | DELETE | `/alarms/{alarm_id}` | `AlarmService.cancelAlarm()` (`agent_id` query param) |
| A-plain | GET | `/onboarding/passkey` | `OnboardingService.getPasskey()` (`getPlain`) |
| A-plain | GET | `/onboarding/passkey.qr` | `OnboardingService.getPasskeyQr()` (`getBytes`) |

### Authenticated health probe (authenticated, AES-256-GCM)

| Method | Endpoint | Service method | Notes |
|---|---|---|---|
| GET | `/health/secured` | `AuthService.getSecuredHealth()` | Requires a JWT Bearer token; returns `{status, timestamp, version, authenticated}` parsed to `SecuredHealthStatus`. Unlike the public `/health` (used raw by `BackendConnectionService.tryConnect`/`_checkHealth`), this route is **not** in the backend's encryption-exclusion list, so the response is an AES-256-GCM envelope decrypted by `ApiClient.get`. |

```dart
final auth = AuthService(client);
final health = await auth.getSecuredHealth();
if (health.authenticated) {
  // JWT + encryption channel verified end-to-end.
}
```

### Session / token refresh (authenticated, AES-256-GCM)

| Method | Endpoint | Service method | Notes |
|---|---|---|---|
| POST | `/settings/token/refresh` | `SettingsService.refreshToken()` / `SettingsService.refreshTokenTyped()` | Returns `{access_token, token_type, expires_in_minutes}`; the service installs the new `access_token` on `ApiClient`, re-deriving the AES-256-GCM key because it is derived from the JWT. `ApiClient.onTokenChanged` propagates the new JWT to `BackendConnectionService`'s cached token in the same call, so the health monitor's `/users/me` probes use it instead of the expiring one. The response is decrypted with the outgoing token's key before the key is rotated. The typed variant parses it to `TokenRefreshResult` (`accessToken`, `tokenType`, `expiresInMinutes`) while still installing the token via the raw method. |

### Notes (authenticated, AES-256-GCM)

| Method | Endpoint | Service method | Notes |
|---|---|---|---|
| GET | `/agents/{agent_id}/notes` | `NotesService.getNotes(agentId)` | Returns `{agent_id, notes:[…]}` parsed to `List<NoteRecord>` |
| POST | `/agents/{agent_id}/notes` | `NotesService.createNote(agentId, …)` | Body: `title`, `content`, `max_interactions` |
| GET | `/notes/{note_id}` | `NotesService.getNote(noteId, agentId:)` | **Requires `agent_id` query param** |
| PUT | `/notes/{note_id}` | `NotesService.updateNote(noteId, agentId:, …)` | **Requires `agent_id` query param**; body: `content`, optional `title`; returns the `{note_id, content, title}` write acknowledgement parsed to `NoteUpdateResult` (no `agent_id` in the payload) |
| DELETE | `/notes/{note_id}` | `NotesService.deleteNote(noteId, agentId:)` | **Requires `agent_id` query param**; returns `DeleteResult` (`id`, `status`) |
| POST | `/notes/{note_id}/extend` | `NotesService.extendNote(noteId, agentId:, …)` | **Requires `agent_id` query param**; body: `max_interactions`; returns `NoteExtendResult` (`note_id`, `max_interactions`, `status`) |

`NoteRecord` parses the backend `note_id` field (the legacy UI used `id`, which
the API does not return). The extend route returns a write acknowledgement
(`{note_id, max_interactions, status}`) rather than a full note, so it is parsed
with its own `NoteExtendResult` model — consistent with the other acknowledgement
models (`DiaryAppendResult`, `AlarmCreateResult`, `AlarmCancelResult`).

Two note responses are partial rows, so the service reconstructs the missing
fields from the request context rather than letting the model default them:

* `GET /agents/{agent_id}/notes` list rows omit `agent_id` (the owner is only on
  the enclosing `{agent_id, notes:[…]}` wrapper). `NotesService.getNotes()`
  passes the path `agent_id` to `NoteRecord.fromJson(agentId:)`, so returned
  records carry the real owner instead of an empty string.
* `POST /agents/{agent_id}/notes` acknowledges `{agent_id, note_id, title,
  content}` but omits `max_interactions`. `NotesService.createNote()` passes the
  requested `maxInteractions` via `NoteRecord.fromJson(maxInteractions:)`, so a
  note created with a non-default budget is not misreported as `10`.

`NoteRecord.fromJson()` accepts both overrides as optional named arguments; any
value actually present in the JSON wins, so the full row from
`GET /notes/{note_id}` parses unchanged.

Both `max_interactions` and `interaction_count` (and the extend acknowledgement's
`max_interactions`) are parsed through the shared `_coerceInt()` helper rather
than a strict `as int?` cast. The backend's notes routers take `max_interactions`
straight from the request payload with no validation
(`payload.get("max_interactions", 10)`), and the underlying SQLite column has
INTEGER affinity — a fractional JSON number is stored as REAL and read back as a
`num`. A strict cast would throw a `TypeError` and take down the whole notes
list (`GET /agents/{id}/notes`, `GET /notes/{id}`) or the extend result. Coercion
keeps every row parseable for any JSON encoding, matching the provider numeric
fields (`max_retries`, `timeout_seconds`, `max_concurrent`).

The update route likewise returns only a partial acknowledgement
(`{note_id, content, title}`), with no `agent_id`, `max_interactions` or
timestamps. It is parsed with `NoteUpdateResult` (`noteId`, `content`, nullable
`title`) instead of `NoteRecord`, which would otherwise leave `agentId` empty.
`title` stays nullable because the backend echoes `null` when the update omits
it. `ApiClient.post/put/delete` now accept an optional `queryParams` map, matching
`get`/`getList`.

Because the create and update routers echo `title`/`content` verbatim from the
request payload with no validation (`payload.get(...)`), `NoteRecord` and
`NoteUpdateResult` parse those strings through the shared `_coerceString()`
helper (and `NoteUpdateResult.title` via `toString()` while preserving `null`).
A scalar JSON echo can therefore never throw a `TypeError` and take down note
parsing — the same polymorphic-value handling used by `ProviderRecord` and
`AppParameter.default`.

### Alarms (authenticated, AES-256-GCM)

| Method | Endpoint | Service method | Notes |
|---|---|---|---|
| GET | `/agents/{agent_id}/alarms` | `AlarmService.getAlarms(agentId)` | Returns `{agent_id, alarms:[…]}` parsed to `List<AlarmRecord>` |
| POST | `/agents/{agent_id}/alarms` | `AlarmService.createAlarm(agentId, time:, …)` | Body: `time` (required), optional `message`, `time_type` (`agent`/`real`). Returns `AlarmCreateResult` (`alarm_id`) |
| DELETE | `/alarms/{alarm_id}` | `AlarmService.cancelAlarm(alarmId, agentId:)` | **Requires `agent_id` query param** (backend Issue #145 owner-scoping). Returns `AlarmCancelResult` |

`AlarmRecord` parses the list-row shape (`id`, `alarm_time`, `triggered`),
tolerating the create-ack aliases (`alarm_id`, `time`). Callers must pass the
trusted owning `agentId` to `cancelAlarm`; omitting it makes the backend reject
the request (422), which is why the service makes it a required named argument
rather than relying on the caller.

Like the note write routes, `POST /agents/{agent_id}/alarms` echoes `time` and
`message` verbatim from the request payload without validation, so
`AlarmCreateResult` parses them through `_coerceString()` — an echoed JSON
scalar cannot throw a `TypeError` and break alarm-create parsing.

### Diary (authenticated, AES-256-GCM)

| Method | Endpoint | Service method | Notes |
|---|---|---|---|
| GET | `/agents/{agent_id}/diary` | `DiaryService.getDiary(agentId, {date:})` | Returns `{agent_id, entries:[…]}` parsed to `List<DiaryEntry>`; `date` is an optional `YYYY-MM-DD` filter |
| POST | `/agents/{agent_id}/diary` | `DiaryService.appendDiary(agentId, content:)` | Body: `content` (required, 422 if empty). Returns `DiaryAppendResult` (`success`, `date`, `type`, `past_action_summary`) |

`DiaryEntry` parses the list rows (`date`, `content`, `created_at`,
`updated_at`). The append route returns a distinct acknowledgement rather than
an entry, so it is parsed with its own `DiaryAppendResult` model.

### Time (authenticated, AES-256-GCM)

| Method | Endpoint | Service method | Notes |
|---|---|---|---|
| GET | `/time/config` | `TimeService.getConfig()` | Returns `{real_epoch, agent_epoch, ratio}` parsed to `TimeConfig` |
| PUT | `/time/config` | `TimeService.updateConfig({realEpoch:, agentEpoch:, ratio:})` | Partial update; body sends only supplied fields. Backend returns 422 if none supplied. `setConfig(TimeConfig)` does a full replacement |

`TimeConfig` parses ISO-8601 epoch strings and a numeric `ratio` (num→double),
defaulting to the backend's `1970-01-01` epochs and `1.0` ratio when fields are
missing.

### Apps (authenticated, AES-256-GCM)

| Method | Endpoint | Service method | Notes |
|---|---|---|---|
| GET | `/apps` | `AppService.getApps()` | Lists available apps → `List<AppRecord>` (`all: true` uses `/apps/all`) |
| GET | `/apps/{app_id}` | `AppService.getApp(appId)` | Single app → `AppRecord` |
| GET | `/apps/{app_id}/config-schema` | `AppService.getAppConfigSchema(appId)` | Returns `{app_id, config_schema:[…]}` parsed to `AppConfigSchema` |
| POST | `/apps` | `AppService.registerApp(body)` / `AppService.registerAppManifest(manifest)` | Register custom app from manifest fields; the typed variant builds the body from `AppManifest.toJson()` |
| PUT | `/apps/{app_id}` | `AppService.updateApp(appId, body)` / `AppService.updateAppTyped(appId, update)` | Update app metadata; the typed variant uses `AppUpdate.toJson()` |
| DELETE | `/apps/{app_id}` | `AppService.unregisterApp(appId)` | Unregister app → `DeleteResult` (`deleted`) |
| GET | `/agents/{agent_id}/apps` | `AppService.getAgentApps(agentId)` | Installed apps (`enabledOnly: true` uses `/enabled`) |
| GET | `/agents/{agent_id}/apps/{app_id}` | `AppService.getAgentApp(agentId, appId)` | One installed app |
| POST | `/agents/{agent_id}/apps` | `AppService.installApp(agentId, appId, {config:})` | Install app for agent |
| DELETE | `/agents/{agent_id}/apps/{app_id}` | `AppService.uninstallApp(agentId, appId)` | Uninstall app → `DeleteResult` (`deleted`) |
| PUT | `/agents/{agent_id}/apps/{app_id}/enable` | `AppService.enableApp(agentId, appId)` | Enable installed app |
| PUT | `/agents/{agent_id}/apps/{app_id}/disable` | `AppService.disableApp(agentId, appId)` | Disable installed app |
| PUT | `/agents/{agent_id}/apps/{app_id}/config` | `AppService.setAppConfig(agentId, appId, config)` | Set app config (JSON map) |

All dynamic path segments in `AppService` (`agent_id`, `app_id`, `tab_id`) are
passed through `Uri.encodeComponent` before interpolation, mirroring
`ProviderService._pathSegment`. This matters most for `app_id`: the backend's
`POST /apps` accepts any non-empty user-supplied `app_id` without URL-safety
validation (defaulting it from the app name only when omitted), so an id with
spaces, `?`, `#` or `%` would otherwise be truncated or mis-parsed by
`Uri.parse` and make every `/apps/{app_id}` and
`/agents/{agent_id}/apps/{app_id}` route look up the wrong app. Encoding keeps
the exact id in the single path segment (a `/` remains a backend routing
limitation). `installApp` sends `app_id` in the body, so it needs no encoding.

`AppConfigSchema` holds `appId` plus a `List<AppConfigField>`. Each field
parses `name`, `type`, `label`, `description`, `required`, the raw `default`
value (which may be a string, int or bool depending on the app manifest) and
the optional `enum` list into `enumValues` (`List<String>`). Because the backend
passes the stored manifest's `config_schema` array through verbatim, the parser
skips any non-object entry and normalises each object to `Map<String, dynamic>`
before building an `AppConfigField` — a scalar entry can no longer throw a
`TypeError` and take down `GET /apps/{app_id}/config-schema`. In the shipped
manifests `enum` is declared on `parameters`/`outputs` entries — e.g. the
`agent_mail` `op` field restricted to `send|inbox|sent|…` — which are parsed by
`AppParameter` (below), not returned by `GET /apps/{app_id}/config-schema` (the
backend passes the manifest's `config_schema` array through verbatim, and none
of those entries declare `enum`). `AppConfigField` still preserves `enum`
defensively, so if a config field ever declares one a caller can render a
constrained picker rather than silently losing the allowed values.

`AppParameter` (the manifest parameter/output model used when building an app
registration body for `POST /apps`) parses `default` the same way — as a raw
`Object?` — because shipped backend manifests declare defaults as strings
(`"poll"`), ints (`20`) and bools (`False`). Casting it to `String?` threw a
`TypeError` on the numeric/boolean defaults; the raw value is now preserved
(and `toJson()` re-emits it) so a manifest round-trip does not lose or crash on
its declared defaults. `enum` values are coerced with `toString()` for the same
reason.

Both `AppConfigField` (returned by `GET /apps/{app_id}/config-schema`) and
`AppParameter` parse their `required` flag through the shared `_coerceBool()`
helper instead of a strict `as bool?` cast. The backend does no normalisation
here: the config-schema route passes the stored manifest's `config_schema`
array through verbatim, and `POST /apps` builds `AppParameter(**p)` straight
from the request payload before dumping the manifest unchanged. A caller can
therefore supply `required` as a JSON scalar (`1`, `"true"`, …); a strict cast
would throw a `TypeError` and take down the whole config-schema / manifest
response. Coercion keeps every manifest round-trip parseable, matching the
other echoed manifest flags and the provider/app boolean fields.

The same verbatim echo applies to the string and enum fields of both models:
`AppParameter` coerces `name`/`type`/`description` and `AppConfigField` coerces
`name`/`type`/`label`/`description` through the shared `_coerceString()` helper
instead of strict `as String?` casts, and both parse `enum` through the new
`_coerceStringList()` helper instead of a strict `as List<dynamic>?` cast (a
scalar is wrapped as a single-element list). Since `POST /apps` builds
`AppParameter(**p)` straight from the request payload with no validation and
stores the manifest unchanged — and the config-schema route passes its array
through verbatim — a caller can supply any of these fields as a JSON scalar
(e.g. `{"name": 3}` or `{"enum": "send"}`). A strict cast would throw a
`TypeError` and take down the whole manifest / config-schema response; coercion
keeps every echo parseable, extending the same handling already applied to the
`required` flag and the polymorphic `default` value.

`AppManifest` is the typed request payload for `POST /apps`. Its `toJson()`
emits the snake_case keys the backend's register route reads (`name`,
`description`, `version`, `author`, `icon`, `parameters`, `outputs`,
`requires_confirmation`, `timeout_seconds` and optional `app_id`/`directory`),
serialising each parameter/output through `AppParameter.toJson()`. `AppService.registerAppManifest()`
sends that payload, so a manifest round-trip keeps correctly typed defaults
instead of relying on a hand-written map. The backend derives `app_id` when it
is empty and forces `type` to `"custom"`, so those keys are not sent;
`config_schema` is not read by the register route and is likewise omitted.

`AppUpdate` is the typed request payload for `PUT /apps/{app_id}`, mirroring
`AgentMutation` for agents. Its `toJson()` emits only the supplied keys among
the seven the backend's `update_app` router reads (`name`, `description`,
`version`, `icon`, `is_available`, `requires_confirmation`, `timeout_seconds`),
so a partial update leaves the other columns untouched — the backend applies
each value with `COALESCE(?, column)`. Read-only/derived fields carried by
`AppRecord` (`app_id`, `author`, `type`, `manifest`, `directory`, timestamps) are
not read by the update route and are deliberately omitted. An empty string is a
meaningful value (e.g. clearing `description`) and is emitted as-is; only `null`
means "leave unchanged". `AppService.updateAppTyped()` sends that payload,
while the raw `updateApp()` remains for map-based callers.

`AppRecord.timeoutSeconds` is parsed through the shared `_coerceInt()` helper
(int / fractional num / numeric string). The register and update app routers
take `timeout_seconds` straight from the request payload with no validation
(`payload.get("timeout_seconds", 30)`) and the column has INTEGER affinity, so
a fractional JSON number is stored as REAL and read back as a `num`. A strict
`as int?` cast would throw a `TypeError` and take down `GET /apps` and
`GET /apps/all` list parsing; coercion keeps every app row parseable for any
JSON encoding, matching the provider numeric fields and note interaction
counts.

### App tabs (authenticated, AES-256-GCM)

| Method | Endpoint | Service method | Notes |
|---|---|---|---|
| GET | `/tabs` | `AppService.getTabsInfo()` / `AppService.getTabsInfoTyped()` | Informational hint only — backend returns `{"message": "Specify an agent_id query parameter to list tabs"}`; the real list is `getAgentTabs()`. The typed variant parses the hint into `TabsInfo` (`message`) |
| GET | `/agents/{agent_id}/tabs` | `AppService.getAgentTabs(agentId)` | Returns a JSON array of `{tab_id, app_id, tab_label, is_persistent}` parsed to `List<TabRecord>` (`tab_label` may be null) |
| PATCH | `/tabs/{tab_id}/persist` | `AppService.toggleTabPersistence(tabId, {persistent:})` | Body: `persistent` (bool, default `true`); returns `{tab_id, is_persistent}` parsed to `TabPersistenceResult`. `ApiClient.patch` was added for this verb |

`GET /tabs` also has a typed variant, `AppService.getTabsInfoTyped()`, which
parses the backend's informational `{"message": ...}` into `TabsInfo`
(`message`). The raw `getTabsInfo()` map is kept for callers that read
individual keys; this makes every tab endpoint's response a typed model. With
`AuthService.getPublicHealth()` parsing `GET /health` into `PublicHealthStatus`,
every backend endpoint now has a correctly parsed service method.

`TabRecord` parses `tab_id`, `app_id`, nullable `tab_label` and `is_persistent`;
`id` on the backend `AgentOpenAppRecord` is the tab id and is surfaced as
`tab_id`. The runtime endpoints (`/agents/runtime`, `/agents/{agent_id}/runtime`)
shorten those two keys to `label`/`persistent`; `TabRecord.fromJson()` accepts
both spellings so the entity parses consistently from every endpoint. Tab
mutations are scoped by the backend to the owning `agent_id` (Issue #027); the
tab id in the path is sufficient for the persistence toggle.

### Onboarding passkey (authenticated, plain — encryption-excluded)

| Method | Endpoint | Service method | Notes |
|---|---|---|---|
| GET | `/onboarding/passkey` | `OnboardingService.getPasskey()` | Returns `{passkey, qr_code}` (both base64 strings) parsed to `OnboardingPasskeyBundle`; `decodedPasskey` yields host/port/credentials, `qrCodeBytes` yields PNG bytes. Uses `ApiClient.getPlain()` (no decryption) |
| GET | `/onboarding/passkey.qr` | `OnboardingService.getPasskeyQr()` | Returns the QR as raw `image/png` bytes — uses `ApiClient.getBytes()` (no decryption). Requires JWT Bearer (`get_current_user`) but is excluded from the encryption middleware |

The JWT Bearer header is still sent on both calls (enforced by the backend's
`get_current_user` dependency since Issue #108), but these routes live under
`/onboarding`, which the backend lists in `EXCLUDED_PREFIXES` — so bodies are
**not** wrapped in the AES-256-GCM `{"iv","data"}` envelope. `ApiClient.getPlain`
and `ApiClient.getBytes` exist for exactly this plain-authenticated tier: the
JSON passkey response is parsed as-is and the QR response is read as raw bytes.
Neither call attempts AES decryption (previously `getPasskey()` used
`ApiClient.get()`, which only worked because its decrypt failure fell back to
plain status handling). To make that tier safe even for callers that reach the
generic methods, `ApiClient.get()`/`getList()` now detect the backend's
encryption-excluded paths (the exact-excluded set plus the `/onboarding/*`
prefix) and skip decryption for them instead of relying on the decrypt-failure
fallback.

`OnboardingService` and `OnboardingPasskeyBundle` live in `backend_service.dart`
alongside `OnboardingPasskey`.

The backend encodes the `passkey` string with Python's `base64.urlsafe_b64encode`
(the URL-safe alphabet, `-`/`_`), while the `qr_code` field uses standard
`base64.b64encode` (`+`/`/`). `OnboardingPasskey.decode()` and `isPasskeyFormat()`
therefore decode with a lenient helper that tries the URL-safe alphabet first and
falls back to the standard alphabet, so passkeys produced by the backend (and
legacy standard-alphabet passkeys pasted by users) both decode correctly. The
`qrCodeBytes` getter uses standard base64, matching the QR field's encoding.

### Delete acknowledgements

Every successful backend DELETE returns a confirmation body, so all delete
service methods now parse it into `DeleteResult` instead of discarding it as
`Future<void>`:

- `{"deleted": true}` — `DELETE /agents/{id}`, `/providers/{name}`,
  `/apps/{id}`, `/agents/{id}/apps/{app_id}` (`deleted == true`, empty `status`)
- `{"note_id", "status": "deleted"}` — `DELETE /notes/{note_id}`
  (`status == 'deleted'`, `id` = note id; `deleted` is inferred from `status`)

`DeleteResult.fromJson()` accepts both shapes, plus the alarm `alarm_id` alias
(the alarm cancel route has its dedicated `AlarmCancelResult`). Callers that
only `await` a delete are unaffected — the parsed value is simply ignored.

### Secret redaction — Issue #153 (affects all authenticated endpoints)

The backend hides live secrets behind the sentinel `***redacted***`
(`kRedactedSecret` in `models.dart`) in every response that carries them:

| Endpoint | Redacted field(s) | Service handling |
|---|---|---|
| `GET/PUT /settings` | `secret_key`, `encryption_key`, `frontend_password` | `SettingsService.getSettings()` returns the markers as-is; `updateSettings()` strips `secret_key` and any `***redacted***` echo before the PUT so a GET → PUT round-trip does not 400 |
| `GET/POST/PUT /providers*` | `api_key` | `ProviderRecord.fromJson()` parses `***redacted***` as `apiKey == null` — a genuinely stored-but-hidden key, **not** a credential. `toJson()` then omits `api_key`, and the backend keeps the stored key on update |

A `null`/omitted `api_key` means "leave the stored key unchanged"; supplying a
real (non-redacted) string is the only way to create or rotate a key. This keeps
the redacted marker out of the provider form and prevents it being persisted as
if it were the real key. `secret_key` is never writable through `/settings`.

### Public server info, health & login (public plain / login plain / authenticated AES-256-GCM)

| Method | Endpoint | Tier | Service method | Notes |
|---|---|---|---|---|
| GET | `/` | public plain | `AuthService.getServerInfo()` / `BackendConnectionService.tryConnect()` | Dedicated typed service method parses the unauthenticated root probe into `BackendInfo` (`message`, `status`, `version`, `timestamp`); the connection layer performs the same raw probe during connect |
| GET | `/health` | public plain | `BackendConnectionService._checkHealth()` / `AuthService.getPublicHealth()` | Unauthenticated heartbeat (5s) — the connection layer uses only the status code; the typed variant parses `{status, timestamp, version}` into `PublicHealthStatus` (plain JSON, no JWT/AES) |
| POST | `/token` | **login plain** | `AuthService.login()` / `AuthService.authenticate()` / `BackendConnectionService.login()` | Credentials as plain JSON (never the AES envelope); returns `{access_token, token_type}` parsed to `LoginResult` by the typed variant, which also installs the JWT. See login-tier note above |
| GET | `/users/me` | authenticated, AES-256-GCM | `AuthService.getUserInfo()` / `AuthService.getUserInfoTyped()` | → `{username}` parsed to `UserInfo` by the typed variant; also probed raw (Bearer only, status code) by `BackendConnectionService` after login/recovery. Returns `null` on an auth rejection (`ApiException`) **and** on transport failures (timeout / client socket error), matching `authenticate()` — `ApiClient.get` lets the http package's `TimeoutException`/`ClientException` propagate, so both are caught here instead of escaping the documented null-on-failure contract. An `ApiIntegrityException` (undecryptable envelope / token-key mismatch) is rethrown, not collapsed to `null`, so the integrity guard stays loud |

### Agents (authenticated, AES-256-GCM)

| Method | Endpoint | Service method | Notes |
|---|---|---|---|
| GET | `/agents` | `AgentService.getAgents()` | → `List<AgentRecord>` |
| GET | `/agents/{agent_id}` | `AgentService.getAgent(agentId)` | → `AgentRecord` |
| POST | `/agents` | `AgentService.createAgent(body)` / `AgentService.createAgentTyped(mutation)` | Body keys: `name` (required), `context_window`, `model_ref`, `backup_model_ref`, `max_past_actions`, `agent_can_change_max_past_actions`, `show_time` → `AgentRecord` |
| PUT | `/agents/{agent_id}` | `AgentService.updateAgent(agentId, body)` / `AgentService.updateAgentTyped(agentId, mutation)` | Partial update of the same keys plus `status` → `AgentRecord` |
| DELETE | `/agents/{agent_id}` | `AgentService.deleteAgent(agentId)` | Returns `DeleteResult` (`deleted`) |
| POST | `/agents/{agent_id}/runs` | `RunService.startRun(agentId, goal:, ...)` | Body keys: `goal` (required), `system_prompt`, `temperature`, `max_tokens`, `max_turns`, `timeout_seconds` (all bounded server-side) → `AgentRunRecord` (fixed run fields plus the flat turn-loop summary) |
| GET | `/agents/{agent_id}/runs/{run_id}` | `RunService.getRun(agentId, runId)` | → `AgentRunRecord` |
| POST | `/agents/{agent_id}/runs/{run_id}/cancel` | `RunService.cancelRun(agentId, runId)` | → `AgentRunRecord` (`cancel_requested: true`) |

`AgentMutation` is the typed request payload for the two agent write routes,
mirroring `AppManifest` for `POST /apps`. Its `toCreateJson()` emits exactly the
keys the backend's `create_agent` router reads (`name` is always sent; omitted
fields fall back to the backend defaults) and its `toUpdateJson()` emits only
the supplied keys — including `status`, which is writable on update but not on
create — so a partial update cannot zero out unrelated settings. Read-only
fields carried by `AgentRecord` (`agent_id`, `last_context`, timestamps) are
deliberately not emitted, since the backend ignores them on write. The raw
`createAgent`/`updateAgent` methods remain for callers that build a body map.

`AgentRecord` also parses the server-managed `last_context` and
`last_context_updated_at` fields (`lastContext`, `lastContextUpdatedAt`), which
the backend adds to every `vars(record)` response: `GET /agents`, `GET /agents/{id}`,
`POST /agents`, `PUT /agents/{id}`, and the embedded `agent` object returned by
both runtime endpoints. They are read-only from the client's perspective — the
backend maintains them internally and exposes them through `GET /agents/{id}/context`
(`RuntimeService.getAgentContextTyped()`), so they are parsed in `fromJson()` but
deliberately omitted from `toJson()` (like `created_at`/`updated_at`). Callers that
need the authoritative, fully-rendered context should still use the context
endpoint; the `last_context` value embedded in these responses is the backend's
persisted copy.

`AgentRecord.toJson()` also emits `show_context_window`, `show_notes` and
`show_diary`. These exist on the backend dataclass/DB row but the create/update
routers do not read them, so they are accepted-without-effect write keys; the
values are still parsed from responses for UI state.

`AgentRecord.fromJson()` parses every field through the shared coercion helpers
(`_coerceString`, `_coerceStringOrNull`, `_coerceInt`, `_coerceBool` and
`_coerceBoolOrDefault`), matching `ProviderRecord` / `AppRecord` / `NoteRecord`.
The `create_agent` / `update_agent` routers only `int()`-coerce `context_window`
and `max_past_actions`; they echo `name`, `model_ref`, `backup_model_ref`,
`agent_can_change_max_past_actions`, `show_time` and `status` straight from the
request body. A JSON scalar in any of those fields (and SQLite INTEGER columns
that read back as fractional nums) made the old strict `as` casts throw a
`TypeError`, taking down the whole `GET /agents`, `POST /agents`, `PUT
/agents/{id}` and both runtime parses. Coercion keeps every echoed row parseable
without changing the emitted field names or the `null`→backend-default
semantics (`show_*` still default to `true`, `status` to `active`).

### Agent runtime & context (authenticated, AES-256-GCM)

| Method | Endpoint | Service method | Notes |
|---|---|---|---|
| GET | `/agents/runtime` | `RuntimeService.getAllRuntimes()` | → `List<AgentRuntime>` (batched per-agent summary) |
| GET | `/agents/{agent_id}/runtime` | `RuntimeService.getAgentRuntime(agentId)` | → `AgentRuntime` |
| GET | `/agents/{agent_id}/context` | `RuntimeService.getAgentContext(agentId)` | → `{context, last_updated}` |

The context endpoint also has a typed variant, `RuntimeService.getAgentContextTyped(agentId)`, which parses `{context, last_updated}` into `AgentContext` (`context`, `lastUpdated`). The raw `getAgentContext()` map is kept for callers that read individual keys.

`AgentRuntime` parses the batched summary shape: `agent` → `AgentRecord`,
`recent_actions` → `List<RecentAction>`, `notes` → `List<RuntimeNote>`,
`alarms` → `List<AlarmRecord>`, `open_tabs` → `List<TabRecord>`, plus the
`notes_count`, `diary_count`, `latest_diary`, `alarms_count`,
`installed_apps_count`, `enabled_apps_count` and `context_window` scalars. The
runtime endpoints truncate embedded action/note `content` to 200 characters;
`RecentAction` and `RuntimeNote` model those rows (runtime notes use `id` for
the note id, not `note_id`). `AlarmRecord.fromJson()` accepts the same row shape
returned by `AlarmService.getAlarms()`. The runtime endpoints emit
`label`/`persistent` for tab rows while `GET /agents/{agent_id}/tabs` emits
`tab_label`/`is_persistent`; `TabRecord.fromJson()` accepts both spellings. The
authoritative agent context is read separately via `getAgentContext()`.

The four embedded arrays (`recent_actions`, `notes`, `alarms`, `open_tabs`) are
parsed through the shared `_parseObjectList()` helper rather than a strict
`e as Map<String, dynamic>` cast on each entry. Those arrays are assembled by
`agents_router.py` from rows supplied by several other services — notably the
alarms path, whose backend state-key bug is documented below — so a non-list
value or a single scalar/null entry can no longer throw a `TypeError` and take
down the whole `/agents/runtime` / `/agents/{id}/runtime` decode. Non-object
entries are skipped and each map is normalised before its model parser runs,
matching the defensive pattern used by `AppConfigSchema.fromJson()`.

**Alarm backfill (backend defect workaround):** both runtime routes
(`/agents/runtime` and `/agents/{agent_id}/runtime`) currently emit an empty
`alarms` list and `alarms_count: 0` because the backend looks the service up as
`app.state.alarm_service` while it is actually registered as `app.state.alarm_svc`
(`api_service/routers/agents_router.py:39,156` vs `api_service/main.py:87`). The
frontend cannot fix the read-only backend, so `RuntimeService.getAllRuntimes()`
and `getAgentRuntime()` backfill `alarms`/`alarmsCount` from the working
owner-scoped `GET /agents/{agent_id}/alarms` route (`AlarmService.getAlarms()`),
concurrently and with a per-agent failure fallback to the parsed runtime. This
keeps the dashboard's "Active Alarms" count accurate without changing the
runtime routes' contract. `AgentRuntime.copyWith()` exists solely for this
backfill; once the backend reads the correct state attribute the extra calls can
be removed.

### Providers (authenticated, AES-256-GCM)

| Method | Endpoint | Service method | Notes |
|---|---|---|---|
| GET | `/providers` | `ProviderService.getProviders()` | → `List<ProviderRecord>` (`api_key` redacted → `null`) |
| GET | `/providers/{name}` | `ProviderService.getProvider(name)` | → `ProviderRecord` |
| POST | `/providers` | `ProviderService.createProvider(record)` | Body from `ProviderRecord.toJson()` |
| PUT | `/providers/{name}` | `ProviderService.updateProvider(name, record)` | Omitting `api_key` keeps the stored key (#153) |
| DELETE | `/providers/{name}` | `ProviderService.deleteProvider(name)` | Returns `DeleteResult` (`deleted`) |
| POST | `/providers/{name}/test` | `ProviderService.testProvider(name, {model:})` | Optional `model` body key: without it a provider-level status check runs → `{provider, available, latency_ms, error, last_checked}` (`error` always present, may be null); with it the named model is tested → `{provider, model, available, latency_ms, output_tokens, last_checked}` — `output_tokens` is added but `error` is NOT in the success shape (only added on failure), so it is not simply "the same shape plus model/output_tokens" |
| POST | `/providers/{name}/test-model/{model}` | `ProviderService.testModel(provider, model)` | → `{provider, model, available, latency_ms, output_tokens, error?, last_checked}`. Both methods return raw maps for callers that read individual keys |

The `{name}` and `{model}` path parameters are percent-encoded with
`Uri.encodeComponent()` before interpolation. The backend's create route only
requires `name` to be truthy, so a valid provider name may contain `?`, `#`,
`%` or spaces; interpolating such a name raw would let `Uri.parse` read `?`/`#`
as URL delimiters (`a?b` → path `/providers/a`, query `b`) and address the wrong
provider. `testModel()` additionally routes model ids containing `/`, `\`, `?`,
`#` or `%` through the body-based `POST /providers/{name}/test` route, since a
`/` cannot match FastAPI's single-segment `{model}` even percent-encoded (the
ASGI server decodes `%2F` before routing).

`ProviderRecord.fromJson()` coerces the values of the `models` and
`headers_template` maps with `toString()` rather than a strict `as String`
cast. The backend's provider store stringifies `models` values on read, but
`headers_template` is returned as a raw JSON map — the create/update routers
accept it verbatim, so a header value may be a JSON number or bool (e.g.
`{"X-Retry": 3}`). A strict cast would throw a `TypeError` while parsing such a
row and take down `GET /providers` (and the provider form). Coercion keeps the
string values the backend normally sends while tolerating scalar headers,
matching the polymorphic-value handling in `AppParameter.default`/`enum`.
`active_models` values likewise go through `_coerceBool()` (described below)
rather than a `== true` comparison, so a scalar echo (`1` / `"true"`) is not
misreported as an inactive model.

The three maps themselves (`models`, `active_models`, `headers_template`) also
go through `_coerceStringMap()` instead of a strict `as Map<String, dynamic>?`
cast. The create/update routers echo these fields verbatim from the request
payload with no validation, while the backend's own row converters (`_j`,
`_jd`, `_jb` in `endpoint/database.py`) accept **either** a JSON object **or** a
JSON-encoded string for the same columns. A write response can therefore carry
a stringified (or otherwise scalar) map; without coercion a strict cast would
throw a `TypeError` and take down provider create/update and list parsing. The
helper accepts a real map, decodes a JSON-encoded string the same way the
backend does, and falls back to an empty map for any other value — the existing
per-field coercion then makes every encoding parse safely.

The `max_retries`, `timeout_seconds` and `max_concurrent` fields are parsed
through `_coerceInt()` (int / fractional num / numeric string) for the same
reason: the create/update routers take these straight from the request dict
with no validation (`payload.get("max_retries", 3)`), and SQLite's INTEGER
affinity leaves a fractional JSON number stored as REAL. A row written that way
comes back from `GET /providers` as a `num`, which a strict `as int?` cast would
reject with a `TypeError` while parsing the whole list. Coercing through
`num.toInt()`/`int.tryParse()` keeps the list parseable for any JSON encoding.

`ProviderRecord.name` is likewise parsed with `toString()` rather than a strict
`as String` cast. Unlike the app/agent write routers, `POST /providers` and
`PUT /providers/{name}` echo the submitted record verbatim
(`_redact_provider(record)` → `dict(vars(record))`) instead of re-reading it
from the store, and the only check they apply to `name` is truthiness
(`if not name: 422`). A truthy non-string JSON value is therefore accepted and
returned unchanged in the immediate write response (only GET sees it
stringified by SQLite's TEXT affinity). Coercing keeps provider create/update
response parsing robust for any such payload, matching the polymorphic
`models`/`headers_template`/`default` handling.

That same verbatim echo applies to every other string field on the record, so
`ProviderRecord.fromJson()` coerces `api_key` (with the #153 redaction sentinel
checked on the coerced string), `base_url`, `endpoint_path`, `auth_type`,
`auth_header_name`, `body_template` and the `response_*_path` fields via the
shared `_coerceString()` helper instead of strict `as String?` casts. A scalar
encoding in a create/update response can no longer throw a `TypeError` and
take down `GET /providers` or the provider form, while a genuinely absent value
still falls back to the field's documented default.

For the same reason the boolean flags use `_coerceBool()` instead of a strict
`as bool?` cast: the write routers read `is_streaming`/`is_active` and every
`active_models` value straight from the request dict with no validation and
echo them unchanged, whereas GET re-reads them through `bool(...)` in the
backend row converter. A scalar encoding (`1`, `"true"`, …) in a write response
would otherwise throw a `TypeError` and take down provider parsing — or, for
`active_models`, silently report an active model as inactive because `1 == true`
is false in Dart. `_coerceBool()` accepts bools, numeric `0`/`1` flags and the
textual `"true"`/`"1"`/`"yes"` spellings the backend itself uses for config
flags.

Both test routes also have typed variants that parse the response into
`EndpointStatus` (`provider`, `model`, `available`, `latency_ms`,
`output_tokens`, `error`, `last_checked`), so every provider-test response has a
correctly parsed service method:

| Method | Endpoint | Typed service method | Parsed result |
|---|---|---|---|
| POST | `/providers/{name}/test` | `ProviderService.testProviderStatus(name, {model:})` | `EndpointStatus` — model-only fields (`model`, `output_tokens`) are null for the provider-level check |
| POST | `/providers/{name}/test-model/{model}` | `ProviderService.testModelStatus(provider, model)` | `EndpointStatus` — full shape |

`EndpointStatus.model` is coerced with `toString()` rather than a strict
`as String?` cast. The body-based `test_provider` router echoes `model` straight
from the request payload (`model_name = payload.get("model")`), gating only on
truthiness (`if model_name:`) and returning the value unchanged in every model
branch (including the generic-exception fallback). A truthy non-string JSON
scalar is therefore echoed verbatim, and a strict cast would throw a `TypeError`
and take down provider-test result parsing — the same unvalidated-echo failure
already handled for the other provider/note/app string fields. `?.toString()`
keeps the field `null` for the provider-level check, which omits `model`.

`ProviderService.testModel()` normally calls `POST /providers/{name}/test-model/{model}`,
but the backend's `{model}` path parameter only matches a single URL segment.
The shipped OpenRouter defaults include ids such as `openai/gpt-4o-mini` and
`anthropic/claude-3.5-sonnet`; a `/` in the path (even percent-encoded — the
ASGI server decodes `%2F` before FastAPI routes) makes that URL 404. `?` and `#`
are equally unsafe: `Uri.parse` reads them as query/fragment delimiters and
silently truncates the path to the text before them (`model#1` becomes
`/test-model/model`), so the backend would test a different model or 404 while
the caller still receives a plausible-looking result; `%` is an invalid escape.
For a model id containing any of `/`, `\`, `?`, `#` or `%`, the service instead
calls the equivalent body-based `POST /providers/{name}/test` with `model` in the
JSON body. Both backend routes call `endpoint_mgr.test_model(name, model)` and
return the same `{provider, model, ...result}` shape, so the raw map and the
typed `testModelStatus()` result are unchanged — only the URL used for such ids
differs. This keeps the Models/“Test model” UI working for the default
slash-containing provider models and for any id with URL-sensitive characters.

An **empty** model id is deliberately not routed through that body-based
fallback: the backend's `test_provider` route guards with `if model_name:`, so a
falsy `model` is interpreted as "no model" and runs a provider-level status
check, returning a different shape (no `model`/`output_tokens`). The path route
cannot match an empty segment either, so no backend endpoint can test an empty
id. `testModel()` therefore throws an `ArgumentError` for an empty id instead of
silently returning a provider check mislabelled as a model test.

### Settings, users & security (authenticated, AES-256-GCM)

| Method | Endpoint | Service method | Notes |
|---|---|---|---|
| GET | `/settings` | `SettingsService.getSettings()` / `SettingsService.getSettingsTyped()` | → `Map<String, String>` (secrets appear as `***redacted***`); the typed variant wraps it in `AppSettings`, whose getters parse the backend's string-valued keys (`api_host`, `api_port`, `access_token_expire_minutes`, …) and expose redaction flags. Every config key stays available through `AppSettings.values` |
| PUT | `/settings` | `SettingsService.updateSettings(values)` / `SettingsService.updateSettingsTyped(values)` | Strips `secret_key` and redacted echoes before the PUT (#153); the typed variant parses the returned config into `AppSettings`. `AppSettings.toUpdateBody()` builds a round-trip-safe body from a GET response |
| GET | `/settings/users` | `SettingsService.getUsers()` / `SettingsService.getUsersTyped()` | → `List<{username, created_at}>`; the typed variant parses each row to `UserRecord` |
| POST | `/settings/users` | `SettingsService.createUser(username, password)` / `SettingsService.createUserTyped(...)` | Password must be ≥8 chars with upper/lower/digit; ack `{username, created}` parsed to `UserCreateResult` by the typed variant |
| PUT | `/settings/users/me/password` | `SettingsService.changePassword(old, new)` / `SettingsService.changePasswordTyped(...)` | Backend 403 if `old_password` is wrong; ack `{updated}` parsed to `PasswordChangeResult` by the typed variant |
| GET | `/settings/security` | `SettingsService.getSecuritySettings()` / `SettingsService.getSecuritySettingsTyped()` | → TTL/encryption/keyring flags (raw map); the typed variant parses them into `SecuritySettings` |
| PUT | `/settings/security` | `SettingsService.updateSecuritySettings(values)` / `SettingsService.updateSecuritySettingsTyped(values)` | Keys: `access_token_expire_minutes` (0.5–10), `database_encryption_enabled`; ack `{updated}` parsed to `SecuritySettingsUpdateResult` by the typed variant. Use `SecuritySettings.toPartialUpdateBody()` to send only the intended key — the backend toggles DB encryption whenever `database_encryption_enabled` is present, even if unchanged |

The flat config endpoints also have typed variants: `getSettingsTyped()` parses
`GET /settings` into `AppSettings`, whose getters coerce the backend's
string-valued keys (`apiPort`, `accessTokenExpireMinutes`, …) with the backend's
own defaults and expose `isSecretKeyRedacted`/`isEncryptionKeyRedacted`/
`isFrontendPasswordRedacted` for the #153 sentinels. `updateSettingsTyped()`
parses the PUT response the same way. The full config map stays reachable via
`AppSettings.values`, and `AppSettings.toUpdateBody()` drops `secret_key` plus
redacted echoes so a GET → PUT round-trip cannot 400. These complete typed
coverage for every settings endpoint.

`GET /settings/security` also has a typed variant,
`SettingsService.getSecuritySettingsTyped()`, which parses the mixed-type
response into `SecuritySettings`. The backend sends `access_token_expire_minutes`
as a string (e.g. `"0.5"`), the three `*_available`/`*_enabled` flags as booleans
and the two `keyring_*` names as nullable strings; the model exposes each with
its correct Dart type. `SecuritySettings.toUpdateBody()` builds the string-valued
body expected by `PUT /settings/security`, where the encryption flag must be the
literal string `"true"`/`"false"` (a Dart bool would be sent as a JSON boolean
and rejected by the backend's `.lower()` check).

The backend treats the **presence** of `database_encryption_enabled` in the PUT
payload as an instruction to run `toggle_encryption` — it re-encrypts the
companion log DB and holds an `encryption_in_progress` lock, rejecting any
concurrent change with 409. Echoing an unchanged flag read from
`GET /settings/security` on a TTL-only write would therefore trigger an
unnecessary toggle (and can block a real one). `SecuritySettings.toPartialUpdateBody()`
builds a payload containing only the fields the caller supplies — both keys are
still emitted as strings — so a targeted update sends only the key it intends
to change. `toUpdateBody()` remains for intentional full round-trips.

Both user-data endpoints also have typed variants so every data response is
parsed into a model: `AuthService.getUserInfoTyped()` parses `GET /users/me`
into `UserInfo` (`username`), and `SettingsService.getUsersTyped()` parses each
`GET /settings/users` row into `UserRecord` (`username`, `created_at`). The raw
methods remain for callers that read individual keys.

`POST /settings/users` echoes the submitted `username` verbatim from the
request payload with no type validation (the router only checks truthiness and
then stores it in a TEXT column), so a truthy non-string JSON value is returned
unchanged in the immediate create acknowledgement — only a later GET sees it
stringified by SQLite. `UserCreateResult.fromJson()` therefore parses that field
through the shared `_coerceString()` helper rather than a strict `as String?`
cast, so such an echo cannot throw a `TypeError` and break create-user response
parsing. This matches the verbatim-echo handling for `ProviderRecord.name`,
`NoteRecord`/`NoteUpdateResult` strings and `AlarmCreateResult.time`.

The remaining raw settings write/refresh responses also have typed variants so
every settings endpoint has a parsed result: `createUserTyped()` →
`UserCreateResult` (`username`, `created`), `changePasswordTyped()` →
`PasswordChangeResult` (`updated`), `updateSecuritySettingsTyped()` →
`SecuritySettingsUpdateResult` (`updated`), and `refreshTokenTyped()` →
`TokenRefreshResult` (`accessToken`, `tokenType`, `expiresInMinutes`). Each
typed method delegates to its raw counterpart, so side effects such as token
installation on refresh are preserved. `updateSecuritySettings()` now returns
the raw `{"updated": true}` acknowledgement instead of discarding it, so the
typed variant can parse it.

### Statistics (authenticated, AES-256-GCM)

| Method | Endpoint | Service method | Notes |
|---|---|---|---|
| GET | `/stats/tokens` | `StatsService.getTokenUsage({periods, agentId})` | → `{periods}`; `periods` is a comma-joined list, default `1h,3h,12h,24h,7d,all` |
| GET | `/stats/tokens/by-agent` | `StatsService.getTokenUsageByAgent({periods})` | → `{agents}` |
| GET | `/stats/timing` | `StatsService.getTiming({periods, agentId})` | → `{periods, idle}` |
| GET | `/stats/timing/by-agent` | `StatsService.getTimingByAgent({periods})` | → `{agents}` |

The `*ByPeriod`/`*PerAgent` methods parse each payload into typed models,
so every stats endpoint has a correctly parsed service method:

| Method | Endpoint | Typed service method | Parsed result |
|---|---|---|---|
| GET | `/stats/tokens` | `StatsService.getTokenUsageByPeriod()` | `{period: PeriodTokenUsage}` |
| GET | `/stats/tokens/by-agent` | `StatsService.getTokenUsagePerAgent()` | `{agent_id: AgentTokenSummary}` |
| GET | `/stats/timing` | `StatsService.getTimingByPeriod()` | `TimingSnapshot` (`periods` + `idle`) |
| GET | `/stats/timing/by-agent` | `StatsService.getTimingPerAgent()` | `{agent_id: AgentTimingSummary}` |

`IdleBreakdown` parses the `idle` object (`idle_ms`, `waiting_ms`,
`total_gap_ms`) that accompanies `GET /stats/timing`. Both per-agent summaries
strip the backend's mixed-in `_name` key from the period map and expose it as
`name`. The original `getTokenUsage`/`getTiming`/… methods still return raw
maps for callers that need the unmodified envelopes (e.g. the dashboard).

`TimingBreakdown.remainingMs` (the "Idle" duration shown beside "Waiting") is
`total_ms - generating_ms - harness_ms - wait_requested_ms`, clamped at zero.
The backend's `total_ms` is whole-run wall time that already contains the
requested wait, so leaving `wait_requested_ms` out of the subtraction made the
Idle label double-count the separately reported Waiting duration; this now
matches `TimingBreakdown.idlePct`, which has always excluded it.

## Key Files

| File | Purpose |
|---|---|
| `lib/services/api_service/api_client.dart` | HTTP client with automatic JWT-derived AES-256-GCM |
| `lib/services/encryption_service.dart` | AES-256-GCM + SHA-256 key derivation |
| `lib/services/backend_service.dart` | Connection lifecycle, login, health monitoring, onboarding passkey/QR (`OnboardingService`, `OnboardingPasskeyBundle`) |
| `lib/services/api_service/auth_service.dart` | Login (`/token`, raw + typed `LoginResult`), `/users/me`, authenticated `/health/secured` |
| `lib/services/api_service/agent_service.dart` | Agents CRUD (`/agents`) |
| `lib/services/api_service/runtime_service.dart` | Batched agent runtime + context (`/agents/*/runtime`, `/context`) |
| `lib/services/api_service/provider_service.dart` | Providers CRUD + status/model tests (`/providers*`) |
| `lib/services/api_service/settings_service.dart` | Settings, users, security, token refresh (`/settings*`) |
| `lib/services/api_service/stats_service.dart` | Token/timing statistics (`/stats/*`), raw + typed (`PeriodTokenUsage`, `TimingSnapshot`, per-agent summaries) |
| `lib/services/api_service/note_service.dart` | Agent notes CRUD (agent-scoped) |
| `lib/services/api_service/alarm_service.dart` | Agent alarms CRUD (owner-scoped cancel, #145) |
| `lib/services/api_service/diary_service.dart` | Agent diary list + append |
| `lib/services/api_service/time_service.dart` | Simulated-clock config (`/time/config`) |
| `lib/services/api_service/app_service.dart` | App registry, agent apps, open tabs (`/tabs`, `/agents/{id}/tabs`) |
| `lib/onboarding_screens/connect_screen.dart` | Connection UI with auto-detect, QR, manual entry |
| `lib/main.dart` | App entry, wire up services |
| `lib/settings/settings_screen.dart` | Connection, providers, security management |

## Dependencies

```yaml
dependencies:
  http: ^1.2.0
  pointycastle: ^3.9.1     # AES-256-GCM + SHA-256
  shared_preferences: ^2.2.0
  mobile_scanner: ^6.0.2   # QR camera scanning
  file_picker: ^11.0.2     # QR image loading
  zxing2: ^0.2.4           # QR decode from image
```

## Security Notes

- **JWT is never persisted** — in-memory only. `BackendConnectionService` writes
  only the username/password to `FlutterSecureStorage`, never the JWT (which is
  the source of the AES-256-GCM key). On app restart, the user re-logins with the
  stored credentials, yielding a fresh JWT and a freshly derived key.
- **Token TTL**: 30s to 10min (configurable via backend settings).
- **Single-session**: each login bumps the token version. Only the latest session is valid — previous ones get 401 on next request.
- **Backend URL** is stored in SharedPreferences (plain text — low risk, just a LAN address).
- **Passkey** is base64-encoded (not encrypted) but provides minimal exposure: host + default credentials.
- **Encryption key** changes every time the JWT changes (login or token refresh).
- No TLS required for the encrypted payload tier — AES-256-GCM provides confidentiality and integrity at the application layer.
