# UX review proposals (outside visual-fixer ownership)

> Log note (2026-11-30 14:00): the untracked working copy of this file was
> present at the start of the `cognithor-fe-visual-fix` run and disappeared
> mid-run (a concurrent job in the shared working tree). Earlier entries are
> retained in the department branches' history (`git log --all -- UX-REVIEW.md`).
> The summary of the state read at the start of this run is kept below.

## 2026-11-30 — an unreachable saved backend is a notice on first paint, not an error

Fixed the visible half of `findings-visual` fix-list #9 and the connect-card note
in the earlier entries. With a saved URL whose backend is not running yet, the
first authenticated-but-nothing-attempted paint showed the same **red**
`Could not reach http://…` banner (warning triangle, `#FFDAD6` fill) as an
explicit **Test Connection**. Nothing the user did had failed, and the banner
sat above the manual fields and every recovery action, so a backend that was
merely not started looked like something the user had broken. The automatic
probe already routes rejected *credentials* to the neutral notice
(`_notice`); unreachability fell through to `_error`.

Reproduced against a real `tool/visual_backend.py` behind a localhost CORS shim
on **:4471** (throwaway DB `/tmp/opencode/vfix-pk/db`, `READY host=127.0.0.1
port=4471`, seeded `visual-probe / AjFsJh`, note + diary), served from an
immutable copy of `build/web` on **:8911**, with the saved URL forced to the
dead `http://127.0.0.1:4469` via `localStorage['flutter.backend_url']` so both
the pre-fix and post-fix builds take the same `_reconnect` path. Every cited
frame was **seen in the image channel first and saved second** to
`tool/visual-baselines/vfix-pk-*.png`.

- **Before (1440×900)** (`vfix-pk-before-stale-1440.png`): banner box x 557–882,
  y 349–409, fill `rgb(255,218,214)` with a red warning triangle (sampled
  `rgb(222,126,124)`) and red copy; **Manual Entry** heading at y 437; the
  passkey field is not involved.
- **Fix (one file, +13/−9):** when `automatic` is true, both the
  auth-rejection copy and `_friendlyConnectError` go to `_notice`; explicit
  attempts keep `_error`. Same sentence and address, neutral palette and an
  `info_outline` glyph.
- **After (1440)** (`vfix-pk-after-stale-1440.png`): identical box (x 557–882,
  y 349–409), now fill `rgb(233,222,248)` (`secondaryContainer`) with a violet
  info glyph and `rgb(94,85,107)` copy. A pixel diff of the two frames is
  confined to `(555,348)–(885,411)` — **no other pixel moved**, so the card,
  fields and action stack are unchanged.
- **390×844@2** (`vfix-pk-before-stale-390.png` → `vfix-pk-after-stale-390.png`):
  the same swap at CSS x 56–333.5, y 311–391.5; the three-line wrap is
  unchanged and the diff bbox is `y 622–783` device (banner only).
- **Scope kept:** tapping **Test Connection** with the same dead address still
  paints the red banner (`vfix-pk-after-explicit-test-390.png`), because that
  is the user's own explicit attempt.
- **No regression:** with the saved URL restored to `:4471`, a reload
  auto-reconnected with the stored credentials straight into the dashboard at
  1440 and 390 (seen), no banner, console free of Flutter exceptions (only the
  browser's own `ERR_CONNECTION_REFUSED` fetch log for the dead port, which the
  app cannot suppress).
- `flutter analyze lib` clean, **8/8** widget tests pass, `flutter build web
  --release` rebuilt and re-checked authenticated. Commit `8b5ee49` — one file,
  `lib/onboarding_screens/connect_screen.dart`, lib only.

**Checked, no change:** `findings-visual-ux` #10 (the Paste-passkey floating
label). Focusing the field on the same build shows the outline gap on both
sides of the label: left segment ends ~8 px before the "P" and the right
segment resumes ~4 px after "here" (4× nearest-neighbour zoom of
`notch-before.png`), the same 4 px clearance `IP / Host` has; the stroke sits
on the label's centre line as Material intends. No strike-through was
reproducible, so no blind edit.

**Still open and outside this ownership:** `findings-visual` #1/#2 (live lane,
communication composer) are structural; #3 (editable app settings) and #4
(429 vs bad credentials) are `lib/settings/**` / `lib/services/**`; #5
(history rationale) needs a backend field; #6 (emoji tofu preload), #7
(install-control labels) and #10 (passkey length label) are Settings surfaces;
`findings-visual-ux` #1–#9 are Settings-only. `findings-visual` #8 (dashboard
desktop empty canvas) is in scope but is a design addition, not a defect: the
current frame is the reviewed top-anchored stack plus the floor-pinned
connection bar, so it was left for a product decision.

## 2026-11-30 — the 360 px status menu names the state it changes

Fixed `findings-visual-ux.md` §5 (VUX54). Below a 376 px viewport the card
footer's status trigger collapsed to a play glyph plus a caret: nothing on that
control said it changed the agent's status. The header pill still showed
`Active`, but the control VUX54 measured (`vux54-crop-status-btn-360.png`) did
not. Reproduced against a real `tool/visual_backend.py` behind a localhost CORS
shim on **:4464** (throwaway DB `/tmp/opencode/vfix-live/db`, `READY
host=127.0.0.1 port=4464`, seeded `visual-probe / 4IPfXH`, note + diary),
served from `build/web` on **:8901**; authenticated at 360×800 DPR 2,
390×844 DPR 2 and 1440×900 DPR 1. Every cited frame was **seen in the image
channel first and saved second** under `tool/visual-baselines/vfixlive-*`.

- **Before (360)** (`vfixlive-before-dashboard-360.png`): footer ink runs at
  CSS y≈287 were `→ 43–54`, `Open 67–97.5`, `world 103–136`, eye `162.5–178`,
  `Context 188.5–235.5`, then only the caret `280–286.5`. Between `Context`
  and the caret there was nothing naming the menu.
- **Fix (one file, +18/−7):** the compact branch keeps the status **label** and
  drops the leading status glyph instead (`Active ▾`); at ≥376 px the icon +
  label + caret are unchanged. The label uses the existing
  `_statusTextColor` pair, so it stays ≥6:1.
- **After (360)** (`vfixlive-after-dashboard-360.png`): one row —
  `→ Open world  ◉ Context  Active ▾`, with `Active` ink at 256.5–294.5 and the
  caret at 300.5–307 CSS, 19 px inside the card's 328 px content edge;
  `documentElement.scrollWidth === innerWidth` (360/360). Selecting **Paused**
  from the menu paints `Paused` in the same slot on one line (seen live), so the
  wider label does not wrap; the menu still offers Active ✓ / Paused / Idle.
- **390 / 1440** (`vfixlive-after-dashboard-390.png`,
  `vfixlive-after-dashboard-1440.png`): unchanged glyph + label + caret —
  `▶ Active ▾` — because the compact branch is <376 only.
- `flutter analyze lib` clean, **8/8** widget tests pass, `flutter build web
  --release` rebuilt; console after the fix has no Flutter exception/overflow
  (only the pre-shim CORS/401 churn from before the backend restart).

**Still open and outside this ownership:** all other VUX54 items and
`findings-visual` fixes are `lib/settings/**`, `lib/services/**` or structural:
VUX54 §1 Connection pills split `Reconne|ct` at 390, §2 refresh FAB covers the
last row's chevron, §3 icon-only 56 px Settings rail with a dead expand arrow,
§4 OFF vs disabled switches (`Agent Edit PA` has no locked reason), §6 model
names break mid-token at 390, §7 emoji app icons vs the purple line language,
§8 unlabeled Agent Mail install glyph/checkbox — all `lib/settings/**`.
`findings-visual` #1/#2 (live inference lane, communication composer) are
structural product gaps; #3 (retry backoff → 429) and #4 (stale credentials
auto-submitted on Test Connection) are `lib/services/**` / connect-flow policy.

## 2026-11-30 — scrolled world text dissolves under the header instead of being sheared

Fixed the one open in-scope item from `findings-visual-ux.md` §9 (its Notes half
is `lib/settings/**`). Reproduced against a real `tool/visual_backend.py`
(throwaway DB `/tmp/opencode/vfix67b/db`, `READY host=127.0.0.1 port=4467`,
seeded `visual-probe / 5CcK94`, note + diary) behind the localhost CORS shim,
served from `build/web` on **:8901**; authenticated on **:4467** at 390×844
DPR 2 and 1440×900 DPR 1. **`:4464` was held by a concurrent visual fixture**
(`/tmp/opencode/vux54`, seeded `visual-probe / rFvAkP`) for most of this run,
so the throwaway backend used `:4467`; nothing of that other fixture was
touched. Every cited frame was **seen in the image channel first and saved
second** under `tool/visual-baselines/vfix67-*`.

- **Before (390)** (`vfix67-before-world-390-audit.png`, from the VUX53
  baseline): with the page scrolled, the fixed `HeaderScrim` (a solid 40 px
  `ColoredBox`) cut the first line through the middle of its glyphs — in my own
  repro `provider does not expose it.` showed only its lower half at full
  opacity, and a `Check again`/`Refresh now` button was reduced to a bottom
  fringe with its label half-visible. The eye reads a rendering fault, not
  "content continues above".
- **Fix (one file, +29/−7):** `HeaderScrim` now paints a solid head for the
  first 60 % of its height and a linear fade to **alpha 0 at the bottom edge**
  (`LinearGradient` surface→surface→transparent). The reserved top padding is
  unchanged (`defaultHeight` 40), so layout at rest is pixel-identical and the
  strip still sits entirely in the scrollable's top padding.
- **After (390, scrolled)**
  (`vfix67-after-world-390-fade.png`): `Seeded for visual checks.` and the
  `Nov 30, 2026 · 20:01` stamp below it are fully readable; the line crossing
  the boundary (`Seeded for visual checks.`) dims into the header from its top
  edge instead of being sliced at full strength. At rest
  (`vfix67-after-world-390-rest.png`) the Overview card still begins 40 px
  below the divider — no band, no shift.
- **After (1440, scrolled)** (`vfix67-after-world-1440-scroll.png`): Memory,
  Time and the Not-exposed rows are intact; where the previous card's text
  meets the header it leaves only a faint, faded remnant rather than the
  half-heading VUX53 caught.
