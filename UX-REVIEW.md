# UX Review — Cognithor Flutter client

Findings tracker for the UX/UI department. Each entry follows the agreed format:

`- [ ] [severity] [owning-dept] screen: issue -> suggested fix`

Conventions:
- Findings inside `fe-ux` ownership (`lib/reuseable_widgets/**`, `lib/theme/**`) are fixed directly by this dept and marked `[x]`.
- Findings in other depts are filed here for that dept to action (left `[ ]`).
- Severity: `high` = broken flow / accessibility or contrast blocker; `medium` = noticeable inconsistency / a11y gap; `low` = polish.

## Owning-dept legend
- `fe-app` — app shell / `lib/main.dart` / app-wide `ThemeData`
- `fe-dashboard` — `lib/dashboard/**`
- `fe-settings` — `lib/settings/**`
- `fe-onboarding` — `lib/onboarding_screens/**`
- `fe-ux` — `lib/reuseable_widgets/**`, `lib/theme/**` (this dept)

---

## Global / app-wide
- [ ] [medium] [fe-app] App theme (main.dart 106-165): light and dark `ThemeData` are duplicated inline with no shared tokens for typography, spacing or status colours -> extract an `AppTheme` into `lib/theme/` and reference it from both `theme` and `darkTheme` (fe-ux can author the module; fe-app wires it in).
- [x] [medium] [fe-ux] All screens: no shared empty-state widget — every list hand-rolls its own icon/text with inconsistent sizes, colours and no Semantics -> add a reusable `EmptyState` in `lib/reuseable_widgets/` and adopt it across screens. (Fixed this run: added `lib/reuseable_widgets/empty_state.dart` — themed via `colorScheme`/`textTheme`, a single `Semantics` label, `ExcludeSemantics` icon and a 48dp-minimum action button. Per-screen adoption remains with each owning dept; see the empty-state findings filed for them below.)
- [ ] [high] [fe-app] All screens: status/feedback colours are hardcoded (`Colors.green.shade600`, `Colors.red`, `Colors.orange`, `Colors.grey`) instead of semantic `ColorScheme` roles, so they do not adapt to dark mode and several fail WCAG contrast (e.g. `Colors.grey` metadata on dark surfaces, `Colors.amber.shade800` banner text) -> map every status colour to `colorScheme` roles (`primary`/`tertiary`/`error` + `on*`/`surfaceContainer*` variants) and verify contrast in both themes.
- [ ] [medium] [fe-app] All screens: success/error SnackBars are inconsistent — success uses hardcoded `Colors.green.shade600` in 8 places, error uses `colorScheme.error` in some and no colour in others -> standardise via a themed `snackBarTheme` and a single shared feedback helper.
- [ ] [medium] [fe-app] All screens: status is frequently conveyed by colour alone (status dots/chips, legend swatches, test-result icons) with no `Semantics` label -> add `Semantics(label: ...)` to status indicators so screen readers announce state.

## Dashboard
- [ ] [medium] [fe-dashboard] dashboard_screen.dart 109-134: pause/resume SnackBar uses `Colors.green.shade600` and the failure `AlertDialog` icon uses hardcoded `Colors.amber` -> use `colorScheme.primary`/`colorScheme.error` and wrap the icon in `ExcludeSemantics` with a labelled title.
- [ ] [low] [fe-dashboard] dashboard_screen.dart 233-244: `_detailRow` uses raw `TextStyle(fontSize: 13)` instead of `textTheme.bodySmall`/`bodyMedium` -> use text-theme tokens for consistent typography.
- [ ] [medium] [fe-dashboard] agent_card.dart 18-29,64-95,136-157: status colours and the "no apps" warning banner are hardcoded (`Colors.green/red/orange/grey`, `Colors.amber.shade700/800`); amber text on an amber-tinted background has poor contrast in dark mode -> use `colorScheme` roles and `onTertiaryContainer`-style contrasting text.
- [ ] [medium] [fe-dashboard] agent_card.dart 64-95: status is shown only as a coloured dot + chip with no accessible label -> add `Semantics(label: 'Status: ${_statusLabel(a.status)}')` around the indicator.
- [ ] [low] [fe-dashboard] stats_screen.dart 217-241,302-330,427-453: token bars, timing stack and legend use raw `Colors.blue/green/orange/grey` and have no semantics -> use semantic colour tokens and add `Semantics(label: value)` to chart segments so values are readable by screen readers.
- [ ] [low] [fe-dashboard] stats_screen.dart 174-184,244-255,332-343: empty-data cards show a bare `Text` with no icon or guidance -> use the shared `EmptyState` widget with a short explanatory message.

