# UX / app bug review (frontend test dept)

Findings observed while writing hermetic tests under `test/`. These are app
behaviours the test dept cannot fix (lib/** is read-only for this dept).
Tests lock the current, observable behaviour and reference entries here.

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