- `flutter analyze lib` clean, **8/8** widget tests pass, `flutter build web
  --release` rebuilt from the committed tree. Console after the fix: no Flutter
  exception, no `RenderFlex`/overflow, `documentElement.scrollWidth ===
  innerWidth` (1440/1440). The only console entries are expected `401/429` from
  the token/lockout churn while re-authenticating.
- Commit **`0a13fb7`** — one file, `lib/dashboard/page_app_bar.dart`, lib only.

**Still open and outside this ownership** (all `lib/settings/**` or
backend/`lib/services/**`): `findings-visual-ux` §1 Connection buttons split
mid-word at 390, §2 FAB over the last app row, §3 icon-only 56 px settings rail
with a dead expand arrow, §4 Models hyphen breaks and drifting radio, §5 mixed
app-icon treatments, §6 30–37 px agent chips, §7 Pause-Agent reads ON, §8
sub-44 px controls. `findings-visual` §4 (rebuild staleness hint) is partially
covered already: the world shows `Last rebuilt …` plus a stale warning when the
snapshot predates the open tabs, and cannot infer "older than current state"
without a backend timestamp. `findings-visual` §5 (emoji-font icons) and #6
(live lane, composer, tool-call detail) need `lib/settings/**`, `lib/services/**`
or backend endpoints. `findings-visual` #3 (dead desktop canvas) was closed by
`2796825`.

## 2026-11-30 — the dashboard now ends on a connection status bar

Fixed in the dashboard batch from `findings-visual` #1 (the only in-scope item
left open; #2–#4 were closed in `c0b0a1c`, and every entry in
`findings-visual-ux.md` §1–§7 is `lib/settings/**`). Reproduced against a real
`tool/visual_backend.py` on **:4464** (throwaway DB `/tmp/opencode/vfix66/db2`,
`READY host=127.0.0.1 port=4464`, seeded `visual-probe / YRUjk3`, note + diary)
behind a localhost CORS shim, served from `/tmp/opencode/vfix66/webD` on
**:8921**; authenticated with `admin` + the throwaway DB password at
1440×900 DPR 1, 390×844 DPR 2 and 320×800 DPR 2. Every cited frame was **seen in
the image channel first and saved second** to
`tool/visual-baselines/vfix66-*.png`.

- **#1 (cosmetic, 1440)** A one-agent fleet ended at y≈395 of 900 and the rest of
  the page was bare gradient with nothing marking the end of the page
  (`vfix66-before-dashboard-1440.png`). The card, warning strip and fleet summary
  were all complete; only the page framing was missing.
- **Rejected alternative, seen and dismissed:** centring the whole stack
  (`MainAxisAlignment.center`) put a ~270 px empty band directly under the app
  bar and made the header look detached; I looked at that render before
  reverting it, so the earlier "centred reads unfinished" note still holds.
- **Fix (one file, +133/−51):** the populated body is now
  `Column[Expanded(list), _PageFooter]`. The footer is page chrome, not content:
  a hairline top border, a green dot and `Connected · Cognithor API v0.1.0` plus
  the connected URL — all values the dashboard already holds
  (`backendService.backendInfo` / `currentUrl`). It sits on the floor at every
  height, never over the list (the list scrolls inside `Expanded`), and states
  no live claim.
- **After (1440)** (`vfix66-after-dashboard-1440.png`): identical cards; the page
  now closes at y 860–900 with the status line, so the gradient reads as page
  margin instead of an unfinished load.
- **After (390)** (`vfix66-after-dashboard-390.png`): one line
  `Connected · Cognithor API v0.1.0  http://127.0.0.1:4464` centred above the
  floor; no card is covered.
- **After (320)** seen, not saved: the status line wraps to two centred lines
  and `documentElement.scrollWidth === innerWidth` (320/320).
- **Long fleet** (`vfix66-after-dashboard-many-1440.png`, 6 agents): the list
  scrolls inside the expanded area; at the bottom the fleet summary clears the
  bar by 12 CSS px. Fixture rows were deleted from the throwaway DB afterwards.

`flutter analyze lib` clean, **8/8** widget tests pass, web rebuilt from the
final tree. Commit `2796825` — one file, `lib/dashboard/dashboard_screen.dart`,
lib only. The uncommitted `lib/settings/**` and `analysis_options.yaml` changes
belong to a sibling batch and were left untouched, as were `origin/main` and
`/home/tomi/Cognithor`.

**Still open and outside this ownership:** `findings-visual-ux` §1 (Connection
buttons split mid-word at 390) and §2–§8 (`lib/settings/**`: FAB over the last
row's chevron, icon-only settings rail, Models hyphen breaks and drifting radio,
mixed app icons, 30 px agent chips, Pause-Agent reads ON, sub-44 px controls).
`findings-visual` #4 (live inference/tool lane, communication composer,
tool-call detail) needs `lib/services/**` and backend endpoints. Seen but not in
this batch: at 320 the agent-card status trigger drops alone onto a second row
(the 360 fix stops at 376) — a separate card-footer batch.

## Prior state as read at 13:48

- **Fixed:** VUX45 §9 — every stats period chip is at least 44 px wide at wide
  widths (commit `ffb93db`); world alarm count pluralised and a visible
  "Checked HH:MM:SS" line on the rebuilt-context card (`edcbebd`); 8 px inert
  gutter between adjacent dashboard actions (`4f1e503`).
- **Checked, no change:** VUX45 §7 (world-card body left of its heading) — the
  body sits on the card's own 16 px padding; the heading is further in because a
  section icon precedes it. VUX45 §8 (long Overview value) — it wraps.
- **Out of this ownership:** `findings-visual` #1–#4 and VUX46 §1–§6 are
  `lib/settings/**`, `lib/services/**` or a probe-policy decision.

## 2026-11-30 — in-scope list still exhausted after re-checking at 1440/390; no code change

Read both findings files first. The readable-fix half of `findings-visual.md`
(#2 alarm ellipsis, #3 history order, #4 stale context) is already fixed in
`c0b0a1c` and still renders honestly; every item in `findings-visual-ux.md`
§1–§7 is `lib/settings/**`, which this agent must not touch. The only
dashboard-owned item left is `findings-visual` #1 (the ~550 px of bare gradient
under a one-agent fleet at 1440), and it is still a page-density question, not a
pixel defect: the two honest alternatives were both rejected earlier in this
file — centring the sparse stack puts the real dead band above the first card
(the VC63 run measured ~285 px at 1591×908, and the code comment at
`dashboard_screen.dart:641` records that), and floor-pinning the summary made two
islands (VUX12-13). Nothing was changed and nothing was committed.

Re-verified authenticated against a real `tool/visual_backend.py` on **:4481**
(throwaway DB `/tmp/opencode/vfix65/db`, seeded `visual-probe / z5qgHi`, note +
diary, one alarm with a long message, two past actions, one open `agent_chat`
tab, `last_context` filled) behind a localhost CORS shim for **:8915**. Logged in
through the passkey; every cited frame was **seen in the image channel first and
saved second** to `tool/visual-baselines/vfix65/*.png`.

- **Dashboard 1440** (`05-dashboard-1440.png`): one card (status `Active`,
  `Notes 1 · Diary 1 · Alarms 1 · Apps 1/1 · Context 4096`, footer
  `Open world / Context / ▶ Active ▾` on one row) and the fleet summary ending
  at y=353; below it the gradient is empty to y=900. Same frame the audit filed
  as #1 at 15:40 — unchanged, for the reason above.
- **Dashboard 390** (`04-dashboard-390.png`): header brand + `Stats / Settings /
  Disconnect` on one row ending 14.5 CSS px inside the edge; stats chips wrap to
  two lines (`Notes 1  Diary 1  Alarms 1` / `Apps 1/1  Context 4096`); the card
  footer stays on one row; `scrollWidth === innerWidth` (390/390).
- **Agent World 1440** (`01-world-top-1440.png`, `06-world-time-history-1440.png`):
  Overview, Current run (honest no-stream paragraph), one open tab, rebuilt
  context with its 4-line block, Memory, `Time and schedule — 1 alarm` whose
  message reads in full on one line with `Nov 30, 2026 · 18:30 · agent time`,
  the Not-exposed panes, Capabilities and History in oldest-first order
  (15:12 then 15:16). `scrollWidth === innerWidth` (1440/1440).
- **Agent World 390** (`02-world-390-mid.png`, `03-world-390-bottom.png`): the
  alarm message wraps to three full lines (no ellipsis), its timestamp stays on
  one line, the Not-exposed copy and the History rows fit inside the 16 px
  gutters, and no horizontal scrollbar appears (390/390).
- Found and dismissed one apparent copy bug before touching code: an alarm read
  `18:30 · agent_time time`. That came from this run's own fixture using
  `time_type='agent_time'`; the Settings alarm form only writes `agent`/`real`,
  and after correcting the throwaway row the UI correctly reads `agent time`.
  No product defect, no diff.

`flutter analyze lib` clean, 8/8 widget tests pass. `build/web` was not
regenerated in-tree (the batch built to `/tmp/opencode/vfix65/web`); the
uncommitted `lib/settings/**` and `analysis_options.yaml` changes belong to a
sibling batch and were left untouched, as were `origin/main` and
`/home/tomi/Cognithor`.

**Still open and outside this ownership:** `findings-visual-ux` §1 (Connection
buttons split mid-word at 390) and §2–§7 (FAB over the last row's chevron, Models
hyphen breaks, a false "No notes" empty state, mixed app icons, 30 px agent
chips, Pause-Agent reads ON) — all `lib/settings/**`. `findings-visual` #5 (live
inference/tool lane, communication composer, tool-call detail) needs
`lib/services/**` and backend endpoints.

## 2026-11-30 — the world alarm reads in full; history says which end it starts from

Fixed in the dashboard batch from `findings-visual` #2–#4. Reproduced against a
real `tool/visual_backend.py` on **:4477** (throwaway DB
`/tmp/opencode/vfix64/db`, seeded `visual-probe / SqM084`, note + diary + one
alarm + one open tab) behind the localhost CORS shim, served from
`/tmp/opencode/vfix64/web` on **:8903**; authenticated at 390×844 DPR 2 and
1440×900 DPR 1. Every after frame was **seen in the image channel first and
saved second** to `tool/visual-baselines/vfix64-*.png`.