## Settings shell
- [ ] [low] [fe-settings] settings_screen.dart 175-180: `_showSuccess` SnackBar uses hardcoded `Colors.green.shade600` -> route through the themed feedback helper.
- [ ] [low] [fe-settings] settings_screen.dart 670-688,742-775: sidebar collapse toggle and collapsed nav icons have no tooltip/Semantics label -> add `tooltip` on the collapse `InkWell` and `Semantics(label: ...)` on collapsed `_SidebarItem` icons.

## Settings tabs
- [ ] [low] [fe-settings] connection_tab.dart 121-127,301-305: copy-success SnackBar uses `Colors.green.shade600` and "Could not load passkey" uses `Colors.grey` -> use `colorScheme.primary`/`onSurfaceVariant` via the themed helper.
- [ ] [low] [fe-settings] connection_tab.dart 259-274: "Copy" TextButton is forced to `minimumSize: Size.zero` + `shrinkWrap`, producing a sub-48dp tap target -> keep a minimum 48x48 target or add a tooltip/Semantics label for the compressed control.
- [ ] [low] [fe-settings] providers_tab.dart 124-145 / models_tab.dart 104-130 / provider_form_screen.dart 184-207 / model_management_screen.dart 100-126: test-result dialogs use raw `Colors.green`/`Colors.red` for the status icon and error text, with status conveyed by colour alone -> use `colorScheme.primary`/`error` and add a `Semantics` label with the textual result.
- [ ] [low] [fe-settings] models_tab.dart 33-45: empty state icon and helper text use `Colors.grey` -> use `colorScheme.outline`/`onSurfaceVariant` and the shared `EmptyState`.
- [ ] [medium] [fe-settings] agents_tab.dart 4-8,57-75: status colours are hardcoded and the status chip text sits on a 0.15-alpha tint of the same colour (contrast risk in dark mode); status is colour-only -> use `colorScheme` roles with contrasting `on*` text and add `Semantics(label: 'Status: ...')`.
- [ ] [low] [fe-settings] agents_tab.dart 183-193,198-205: switches use `MaterialTapTargetSize.shrinkWrap`, giving sub-48dp tap targets -> remove `shrinkWrap` for interactive toggles.
- [ ] [low] [fe-settings] apps_tab.dart 363-443: availability/install state uses raw `Colors.green`/`red`/`grey` and the delete icon uses `Colors.red` without a tooltip -> use `colorScheme` roles and add tooltips/Semantics to icon actions.
- [ ] [low] [fe-settings] apps_tab.dart 528-533: success SnackBar uses `Colors.green.shade600` -> route through the themed feedback helper.
- [ ] [low] [fe-settings] notes_tab.dart 228-229 / diary_tab.dart 134-135 / alarms_tab.dart 183-184: "No notes"/"No diary entries"/"No alarms" are bare `Text` empty states -> use the shared `EmptyState` with icon and guidance.
- [ ] [low] [fe-settings] notes_tab.dart 149-150 / alarms_tab.dart 153-158,196-199 / diary_tab.dart 153-155: metadata text uses `Colors.grey` and optimistic items are shown only at 0.6 opacity with no explanation -> use `onSurfaceVariant` and add `Semantics(label: 'Saving…')` to pending items.
- [ ] [low] [fe-settings] time_tab.dart 83-85,137-139 / security_tab.dart 66-70,149-153: success SnackBars use `Colors.green.shade600`; security status rows use raw `Colors.green/red/orange` -> use the themed feedback helper and `colorScheme` roles.

## Onboarding
- [ ] [medium] [fe-onboarding] connect_screen.dart 297,310-317: success check icon and "Passkey loaded" use `Colors.green.shade600` -> use `colorScheme.primary`/`tertiary` tokens for dark-mode correctness.
- [ ] [low] [fe-onboarding] connect_screen.dart 405-501: manual-entry actions are stacked `TextButton.icon`s with only 4-8px gaps, giving cramped, inconsistent tap targets and weak hierarchy -> group into consistently spaced outlined buttons (min 48dp) with a clear primary action.
- [ ] [low] [fe-onboarding] connect_screen.dart 377-404: the connection error banner is themed but not announced -> add `Semantics(liveRegion: true, label: 'Connection error')` so assistive tech reads dynamic errors.
- [ ] [low] [fe-onboarding] home_screen.dart 48-59: connected icon uses `Colors.green.shade600` and status has no Semantics -> use a themed token and add `Semantics(label: 'Connected')`.

## Audit pass 2 — 2026-11-19 (new findings)
- [ ] [medium] [fe-app] All screens: progress indicators have no accessible label — bare `CircularProgressIndicator`/`LinearProgressIndicator` at main.dart 167-170, stats_screen.dart 124, notes_tab.dart 227, diary_tab.dart 133, alarms_tab.dart 182, time_tab.dart 247, security_tab.dart 168, dashboard_screen.dart 398, connection_tab.dart 253, providers_tab.dart 110, apps_tab.dart 418 and the many save/login/test spinners -> add a shared labelled progress widget in `lib/reuseable_widgets/` (fe-ux can author it) and adopt it, or wrap each in `Semantics(label: 'Loading…', liveRegion: true)`. (fe-ux has now authored `LoadingIndicator` in `lib/reuseable_widgets/loading_indicator.dart` — labelled live region, themed colours, determinate %, circular/linear + compact inline variant. Per-screen adoption remains with each owning dept.)
- [ ] [medium] [fe-app] Dynamic status text changes without a live region: connect_screen.dart 275-282 (`_detectStatus`: 'Scanning common ports…' / 'Connecting…'), providers_tab.dart 104-113 ('Testing Provider...'), time_tab.dart 272-288 ('Saving...') -> wrap in `Semantics(liveRegion: true, label: <status>)` so assistive tech announces progress.
- [ ] [low] [fe-dashboard] dashboard_screen.dart 383-386: context-dialog close `IconButton` has no tooltip/Semantics label -> add `tooltip: 'Close'`.
- [ ] [low] [fe-dashboard] dashboard_screen.dart 390-417: context dialog's loading state (bare spinner + 'Loading context...') and empty state (bare 'Context is empty' Text) are unlabelled and offer no guidance -> use the shared labelled progress widget and `EmptyState`.
- [ ] [low] [fe-settings] apps_tab.dart 370-379,425-436: the 'Details' `TextButton` is forced to `minimumSize: Size.zero` + `shrinkWrap`, and the configure/delete `IconButton`s use `visualDensity.compact`, all giving sub-48dp tap targets -> keep a 48dp minimum for every icon/text action.
- [ ] [low] [fe-settings] model_management_screen.dart 229-235, notes_tab.dart 252-254, alarms_tab.dart 209-212: destructive/cancel `IconButton`s (delete note, delete model, cancel alarm) have no tooltip or Semantics label -> add tooltips and semantic labels to all icon-only actions.
- [ ] [medium] [fe-settings] settings_screen.dart 314-372: `_editContextWindow`/`_editPastActions` call `_showSuccess('…updated')` unconditionally after `await _updateAgentField()`, but that helper swallows errors and already shows an error SnackBar — a failed save shows both 'Failed' and 'Success' toasts -> have `_updateAgentField` return `bool` and only show success when it succeeds.
- [ ] [low] [fe-settings] settings_screen.dart 670-688: the sidebar collapse toggle `InkWell` is only 44px tall (under the 48dp target) -> raise it to at least 48dp.
- [ ] [low] [fe-settings] time_tab.dart 226-235: the ratio `Slider` has no `label`/Semantics, so its value is never announced (the value only appears in a sibling `Text`) -> add `label:` or `Semantics(value: …)` to the slider.
- [ ] [low] [fe-settings] diary_tab.dart 106-127: the 'Clear' filter button is gated on `_dateCtrl.text.isNotEmpty`, but the `TextField` has no `onChanged → setState`, so the affordance only appears/disappears on an unrelated rebuild (e.g. tapping Filter) -> add `onChanged: (_) => setState(() {})` to the date field.
- [ ] [low] [fe-settings] provider_form_screen.dart 273-277, connect_screen.dart 336-346: password/API-key fields use `obscureText` with no way to reveal the value -> add a visibility-toggle `IconButton` with a tooltip/Semantics label.
- [ ] [low] [fe-onboarding] connect_screen.dart 429-446: the Port field hint ('8000') disagrees with the app's default backend port 4464 (main.dart 21) -> correct the hint to 4464 so the first manual guess matches the real default.