- **#2 (MEDIUM)** At 390 the alarm message was a single line
  `Visual check alarm — verify this long message re…` with the clock icon and
  the timestamp below; the rest of the reminder had no detail view. The row is
  now a top-aligned icon + wrapping column, so the message reads in full (three
  lines at 390: `…renders in full instead of being cut with an ellipsis at
  narrow widths.`) and the glyph stays beside line 1. At 1440 it stays one line.
  An earlier two-line cap still ended in an ellipsis, so the alarm text is not
  capped: it is the agent's own reminder and must be readable when it fires.
- **#3 (LOW)** The empty History hint promised "newest first" while rows render
  oldest→newest. Copy now reads "rendered here oldest first", checked with
  zero rows (`vfix64-after-history-empty-390.png`) and with two rows at
  14:00/14:05 (`vfix64-after-history-390.png`).
- **#4 (LOW)** A rebuilt context saying `Tabs: none open.` under `Open tabs 1`
  now carries an info line: *Stale — this snapshot was rebuilt before the
  current open tabs. The agent rebuilds context on its next turn.*
  (`vfix64-after-context-390.png`).

`flutter analyze lib` clean, 8/8 widget tests pass, web rebuilt, then the world
was re-checked authenticated; `documentElement.scrollWidth === innerWidth` at
1440. Commit `c0b0a1c` — one file, `lib/dashboard/agent_world_screen.dart`,
lib only.

**Checked, no change (design decisions, not regressions):** `findings-visual-ux`
§5 (at 390 the world header stacks its title under the controls at 95 CSS) is
the deliberate `PageAppBar` stacked layout that keeps the title on the content's
16 px edge (VUX19-10, VUX25-15); §6 (Current-run body left of its heading) is
the same card/icon rhythm already recorded as no-change for VUX45 §7 / VUX46 §9.
`findings-visual` #1 (desktop dashboard dead canvas) remains open as a
dashboard-empty-state design question, not a pixel defect.

---

## 2026-11-30 — agent-card footer: the status action no longer drops alone at 360

Fixed in the dashboard batch from VUX46 §7. Reproduced on a real
`tool/visual_backend.py` on **:4479** (throwaway DB,
`READY host=127.0.0.1 port=4479 data=/tmp/opencode/vfix62/db`, seeded
`visual-probe / KATl3y`, note + diary) behind a localhost CORS shim for
`:8902`; the pre-fix `build/web` and the fixed tree built with
`flutter build web --release --output=/tmp/opencode/vfix62/web` were served from
the same origin **:8902**, so the session and data were identical. Authenticated
at 360×800 DPR 2 through *Paste Passkey → Apply Passkey*, then re-checked at
390×844 DPR 2 and 1440×900 DPR 1. Every frame was **seen in the image channel
first and saved second** to `tool/visual-baselines/vfix62-*.png`.

- **VUX46 §7 (LOW)** On the 360 px card the footer `Wrap` held `Open world`
  (x 36–141.5 CSS) and `Context` (x 156.5–243.5) on the first row, while the
  status chip — the third action — wrapped alone onto a second row at y 340
  with its glyph at x 31.5: a **47 CSS px** vertical gap, left edge 4.5 px left
  of the first action, so it read as a separate section
  (`vfix62-before-dashboard-360.png`, `vfix62-before-footer-360.png`).
  The three controls need ~293 px of the card's 294 px content column, i.e.
  they miss by 1–3 px, which is why only the status chip fell.
- **Fix (one file, 19 insertions / 9 deletions):** below a 376 px viewport the
  status trigger paints only its status glyph + dropdown arrow; the 6 px gap and
  the `Text` label are omitted. The trigger keeps its `Tooltip`/semantics name
  `Change status (Active)` and the full three-item menu, and the status **name
  is still painted by the pill in the card header** (top right), so nothing is
  lost.
- **After (360)** (`vfix62-after-dashboard-360.png`,
  `vfix62-after-footer-360.png`): one row — `Open world` 36–141.5, `Context`
  156.5–243.5, status glyph 256.5–291.5 — ends 35.5 px inside the card's 327 px
  content edge, every control 44 px tall, no orphan row.
  The menu still opens with **Active ✓ / Paused / Idle**
  (`vfix62-after-status-menu-360.png`) and the semantics button is still
  exposed as `Change status (Active)`.
- **390** (`vfix62-after-dashboard-390.png`): unchanged behaviour — the label is
  kept, `Open world  Context  ▶ Active ▾` on one row ending at x 330 CSS.
- **1440** (`vfix62-after-dashboard-1440.png`): unchanged — `Open world`
  x 47–137, `Context` 161–229, `Active ▾` 262–335 on one row.
- `flutter analyze lib` clean, **8/8** widget tests pass, then the web bundle
  was rebuilt and re-checked authenticated. Commit `217802d` — one file,
  `lib/dashboard/agent_card.dart`, lib only.

**Seen but not in this batch:** at 360 the header's `Disconnect` ends ~5 px from
the viewport edge (VUX46 §8 measured 14–15 px at 390/360 in its own run); that is
a separate header-geometry batch. VUX46 §9 (card paragraph vs heading) stays a
deliberate no-change for the reason recorded above. VUX46 §10 (a remembered dead
port paints a red banner before any user action) is `lib/onboarding_screens/**`
but needs a probe-policy decision, not a visual patch.

**Still open and outside this ownership:** `findings-visual` #1 (Apply Passkey
loses to stale saved credentials — the login path writes through
`lib/services/**`), #2/#3 (Settings ▸ Alarms raw ISO time and sub-44 px alarm
delete), #4 (session recovery copy), and VUX46 §1–§6 (`lib/settings/**`).

---

## 2026-11-30 — every stats period chip is 44×44 at wide widths

Fixed in the dashboard batch from VUX45 §9. Reproduced on a real
`tool/visual_backend.py` on **:4464** (throwaway DB, `READY host=127.0.0.1
port=4464 data=/tmp/opencode/vfix47/db`, seeded `visual-probe / xFhebV`) behind a
localhost CORS shim for `:8912`; the working-tree build served on **:8912**,
then the fixed tree built with
`flutter build web --release --output=/tmp/opencode/vfix47/web-after` and served
from the same origin so the session and data were identical. Authenticated at
1440×900 through the passkey, then resized to 390×844 DPR 2 and back. Every
frame was **seen in the image channel first and saved second** to
`tool/visual-baselines/vfix47-*.png`.

- **VUX45 §9 (LOW)** On the wide `Wrap` the short labels shrank to **1H 40.6**,
  **3H 40.6** and **7D 39.8** CSS px wide while all six chips were 44 px tall, so
  three corners were a smaller target than the rest of the row
  (`vfix47-before-stats-chips-1440.png`). Each pill now sits in a
  `ConstrainedBox(minWidth: 44)` inside the existing 44 px `SizedBox`; the label
  stays centred and the 8 px gaps are untouched. **After**
  (`vfix47-after-stats-chips-1440.png`): 1H **44**, 3H **44**, 12H 47.9, 24H
  60.9, 7D **44**, ALL 46.5, every chip 44 tall, still one row on x 260–587.
  The 390 frame is unchanged — the six `Expanded` columns still measure
  **56.3×44** on x 16–373.5 (`vfix47-after-stats-chips-390.png`), with
  `scrollWidth === innerWidth` (390/390). After the final reload the session was
  still authenticated, `flutter analyze lib` was clean and 8/8 widget tests
  passed. Commit `ffb93db` — one file, `lib/dashboard/stats_screen.dart`, lib
  only.

**Checked, no change:** VUX45 §7 (world-card body 4 px left of the heading). At
1440 the body sits on the card's 16 px padding, which is the layout's own left
edge; the heading is 28 px further in only because the section icon precedes it.
The 3 px difference the audit measured against the icon is glyph bearing, not an
indent, so shifting body copy would move every line off the card edge. VUX45 §8
(the longest Overview value ending ~1.5 px from the card edge) is a wrapped
`Text` in an `Expanded` column: it wraps rather than clips, so a longer backend
string adds a line instead of running past the edge.

**Still open and outside this ownership:** `findings-visual` #1–#3 (alarm time,
dialog/config tap targets, clearing the token on Disconnect) are
`lib/settings/**` or `lib/services/**`; VUX45 §1–§6 and §7/§8's other readings are
`lib/settings/**`.

## 2026-11-30 — dashboard/world in-scope list is exhausted; remaining items are Settings-only

Re-checked the in-scope half of both 2026-11-30 findings files on a real
`tool/visual_backend.py` on **:4475** (throwaway DB, seeded `visual-probe` /
`9IxdZD`) behind a CORS shim, built web served on **:8912**, authenticated at
390×844 DPR 2. Nothing in `lib/main.dart`, `lib/dashboard/**` or
`lib/onboarding_screens/**` needs a change, so this run made no code change and
no commit.

- **VUX44 §6 (dashboard gutters) — still fixed.** Semantics rects at 390:
  `Stats` 49×44 ending x 209, `Settings` 68×44 starting x 217 (**8 px**), then
  `Disconnect` at x 297 (12 px); `Open world` ends 146 → `Context` starts 154 and
  `Open Settings` ends 174 → `Refresh list` starts 182 (both 8 px). All 44 px
  tall (`vfix46-verify-dashboard-390.png`).
- **`findings-visual` #3 (a11y/feedback) — still fixed.** Pressing **Check
  again** on the empty Rebuilt-context card moved the stamp
  **Checked 11:41:45 → 11:41:53** with no reload
  (`vfix46-verify-world-checked-before-390.png` vs
  `vfix46-verify-world-checked-after-390.png`).
- **Still open, all outside this agent's ownership:** `findings-visual` #1
  (humanise alarm time in Settings ▸ Alarms) and #2 (Create-Alarm dialog
  actions and alarm-row delete below 44 px) are `lib/settings/tabs/alarms_tab.dart`;
  VUX44 §1 (phone rail chevron persists the desktop preference), §2
  (Reconnect/Disconnect wrap and 32 px height), §3 (refresh FAB overlaps rows),
  §4 (Details/Install 17–32 px far from their metadata), §5 (rail rows 56×42,
  icon-only at 390) and §7 (17 px text links, 40×40 kebab) are
  `lib/settings/**`. `findings-visual` #6 (pre-login `/health` console noise
  every 5 s) is `lib/onboarding_screens/**` but needs a probe-policy decision,
  not a visual patch.

## 2026-11-30 — world plural copy and a visible "Checked" line