## Audit pass 3 — 2026-11-19 (new findings)
- [ ] [medium] [fe-app] All screens: raw `TextStyle(fontSize: 11/12/13/14)` literals are used instead of `textTheme` tokens throughout dashboard (agent_card 90,131,152,171; dashboard_screen 239-240,436), stats_screen (226,228,318,322,377,402-403) and most settings tabs -> replace with `bodySmall`/`bodyMedium`/`labelLarge` etc. so type scales with the app theme and the OS text-scaling setting.
- [ ] [medium] [fe-settings] settings_screen.dart 401-406: `_linkModel` calls `_showSuccess('Model linked')` unconditionally after `await _updateAgentField(...)`, but that helper swallows errors and already shows an error SnackBar — a failed link shows both 'Failed' and 'Success' (same pattern as the pass-2 `_editContextWindow` finding) -> have `_updateAgentField` return `bool` and gate the success toast on it.
- [ ] [medium] [fe-settings] time_tab.dart 186-204: `_buildEpochPicker` is an `InkWell` with no `Semantics(button: true)`, tooltip or announced value, so screen-reader and keyboard users cannot identify or activate the date picker -> add `Semantics(button: true, label: label, value: _formatEpoch(controller.text))` or use a real `TextButton`.
- [ ] [medium] [fe-settings] settings_screen.dart 694-705,742-775: `_SidebarItem` is only ~40dp tall (10px vertical padding + 20px icon) and its selected state is conveyed by container colour alone, with no `Semantics(selected: ...)` -> give each item a 48dp minimum height and a `Semantics(selected: ..., label: ...)` label.
- [ ] [low] [fe-dashboard] stats_screen.dart 402,434,472: `_infoRow` labels and both chart track backgrounds use `Colors.grey` / `Colors.grey.withValues(alpha: 0.15)` instead of `colorScheme.onSurfaceVariant` / `surfaceContainerHighest`, so tracks are nearly invisible on dark surfaces -> use semantic colour roles.
- [ ] [low] [fe-dashboard] stats_screen.dart 146-169: the horizontal period `FilterChip` row has no scroll affordance, the chips use raw `fontSize: 13`, and the selected period is not announced -> use `textTheme.labelLarge` and add `Semantics(selected: ...)` / tooltips to the chips.
- [ ] [low] [fe-dashboard] dashboard_screen.dart 434-437: the context `SelectableText` uses a hardcoded `TextStyle(fontSize: 13, height: 1.5)` -> use `textTheme.bodyMedium`.
- [ ] [low] [fe-dashboard] agent_card.dart 108-112,127-133: the model reference and "CW:" metadata override `textTheme.bodySmall` with hardcoded `fontSize: 12` / `11` -> drop the overrides and let the theme drive type.
- [ ] [low] [fe-settings] providers_tab.dart 25-39,51-55 / models_tab.dart 152-155 / agents_tab.dart 34-49: empty states are a bare `Text` with no icon, and the leading active-state icons use colour alone (`Colors.green`/grey) with no `Semantics` -> adopt the shared `EmptyState` and label the status icons.
- [ ] [low] [fe-settings] apps_tab.dart 383-384,438-442: "No agents to install on" uses `Colors.grey`, and the install `IconButton` (`Icons.download`) has no tooltip/Semantics label -> use `onSurfaceVariant` and add a tooltip.
- [ ] [low] [fe-settings] notes_tab.dart 202-204,249-251 / diary_tab.dart 73-75 / alarms_tab.dart 156-158,196-199: the "No agents available" empty states are bare `Text`, the note edit `IconButton` and the alarm leading/status icon have no accessible labels -> use `EmptyState`, add tooltips and `Semantics`.
- [ ] [low] [fe-settings] security_tab.dart 297-300: the database-encryption `Switch` has no `Semantics` label (its label is a sibling `Text`) -> wrap it in `Semantics(label: 'Encryption Enabled', value: dbEncrypted ? 'on' : 'off')`.
- [ ] [low] [fe-settings] model_management_screen.dart 158-172 / settings_screen.dart 429-445: "No models configured" / "No diary entries" dialogs are bare `Text` empty states -> adopt the shared `EmptyState`.
- [ ] [low] [fe-settings] connection_tab.dart 286-289: the passkey `SelectableText` hardcodes `fontSize: 11` -> use `textTheme.bodySmall` with a monospace font family.