Fixed in the dashboard/world batch from `findings-visual.md` #1 and #4. Reproduced
on a real `tool/visual_backend.py` on **:4469** (throwaway DB, seeded
`visual-probe / 5RpTWk`) behind a localhost CORS shim for `:8912`, with one alarm
created through `POST /agents/5RpTWk/alarms`; built with
`flutter build web --release --output=…` and served on **:8912**. Authenticated
through the passkey at 1440×900; every cited frame was **seen first and saved
second** to `tool/visual-baselines/vfix45-*.png`. The sibling :4464/:8901 run was
left untouched.

- **findings-visual #1 (copy) — “1 alarms”.** Before: the Time and schedule header
  read **“1 alarms”** (`vfix45-before-world-1440.png`). Now it reads **“1 alarm”**
  for one alarm and keeps `N alarms` for any other count
  (`vfix45-after-world-time-1440.png`).
- **findings-visual #4 (feedback) — “Check again” looked inert.** Before: pressing
  it left the empty Rebuilt context card byte-identical. Now the empty state keeps
  a **“Checked HH:mm:ss”** line stamped by every completed request, so a press is
  visible even when the backend has no context to return and even inside the same
  minute: the line moved `10:49:27 → 10:49:37` after one press
  (`vfix45-after-context-checked-1440.png`). The header still shows its spinner
  while the request is in flight.
- **findings-visual-ux #3 (disputed) — the grey card after Escape is hover, not a
  stuck modal.** Opening Context and pressing Escape does leave the card tinted
  while the pointer stays on the Context control
  (`vfix45-before-context-stuck-dim-1440.png`), but moving the pointer off the card
  clears it immediately with no refresh or extra tap
  (`vfix45-after-hover-clears-1440.png`); pixel sampling shows an ordinary ~4 %
  hover overlay, not a barrier. No code change was made for it.

Still open elsewhere (not this batch): Settings-side tap targets and the
phone/desktop rail preference (`lib/settings/**`), Configure/Alarm delete targets
(`lib/settings/**`), humanised alarm time (`lib/settings/tabs/alarms_tab.dart`),
auto-detect console noise (`lib/onboarding_screens/**`, needs a probe-policy
decision), and the vision gaps (live lane, mailbox/composer, tool detail).


## 2026-11-30 — dashboard controls are 44 px and the context sheet keeps one reading size

Fixed in this batch (dashboard ownership) from `findings-visual-ux.md` §7 (dashboard
half) and §11, plus `findings-visual.md` #6 (world half). Reproduced on a real
`tool/visual_backend.py` on **:4474** (throwaway DB, `READY host=127.0.0.1 port=4474
data=/tmp/opencode/vfix44/db`, seeded `visual-probe / 4GGbMT`) behind a localhost CORS
shim, built with `flutter build web --release --output=…` and served on **:8914**. The
sibling `:4464`/`:8901` harness was left running and untouched. Authenticated through the
passkey at 1440×1000 and 390×844 DPR 2; every frame below was **seen in the image channel
first and saved second** to `tool/visual-baselines/vfix44-*.png`.

- **VUX41 §7 (MEDIUM, dashboard half) — sub-44 px controls.** Measured from rendered
  semantics before the fix: header `Stats` **87×36**, `Settings` **106×36**,
  `Disconnect` **125×36**; card footer `Open world` **114×36**, `Context` **91×36**;
  fleet footer `Open Settings` **142×32**, `Refresh list` **125×32**. The card footer
  already asked for `minimumSize: Size(0, 44)`, but `adaptivePlatformDensity` resolves to
  *compact* on web and takes 8 px off the painted height, so the request never reached the
  screen. The header actions now pin `VisualDensity.standard` (the pattern the world's
  in-card pills already use) and the fleet-footer pills gained both the 44 px minimum and
  the pinned density. **After**: all eight controls measure **44 px tall** — e.g. header
  `Stats` 87×44 at y 6, `Open Settings` 142×44 at 390 — while their label widths, the
  header's 56 px bar and the card/footer layouts are unchanged (`vfix44-before-*` vs
  `vfix44-after-dashboard-{1440,390}-labels.png`).
- **findings-visual #6 (a11y) — the model chip was a checkbox.** In the Agent World's
  Overview the `visual::mock` chip appeared in the semantics tree as
  `checkbox "visual::mock" [unchecked]` even though it has no callback. The chip is now
  wrapped in `Semantics(label: 'Model …', container: true)` + `ExcludeSemantics`, so the
  ARIA tree reads `generic: Model visual::mock` and the painted pill is unchanged
  (`vfix44-after-world-top-1440.png`).
- **VUX41 §11 (LOW) — the context dialog got smaller type the larger the screen.** At
  1440 the sheet was **720 px** wide and its empty-state sentence drew **two lines at
  ~12 px** (`vfix44-before-context-1440.png`); at 390 the same sentence drew four
  comfortable lines (`vfix44-before-context-390.png`). The sheet is now capped at
  **480 px** with a 14 px body for both the empty state and loaded context, so the desktop
  dialog reads as a 480 px sheet with three 14 px lines
  (`vfix44-after-context-1440.png`); the 390 sheet is narrower than the cap and keeps its
  four lines, now at the same 14 px (`vfix44-after-context-390.png`).

Verified after the final reload: still authenticated, `Alarms 1`, console held only the
Flutter bootstrap debug line and the known CPU-only `webGLVersion -1` warning — no error
and no 401. `flutter analyze lib` clean, 8/8 widget tests pass, `build/web` **not**
regenerated in-tree (the batch built to a throwaway output dir). Commit `e857928` — three
files, `lib/dashboard/**` only; the uncommitted `lib/settings/**` and
`analysis_options.yaml` changes belong to a sibling batch and were left untouched, as were
`origin/main` and the backend repo.

**Checked and already honest (no change):** `findings-visual.md` #1's world half. A real
alarm created through the API with message “Visual check alarm” is painted in the world as
`Visual check alarm` above `Nov 30, 2026 · 12:00 · agent time`
(`vfix44-after-world-alarm-1440.png`); the message is stored in `agent_alarms.message` and
`RuntimeService` backfills alarms from `GET /agents/{id}/alarms`, so both display and
round-trip already work. The remaining half of #1 (the Settings ▸ Alarms row) is
`lib/settings/**`.

Still open and outside this batch: findings-visual-ux §1–§10, §12 and the settings half of
§7 (`lib/settings/**`); findings-visual #2–#5 and #7 need `lib/settings/**`,
`lib/services/**` or backend endpoints (descriptor apply-timing, composer, live lane,
observability panes, 401 probe); the onboarding half of the probe noise is a separate
batch.

## 2026-11-30 — the wide Stats header sits on the world's one-row geometry

Fixed in this batch (`lib/dashboard/**`). Reproduced on a real
`tool/visual_backend.py` on `:4472` (throwaway DB,
`READY host=127.0.0.1 port=4472 data=/tmp/opencode/vfix43/db`, seeded
`visual-probe / 6NrIRd`), behind a localhost CORS proxy on `:4473`, built with
`flutter build web --release --output=…` and served on `:8912`. Authenticated
through the login form at 1440×900 and 390×844; every frame below was **seen in
the image channel first and saved second**.

- **New finding (MEDIUM, `lib/dashboard/page_app_bar.dart`)** At desktop widths
  `PageAppBar` kept the phone layout: a lone 44 px back arrow in an otherwise
  empty band *above* the heading, making the Stats header **79 px** tall with the
  heading at y 53–73, while the Agent World header on the same desktop was a
  **55 px** bar with the arrow beside its title. Worse, the stacked layout only
  shifts the button by its 10 px padding, so the arrow's glyph began **5 px
  inside** the reading column: measured **265–279** over a heading starting at
  **260**, against the world's **231–245**. Navigating Dashboard → Stats moved
  the page title down 34 px for no visible reason.
- The widget now renders the same one-row bar the world uses once `inset` is a
  real reading-column inset (`inset > kToolbarHeight`); below that (phones) the
  stacked layout is unchanged. `leadingWidth` is the column inset with the
  button right-aligned in it, and the actions carry the same right inset.
- **Before** (`vfix43-before-stats-1440.png`): arrow **265–279 at y 19–33**,
  heading **260…436 at y 53–73**, header divider at **y 79**, period chips at
  y 97. **After** (`vfix43-after-stats-1440.png`): arrow **231–245 at y 21–34**
  — byte-identical to the Agent World's arrow in
  `vfix43-world-1440-compare.png` / `vfix43-after-world-1440.png` (231–245,
  y 21–34) — heading on the same row at **260…436, y 19–39**, divider at
  **y 55**, chips at y 72. The 390 px frame is unchanged
  (`vfix43-before-stats-390.png` ≡ `vfix43-after-stats-390.png`, 26 375 bytes
  each): arrow and heading still stack, chips stay the six 44 px pills on
  x 16–373.5 and the cards stay flush at x 16–373.
- Console after the final reload held only the Flutter bootstrap debug line and
  the CPU-only `webGLVersion -1` warning — no error, no 401. `flutter analyze
  lib` clean, 8/8 widget tests pass.
- Commit `6a9d269` — one file, `lib/dashboard/page_app_bar.dart`, lib only. The
  uncommitted `lib/settings/**` and `analysis_options.yaml` changes belong to a
  sibling batch and were left untouched, as were `origin/main` and the backend
  repo.

Both current findings files were read first (`findings-visual.md` and
`findings-visual-ux.md`). Their remaining list is entirely out of this batch's
ownership or needs a streaming/descriptor client:

- findings-visual #1 (install radio) and #2 (editable app config) —
  `lib/settings/**`; #3 (message composer), #4 (live lane) and #5 (tool/error
  panes) need the `lib/services/**` event stream and action gateway plus backend
  endpoints; #6 (pre-login 401 noise) did not reproduce here — a reload with a
  saved session produced **no** 401 and no console error.
- findings-visual-ux §1–§5, §7–§8 (rail chevron, Reconnect/Disconnect wrap at
  390, Models hyphen breaks, Pause Agent semantics, refresh FAB overlap, app
  emoji icons) and the settings half of §6 are `lib/settings/**`; the stats half
  of §6 is already fixed (`64556c8`).

Dashboard-owned items still open and **not** in this batch: the live lane and
the communication composer (blocked on `lib/services/**`), and per-app
settings/permissions inside the world (`lib/settings/**`).

## 2026-11-30 — stats cards sit on the title and period-chip column

Fixed in this batch (dashboard ownership) — the VUX36 §10 card-margin hunk that
was already carried uncommitted in `lib/dashboard/stats_screen.dart` (the same
hunk the VUX38 audit's Bundle A measured as healthy). It had never been
committed, so it is now verified and landed. Reproduced against a real
`tool/visual_backend.py` on `:4469` (throwaway DB, `READY … data=/tmp/opencode/vfix41/db`,
seeded `visual-probe / eagpeD`), built to and served on `:8911`, authenticated
through the passkey at 390×844 DPR 2 and 1440×900. The HEAD build and the
working-tree build were served from the same origin in turn, so the session and
the data were identical for both frames.

- **VUX36 §10 (LOW, dashboard)** A Material `Card` carries an implicit 4 px
  margin, so the stats cards sat 4 px inside the column the title and the six
  period chips are drawn on: at 1440 the heading column and chips began at
  **x=260** while the card edges began at **x=264**; at 390 the chips ran
  **x=16–373.5** while the cards ran **x=20–369.5**. Read against the cards the
  chips looked 4 px too far out on both sides.
- The cards now pass `margin: EdgeInsets.zero` (the gap between cards is already
  the explicit 16 px `SizedBox`), including the loading skeleton, so the card
  edge is exactly the heading/chip edge.
- **Before** (`vfix41-before-stats-390.png`, `vfix41-before-stats-1440.png`):
  cards inset to 20–369.5 at 390 and 264–1175 at 1440. **After**
  (`vfix41-after-stats-390.png`, `vfix41-after-stats-1440.png`): cards at
  **16–373.5** at 390 (flush with the chips' 16–373.5) and **260–1179** at 1440
  (flush with the chips/title column at 260). Everything else is unchanged;
  the six 44 px chip pills from `64556c8` still span the full page column and
  `✓ 24H` is not wider than its siblings. Captured console after the final
  reload: only the Flutter bootstrap debug line and the CPU-only WebGL warning —
  no error. `flutter analyze lib` clean, 8/8 widget tests pass, `build/web`
  rebuilt from the fixed tree.
- Commit `dc7685d` — one file, `lib/dashboard/stats_screen.dart`, lib only. The
  uncommitted `lib/settings/**` and `analysis_options.yaml` changes were left
  untouched (they belong to a sibling batch).

Both current findings files were read first: `findings-visual.md`'s fix list
(#1 Apps first paint, #2 auto-detect probing, #3–#6 live lane / composer /
observability panes / editable app settings) is entirely `lib/settings/**`,
`lib/services/**` or `/home/tomi/Cognithor`; `findings-visual-ux.md` §1–§5 and
§7–§8 plus the settings half of §6 are `lib/settings/**`. The dashboard half of
VUX38 §6 (period chips) was already fixed in `64556c8` and is confirmed in the
frames above.

## 2026-11-30 — stats period chips are 44 px equal pills on the page grid

Fixed in this batch (dashboard ownership) from
`tool/visual-baselines/findings-visual-ux.md` §6 (dashboard half: the period
chips). Reproduced first against a real `tool/visual_backend.py` on `:4468`
(throwaway DB, `READY … data=/tmp/opencode/vfix40/db`, seeded
`visual-probe / 0UZXVC`), served on `:8908`, authenticated via the passkey,
390×844 DPR 2 and 1440×900.

- **VUX38 §6 (MEDIUM)** A padded `FilterChip` keeps its 48 px tap target but
  shrink-wraps its visible pill inside an `Expanded` slot. On the real phone
  frame the six periods drew **26–50 px wide and 33.5 px tall**, `24H` was wider
  than the other five because of its check mark, the row started at **x 30.5**
  (14.5 px inside the cards' 16 px edge) and ended at **x 362** (11.5 px short
  of the cards' 373.5 right edge). It read as a ragged, floating strip.
- The chips are now drawn directly as `Material`/`InkWell` stadium pills:
  **44 px tall**, filling each equal column on a phone and naturally sized in
  the wide `Wrap`, on the page's own inset. The selection fill and the in-label
  check are kept, and the loading skeleton mirrors the 44 px pill.
- **Before** (`vfix40-before-stats-390.png`, crop `vfix40-before-chips.png`):
  six different-width small pills floating mid-row, `✓ 24H` noticeably wider.
  **After** (`vfix40-after-stats-390.png`, crop `vfix40-after-chips.png`): six
  identical 44 px pills spanning **x 16–373.5**, flush with the cards above and
  below; measured band 96–139.5 CSS px. At 1440 (`vfix40-after-stats-1440.png`)
  the pills keep their natural widths on the 920 px column and stay 44 px tall.
  `documentElement.scrollWidth === innerWidth` (390/390). Captured console after
  the reload: only the Flutter bootstrap debug line and the known CPU-only
  WebGL warning — no error. `flutter analyze lib` clean, 8/8 widget tests pass,
  `build/web` rebuilt from the fixed tree (bundle `d5057d108f4fa202`).
- Commit `64556c8` — one file, `lib/dashboard/stats_screen.dart`, lib only.
  The pre-existing uncommitted card-margin hunk in that file belongs to a
  sibling batch and was excluded from this commit (it is still in the working
  tree untouched).

**Also verified, no change needed:** findings-visual #1's first-paint half is
already honest — a fresh origin paints the neutral notice “No backend detected
on the usual ports yet…” with **empty** host/port fields, not a red failure card
pre-filled with a stale port.

Still open and outside this ownership: VUX38 §1–§5, §7–§8 and the settings half
of §6 (`lib/settings/**`); findings-visual #1's per-port auto-detect probing and
#2–#4 plus the vision gaps #5–#6 (`lib/services/**`, `lib/settings/**` or the
backend/feature work in `/home/tomi/Cognithor`).

## 2026-11-30 — world text under the header is hidden, not ghosted

Fixed in this batch (dashboard ownership) from VUX37 §8 against a real
`tool/visual_backend.py` on `:4466` (throwaway DB, seeded `visual-probe /
wo4zVH`), served on `:8906`, at 390×844 DPR 2 and 1440×900:

- **VUX37 §8 (LOW)** At maximum scroll at 390 the first visible line — “one in
  Settings ▸ Apps. This client has no composer” — was painted at ~30% alpha
  above the next line. `HeaderFade`’s 28 px opaque head + 12 px alpha fade
  still let the clipped line through, because any alpha is a visible partial
  glyph. It is now `HeaderScrim`, a fully opaque 40 px strip of the header
  colour; content disappears exactly at its bottom edge.
- **Before** (`vfix38-before-ghost-390.png`, crop
  `vfix38-before-ghost-crop.png`): a faint, horizontally sliced line sits above
  “to send on the agent's behalf yet.”; **after**
  (`vfix38-after-ghost-390.png` / crop): the strip is clean and that line is
  the first thing drawn. At 1440 (`vfix38-after-ghost-1440.png`) “Seeded for
  visual checks.” also enters cleanly. At rest the Overview card still starts
  at y=96, untouched, because the strip occupies the list's existing 40 px top
  padding. Captured console after reload: 0 entries. `flutter analyze lib`
  clean, 8/8 widget tests pass, `build/web` rebuilt from the fixed tree.
  Commit `visual-fix: hide scrolled world text under a solid header strip` —
  2 files, `lib/dashboard/**` only.
- A concurrent `fe-gate` job reset/merged `build/frontend` during the run. The
  two files were re-applied byte-for-byte from the built source before
  committing; the screenshots are of that exact source.

Still open in this ownership: VC37 1–2 (onboarding passkey entry). The
semantics-on path types into the browser's semantics `<input>` without
reaching Flutter's `TextEditingController`, which is the engine's DOM bridge,
not app code; the clipboard button's denial is a browser permission policy and
is reported honestly today. The rest (VUX37 §1–7, §9–10) lives in
`lib/settings/**`/`lib/services/**`; findings-visual §3–6 need backend work or
new live-lane/composer surfaces.

## 2026-11-30 — backend error surfaces speak human copy instead of exception text

Fixed in this batch (dashboard ownership) from VUX33 finding 8 (and the
copy half of finding 1): `lib/dashboard/**` painted `e.toString()` into three
surfaces, so the pixels carried developer text
(`ApiException(401): Could not validate credentials`,
`ApiException(404): Agent not found`, `ClientException: Failed to fetch, uri=…`).
New `lib/dashboard/error_copy.dart` maps the error to one sentence that says
what failed, the status when the backend gave one, and what to do next
(reconnect for 401, refresh for 404/409, wait for 429, retry for 5xx/transport,
version mismatch for an unreadable body); the raw exception goes to
`debugPrint` only. Used by Agent World (runtime banner + Rebuilt context),
Dashboard (load, refresh snackbar, status-change dialog, Context dialog) and
Stats (load, refresh snackbar).

Reproduced on the real `tool/visual_backend.py` on `:4467` (throwaway DB,
seeded `visual-probe / yRT4Sq`), served on `:8910`; the same throwaway DB
gained disposable `error-probe` agents. Deleting that agent through the real
backend's data mid-session made `/agents/{id}/runtime` and `/…/context` answer
`404 Agent not found` — the same failure class the audit saw as `401`.

- **Before** (`vfix36-before-404-1440.png`): the world opens on a full-width
  `#F9DEDC` banner reading "Could not refresh this agent's state. Showing the
  last snapshot." then, on its own line, **`ApiException(404): Agent not
  found`**; the Rebuilt context card repeats the same machine string above
  `Retry`.
- **After** (`vfix36-after-404-1440.png`): the same banner and card now read
  "The backend no longer has that record (404). Refresh to load the current
  state." — no class name, same honest failure. At 390
  (`vfix36-after-404-390.png`) the sentence wraps to four lines inside the
  card with `Retry` still on screen. A healthy world reload
  (`vfix36-after-healthy-world-1440.png`) is unchanged, Stats still prints
  `$0.00` / `0 ms`, and the captured console after the fix held **0 entries**.
  `flutter analyze lib` clean, 8/8 widget tests pass, `build/web` rebuilt from
  the fixed tree. Commit `ceda1ef` — 4 files, `lib/dashboard/**` only.

Still open and out of this batch: VUX33 1 (auto-refresh/back off before the
token expires), 2/3 (settings rail and connection labels at 390), 4–7 and
12–14 (Models/Apps/Agents/Diary copy and layout), and VC35 1–5/7 (live lane,
composer, backend contract gaps, manifest settings, connect retry loop, CORS).
They live in `lib/settings/**`, `lib/services/**` or `/home/tomi/Cognithor` and
need those owners. The uncommitted `lib/settings/**` working-tree changes were
left untouched (they belong to a sibling batch).

## 2026-11-30 — settings rail survives 390 px, passkey masked, AA status text

Fixed in this batch (settings ownership) from the VC31/VUX31 issues files
(`tool/visual-baselines/findings-visual.md`, `findings-visual-ux.md`).
Static verification only: `flutter analyze lib/` clean, 8/8 widget tests pass.
No pixel re-verification against `tool/visual_backend.py` in this batch.

- **VUX31-01 (HIGH)** Settings at 390 opened with the 200 px rail expanded,
  squeezing content to ~150 px (per-character word wraps, one-letter-per-line
  buttons, clipped heading) and reset on every entry. The rail now
  auto-collapses below 720 px and the manual toggle persists via
  SharedPreferences (`settings:sidebarExpanded`).
- **VUX31-02 (HIGH) / VC31 crit 10** The passkey (which decodes to the admin
  password) printed in cleartext across 8 lines. It is now masked
  (`<prefix>… (N chars, hidden)`) behind a Reveal/Hide toggle; Copy works
  while masked. The Password row regained its `••••••••` placeholder, which
  was missing at narrow widths.
- **VUX31-03 (HIGH)** Status greens/reds/greys measured 2.2–3.3:1. Agents,
  Apps, Security, Providers and Models now use the AgentCard AA palette
  (light `1B5E20`/`B71C1C`/`8A4B00`, dark `A5D6A7`/`EF9A9A`), diary meta uses
  `onSurfaceVariant`, red value text uses the theme error token.
- **VUX31-05 (MEDIUM) / VC31 §5** Raw microsecond ISO leaked into Connection
  Server Time, diary meta and Time epoch-0. Server Time and diary meta now use
  the connect card's human format (`Nov 30, 2026 · 00:23 UTC`); epoch 0
  renders as `Not set` instead of a 1970 clock.
- **VUX31-06 (MEDIUM)** Rail highlight moved a full second before the pane
  did. Tab switches now jump (`index =`) instead of animating, so no stale
  list sits under a new selection.
- **VUX31-07 (MEDIUM)** Two switch designs on the agent card (40×24 green
  Pause vs 50×32 theme toggles). Pause now uses the theme switch; the icon
  still names the direction.
- **VUX31-08 (MEDIUM)** Delete was drawn identically to neutral chips. It now
  uses error-container/border/label tokens.
- **VUX31-09 (MEDIUM) / VC31 §7** The FAB covered the last row's chevron.
  All settings lists reserve 96 px bottom inset; every FAB gained a tooltip,
  and the Apps refresh FAB is named as refresh (it shared the `+` shape's
  meaning before).
- **VUX31-10 (LOW–MEDIUM)** Apps first paint was three bare green bars. It
  now carries a `Loading apps…` label.
- **VUX31-11 (LOW–MEDIUM)** Alarms empty state was one floating sentence. It
  now follows the world empty-state pattern (icon, title, sentence, `+` hint).
- **VUX31-12 (LOW)** Full-width pickers for ~20-char values capped at 680 px
  (agent dropdowns in Notes/Diary/Alarms, diary date row), left-aligned.
- **VUX31-13 (LOW)** App description capped at 680 px so it no longer runs
  the full ~1070 px card as one line on desktop.
- **VUX31-14 (LOW)** World closing copy reworded off the orphaned `them.`;
  needs a pixel check at both widths to confirm.
- **VUX31-15 (LOW)** `agent_mail v1.0.0`, `Auth: x | Models: n` and alarm
  `time | type` separators unified to `·`; agent status chip capitalized
  (`active` → `Active`) to match dashboard/world.

Still open and out of this batch: VUX31-04 (dashboard toolbar-above-brand is
the deliberate shared PageAppBar geometry from VUX25-15, not a regression —
needs a design decision, not a fix); VC31 §1–4/6 (live lane, backend contract
gaps, composer, CORS) need `Cognithor` backend work; VUX31-16/17/18/19/20
(emoji set, 44 px targets on stats chips, expanded-card bulge, number units,
eye-glyph affordance).

## 2026-11-30 — one reading column for the world and Stats

Fixed in this batch (dashboard ownership) against a real `tool/visual_backend.py`
on `:4464` (throwaway DB, seeded `visual-probe / GLI8OP`), rebuilding
`build/web` and serving it on `:8901`:

- **VUX30 §9 (MEDIUM, world half)** On a wide screen the Agent World's back
  arrow stayed pinned to the window edge while the title and cards began at the
  centred 920 px column: measured at 1591 px, the arrow glyph sat at x=20–35 and
  everything it returned from at x=335 — a ~300 px dead band. The desktop app
  bar now gives its leading slot the column's width and right-aligns the back
  button, so the arrow lands immediately left of the title (x=306–320 vs title
  x=335) and the title itself starts exactly on the card edge. Narrow (390 px)
  keeps the existing stacked `PageAppBar` unchanged.
- **VUX30 §9/§14 (MEDIUM/LOW, Stats half)** Stats cards ran 1,559 px wide at
  1591 (values right-aligned at x≈1540; `Input … 0` a 1,367 px pair). The page
  now shares the world's 920 px measure and passes the same inset to
  `PageAppBar`, so title, chips and cards sit on one left edge (x=335 at 1591,
  x=260 at 1440) and values end at x≈1223 instead of the window edge. Below
  952 px the layout is the previous 16 px gutter, unchanged at 390.

Verified authenticated at 1440, 1591 and 390 with zero console entries after
the fix; shots `tool/visual-baselines/vfix31-0{1..8}-*.png` (01/05 before,
02–04 and 06–08 after). Commit `visual-fix: put Agent World's back arrow on its
column and cap Stats to the same measure`.

Still open and out of ownership: VUX30 §1/§2/§3/§4/§5/§6/§7/§8 (rail default,
passkey cleartext, status contrast, one date formatter, reconnect label fit, FAB
overlap, destructive styling/44 px targets) live in `lib/settings/**` or
`lib/services/**`; §10/§11/§12 in `lib/services/**` + settings; §13 is copy
across settings and stats; findings-visual #1–#8 remain backend/`lib/services`
except the reconnect route, which is built in `lib/settings/tabs/connection_tab.dart`.

## 2026-11-28 — card footer labels, one narrow header stack, legible "Not exposed" badge

Fixed in this batch (dashboard ownership) against a real `tool/visual_backend.py`
on `:4476` (throwaway DB, seeded `visual-probe / aRIPUW`), rebuilding `build/web`
and serving it on `:8905` so the sibling `:4464`/`:8901` harness was not touched:

- **VUX25-14 (LOW)** The agent card's footer had two unlabelled glyphs beside
  `Open world`: an eye and a status dot that read as `+` at 1440 and `▶` at 390 —
  one control, two readings, no visible name. The footer is now a `Wrap` of three
  named controls: `→ Open world`, `👁 Context`, and the current state
  (`▶ Active ▾`) as a menu trigger. Everything still fits on one line at 390
  (padding tightened), wraps gracefully under larger text, and keeps ≥44 px
  targets. Verified the menu still offers Active/Paused/Idle.
- **VUX25-15 (LOW)** At 390 px the dashboard put its title first and the
  Stats/Settings/Disconnect row underneath, while Agent World puts its control
  row first and the title second, so the page title jumped vertically between
  the two routes. `PageAppBar` gained `showBack` (default true); the dashboard
  now uses the same stacked header with `showBack: false`, so both titles sit at
  the same y and the same 16 px content edge. Desktop dashboard header is
  unchanged (single row, title left, actions right).
- **VUX25-9 (LOW)** The `Not exposed` badge measured 4.11:1 (`onSurfaceVariant`
  on `surfaceContainerHighest`), below AA for ~11 px text on the honesty markers
  for missing data. Now `onSurface` + w600 on the same quiet chip fill.

Verified authenticated at 390 and 1440 with zero console errors beyond the two
benign Flutter startup lines. Shots `tool/visual-baselines/vfix26/vfix26-0{1..8}-*.png`
(01–04 before, 05–08 after). Commit `f4f698d`.

Still open and out of dashboard ownership: VUX25-1…8, 10, 12, 16
(`lib/settings/**`, `lib/services/**`, security semantics), VUX25-11 (settings
and stats cards run full width at 1440 — the world column and the fleet footer
are already capped; `lib/settings/**` + `stats_screen.dart` would need the same
measure, stats is dashboard-owned but the finding is about card padding, not the
world), VUX25-13 (needs a streaming client + action gateway in `lib/services/**`).
findings-visual #1–#8 remain backend/`lib/services`/`lib/settings` except the
dashboard batches already committed.

## 2026-11-28 — stale validation banners clear as soon as the field is edited

Fixed in `lib/onboarding_screens/connect_screen.dart` (onboarding ownership):
**VUX19-18 (P3)** — a red banner describing the previous attempt survived the
fix that made it false. `Enter a passkey to apply.` stayed above a filled
passkey field (`vfix22-01/02`), and `Username and password are required` stayed
above a filled credential pair (`vfix22-03/04`). Username, password, host, port
and passkey now share one `onChanged` handler that drops `_error`; the message
describes the last submission, so the first keystroke of a new attempt
invalidates it. Backend-authored errors (auth failure, unreachable host) are
cleared the same way — they too are about the previous attempt. Reproduced and
verified against a real `tool/visual_backend.py` on `:4478` (throwaway DB,
seeded `visual-probe / lIpHw7`), served from `build/web-vfix22` on `:8907`;
authenticated through the fixed passkey path to the dashboard
(`vfix22-05`). Analyze + 8/8 widget tests pass.

Not changed because the pixels do not reproduce the claim: the Context dialog
body copy (finding-visual #7 "very low contrast") measures **7.18:1** against
its surface (#4D4952 on #EDE6EE, sRGB); the empty-state copy is AA.

Still open in onboarding ownership: nothing filed beyond VUX19-18. The rest of
both findings files remains out-of-ownership (`lib/settings/**`,
`lib/services/**`, backend CORS) or needs a streaming/action gateway.

## 2026-11-28 — world header dissolves scrolled content instead of slicing it

Fixed in this batch (dashboard ownership) against a real `tool/visual_backend.py`
on `:4476` (throwaway DB, seeded `visual-probe / 9sI3zQ`), built to
`build/web-vfix21` served on `:8905` so the sibling `:4464`/`:8901` harness was
not touched:

- **VUX19-11 (P2)** Agent World no longer guillotines scrolled content on the
  header's bottom edge. New `HeaderFade` in `lib/dashboard/page_app_bar.dart`
  paints a 24 px gradient of the header colour over the top of the body, so a
  row that reaches the bar fades out (`Active`/`Overview` glyphs dissolve)
  instead of showing only their lower halves; the list reserves that 24 px
  above its first card so nothing is tinted at rest. The world pins the header
  to `colorScheme.surface` with `scrolledUnderElevation: 0` (new optional
  `PageAppBar` parameters) so the fade and the bar are the same colour at every
  scroll offset — the theme's scrolled-under tint only matches mid-gesture.

Verified authenticated at 390 and 1440 with before/after crops of the same
scroll positions, zero console errors; shots
`tool/visual-baselines/vfix21-0{1..4}-world-*.png`.

Still open in dashboard ownership: nothing new from this batch. The same
treatment is available (`HeaderFade` + a fixed app-bar colour) if the owner
wants Stats/Dashboard to share it; their pages are short enough today that no
glyph is cut. Everything else from both findings files remains
out-of-ownership (`lib/settings/**`, `lib/services/**`): VUX19-01…09, 12…19,
21…22 and findings-visual #1–#8 except the two dashboard batches already
committed.

## 2026-11-28 — page titles now sit on the content grid; the stats check mark survives 390

Fixed in this batch (dashboard ownership) against a real `tool/visual_backend.py`
on `:4474` (throwaway DB, seeded `visual-probe / X7Pc2t`), rebuilding
`build/web` to `build/web-vfix20` served on `:8903` so the sibling job serving
`:8901` was not touched:

- **VUX19-10 (P2, partial → done for Stats + world)** A plain `AppBar` paints its
  title *after* the 56 px leading back button, so `Token Usage Stats` sat at
  x=72 over chips/cards at x=16…24, and the 390 px Agent World heading sat at
  x=56 over cards at x=16. New `lib/dashboard/page_app_bar.dart` uses the
  Material 3 *large app bar* layout (compact back/refresh row above the
  headline) so the heading starts on the page's 16 px inset. The world keeps its
  existing single-row bar on desktop, where the title already matched the 920 px
  reading column (x=260 vs 260) — that alignment was not regressed.
- **VUX19-20 (P3)** The selected stats period now shows `✓ 24H` at 390 as well as
  1440: the compact six-column row draws a 12 px check inside the chip label
  (the stock 18 px checkmark never fit ~56 px columns and was simply switched
  off below 480 px). Verified at 320, 390 and 1440 with no clipping.

Verified authenticated at 390 and 1440 (plus 320 and 1000 for the header
breakpoint), zero console errors; shots `tool/visual-baselines/vfix20-*.png`.

Still open in dashboard ownership: **VUX19-11** — the sticky header still slices
scrolled cards through text at 390 and through the `Rebuilt context` card edge at
1440 (needs a deliberately designed boundary/scrim, not another 1-px seam).
Out-of-ownership leftovers unchanged: VUX19-01/02 (settings rail + connection at
390), VUX19-03 (false "No apps registered"), VUX19-04…09, 12…19, 21…22
(`lib/settings/**`, `lib/services/**`), findings-visual #1–#8 except the two above.

## 2026-11-28 — world mailbox copy is honest; Stats empty state is no longer a grey bar

Fixed in this batch (dashboard ownership), reproduced first against a real
`tool/visual_backend.py` on `:4464` (throwaway DB, seeded `visual-probe / gV3OBx`):

- **VUX19-16 (P2)** Agent World ▸ "Not exposed by this backend" no longer claims
  "No message or thread endpoint exists" while the app catalog advertises
  messaging apps. The Mailbox row now says messaging comes from installed apps,
  states how many this agent has installed, points at Settings ▸ Apps, and is
  explicit that this client has no composer yet. The closing line no longer says
  every pane is missing from the backend contract.
- **VUX19-17 (P2)** Stats ▸ Timing Breakdown's 1 360-px grey pill is replaced by
  an icon-led `No timed activity in this period.` line in the same slot; the
  divider still separates it from Total Duration/Runs.

Verified at 390 and 1440, shots `tool/visual-baselines/vfix19-*.png`.

Still open in dashboard ownership: **VUX19-11** (the scrolled list is still cut
mid-row under the app bar — pixels show half a chip / "Latest diary" line at the
header edge; needs a deliberately designed boundary, not just the 1-px seam);
**VUX19-10** (Stats/world titles sit one leading-button width right of their
cards); **VUX19-20** (the `✓` on the selected stats period disappears at 390).

## 2026-11-28 — connect errors are human copy, not exception text

Fixed in `lib/onboarding_screens/connect_screen.dart` (onboarding ownership):
findings-visual #3 (P1) / VUX18-class raw transport text. A failed manual probe
used to print `ClientException: Failed to fetch, uri=http://127.0.0.1:4499` in
the red banner; it now reads "Could not reach http://127.0.0.1:4499. Check the
address and that the backend is running." Timeouts get their own sentence,
backend-authored messages (`Authentication failed`, `Server returned status N`,
`Authenticated channel not available`) are kept verbatim, and the raw exception
stays in the debug log only. The auto-detect catch uses the same treatment
instead of appending `$e`. Verified against a throwaway real backend on
`:4472`, then logged in to prove the authenticated dashboard is unchanged;
shots `tool/visual-baselines/fix-vc19-*.png`.

Still open from findings-visual's list: #1 retry loop / #4 explicit 429 copy
(`lib/services/**`; the login status is swallowed by `BackendService.login`),
#5 settings rail, #6 manifest forms, #7 passkey/host paths, #8 FAB overlap,
#9 Settings server time (all `lib/settings/**`), #11 live lane + replay
(`lib/services/**`). #10's masked-password repaint is an onboarding observation
that needs a reproducible failure path before it can be changed honestly.

## 2026-11-28 — onboarding passkey entry is now single-line + clipboard paste

Fixed in `6199443` (onboarding ownership): findings-visual #4 / VUX14-class
passkey entry. The field is `maxLines: 1` (a 184-char key no longer wraps into a
3-line box where only the tail is visible), focuses select-all so a retry
replaces the old key instead of appending, and has a one-tap **Paste from
Clipboard** button with a 3 s timeout and an honest "press Ctrl/Cmd+V" fallback.
Verified authenticated against a throwaway `:4464` backend at 390 and 1440;
shots `tool/visual-baselines/vc15-*.png`.

Still open, all unchanged and outside `lib/onboarding_screens/**` /
`lib/dashboard/**`:
- **VUX13-01 (P0, `lib/settings/**`)** auto-collapse + persist the settings rail
  below ~720 px.
- **findings-visual #1 / VUX13-05 (P0/P1, `lib/services/**`)** 401 session drop
  and passkey connect not persisted.
- **VUX13-04 / findings-visual #4 (P1, `lib/settings/**`)** full passkey in
  Connection Info; password row needs a `••••` placeholder.
- **VUX13-02/03 (P1, `lib/settings/**`)** app-row tofu glyphs and the refresh
  FAB covering the last row.
- **VUX13-06/07/09 (P1, `lib/settings/**`)** security contrast, zero right inset
  at 390, duplicate raw ISO diary timestamp.
- **findings-visual #2/#4** streaming lane and communication controls need a
  streaming client + descriptor/action gateway in `lib/services/**`.

Dashboard-owned leftovers not in this batch: Escape still does not dismiss the
Context dialog and its close/Refresh controls are under 44 px (findings-visual
#8, VUX13-14/15); the world's scrolled cards slice under the sticky bar without
a divider (VUX13-08 / VUX14-07); `Context 4096` can orphan on its own line at
390 (VUX14-11); world back/refresh targets are under 44 px (VUX14-12).

## 2026-11-28 — stats period row landed; P0/P1 blockers still need other owners

Fixed in this batch (dashboard ownership): VUX13-11 — the six period chips now
share one row below 480 px (`ALL` no longer orphans on a second line), and the
empty Timing Breakdown note sits in a soft placeholder block instead of reading
as a caption for the totals.

Still open and outside `lib/dashboard/**`, in priority order from
`tool/visual-baselines/findings-visual.md` + `findings-visual-ux.md`:

- **VUX13-01 (P0, `lib/settings/**`)** auto-collapse + persist the settings rail
  below ~720 px; at 390 px the 200 px rail leaves 148 px and every tab collapses.
- **findings-visual #1 / VUX13-05 (P0/P1, `lib/services/**`)** 401 session drop
  within ~2.5 min and passkey connect not persisted (`flutter.backend_url` keeps
  the old backend, so a reload shows another backend's agent).
- **VUX13-04 / findings-visual #4 (P1, `lib/settings/**`)** full passkey printed
  in Connection Info; mask it behind a reveal and give the password row a
  `••••` placeholder.
- **VUX13-02/03 (P1, `lib/settings/**`)** app-row tofu glyphs and the refresh
  FAB covering the last row's chevron.
- **VUX13-06/07/09 (P1, `lib/settings/**`)** security status contrast, zero right
  inset at 390, duplicate raw ISO diary timestamp.
- **findings-visual #3 (P1, `lib/onboarding_screens/**`)** passkey field is
  `maxLines: 3`; typed entry shows only the tail and yields "Invalid passkey
  format" while paste works. Next onboarding batch.

Dashboard-owned leftovers not in this batch: Escape still does not dismiss the
Context dialog and its close/Refresh controls are under 44 px with an unnamed
close button (findings-visual #8, VUX13-14/15); the world's scrolled cards slice
under the sticky bar without a divider (VUX13-08 / findings-visual #7).

## 2026-11-27 — world placeholders landed; rest of findings stay out of scope

`2a86f6d` adds the "Not exposed by this backend" card to Agent World (mailbox,
tasks, confirmations, tool-call detail, errors), closing findings-visual #2 with
explicit labels. Still open and outside `lib/dashboard/**`:

- findings-visual #1 (live event stream) and #4 (communication controls) need a
  streaming client and the descriptor/action gateway in `lib/services/**`;
- #3 (editable app settings) lives in `lib/settings/**`;
- #5 (passkey in cleartext, raw server time) is `lib/settings/**`;
- #6's agent-id spelling (`oSSH-49`) comes from the settings Agents tab;
- VUX10-01…09, 14–17, 22–26 are `lib/settings/**`; VUX10-10 (login banner) is
  `lib/onboarding_screens/**` and a separate batch.
- Dashboard-owned and still open after this batch: the ~285 px dead band above
  the fleet card (finding #6) and the glyph-only narrow header (VUX10-09).


Owner of `lib/main.dart`, `lib/dashboard/**`, `lib/onboarding_screens/**` only.
Items below need the owning area to act.

## 2026-11-27 — `SetupDialog` is now unused by the app

`lib/main.dart` no longer wraps the unauthenticated gate in
`lib/reuseable_widgets/setup_dialog.dart` (a `Colors.black54` scrim over an
empty page, which rendered as a flat grey screen). The gate now uses a private
branded backdrop in `main.dart`.

`SetupDialog` has no remaining `lib/` call sites; only `test/widget_test.dart`
still exercises it. Proposal for the owner of `lib/reuseable_widgets/`:
either delete it with its two widget tests, or keep it and formally restrict it
to modal-over-content use. Do not reuse it as a top-level page background —
with nothing behind it, the 54% black scrim reads as a grey void.

## 2026-11-27 — remaining findings from `tool/visual-baselines/findings-visual*.md` (out of ownership)

The visual-fixer run of this date fixed the dashboard-only batch (labelled
counts, warning/status contrast, scoped "no apps" copy, explanatory empty
context). The rest of both findings files live outside `lib/dashboard/**`:

- `lib/settings/**`: passkey shown in cleartext in Connection Info (AC 10/13,
  findings-visual #1); settings shell has no narrow breakpoint (VUX-01…08, 16);
  manifest `Config Schema` rendered as prose instead of a typed form
  (finding #6); app-details `Close` hit area and absolute server path
  (finding #7); Time tab epoch state (finding #8); destructive actions styled
  as ordinary primaries (VUX-14); reading-column max-width (VUX-15); FAB
  scroll padding (VUX-09/17); bare empty states (VUX-22); mixed icon
  languages (VUX-23); sub-44 px settings taps (VUX-24); Security semantics
  layer obstruction (VUX-26).
- `lib/services/**`: session flapping / 401→connect screen and 429 token
  refresh (finding #2), "Authentication failed" copy for a superseded
  session (VUX-28).
- `lib/onboarding_screens/**` (in ownership but a separate batch): login
  card prints the raw ISO `Time` (VUX-12), host shown as both
  `localhost:4464` and `127.0.0.1:4464` (VUX-25), and the unauthenticated
  auto-detect error banner above.

Still in dashboard ownership and not yet done: the Agent World route and
action/message surfaces (findings #3–#5), Stats range-chip overflow
(VUX-10), and header inset at 390 px (VUX-21).

## 2026-11-27 — Agent World route landed; remaining dashboard gaps

`lib/dashboard/agent_world_screen.dart` (new) + `dashboard_screen.dart` now open
a real world route from an agent card instead of the counter-only dialog. It
renders the runtime snapshot the backend already returns: overview/status,
open tabs, rebuilt context (with honest empty/error/retry states), notes and
latest diary, alarms, capability counts and recent-action history. "Past
Actions 15" is now shown as the retention *limit* with the actual action count.
Desktop is capped to a 920 px reading column; narrow 390 px wraps without
clipping.

Still open in dashboard ownership, deliberately outside this batch:

- **Live lane.** The client has no event-stream connection, so Current run
  states that honestly instead of faking deltas. Needs a streaming client in
  `lib/services/**` (out of ownership) before the lane can be built.
- **Communication actions / message composer.** Requires the descriptor/action
  gateway described in `ACHIEVING_VISION.md`; no UI equivalent exists for
  Agent Mail yet, so the world only reports capability counts and points at
  Settings ▸ Apps.
- **Per-app settings and permissions inside the world.** Apps tab and manifest
  rendering live under `lib/settings/**`; the world links there rather than
  duplicating them.
- **Header Disconnect dialog** (findings-visual #5) could not be re-verified in
  this run: the shared `:4464`-class backends and the `fe-visual-fix` tab were
  being logged into by sibling scheduled jobs, which rotated `token_version`
  mid-click. Needs a quiet session to reproduce or clear.

## 2026-11-27 — onboarding error banner on first paint

`ConnectContent._autoDetect()` fails on a machine with no backend and
immediately shows a full red error banner before the user interacts. This is
honest state (vision: never hide state), so it was left alone, but consider a
neutral "no backend detected yet" info style until the first manual attempt.
Requires a change in `lib/onboarding_screens/connect_screen.dart` (in
ownership) plus a design decision, so not done here.

## 2026-11-30 14:20 — visual-fix run (vfix61): out-of-scope findings

Batch fixed this run (lib only, in-scope `lib/dashboard` + `lib/onboarding_screens`):
- Disconnect confirmation actions were **32 px tall** (Cancel 67×32, Disconnect 119×32) in
  `lib/dashboard/dashboard_screen.dart` and the identical `lib/onboarding_screens/home_screen.dart`
  dialog. Both are now pinned to a 44 px layout box; re-measured **67×44** and **119×44** at 1440
  and 390 CSS px (no overflow: scrollWidth == innerWidth at 390).
  Proof: `tool/visual-baselines/vfix61/after-disconnect-dialog-1440.png`,
  `.../after-disconnect-dialog-390.png`.

Handed off because they live outside this job's ownership (`lib/settings/**`, `lib/services/**`):
- **Settings ▸ Alarms** prints the raw ISO `alarm_time` (`2026-12-01T14:30:00 · agent`) while the
  World humanises it; use the same formatter. (`lib/settings/tabs/alarms_tab.dart`)
- **Alarm-row delete ✕** hit area ~30 px and **Create-Alarm dialog actions** ~36 px tall; raise
  both to ≥44 px. (`lib/settings/tabs/alarms_tab.dart`)
- **Settings ▸ Connection** at 390: Reconnect/Disconnect labels break mid-word (`Reconne`/`ct`),
  the pair is 32 px tall at 1440, and Copy/Reveal/Copy Passkey are 24 px text targets.
  (`lib/settings/tabs/connection_tab.dart`, `lib/settings/settings_screen.dart`)
- **Session recovery:** 401 `/users/me` pairs drop to the anonymous connect card with no banner;
  recover silently or explain. (`lib/services/backend_service.dart`)

Attempted but **not reproducible** on the current tree (left unfixed): the run's report that
Apply Passkey loses to a stale saved credential. With stale saved credentials present (saved URL
and password from a previous, now-rejected backend) and a valid passkey for the live backend,
Apply Passkey authenticated and landed on the dashboard; the passkey's credentials replaced the
stored ones, and no stale-password `POST /token` was observed. Likely already covered by
`3db1d67` (“stop a rejected saved sign-in from poisoning explicit connect probes”); a defensive
`clearCredentials()` on passkey apply remains an option if it is seen again.

---

## 2026-11-30 — the no-apps warning no longer strands "Apps." on its own line at 360

Fixed in the dashboard batch from VUX48 §8. Reproduced on a real `tool/visual_backend.py` behind
the same CORS shim, on **:4481** with a throwaway DB (`READY host=127.0.0.1 port=4481
data=/tmp/opencode/vfix63/db`, seeded `visual-probe / SOmDsr`, note + diary), served from
`/tmp/opencode/vfix63/web-before` on **:8903**. Authenticated through the login card (auto-detected
save was a dead `:4465`, so Manual Entry → `127.0.0.1:4481` → Test Connection → admin password →
Login). Every frame was **seen in the image channel first and saved second** to
`tool/visual-baselines/vfix63-*.png`.

- **VUX48 §8 (LOW)** At 360×800 DPR 2 the amber strip (device y 414–547, i.e. 207–273.5 CSS, x
  64–655 = 32–327.5 CSS) wrapped to **three** lines, the last holding only **`Apps.`** at x≈68 CSS
  with ~184 CSS px of empty line beside it (`vfix63-before-dashboard-360.png`). The sentence was
  108 characters; the card's text column is ~246 CSS px at 12 px/1.3.
- **Fix (one file, 6 insertions / 2 deletions):** the copy drops the redundant "for this agent"
  (the card already belongs to one agent) and leads with the consequence —
  *"No apps installed — this agent cannot execute commands. Install apps in Settings ▸ Apps."*
  Same warning, same destination, no layout branch for the second text variant.
- **After (360)** (`vfix63-after-dashboard-360.png`): **two** lines — y 414–515 device =
  207–257.5 CSS, so the strip and card are 16 CSS px shorter — with line 2
  `commands. Install apps in Settings ▸ Apps.` ending at x≈290 CSS, 37 px inside the strip's right
  edge. No orphan row; the footer row (`Open world  Context  ▶ ▾`) and the fleet panel are
  unchanged.
- **390** (`vfix63-after-dashboard-390.png`): still two lines, strip 32–357.5 CSS inside the
  16–374 card; the ☰/status label stays as before. The archived before frame
  (`tool/visual-baselines/vux48/07-dashboard-390.png`) also shows two lines, so this width was
  already clean — the orphan was a 360-only wrap.
- **1440** (`vfix63-after-dashboard-1440.png`): unchanged single line at y 187–221 CSS, x 32–1407.
- `flutter analyze lib` clean, **8/8** widget tests pass, rebuilt to
  `/tmp/opencode/vfix63/web-after` and re-checked authenticated; console empty over reload.
  Commit `7566189` — one file, `lib/dashboard/agent_card.dart`, lib only.

**Checked, no change:** VUX48 §9 (the narrow Agent World header's 95 CSS px stacked bar). The
stack is deliberate from VUX19-10 — it puts the title on the cards' 16 px edge instead of one
44 px back-button width to its right — and the 34 px band above the title is the 44 px control
row. VUX48 §7 (body 25 px left of its heading) remains the documented icon-inside-heading
layout, unchanged.

**Still open and outside this ownership:** `findings-visual` #1/#2 (Settings ▸ Alarms ISO time and
sub-44 px delete), #3 (session-conflict strip, `lib/services/**`), #4 (one-tap healthy-backend
switch on the rejected-saved-sign-in card — `lib/onboarding_screens/**`, needs a probe-policy
decision), and VUX48 §1–§6 (`lib/settings/**`, `findings-visual-ux` §5 login dead taps still needs
a reproduction harness).