## Reusable widgets (this dept)
- [x] [medium] [fe-ux] error_with_retry.dart: error icon used hardcoded `Colors.amber`, message used an untinted default `TextStyle` (ignored dark mode and text theme), and the state had no Semantics -> themed via `colorScheme`/`textTheme`, used `Icons.error_outline`, and added a labelled live-region `Semantics` (fixed this run).
- [x] [low] [fe-ux] shimmer_widget.dart 44-50: base/highlight colours are hardcoded `Colors.grey.shade200/800/50/700` instead of `colorScheme.surfaceContainer*` -> derive from the theme for correct light/dark shimmer contrast. (Fixed this run: stops now come from `surfaceContainerHigh/Low` in light and `surfaceContainerLow/Highest` in dark, keeping the highlight brighter than the base in both themes.)
- [x] [low] [fe-ux] qr_scanner_screen.dart 63-66: camera-error icon uses hardcoded `Colors.red` and the error state has no Semantics -> use `colorScheme.error` and add a labelled live-region `Semantics`. (Fixed this run: icon uses `colorScheme.error` inside `ExcludeSemantics`, message uses `textTheme.bodyMedium`/`onSurface`, and the state is wrapped in `Semantics(liveRegion: true, label: 'Camera error')`.)
- [x] [medium] [fe-ux] All screens (system): bare progress indicators had no accessible label and ignored the ambient theme -> added `lib/reuseable_widgets/loading_indicator.dart` exposing `LoadingIndicator`: a single labelled `Semantics` live region (dynamic `label`, determinate percentage in `value`), `ExcludeSemantics` visuals, themed `colorScheme.primary`/`surfaceContainerHighest` colours, optional visible caption, and circular / linear / compact-inline variants. (Fixed this run; per-screen adoption remains with each owning dept — see audit pass 2.)
- [x] [low] [fe-ux] qr_scanner_screen.dart 37-53 (pass 3): torch and camera-flip `IconButton`s had no tooltip/Semantics label -> added `tooltip: 'Toggle torch'` and `tooltip: 'Switch camera'`, which double as their accessible labels. (Fixed this run.)
- [x] [medium] [fe-ux] error_with_retry.dart 44-49 (pass 3): the retry `FilledButton.icon` relied on the Material 3 default 40dp height, below the 48dp minimum tap target -> set `minimumSize: const Size(64, 48)`. (Fixed this run.)
- [x] [medium] [fe-ux] shimmer_widget.dart 24-34,56-77 (pass 3): the shimmer ticker and sweeping gradient ran even with the OS "reduce motion" (`disableAnimations`) accessibility setting enabled -> the animation controller is now started in `didChangeDependencies`, paused when reduce motion is on, and a static themed placeholder is rendered instead. (Fixed this run.)
