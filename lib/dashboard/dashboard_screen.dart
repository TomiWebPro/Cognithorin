import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import 'agent_world_screen.dart';
import 'package:flutter/services.dart';
import '../services/api_service/api_client.dart';
import '../services/api_service/agent_service.dart';
import '../services/api_service/runtime_service.dart';
import '../services/api_service/models.dart';
import '../services/backend_service.dart';
import '../services/cache_service.dart';
import '../services/data_preloader.dart';
import '../orbit/orbit_choices.dart';
import '../orbit/orbit_screen.dart';
import '../reuseable_widgets/app_selectable_text.dart';
import '../reuseable_widgets/app_snack_bar.dart';
import '../reuseable_widgets/detail_row.dart';
import '../reuseable_widgets/error_with_retry.dart';
import '../reuseable_widgets/shimmer_widget.dart';
import '../reuseable_widgets/state_announcer.dart';
import '../settings/settings_screen.dart';
import '../theme/experimental_mode.dart';
import '../theme/theme.dart';
import 'agent_card.dart';
import 'friendly_error.dart';
import 'look_header.dart';
import 'stats_screen.dart';

class DashboardScreen extends StatefulWidget {
  final ApiClient apiClient;
  final BackendConnectionService backendService;
  final VoidCallback onDisconnect;

  const DashboardScreen({
    super.key,
    required this.apiClient,
    required this.backendService,
    required this.onDisconnect,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  // The initial load awaits a single `/agents/runtime` request. ApiClient bounds
  // each request at 60s, so a backend that answers the connection probe but then
  // stalls on that endpoint keeps the plain DashboardShimmer up for a full
  // minute with no Retry or RefreshIndicator on the loading state (both live on
  // the *loaded* body, which is not built while `_loading` is true) — the only
  // escape is a Settings/Stats/disconnect tap in the app bar. Stats already
  // bounds its whole load so a stall lands in `_load`'s catch, which surfaces
  // ErrorWithRetry (with Retry) for the no-data case. Bound the dashboard load
  // the same way so a stall becomes a retryable error in place instead of an
  // unrecoverable, minute-long shimmer. The fetch is best-effort and Retry
  // re-fetches, so a timeout here costs one extra tap.
  static const _loadTimeout = Duration(seconds: 30);

  // `AgentService.updateAgent` has no timeout of its own (it rides ApiClient's
  // 60s bound). A backend that answers the dashboard's runtime probe but then
  // stalls on the status PUT left the card's busy spinner — which replaces the
  // status menu while the change is in flight — spinning for that full minute
  // with no feedback. The card looks hung and unresponsive, and a second tap
  // is ignored by the `_busyAgentIds` guard, so the user has no in-place way to
  // tell whether the change is still happening or to retry it. Bound the write
  // so a stall resolves into the existing catch's "Operation Failed" dialog in
  // a reasonable time; `finally` clears the busy flag on every outcome, so a
  // bounded failure stays recoverable through the card's status menu. Uses only
  // the dialog/spinner already on this screen — no new widget needed.
  static const _statusTimeout = Duration(seconds: 15);

  /// Minimum height for the disconnect confirmation actions. The dialog
  /// density rendered Cancel/Disconnect 32 px tall — below the 44 px touch
  /// target the rest of the dashboard uses.
  static const double _dialogActionHeight = 44;

  late final RuntimeService _runtimeService;
  late final AgentService _agentService;
  final DataCache _cache = DataCache.instance;
  List<AgentRuntime> _runtimes = [];
  bool _loading = true;
  bool _contextDialogOpen = false;
  String? _error;
  // Agent ids whose pause/resume request is still in flight. A Set keeps
  // concurrent toggles on *different* cards independent while making repeat
  // taps on the same card no-ops until the first request settles.
  final Set<String> _busyAgentIds = {};
  // Monotonic tick shared by runtimes fetches and local status changes. A fetch
  // captures it when it starts; a status change captures it when the optimistic
  // value is set (after incrementing). Comparing the two tells us whether a
  // fetched snapshot was taken *before* a change — and may therefore still
  // carry the pre-change status — even when that fetch's response lands after
  // the change's PUT has already settled.
  int _statusTick = 0;
  // Target status of each local change that no fetch started *after* the change
  // has confirmed yet, together with the tick at which the change was
  // registered. A refresh GET that started before the change can be processed
  // by the backend before the status PUT but have its response land after the
  // PUT succeeded; without the tick its stale pre-change value would be written
  // straight back to the card and cache once the change was no longer "in
  // flight". The override therefore lives until a fetch that started after the
  // change lands (see [_applyPendingStatuses]), not merely until the PUT ends.
  final Map<String, ({String status, int tick})> _pendingStatuses = {};

  // Refresh can be triggered from three places: the app-bar button, the empty
  // state's Refresh button, and pull-to-refresh. None of them had a busy state
  // or a re-entry guard, so repeated taps launched several concurrent
  // `/agents/runtime` fetches at once. Each one re-applied optimistic statuses
  // ([_applyPendingStatuses]), wrote the cache and raised its own failure
  // SnackBar — so a single stalled/tapped refresh could produce several stacked
  // error bars and let an older response overwrite a newer one. Keep exactly
  // one refresh in flight and disable the two buttons while it runs, mirroring
  // the per-agent [_busyAgentIds] guard. Pull-to-refresh keeps its own spinner;
  // the guard simply makes an already-running refresh a no-op.
  bool _isRefreshing = false;

  // Monotonic tick for data fetches (distinct from the status-write [_statusTick]
  // above). A load is bounded with `Future.timeout`, which resolves the future
  // at the deadline but does NOT cancel the underlying HTTP request (ApiClient's
  // own bound is 60s). A load that timed out into ErrorWithRetry can therefore
  // answer seconds later — after the user tapped Retry, or after a session
  // change started a fresh load — and its older snapshot would pass the session
  // check in [_dropStaleFetch] and overwrite the newer data (and dismiss its
  // shimmer/error). [_load] always bumps this tick, and an explicit [_refresh]
  // bumps it too when content (not the shimmer) is mounted so it supersedes a
  // concurrent [_refreshInBackground] instead of letting that older fetch land
  // afterwards and clobber the fresh result (or post a stale failure SnackBar).
  // A superseded fetch is dropped; a refresh tapped during the shimmer leaves
  // the in-flight load's tick alone so that load still clears `_loading`.
  // Mirrors the existing stale-fetch guards; no new widget.
  int _fetchGeneration = 0;

  // The app-bar Stats/Settings buttons push routes asynchronously: the await
  // spans the entire lifetime of the pushed route, so a second tap delivered
  // before the next frame rebuilds the button (onPressed is evaluated at build
  // time, exactly like the connect/login paths guarded in connect_screen.dart)
  // pushes a *second* copy of the same route. Popping then reveals an identical
  // Settings/Stats screen still stacked underneath — a navigation loop the user
  // has to unwind tap by tap. Worse for Settings: each pushed route's return
  // runs the post-pop cleanup below, so two returns invalidate
  // `dashboard:runtimes` twice and start two `_load()` fetches, each of which
  // can raise its own refresh-failure SnackBar and race over the same list.
  // A synchronous flag per route keeps one copy of *that* route in flight, and
  // its cleanup stays outside the flag's try/finally so the route that *is*
  // open always gets its monitoring restart and refetch.
  //
  // The two destinations carry SEPARATE flags on purpose. A single shared flag
  // also rejected a tap on the *other* button while the first push was still
  // pending (same frame, before the new route covers the app bar): tapping
  // Stats then Settings, or Settings then Stats, silently dropped the second
  // intent with no feedback — the button simply did nothing. The two screens
  // are independent full routes, so opening both is harmless (Navigator stacks
  // them normally) and a legitimate tap is never swallowed. Mirrors the
  // per-action guards used everywhere else in this file. Plain fields (no
  // setState) so they catch same-frame taps and are safe to clear on a disposed
  // State.
  bool _isNavigatingStats = false;
  bool _isNavigatingSettings = false;
  // The read-only Agent World observer is a third independent full route. Its
  // own guard keeps a same-frame second tap from stacking two observers while
  // leaving Stats/Settings taps untouched (see the two guards above).
  bool _isNavigatingAgentWorld = false;

  // The agent-card tap (detail) and app-bar Disconnect button also push modal
  // routes, but unlike Stats/Settings they had no re-entry guard at all. Their
  // `onPressed`/`onTap` callbacks are evaluated at build time, so a second tap
  // delivered before the next frame rebuild reaches the handler while the first
  // `showDialog` is still opening: two identical dialogs end up stacked. Closing
  // the top one reveals an identical one still underneath — a navigation loop
  // the user must unwind tap by tap (and, for Disconnect, two confirmations for
  // one destructive action). The context dialog already has its own
  // [_contextDialogOpen] guard for exactly this reason; apply the same single
  // synchronous guard to these two remaining dialog entry points. It is a plain
  // field (not a setState-driven busy flag) so it catches even same-frame taps,
  // and clearing it in `finally` needs no `mounted` check — a disconnect can
  // dispose this screen while a dialog route is up, and writing a plain field
  // on a disposed State is safe (as in [_openStats]/[_openSettings]).
  bool _isDialogOpen = false;
  // A failed status PUT reports through its own "Operation Failed" dialog. It
  // used to share [_isDialogOpen] with the card-detail / Disconnect dialogs to
  // avoid stacking modals, but that made the failure *silent* in a reachable
  // case: a status change is fire-and-forget, so the user can tap a card and
  // open its detail dialog while the PUT is still in flight; when the PUT then
  // fails, the shared guard is already held by the detail dialog, so the catch
  // bailed out and never reported the error. The optimistic status is rolled
  // back either way, so the user just saw their change quietly revert behind
  // the dialog with no explanation — a dead-end with no indication of *why*.
  // Give the error dialog its own guard so an unrelated open dialog cannot
  // suppress it; a dedicated guard still prevents two simultaneous status
  // failures from stacking identical "Operation Failed" dialogs. Uses only the
  // AlertDialog already built below — no new widget.
  bool _isErrorDialogOpen = false;
  // The Disconnect confirmation's confirm button pops the dialog *and* calls
  // the host's disconnect callback from an `onPressed` evaluated at build time.
  // [_isDialogOpen] guards opening the dialog, not the button inside it, so a
  // second tap delivered before the pop/rebuild reaches the still-mounted
  // button: `Navigator.pop(ctx)` runs twice (the second pop can target the
  // route *below* the dialog) and `widget.onDisconnect()` fires twice. Hold a
  // dedicated synchronous flag on the confirm action so a same-frame second
  // tap is a no-op, matching the re-entry guards on every other dialog/nav
  // entry point here. It resets in `finally` so a later Disconnect tap after a
  // Cancel (or a connection change that popped the dialog) still works. Uses
  // only the AlertDialog already built below — no new widget.
  bool _isDisconnectConfirmed = false;
  // The dismiss actions of the three inline AlertDialogs below — "Operation
  // Failed" OK, Disconnect Cancel, and the agent-detail Close — call
  // `Navigator.pop(ctx)` directly from an `onPressed` evaluated at build time.
  // The context dialog's close button needed the same guard (see
  // [_AgentContextDialogState._close]): every one of these dialogs is pushed on
  // top of this dashboard, which is the app's *home* route, so a same-frame
  // second tap delivered before the first pop settles still reaches the
  // still-mounted button. The second `Navigator.pop` then targets the route
  // below the dialog — the dashboard itself — leaving the app on a blank screen
  // with no way back (and, on a deactivating dialog context, asserting in debug).
  // The `_isDialogOpen`/`_isErrorDialogOpen` flags guard *opening* a dialog, not
  // the buttons inside it, so they stay set throughout this window and cannot
  // help here. Hold a dedicated synchronous flag per button from the first tap
  // until its dialog route closes; each is cleared on the dialog's completion
  // path so a later dialog is still dismissable. Plain fields (no setState), so
  // clearing them on a disposed State is safe. Uses only the buttons on screen.
  bool _isErrorDialogClosing = false;
  bool _isDisconnectCancelling = false;
  bool _isDetailDialogClosing = false;

  // Identity (URL + authenticated token) of the session [_runtimes] describe.
  // A background token recovery (`_tryRecover`) swaps the token in place and
  // notifies listeners without ever leaving `connected`, so main.dart's home
  // gate keeps this screen mounted and only a fingerprint change reveals that
  // the list now belongs to a different session. Without a baseline, a swap
  // with no visible error leaves the previous backend's agents on screen
  // indefinitely — stale data with no indication and no way to notice. Mirrors
  // the stats screen's `_dataSessionFingerprint`.
  String? _dataSessionFingerprint;

  /// Identity (URL + authenticated token) reported by the live backend
  /// service. This value is volatile: `tryConnect` repoints `currentUrl` to its
  /// candidate at the start of every (re)connect attempt and leaves it there on
  /// failure, and `isConnected` is false during the `connecting`/`failed`
  /// states. Use this ONLY to detect a committed session swap in
  /// [_onBackendChanged], which runs on exactly those notifications.
  String _sessionFingerprint() =>
      '${widget.backendService.currentUrl}|${widget.backendService.token}';

  /// Identity of the *committed* session this screen's data belongs to.
  ///
  /// The ApiClient's base URL and token are written only on a successful
  /// hand-off (startup restore, main.dart's genuine-flip listener, or a
  /// reconnect route's own `onConnected`) and are deliberately left untouched
  /// by a rejected probe. That makes them the authoritative source for a fetch
  /// baseline and its stale check. Using the live [BackendConnectionService]
  /// getters instead misfires on a rejected Settings → Reconnect: `tryConnect`
  /// repoints `currentUrl` to the candidate and leaves the service in `failed`
  /// with our still-valid token, and main.dart *ignores* that transient state
  /// (keeping this dashboard mounted on the original backend). A fetch for the
  /// unchanged session then completed with a mismatched service fingerprint,
  /// was dropped as "stale", and left a misleading "Connection changed … Tap
  /// Retry" error that Retry could never clear until the health monitor healed
  /// the rejected attempt. Compare against the committed identity instead, so
  /// only a real session swap (new URL/token) or a genuine disconnect (no
  /// token) invalidates a fetch. Mirrors the app bar's connected-URL label,
  /// which already reads the ApiClient for the same reason. No new widget.
  String _committedSessionFingerprint() =>
      '${widget.apiClient.baseUrl}|${widget.apiClient.token}';
  bool _isSessionCurrent(String fingerprint) =>
      widget.apiClient.token != null &&
      fingerprint == _committedSessionFingerprint();

  /// Whether a fetch with [generation] is still the most recent one. A load
  /// that lands after a newer load started must not apply its result — the
  /// session is unchanged, so [_dropStaleFetch] alone cannot detect it.
  bool _isFetchCurrent(int generation) => generation == _fetchGeneration;

  /// Discard a fetch that started before a session swap instead of letting it
  /// write its result into the visible list.
  ///
  /// Guarding only the `dashboard:runtimes` cache write (as this screen used to
  /// do) is not enough: the very next `setState` still assigned the stale
  /// response to [_runtimes], so backend A's agents were rendered under backend
  /// B's session while the cache correctly stayed empty. Worse,
  /// [_dataSessionFingerprint] had already advanced to the new session by the
  /// time the stale response landed, so `_onBackendChanged` saw no change and
  /// could never self-heal the list — only a manual pull-to-refresh fixed it.
  /// Mirror the stats screen's `_dropStaleFetch`: reject the whole result before
  /// any in-memory swap or cache write, and when it was the fetch driving the
  /// shimmer, leave a retryable error so the current session can be loaded in
  /// place (a session swap with no fingerprint baseline does not start a fresh
  /// load on its own). Force/background refreshes keep their existing content.
  bool _dropStaleFetch(String fingerprint) {
    if (_isSessionCurrent(fingerprint)) return false;
    if (mounted && _loading) {
      setState(() {
        _loading = false;
        // Stamp the committed session, not the volatile service value: the
        // mismatch that brought us here may be only a rejected reconnect's
        // candidate URL, and a later heal must still be recognised as the same
        // session (see [_committedSessionFingerprint]).
        _dataSessionFingerprint = _committedSessionFingerprint();
        _error =
            tr('Connection changed while loading agents. Tap Retry to load the current session.');
      });
    }
    return true;
  }

  /// Fetch the dashboard's runtimes, with a guarded fallback for backend drift.
  ///
  /// `RuntimeService.getAllRuntimes` parses `/agents/runtime` with bare
  /// `as int?` / `as String?` casts. A version-skewed backend that encodes a
  /// count as a JSON float (`3.0`), a timestamp as a number, or a list element
  /// that is not an object throws a TypeError *inside* that parse, before any
  /// data reaches this screen. `_load` then shows ErrorWithRetry, whose Retry
  /// reissues the identical request against the identical payload and throws
  /// identically — a permanent dead-end with no way back. The stats screen
  /// already guards its own payloads this way (`_jsonInt`/`_jsonNum`), and this
  /// screen already bypasses `RuntimeService.getAgentContext`'s String cast for
  /// the context dialog (see [_viewContext]); mirror both here. The typed
  /// service stays the fast path — only when its parse throws (a bad cast or a
  /// malformed body, see below) do we fetch the raw list and parse it with
  /// tolerant readers that default wrong-typed values instead of throwing. No
  /// new widget: the existing shimmer/error/empty states render the recovered
  /// list as usual.
  ///
  /// The fallback itself can still throw. `ApiClient.getList` casts the decoded
  /// response body to `List<dynamic>` (or to `Map<String, dynamic>` when an
  /// encryption key is configured), so a top-level shape drift that the
  /// field-level readers below cannot see — a 200 response whose body is an
  /// object/error envelope, or a plaintext list while the client expects an
  /// encrypted envelope — makes `getAllRuntimes` throw the *same* TypeError
  /// the fallback then reissues. Left unguarded, the fallback rethrows and
  /// `_load`'s Retry loops forever on the identical payload: a dead-end even
  /// though recovery is possible by degrading to the refreshable empty state.
  /// Catch only parse/shape errors from the re-issued call; a genuine API
  /// failure (non-2xx ApiException) still propagates to `_load`'s error state.
  ///
  /// The *typed* call can also fail with [FormatException], not just [TypeError]:
  /// `RuntimeService.getAllRuntimes` goes through `ApiClient.getList`, whose
  /// `jsonDecode(response.body) as List<dynamic>` throws on a 200 response with
  /// a malformed body (or a malformed decrypted plaintext when an encryption
  /// key is configured) before any field cast in `AgentRuntime.fromJson` runs.
  /// Routing only [TypeError] into the fallback left that shape of drift in
  /// `_load`'s catch, where Retry reissued the identical malformed payload and
  /// threw identically forever — the same permanent ErrorWithRetry dead-end
  /// this fallback exists to prevent, just reached through a different
  /// exception type. Handle [FormatException] on the typed call too by
  /// degrading straight to the refreshable empty state (no agents): the raw
  /// fallback goes through the same `ApiClient.getList`, so a malformed body
  /// fails identically there and a second request could never recover. Either
  /// way one bad response can no longer trap Retry in a loop. No new widget:
  /// the existing empty state with Refresh/pull-to-refresh is the recovery path.
  Future<List<AgentRuntime>> _fetchRuntimes() async {
    try {
      return await _runtimeService.getAllRuntimes().timeout(_loadTimeout);
    } on TypeError {
      try {
        final raw = await widget.apiClient
            .getList('/agents/runtime')
            .timeout(_loadTimeout);
        return raw
            .whereType<Map<String, dynamic>>()
            .map(_guardedRuntime)
            .toList();
      } on TypeError {
        // The raw fetch cannot decode a list either (top-level shape drift).
        // Returning no agents routes to the existing empty state, which has a
        // Refresh button and pull-to-refresh — a reachable recovery path.
        return <AgentRuntime>[];
      } on FormatException {
        // A malformed body is equally unrecoverable by retrying the same URL;
        // degrade to the same refreshable empty state instead of an endless
        // ErrorWithRetry loop.
        return <AgentRuntime>[];
      }
    } on FormatException {
      // A malformed body on the typed call (jsonDecode in ApiClient.getList)
      // throws before any field cast, so the raw fallback above is never
      // reached. It would decode the same body the same way — return the empty
      // list here so Retry/degradation stays reachable instead of reissuing an
      // identical payload that can only throw again.
      return <AgentRuntime>[];
    }
  }

  /// Build one [AgentRuntime] from a raw `/agents/runtime` entry with tolerant
  /// field reads. Defaults match the model constructors' defaults, so a drifted
  /// value degrades to a sensible empty/default rather than a crash. This is
  /// the fallback path of [_fetchRuntimes] only — normal payloads still take the
  /// typed service parse unchanged.
  static AgentRuntime _guardedRuntime(Map<String, dynamic> json) {
    final a = _rawMap(json['agent']);
    return AgentRuntime(
      agent: AgentRecord(
        id: _rawInt(a, 'id'),
        agentId: _rawString(a, 'agent_id') ?? '',
        name: _rawString(a, 'name') ?? '',
        contextWindow: _rawInt(a, 'context_window') ?? 1000000,
        modelRef: _rawString(a, 'model_ref'),
        backupModelRef: _rawString(a, 'backup_model_ref'),
        maxPastActions: _rawInt(a, 'max_past_actions') ?? 2000,
        agentCanChangeMaxPastActions: _rawBool(
          a,
          'agent_can_change_max_past_actions',
          false,
        ),
        showContextWindow: _rawBool(a, 'show_context_window', true),
        showNotes: _rawBool(a, 'show_notes', true),
        showDiary: _rawBool(a, 'show_diary', true),
        showTime: _rawBool(a, 'show_time', true),
        status: _rawString(a, 'status') ?? 'active',
        createdAt: _rawString(a, 'created_at'),
        updatedAt: _rawString(a, 'updated_at'),
      ),
      recentActions: [
        for (final m in _rawMapList(json['recent_actions']))
          RecentAction(
            role: _rawString(m, 'role') ?? '',
            summary: _rawString(m, 'summary') ?? '',
            content: _rawString(m, 'content') ?? '',
            createdAt: _rawString(m, 'created_at'),
          ),
      ],
      notes: [
        for (final m in _rawMapList(json['notes']))
          RuntimeNote(
            noteId: _rawString(m, 'note_id') ?? _rawString(m, 'id') ?? '',
            title: _rawString(m, 'title') ?? '',
            content: _rawString(m, 'content') ?? '',
            createdAt: _rawString(m, 'created_at'),
          ),
      ],
      notesCount: _rawInt(json, 'notes_count') ?? 0,
      diaryCount: _rawInt(json, 'diary_count') ?? 0,
      latestDiary: _rawString(json, 'latest_diary'),
      alarmsCount: _rawInt(json, 'alarms_count') ?? 0,
      alarms: [
        for (final m in _rawMapList(json['alarms']))
          AlarmRecord(
            id: _rawString(m, 'id') ?? _rawString(m, 'alarm_id') ?? '',
            agentId: _rawString(m, 'agent_id') ?? '',
            alarmTime:
                _rawString(m, 'alarm_time') ?? _rawString(m, 'time') ?? '',
            timeType: _rawString(m, 'time_type') ?? 'agent',
            message: _rawString(m, 'message') ?? '',
            triggered: _rawBool(m, 'triggered', false),
            createdAt: _rawString(m, 'created_at'),
          ),
      ],
      openTabs: [
        for (final m in _rawMapList(json['open_tabs']))
          TabRecord(
            tabId: _rawString(m, 'tab_id') ?? '',
            appId: _rawString(m, 'app_id') ?? '',
            tabLabel: _rawString(m, 'tab_label') ?? _rawString(m, 'label'),
            isPersistent:
                _rawBool(m, 'is_persistent', false) ||
                _rawBool(m, 'persistent', false),
          ),
      ],
      installedAppsCount: _rawInt(json, 'installed_apps_count') ?? 0,
      enabledAppsCount: _rawInt(json, 'enabled_apps_count') ?? 0,
      contextWindow: _rawInt(json, 'context_window') ?? 1000000,
    );
  }

  static Map<String, dynamic> _rawMap(Object? value) =>
      value is Map<String, dynamic> ? value : const <String, dynamic>{};

  static String? _rawString(Map<String, dynamic> json, String key) {
    final value = json[key];
    return value is String ? value : null;
  }

  /// Coerce an int or an integer-valued, finite double to int; default anything
  /// else to null. A drifted `1e999` decodes to infinity, whose `toInt()` throws
  /// UnsupportedError and would reintroduce the very dead-end this helper
  /// exists to prevent — so non-finite values default out too.
  static int? _rawInt(Map<String, dynamic> json, String key) {
    final value = json[key];
    if (value is int) return value;
    if (value is double && value.isFinite) return value.toInt();
    return null;
  }

  static bool _rawBool(Map<String, dynamic> json, String key, bool fallback) {
    final value = json[key];
    return value is bool ? value : fallback;
  }

  static List<Map<String, dynamic>> _rawMapList(Object? value) => value is List
      ? value.whereType<Map<String, dynamic>>().toList()
      : <Map<String, dynamic>>[];

  /// Re-apply optimistic status changes to a freshly fetched list.
  /// A refresh started before a status PUT can be processed by the backend
  /// before that PUT (and carry the *old* server value) yet have its response
  /// land after the PUT succeeded and the card was confirmed. Writing that
  /// stale list straight to the cache and [_runtimes] visibly reverted the card
  /// to the old status and reseeded the cache with it — even though the user
  /// had already been told the change worked. [fetchTick] is the shared tick
  /// captured when this request started; for any agent whose change was
  /// registered later, force the target status onto the fetched snapshot.
  ///
  /// Once a request that started *after* the change lands with data reflecting
  /// it, the override is no longer needed and is dropped. Keeping it alive that
  /// long (rather than clearing it when the PUT settles in [_setAgentStatus])
  /// is what covers the late-landing snapshot; dropping it on a post-change
  /// fetch lets later refreshes reflect genuine server-side changes again.
  void _applyPendingStatuses(List<AgentRuntime> runtimes, int fetchTick) {
    if (_pendingStatuses.isEmpty) return;
    for (final r in runtimes) {
      final pending = _pendingStatuses[r.agent.agentId];
      if (pending == null) continue;
      if (fetchTick < pending.tick) {
        // This request predates the change: its snapshot can still hold the
        // pre-change status, so re-apply the target before it is cached/shown.
        r.agent.status = pending.status;
      } else {
        // A post-change request landed with data that reflects the new status;
        // the override has done its job and must not mask later real changes.
        _pendingStatuses.remove(r.agent.agentId);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _runtimeService = RuntimeService(widget.apiClient);
    _agentService = AgentService(widget.apiClient);
    widget.backendService.addListener(_onBackendChanged);
    _load();
    _prefetchSettings();
  }

  @override
  void dispose() {
    widget.backendService.removeListener(_onBackendChanged);
    super.dispose();
  }

  void _onBackendChanged() {
    if (!mounted) return;
    // A 401 from any API call sets `_error` and shows the full-screen error
    // state. In response, BackendConnectionService.onUnauthorized runs
    // `_tryRecover`, which swaps in a fresh token but never leaves
    // `connected` — so main.dart's home gate never swaps this screen away and
    // nothing here clears the error. Without this listener the dashboard stays
    // on an authentication error even though the session is healthy again, a
    // dead-end the user can only escape by manually tapping Retry. When a
    // notification arrives with a live connection, clear the stale error and
    // refetch so the dashboard self-heals. main.dart's connection listener is
    // registered first and invalidates the cache on a changed session
    // fingerprint, so `_load` does a real fetch instead of reusing a snapshot
    // from the failed (pre-recovery) session.
    //
    // A background token recovery (or an in-place session migration) also
    // reaches here with a live connection but *no* error: `_tryRecover` swaps
    // the token in place and never leaves `connected`, so main.dart's home gate
    // keeps this screen mounted and only the fingerprint below reveals that
    // [_runtimes] now belong to a different session. Without detecting it, the
    // previous backend's agent list stays on screen with no indication it is
    // stale. The stats screen already refetches on the same swap; mirror it
    // here. main.dart's listener runs first and invalidates the process-wide
    // cache on the fingerprint change, so the refetch below is a real fetch
    // rather than a cached snapshot from the previous session.
    if (!widget.backendService.isConnected) return;
    final fingerprint = _sessionFingerprint();
    final sessionChanged =
        _dataSessionFingerprint != null &&
        fingerprint != _dataSessionFingerprint;
    if (!sessionChanged && _error == null) return;
    if (sessionChanged) {
      // A different session owns none of the current list. Drop it (and the
      // matching cache entry, in case main.dart's invalidation was skipped)
      // so a failed refetch surfaces ErrorWithRetry instead of silently keeping
      // another backend's agents. For a same-session error heal, leave the list
      // in place so a transient failure degrades to the last good data.
      _runtimes = [];
      _cache.invalidate('dashboard:runtimes');
      // In-flight status changes belong to the *old* session. Clear their
      // optimistic overrides and busy flags before the refetch below: the
      // refetch calls [_applyPendingStatuses], which would otherwise re-apply
      // a previous backend's optimistic status to the new session's cards (a
      // value the old backend may never have confirmed). The in-flight
      // [_setAgentStatus] calls also skip their UI hand-off once they see the
      // changed fingerprint, so these maps must not outlive the swap.
      _pendingStatuses.clear();
      _busyAgentIds.clear();
    }
    _error = null;
    _dataSessionFingerprint = fingerprint;
    // Defer the refetch until after this frame. On an in-place reconnect
    // (Settings → Connection → Reconnect to a *different* backend), tryConnect
    // swaps the service's URL/token and emits `connected` synchronously, while
    // the pushed route's own onConnected — the only code that repoints the
    // ApiClient for a no-flip reconnect (main.dart deliberately does not, see
    // its _onConnectionChanged) — runs only after tryConnect's await resumes,
    // i.e. in a microtask. Refetching from this listener right now captured the
    // new session's fingerprint but issued getAllRuntimes() through the ApiClient
    // still aimed at the previous backend; that backend answered with *its*
    // agents, which _dropStaleFetch accepted (the service already reports the
    // new fingerprint) and we cached/ displayed as the new session's data — a
    // stale list with no indication. By the next frame the await has resumed and
    // onConnected has repointed the ApiClient, so the deferred load fetches the
    // correct backend. Mirrors main.dart's post-frame pop after a connection
    // flip; the mounted guard covers a disconnect that disposes this screen in
    // between. No new widget is needed — the existing shimmer/error/empty states
    // cover the one-frame gap.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _prefetchSettings() async {
    // This runs fire-and-forget from initState, so it can still be in flight
    // when the session changes underneath it: an explicit Disconnect/Reconnect,
    // or an in-place token swap from an unauthorized recovery. main.dart's
    // connection listener invalidates the whole cache at that moment, but when
    // these writes finally land they repopulate the process-wide DataCache with
    // the *previous* session's providers/agents/apps — the cache is keyed only
    // by names like `settings:agents`, with no notion of which backend produced
    // them. A Settings screen opened under the new session then takes its
    // cached fast-path and renders another backend's data with no way to tell
    // it is stale. Remember the session that started this prefetch and, if it
    // is no longer current (or we are disconnected) when the writes finish,
    // drop exactly the entries this prefetch can have written. Mirror
    // main.dart's _prefetchDashboard guard, but invalidate only the settings
    // groups (not invalidateAll) so a fresh `dashboard:runtimes` snapshot that
    // a concurrent _load may have written is left untouched. Use the committed
    // identity so a rejected reconnect's transient candidate URL cannot make a
    // still-live prefetch look stale and drop the current session's settings
    // cache (see [_committedSessionFingerprint]).
    final fingerprint = _committedSessionFingerprint();
    // This runs fire-and-forget from initState, so there is no caller awaiting
    // it to catch a thrown error. DataPreloader swallows its own request
    // failures today, but the cache writes it performs (and Future.wait's
    // aggregation in preloadSettingsData) can still throw — a platform/cache
    // error, or any future change to the preloader. Without a guard here that
    // error escapes as an unhandled async exception: a red overlay on top of a
    // fully booted, working dashboard, for an optimisation the user never
    // asked for. Settings fetches its own data and has its own error state, so
    // a missed prefetch only costs one extra request and must never break the
    // connect → dashboard hand-off. Mirror main.dart's _prefetchDashboard guard.
    try {
      final preloader = DataPreloader(widget.apiClient);
      await preloader.preloadSettingsData();
      if (!_isSessionCurrent(fingerprint)) {
        // Drop exactly the entries this prefetch can have written, using their
        // real cache keys (`settings:<group>`), so the next Settings screen
        // fetches from the current session instead of restoring another
        // backend's providers/agents/apps. These were previously
        // `invalidateGroup('providers'|'agents'|'apps')` calls, which silently
        // removed nothing: DataCache.invalidateGroup matches a *key prefix*
        // (`providers:`), but DataPreloader stores these entries under
        // `settings:providers` / `settings:agents` / `settings:apps` — the
        // group name is only a TTL selector passed to `set(..., group:)`.
        // A late prefetch from the old session could therefore reseed those
        // keys after main.dart's swap-time invalidateAll and have them shown
        // under the new session with no staleness indication. Exact-key
        // invalidate calls (as used by the other session guards here) fix the
        // race while leaving any fresh `dashboard:runtimes` snapshot intact.
        _cache.invalidate('settings:providers');
        _cache.invalidate('settings:agents');
        _cache.invalidate('settings:apps');
      }
    } catch (_) {
      // Best-effort only: the screens fetch their own data on a miss.
    }
  }

  Future<void> _load() async {
    // `_load` is also called by `_openSettings` after its pushed route pops.
    // Disconnecting from within Settings swaps the app's home away from this
    // screen (disposing it) and pops that route, so by the time the awaited
    // push returns this State can be unmounted. Bail out before the first
    // `setState` to avoid "setState() called after dispose()".
    if (!mounted) return;

    // Supersede any still-in-flight load whose timeout already surfaced
    // ErrorWithRetry. Its late response must not overwrite this load's result.
    final generation = ++_fetchGeneration;

    final cached = _cache.get<List<AgentRuntime>>('dashboard:runtimes');
    if (cached != null) {
      setState(() {
        _runtimes = cached;
        _loading = false;
        // A foreground fetch can fail (setting `_error`) while the fire-and-
        // forget preloader populates this cache entry moments later. When Retry
        // then lands here with usable cached data, leaving `_error` set keeps
        // the error widget on screen even though there is data to show — a
        // dead-end, since the background refresh swallows its own failures and
        // never clears it. Applying the snapshot means the error is resolved.
        _error = null;
      });
      // The cache is only populated for the current session (main.dart
      // invalidates it on every fingerprint change), so this snapshot's
      // session is the one live now. Stamp the committed identity: a rejected
      // reconnect can repoint the live service URL without swapping the
      // session (see [_committedSessionFingerprint]).
      _dataSessionFingerprint = _committedSessionFingerprint();
      _refreshInBackground();
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });
    final fingerprint = _committedSessionFingerprint();
    // Capture the tick before the await: a status change registered after this
    // point must be re-applied even if this response lands once the PUT settles.
    final fetchTick = _statusTick;
    try {
      // Bound the whole load (mirroring StatsScreen's `_fetchStats().timeout`)
      // so a backend that stalls on this endpoint resolves into the catch's
      // retryable error instead of holding the shimmer open until ApiClient's
      // own 60s timeout fires. Retry calls `_load` again, so this costs one tap.
      final runtimes = await _fetchRuntimes();
      if (!mounted) return;
      // A newer load (Retry, session change, settings return) started while
      // this one was in flight. Its result is authoritative; a late response
      // from a previously timed-out load must not overwrite it or clear its
      // shimmer/error. See [_fetchGeneration].
      if (!_isFetchCurrent(generation)) return;
      // A Reconnect / token swap may have invalidated the cache while this
      // request was in flight. Drop the whole result when it belongs to the
      // previous session — not just its cache write — so a late response can
      // neither reseed a cleared cache nor overwrite [_runtimes] with another
      // backend's agents (see [_dropStaleFetch]).
      if (_dropStaleFetch(fingerprint)) return;
      // Keep any local status change registered after this request started
      // from being reverted by its (pre-change) snapshot, even when the change's
      // PUT has already settled by the time this response lands.
      _applyPendingStatuses(runtimes, fetchTick);
      _cache.set('dashboard:runtimes', runtimes, group: 'runtimes');
      _dataSessionFingerprint = fingerprint;
      setState(() {
        _runtimes = runtimes;
        _loading = false;
        // A stale fetch's [_dropStaleFetch] can land after a fresh load has
        // started and left a retryable error behind. A successful load resolves
        // that error, so clear it here (the stats screen does the same in
        // `_applyPeriod`).
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      // A superseded load's failure must not raise a SnackBar or write an error
      // over a newer load that is already resolving the state.
      if (!_isFetchCurrent(generation)) return;
      // The session can also change while a failing fetch is in flight. Drop
      // it (and clear the shimmer with a retryable error) instead of writing
      // the previous session's failure onto the current screen.
      if (_dropStaleFetch(fingerprint)) return;
      // A no-cache refetch — e.g. returning from Settings after a status change
      // invalidated the cache — can fail transiently while a perfectly usable
      // agent list is still in memory. Writing `_error` here made `build` swap
      // that list (and its status/detail/context actions) for a full-screen
      // ErrorWithRetry, leaving Retry as the only way back even though the data
      // on hand is still valid. Mirror `_refresh`/`_refreshInBackground`: keep
      // the list visible and surface a non-blocking SnackBar so the user knows
      // it may be stale and can pull-to-refresh or tap Refresh to try again.
      // Reserve the full-screen error for the genuine no-data case (initial
      // load and Retry from that error, where `_runtimes` is empty).
      if (_runtimes.isNotEmpty) {
        // Clear any retryable error a concurrent stale fetch left behind:
        // keeping the list visible is only meaningful if build is not showing
        // ErrorWithRetry over it.
        setState(() {
          _loading = false;
          _error = null;
        });
        AppSnackBar.show(
          context,
          message: tr('Could not refresh agents — {0}', [friendlyFetchError(e)]),
          kind: AppFeedback.error,
        );
      } else {
        setState(() {
          _loading = false;
          // Surface a short, actionable message instead of the raw exception
          // (`TimeoutException after ...`, a socket error, etc.), which reads
          // like a crash in the full-screen ErrorWithRetry. The Retry button
          // there stays the single recovery path. See friendlyFetchError.
          _error = friendlyFetchError(e);
        });
      }
    }
  }

  Future<void> _refreshInBackground() async {
    final generation = _fetchGeneration;
    final fingerprint = _committedSessionFingerprint();
    final fetchTick = _statusTick;
    try {
      // Bound this refresh the same way `_load` bounds the initial fetch. This
      // runs on the cached fast-path, so a backend that answers the probe but
      // stalls on /agents/runtime otherwise leaves a stale — or wrongly empty —
      // list on screen for ApiClient's full 60s before the catch's SnackBar
      // appears. A 30s timeout surfaces it promptly so the user can pull-to-
      // refresh / tap Refresh instead of trusting a misleading view. The catch
      // keeps the current content mounted and needs no new widget.
      final runtimes = await _fetchRuntimes();
      // A newer load started while this background refresh was in flight; its
      // result is authoritative, so drop this one (see [_fetchGeneration]).
      if (!_isFetchCurrent(generation)) return;
      // A session swap while this background refresh is in flight must discard
      // the whole result — cache write *and* the visible list — or the previous
      // backend's agents take over the new session's dashboard (see
      // [_dropStaleFetch]). `_loading` is false on the cached fast-path, so this
      // leaves the current content mounted instead of raising an error.
      if (_dropStaleFetch(fingerprint)) return;
      // This refresh is fired from the cached fast-path in `_load`, so it can
      // easily still be in flight when the user changes an agent's status.
      // Re-apply that optimistic status before caching/showing the list — a
      // plain overwrite here used to flip the card back to the old status (and
      // poison the cache with it). The tick keeps the override alive even when
      // this response lands after the status PUT has already settled.
      _applyPendingStatuses(runtimes, fetchTick);
      _cache.set('dashboard:runtimes', runtimes, group: 'runtimes');
      _dataSessionFingerprint = fingerprint;
      if (mounted) setState(() => _runtimes = runtimes);
    } catch (e) {
      // This refresh is what replaces an instantly-shown cached snapshot with
      // live data. Swallowing its failure left stale — or wrongly empty —
      // agents on screen with no indication: an empty cached list rendered
      // "No agents configured" even when the backend had agents and only the
      // refresh failed. Keep the (still interactive) content mounted and
      // surface the failure in a SnackBar, mirroring `_refresh`, so the user
      // knows the list may be stale and can pull-to-refresh / tap Refresh to
      // retry instead of trusting a misleading empty or outdated view.
      if (!mounted) return;
      // A superseded refresh must not raise a failure SnackBar over a newer
      // load that is already resolving the state.
      if (!_isFetchCurrent(generation)) return;
      // Translate the caught error like every other refresh/fetch path on this
      // screen (`_load`, `_refresh`). A hardcoded "showing cached data" said
      // nothing about *why* the refresh failed and was misleading when the
      // cached snapshot was empty — the user could not tell a timeout from an
      // unreachable backend and had no actionable hint to retry. Reuse the
      // shared helper so a stalled/errored background refresh yields a short,
      // consistent message (e.g. "The backend did not respond in time"),
      // surfaced through the themed AppSnackBar like every other feedback on
      // this screen (state is announced, not just shown by colour).
      AppSnackBar.show(
        context,
        message: tr('Could not refresh agents — {0}', [friendlyFetchError(e)]),
        kind: AppFeedback.error,
      );
    }
  }

  /// Pull-to-refresh must actually fetch from the backend before it completes.
  /// Wiring `RefreshIndicator.onRefresh` to [_load] let the cached fast-path
  /// short-circuit: with a cache hit it only kicked off [_refreshInBackground]
  /// (fire-and-forget) and returned immediately, so the refresh indicator
  /// stopped before any request was made and a failed refresh was swallowed
  /// silently — the list looked refreshed but was stale, with no error shown.
  /// Await a real fetch instead so the spinner lives until fresh data arrives.
  /// Keep the existing content mounted (do not touch `_loading` or swap in the
  /// error widget) while the future is pending: replacing the body here would
  /// dispose the RefreshIndicator before `onRefresh` completes. Surface a
  /// failure through a SnackBar, which leaves the list and its pull-to-refresh
  /// reachable for another attempt, mirroring the stats screen's refresh fix.
  Future<void> _refresh() async {
    // Only one refresh at a time (see [_isRefreshing]). Disable the app-bar and
    // empty-state buttons while it runs so the user can see it is in progress;
    // pull-to-refresh keeps its own spinner and simply becomes a no-op here.
    if (_isRefreshing) return;
    if (mounted) setState(() => _isRefreshing = true);
    // Supersede any background refresh fired from `_load`'s cached fast-path so
    // its older response cannot land after this explicit fetch and overwrite
    // the fresh list (or post a "refresh failed" SnackBar over a success).
    // Only bump when content is mounted: during the initial shimmer an in-flight
    // `_load` owns the visible state and must still clear `_loading` when it
    // resolves — bumping here would strand the shimmer with no data applied.
    // That shared generation means a refresh which wins the race against the
    // shimmer-owning load must retire that load on *success* (below), otherwise
    // the older response lands afterwards and clobbers these fresher results.
    final shimmerOwnedByLoad = _loading;
    final generation = shimmerOwnedByLoad
        ? _fetchGeneration
        : ++_fetchGeneration;
    final fingerprint = _committedSessionFingerprint();
    final fetchTick = _statusTick;
    try {
      // `_load` bounds the initial fetch at [_loadTimeout] so a stalled
      // /agents/runtime resolves into a retryable error instead of an
      // unrecoverable minute-long wait. The two refresh paths hit the exact
      // same endpoint, but were left at ApiClient's 60s default: a stall here
      // kept the RefreshIndicator spinner up (and, on the empty state, showed
      // "No agents configured") for a full minute with no in-place feedback.
      // Bound it the same way; the catch already keeps content mounted and
      // surfaces a SnackBar, so Retry stays reachable throughout.
      final runtimes = await _fetchRuntimes();
      // A newer load started during this refresh; its result is authoritative,
      // so drop this one instead of overwriting it (see [_fetchGeneration]).
      if (!_isFetchCurrent(generation)) return;
      // A session swap during a pull-to-refresh must discard the result in full
      // (see [_dropStaleFetch]) rather than swap another backend's agents into
      // the visible list. Refreshing keeps content mounted, so no error is
      // raised here; the session-swap listener's own load drives the new data.
      if (_dropStaleFetch(fingerprint)) return;
      // A status PUT can be in flight while the user pulls to refresh. Keep the
      // optimistic status on the refreshed list instead of reverting the card
      // to the pre-change value the backend returns for that request — even if
      // that PUT settled before this response arrived (see the tick docs).
      _applyPendingStatuses(runtimes, fetchTick);
      _cache.set('dashboard:runtimes', runtimes, group: 'runtimes');
      _dataSessionFingerprint = fingerprint;
      if (!mounted) return;
      setState(() {
        _runtimes = runtimes;
        // The app-bar Refresh button stays enabled during the initial load, so
        // this fetch can land before the shimmer-owning `_load` resolves. Its
        // fresh data was assigned above but the shimmer was still on screen
        // (`_loading` true), so build kept rendering DashboardShimmer over the
        // new list until the older load happened to settle. Clearing the
        // shimmer here shows the freshly fetched agents as soon as they arrive.
        _loading = false;
        _error = null;
      });
      // The shimmer-owning `_load` is still using this generation (it was shared
      // at the top because the load must stay the fallback while the shimmer is
      // up). Now that this refresh has applied newer data and cleared the
      // shimmer, retire that load so its older response cannot land afterwards
      // and overwrite these results — or post a misleading "Could not refresh"
      // SnackBar over them. Only on success: on failure the generation stays
      // untouched so the load still owns clearing the shimmer. No await between
      // this and the `_isFetchCurrent` check above, so the generation is still
      // ours to supersede.
      if (shimmerOwnedByLoad) ++_fetchGeneration;
    } catch (e) {
      if (!mounted) return;
      // A superseded refresh must not raise a failure SnackBar over a newer
      // load that is already resolving the state.
      if (!_isFetchCurrent(generation)) return;
      AppSnackBar.show(
        context,
        message: tr('Could not refresh agents — {0}', [friendlyFetchError(e)]),
        kind: AppFeedback.error,
      );
    } finally {
      // Clear on every outcome — success, failure, a stale-session drop, or a
      // disconnect that disposed this screen mid-fetch — so the buttons never
      // stay disabled and a later retry stays possible.
      if (mounted) setState(() => _isRefreshing = false);
    }
  }

  /// Write an explicit target status chosen from the card's status menu. The
  /// backend has three states (`active`/`paused`/`idle`), so the old
  /// pause/resume boolean could neither express Idle nor avoid overwriting it
  /// on a single tap. [newStatus] is always one of those three values.
  Future<void> _setAgentStatus(String agentId, String newStatus) async {
    final idx = _runtimes.indexWhere((r) => r.agent.agentId == agentId);
    if (idx < 0) return;
    // A second change while the first request is pending used to write the
    // status a second time and start another request. Whichever response
    // arrived last won, so the card could settle on a status the backend never
    // confirmed (and a failed first attempt could raise two error dialogs).
    // Ignore changes for an agent that already has one in flight; other agents
    // remain actionable. Selecting the status already shown is a no-op.
    if (_busyAgentIds.contains(agentId)) return;
    final target = _runtimes[idx];
    final oldStatus = target.agent.status;
    if (oldStatus == newStatus) return;
    // Baseline for the whole change — the success/failure hand-off below AND
    // the cleanup in `finally`. This must be the *committed data session*, not
    // the live BackendConnectionService fingerprint: tryConnect repoints
    // currentUrl to a *candidate* URL at the start of every (re)connect attempt
    // and leaves it there when that attempt fails. A rejected Settings →
    // Reconnect during this PUT therefore makes the service fingerprint look
    // changed even though no session swap happened (main.dart ignores the
    // `failed` state and restores the old URL asynchronously, without
    // notifying listeners). Comparing the hand-off branches against that
    // volatile value made them bail out on the transient mismatch: a confirmed
    // status lost its success cue (and its pending override, so a late
    // pre-change refresh silently reverted the card), and a failed PUT kept an
    // unconfirmed optimistic status with no rollback or error dialog — a
    // dead-end with no explanation. `_dataSessionFingerprint` only advances
    // when a genuine swap is committed to the UI (the session-change listener
    // stamps it after clearing these maps), so it is the correct baseline for
    // all three checks. A real swap means the session-change listener has
    // already dropped the old data and started a fresh load, so the stale
    // hand-off must be skipped in that case.
    final dataFingerprintAtStart = _dataSessionFingerprint;
    // Register the change on the shared tick before any refresh that starts
    // from now on. A fetch that captures this tick or a later one reflects the
    // new status and retires the override; an earlier one must have the target
    // re-applied if its response lands only after this PUT has settled.
    final changeTick = ++_statusTick;
    // A confirmed change keeps its override alive in `finally` (see below), so
    // track whether we reached the success hand-off.
    var statusConfirmed = false;

    setState(() {
      target.agent.status = newStatus;
      _busyAgentIds.add(agentId);
      // Keep the target status, with the tick it was registered at, so a
      // refresh that started before this change can re-apply it even when its
      // response lands after the PUT settles (see [_applyPendingStatuses]).
      _pendingStatuses[agentId] = (status: newStatus, tick: changeTick);
    });

    try {
      await _agentService
          .updateAgent(agentId, {'status': newStatus})
          .timeout(_statusTimeout);
      _cache.invalidate('dashboard:runtimes');
      if (!mounted) return;
      // A genuine session swap during the PUT means this confirmation belongs
      // to the previous backend. Do not write its status into the current
      // session's list or claim success for a change that backend never
      // received; the session-change listener is already refetching the
      // authoritative value. Compare against the committed data-session
      // baseline (not the volatile service fingerprint — see above) so a
      // rejected same-session reconnect still lets a confirmed change hand off
      // normally, including its success cue and pending-status retirement.
      if (_dataSessionFingerprint != dataFingerprintAtStart) return;
      // A refresh that ran during the PUT may have swapped in a fresh list
      // carrying the old value by the time the backend confirms the change.
      // Re-resolve by id (the captured [idx] may be stale) and force the
      // confirmed status so the card agrees with the success message — the
      // mirror of the failure rollback below.
      final confirmedIdx = _runtimes.indexWhere(
        (r) => r.agent.agentId == agentId,
      );
      if (confirmedIdx >= 0) {
        setState(() => _runtimes[confirmedIdx].agent.status = newStatus);
      }
      AppSnackBar.show(
        context,
        message: _statusMessage(newStatus),
        kind: AppFeedback.success,
      );
      statusConfirmed = true;
    } catch (e) {
      // The request can fail after this screen has been disposed — e.g. the
      // user disconnects while the update is in flight, swapping the app's home
      // away from this widget. Guard the optimistic-status revert just like the
      // success path and the rest of the async handlers, otherwise a failed
      // status change throws "setState() called after dispose()".
      if (!mounted) return;
      // Don't roll back a stale optimistic status onto (or raise an error
      // dialog over) a card that now belongs to a different session. The
      // failure came from the previous backend; the current session's real
      // status is being refetched by the session-change listener, so reverting
      // here would corrupt that card with the old backend's value. Compare the
      // committed data-session baseline (not the volatile service fingerprint)
      // so a rejected same-session reconnect still gets its rollback and its
      // "Operation Failed" dialog instead of silently keeping an unconfirmed
      // optimistic status on the card.
      if (_dataSessionFingerprint != dataFingerprintAtStart) return;
      // A background refresh (pull-to-refresh, or returning from Settings)
      // replaces `_runtimes` with a freshly fetched list while this request is
      // in flight, so the captured [idx] is no longer trustworthy: it can now
      // point at a different agent or be out of range, and reverting through it
      // either corrupts another card or throws a RangeError. Resolve the agent
      // again by its stable id, and only roll back the optimistic value if it
      // is still the one we set — a refresh that already reconciled the server
      // state must not be clobbered with a stale local status.
      final currentIdx = _runtimes.indexWhere(
        (r) => r.agent.agentId == agentId,
      );
      if (currentIdx >= 0 && _runtimes[currentIdx].agent.status == newStatus) {
        setState(() {
          _runtimes[currentIdx].agent.status = oldStatus;
        });
      }
      // Surface the failure, but never stack two "Operation Failed" dialogs.
      // [_busyAgentIds] is per-agent on purpose, so status writes on different
      // agents can be in flight at once; when two of them fail around the same
      // time each catch would push its own modal route. Dismissing the top
      // dialog then reveals an identical one still underneath, which the user
      // must clear before the dashboard is usable again — a navigation loop
      // from a single round of taps. The rollback above still runs for every
      // failed change (so no card keeps an unconfirmed status); only the modal
      // presentation is gated. Use a *dedicated* guard rather than the shared
      // [_isDialogOpen]: the status PUT is fire-and-forget, so the user can open
      // an agent's detail dialog (which holds the shared guard) while the PUT
      // is still in flight. Reusing the shared guard then suppressed this error
      // entirely, leaving only a silently reverted status. A dedicated guard
      // keeps the failure reportable over any unrelated open dialog, while
      // still preventing two simultaneous status failures from stacking.
      if (_isErrorDialogOpen) return;
      _isErrorDialogOpen = true;
      // Guard against a thrown `showDialog` too (e.g. a connection change that
      // deactivates this context between the check above and the push), exactly
      // as [_viewContext] does: a synchronous throw would otherwise skip the
      // `.whenComplete` below and leave the guard stuck true, making every later
      // status failure silent. Clear in the catch so recovery stays possible.
      try {
        showDialog(
          context: context,
          builder: (ctx) {
            final colors = Theme.of(ctx).colorScheme;
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              // UX-REVIEW #29: name the dialog's outcome for assistive tech so a
              // failure is never conveyed by the icon's colour alone. "Error:"
              // also tells a screen-reader user this is a failure, not a benign
              // notice. The title and icon are excluded below so this one name
              // is not read out twice (the same pattern as `ResultDialog`).
              semanticLabel: tr('Error: Operation Failed'),
              icon: ExcludeSemantics(
                child: Icon(
                  Icons.warning_amber_rounded,
                  color: colors.error,
                  size: 36,
                ),
              ),
              title: ExcludeSemantics(child: Text(tr('Operation Failed'))),
              // `friendlyFetchError` passes an ApiException's backend `detail`
              // through verbatim, so a verbose validation message can be longer
              // than the dialog's height budget. A bare `Text` here overflowed
              // the AlertDialog at narrow widths / large OS text-scaling and
              // pushed the OK action out of reach — a dead-end with no way to
              // dismiss the failure. Bound it to the dialog width and let it
              // scroll, mirroring the SingleChildScrollView-wrapped error states
              // on this screen. Uses only existing widgets — no new widget.
              content: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Text(friendlyFetchError(e)),
                ),
              ),
              actions: [
                FilledButton(
                  onPressed: () {
                    // Ignore a same-frame second tap on OK (see
                    // [_isErrorDialogClosing]). The first pop is still settling,
                    // so a second one targets the dashboard below this dialog.
                    if (_isErrorDialogClosing) return;
                    _isErrorDialogClosing = true;
                    Navigator.pop(ctx);
                  },
                  child: Text(tr('OK')),
                ),
              ],
            );
          },
        ).whenComplete(() {
          // Clear on every outcome — OK tap, or a connection change that disposed
          // this screen and popped the dialog route. Unconditional on purpose:
          // safe on a disposed State, matching the other dialog guards here.
          _isErrorDialogOpen = false;
          _isErrorDialogClosing = false;
        });
      } catch (_) {
        _isErrorDialogOpen = false;
        _isErrorDialogClosing = false;
      }
    } finally {
      // A genuine session swap can land while this PUT is in flight:
      // `_onBackendChanged` clears both status-tracking maps on a swap (see
      // above), and a fresh status change for the same agent can repopulate
      // them before this now-stale request settles. Removing unconditionally
      // there would clear the *new* session's busy flag — re-enabling a card
      // whose PUT is still in flight — and drop its optimistic override,
      // letting a late pre-change refresh revert the card with no explanation.
      // Detect that case by whether the *data* session actually advanced since
      // this change started, not by comparing the service URL: a rejected
      // Settings → Reconnect repoints currentUrl to the candidate backend
      // without swapping the session, and bailing on that transient mismatch
      // used to skip this cleanup entirely. Because no connection flip occurs,
      // [_onBackendChanged] never runs (it ignores `connecting`/`failed`) and
      // the URL is later restored without a notification, so nothing else
      // cleared the busy flag — the card was left on a permanent spinner with
      // its status menu gone and no way to retry. On a genuine Disconnect this
      // screen is already disposed and the listener cleared the maps, so the
      // guarded setState below is a no-op and skipping the plain-field writes
      // is harmless.
      final dataSessionUnchanged =
          _dataSessionFingerprint == dataFingerprintAtStart;
      // Clear the busy flag on every outcome — success, failure, or a
      // disconnect that disposed this screen mid-request — so the card can
      // never keep a stuck spinner and a later retry stays possible. Guard
      // setState because the early `!mounted` returns above still run this.
      if (mounted && dataSessionUnchanged) {
        setState(() => _busyAgentIds.remove(agentId));
      }
      // Keep the override for a *confirmed* change: a refresh GET that started
      // before it can still land after this PUT settled, and
      // [_applyPendingStatuses] needs the target alive to re-apply it instead
      // of reverting the card the user was told had changed. It is retired when
      // a fetch that started after the change lands. A failed/unconfirmed
      // change drops its override here so the rollback in the catch (or a later
      // refresh) is not masked by a stale target.
      if (dataSessionUnchanged && !statusConfirmed) {
        _pendingStatuses.remove(agentId);
      }
    }
  }

  String _statusMessage(String status) {
    switch (status) {
      case 'paused':
        return tr('Agent paused');
      case 'idle':
        return tr('Agent set to idle');
      default:
        return tr('Agent resumed');
    }
  }

  Future<void> _viewContext(AgentRuntime runtime) async {
    if (_contextDialogOpen) return;
    final a = runtime.agent;
    if (!mounted) return;
    // Set the guard only once we know the dialog can actually be shown, and
    // clear it in `finally` on *every* outcome. It used to be set before the
    // `mounted` check and cleared only by the dialog's `.then`, so two paths
    // left it stuck true forever: the `!mounted` early return, and a thrown
    // `showDialog` (e.g. the context was deactivated mid-tap by a background
    // connection change that swaps this dashboard for the connect screen).
    // With a stuck guard every later "View context" tap is a silent no-op —
    // no dialog, no error — so an agent's context can never be inspected again
    // until the whole screen is rebuilt: a dead-end in navigation. A failed
    // push is not worth surfacing (the dialog simply never opened); clearing
    // the guard below keeps every other card actionable.
    _contextDialogOpen = true;
    try {
      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => _AgentContextDialog(
          agentName: a.name,
          // Pass a provider, not a one-shot Future: the dialog's retry button
          // must issue a fresh request. A pre-built future re-awaits the same
          // completed (failed) result, so retry can never recover.
          //
          // Read the raw backend map through the ApiClient instead of going via
          // RuntimeService.getAgentContext. That helper casts the response's
          // `context` (and `last_updated`) to String before it returns, so if a
          // backend has drifted to a non-string shape the TypeError is thrown
          // *inside the service* — the dialog's `_jsonString` guard never sees
          // the map at all. It then parks on its error state whose Retry reissues
          // the same deterministic cast and can never recover: a dead-end whose
          // only escape is closing the dialog and losing the context view. The
          // raw map leaves the dialog's existing non-string guard, empty state
          // and retryable error state free to do their job. Genuine failures
          // (network, timeout, ApiException) still throw into the dialog's catch
          // and surface its Retry-backed error state as before.
          //
          // Guard the *top-level* response shape too. ApiClient.get casts the
          // whole decoded body with `jsonDecode(...) as Map<String, dynamic>`
          // before returning, so a version-skewed backend (or a proxy/error page
          // served with a 200) that answers with a JSON list or a malformed body
          // throws a TypeError/FormatException here — before the dialog's
          // `_jsonString` field guards can run. That throw lands in `_load`'s
          // catch, where `_error` is set to the raw exception text (a Dart
          // TypeError string reads like a crash) and the error-state Retry
          // reissues the exact same request against the exact same payload,
          // failing identically forever: a permanent dead-end whose only escape
          // is closing the dialog. The dashboard/stats loads already degrade
          // this top-level drift to their refreshable empty state; mirror that
          // here by treating an undecodable body as no context, so the dialog's
          // existing "Context is empty" state with its Refresh button — not a
          // looping Retry — is the recovery path. Transient failures (network,
          // timeout, non-2xx ApiException) are not shape errors and still throw
          // into `_load`'s catch with their Retry-backed error state as before.
          // Uses only the empty state already on this dialog — no new widget.
          load: () async {
            try {
              return await widget.apiClient.get('/agents/${a.agentId}/context');
            } on TypeError {
              return <String, dynamic>{};
            } on FormatException {
              return <String, dynamic>{};
            }
          },
        ),
      );
    } catch (_) {
      // The dialog route failed to open; the guard is reset in `finally`.
    } finally {
      if (mounted) _contextDialogOpen = false;
    }
  }

  Future<void> _openStats() async {
    // Ignore a same-frame second tap while a Stats route is already pending
    // (see [_isNavigatingStats]). The route stays reachable from the app bar as
    // soon as it is popped; this only prevents duplicate copies stacking up. A
    // Settings tap is tracked separately, so it is never dropped by this guard.
    if (_isNavigatingStats) return;
    _isNavigatingStats = true;
    try {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => StatsScreen(
            apiClient: widget.apiClient,
            backendService: widget.backendService,
          ),
        ),
      );
    } finally {
      // Clear on every outcome — a normal pop, or a disconnect that disposed
      // this screen while the route was up — so navigation is never left
      // permanently disabled. Guard-free on purpose: this is a plain field,
      // safe to write on a disposed State.
      _isNavigatingStats = false;
    }
  }

  /// Opens the read-only Agent World observer for the currently loaded agents.
  /// It only *reads* the two endpoint panes (tabs + persisted context); there
  /// are no open/execute/close-tab or command actions on that route.
  Future<void> _openAgentWorld() async {
    if (_isNavigatingAgentWorld) return;
    _isNavigatingAgentWorld = true;
    try {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => AgentWorldScreen(
            apiClient: widget.apiClient,
            agents: _runtimes.map((runtime) => runtime.agent).toList(),
          ),
        ),
      );
    } finally {
      _isNavigatingAgentWorld = false;
    }
  }

  bool _isOrbitOpen = false;

  Future<void> _openOrbit() async {
    if (_isOrbitOpen) return;
    _isOrbitOpen = true;
    try {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => OrbitScreen(apiClient: widget.apiClient),
        ),
      );
    } finally {
      _isOrbitOpen = false;
    }
  }

  Future<void> _confirmDisconnect() async {
    // Ignore a same-frame second tap (see [_isDialogOpen]). Without this guard
    // two confirmation dialogs stack, so one Disconnect tap asks twice and a
    // stray second confirmation drops the session unexpectedly.
    if (_isDialogOpen) return;
    _isDialogOpen = true;
    // The dashboard is the app's home, but the only way to end a session was
    // buried in Settings → Connection. That is an indirect, non-obvious path
    // for a destructive action users expect to reach directly from the connected
    // screen (the retired onboarding HomeContent had exactly such an action).
    // Expose `onDisconnect` here — the same callback main.dart already threads
    // into SettingsScreen — behind a confirmation so a stray tap cannot drop
    // the session. On confirm, disconnect() swaps the app's home back to the
    // connect screen and notifies listeners, which pops any routes pushed on
    // top of this one, so no further navigation is needed here.
    try {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.link_off),
          title: Text(tr('Disconnect')),
          content: Text(
            tr('Are you sure you want to disconnect from the backend?'),
          ),
          // Both actions measured 32 px tall inside the dialog — under the
          // 44 px touch target. A button style's minimumSize is reduced
          // again by the compact dialog density, so pin the layout box
          // itself to 44 px.
          actions: [
            SizedBox(
              height: _dialogActionHeight,
              child: TextButton(
                onPressed: () {
                  // Ignore a same-frame second tap on Cancel (see
                  // [_isDisconnectCancelling]): the first pop is still settling,
                  // so a second one would target the dashboard below this dialog
                  // and leave the app on a blank screen. The flag is cleared in
                  // `finally` once the dialog route has closed.
                  if (_isDisconnectCancelling) return;
                  _isDisconnectCancelling = true;
                  Navigator.pop(ctx);
                },
                child: Text(tr('Cancel')),
              ),
            ),
            SizedBox(
              height: _dialogActionHeight,
              child: FilledButton(
                onPressed: () {
                  // Ignore a same-frame second tap on Confirm: it would pop the
                  // route below this dialog (the first pop is still settling)
                  // and run the destructive disconnect callback twice. See
                  // [_isDisconnectConfirmed]. The flag is cleared in `finally`
                  // below once the dialog route has closed.
                  if (_isDisconnectConfirmed) return;
                  _isDisconnectConfirmed = true;
                  Navigator.pop(ctx);
                  widget.onDisconnect();
                },
                child: Text(tr('Disconnect')),
              ),
            ),
          ],
        ),
      );
    } finally {
      // Clear on every outcome — Cancel, confirm, or a connection change that
      // disposed this screen and popped the dialog route — so the button stays
      // usable. Unconditional on purpose: safe on a disposed State.
      _isDialogOpen = false;
      _isDisconnectConfirmed = false;
      _isDisconnectCancelling = false;
    }
  }

  /// [tab] is the Settings destination to open on: the app-bar button keeps the
  /// default Connection page, while the "No agents configured" call to action
  /// deep-links to [SettingsScreen.agentsTabIndex] so its "create an agent"
  /// instruction matches where the user actually lands (UX-REVIEW #519).
  Future<void> _openSettings({int tab = 0}) async {
    // Ignore a same-frame second tap while a Settings route is already pending
    // (see [_isNavigatingSettings]). Beyond stacking duplicate Settings screens,
    // two returns would each run the cleanup below — double cache invalidation
    // and two racing `_load()` fetches with their own failure SnackBars. A Stats
    // tap is tracked separately, so it is never dropped by this guard.
    if (_isNavigatingSettings) return;
    _isNavigatingSettings = true;
    try {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => SettingsScreen(
            apiClient: widget.apiClient,
            backendService: widget.backendService,
            onDisconnect: widget.onDisconnect,
            initialTabIndex: tab,
          ),
        ),
      );
    } finally {
      // Clear on every outcome so the app-bar button is usable again. The
      // post-pop cleanup below runs after this, for the one route that opened.
      _isNavigatingSettings = false;
    }
    // The Connection tab starts the health monitor on entry but stops it again
    // on dispose. That stop cancels the monitor this screen (or main.dart)
    // started, so simply visiting Settings and coming back leaves the app with
    // no health checks: a later backend drop is never detected, the
    // connection-change listener never fires, and the user is stranded on a
    // dead dashboard with no pop back to the connect screen. Restart monitoring
    // on the way out so connection loss stays detectable.
    //
    // Gate on an authenticated session (a token), not `isConnected`. A failed
    // Settings → Reconnect leaves the service in `failed` with the *original*
    // token still in place (tryConnect never clears it on failure), and main.dart
    // deliberately ignores the transient `failed` state, so the dashboard gate
    // stays open — this screen is still showing a live-looking dashboard. Yet
    // `isConnected` is false there, so the old guard skipped the restart after
    // ConnectionTab.dispose stopped the monitor, leaving that dashboard with no
    // health checks: a later backend drop is never detected and the user is
    // stranded with no pop back to the connect screen. Restart whenever a token
    // is present so the failed-reconnect path heals via the next health probe
    // (a healthy backend restores `connected`, a dead one disconnects and pops).
    // Only a genuine Disconnect clears the token — and that path already called
    // `disconnect()` (which stops monitoring) and swapped the app's home away
    // from this screen, with `_load` below bailing out via its `mounted` guard —
    // so it is excluded without needing an `isConnected` check.
    if (widget.backendService.token != null) {
      widget.backendService.startMonitoring();
    }
    // Settings can add/remove/edit agents, but it only invalidates its own
    // `settings:agents` cache — the `dashboard:runtimes` snapshot we render is
    // left untouched. `_load` would take its cached fast-path here and show the
    // stale list; the follow-up `_refreshInBackground` is fire-and-forget and
    // swallows its own failures, so a transient backend error leaves the old
    // data on screen. When that stale snapshot is empty, `build` renders the
    // empty state, which has no RefreshIndicator — a dead-end with no way to
    // re-fetch. Drop the snapshot so `_load` does a real fetch: fresh agents
    // appear immediately, and a failure surfaces ErrorWithRetry (with Retry)
    // instead of an unrecoverable stale/empty view.
    _cache.invalidate('dashboard:runtimes');
    _load();
  }

  Future<void> _showAgentDetail(AgentRuntime runtime) async {
    // Ignore a same-frame second tap (see [_isDialogOpen]). The card's `onTap`
    // is evaluated at build time, so a double tap before the next frame reaches
    // this handler twice and stacks two identical detail dialogs: closing one
    // reveals the other, which must be dismissed before the dashboard is usable
    // again. Hold the guard for the dialog's whole lifetime so the second tap is
    // dropped no matter how quickly it arrives.
    if (_isDialogOpen) return;
    _isDialogOpen = true;
    try {
      await _presentAgentDetail(runtime);
    } finally {
      // Clear on every outcome — normal close or a connection change that
      // disposed this screen and popped the dialog route. Unconditional on
      // purpose: safe on a disposed State.
      _isDialogOpen = false;
      _isDetailDialogClosing = false;
    }
  }

  /// Present the detail dialog for [runtime]'s agent. Kept separate from
  /// [_showAgentDetail] so the re-entry guard can span the dialog's whole
  /// lifetime without re-indenting its (large) widget tree below.
  Future<void> _presentAgentDetail(AgentRuntime runtime) async {
    final a = runtime.agent;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        // Assistive tech otherwise announced an unnamed dialog and read the
        // decorative `person` glyph as a stray graphic beside the agent name
        // (UX-REVIEW #172). Name the route for the spoken agent and exclude the
        // whole visual title — icon plus visually duplicated name — so the
        // spoken name is heard exactly once, mirroring the error dialog below.
        semanticLabel: tr('Agent {0} details', [a.name]),
        title: ExcludeSemantics(
          child: Row(
            children: [
              Icon(Icons.person, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              // Agent names come from the backend and are unbounded. A bare
              // `Text` as a Row child has no width bound, so a long name at
              // narrow widths or large OS text-scaling overflows the dialog with
              // a RenderFlex error — the same crash `_detailRow` (and the
              // connect card's `_infoRow`) guard against below. Let the name
              // flex and ellipsise so the dialog title can never overflow.
              Expanded(child: Text(a.name, overflow: TextOverflow.ellipsis)),
            ],
          ),
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _detailRow(tr('ID'), a.agentId),
                // The card shows a friendly status label, so keep the detail
                // dialog consistent instead of leaking the raw backend token
                // (`active`/`paused`/`idle`) here. Uses the same shared helper
                // the card does — no new widget needed.
                _detailRow(tr('Status'), AgentCard.statusLabel(a.status)),
                _detailRow(tr('Context Window'), '${a.contextWindow}'),
                // Humanise the backend's internal `provider::model` keys here
                // too, so the detail dialog matches the card's wording instead
                // of printing the raw `openai::gpt-4o-mini` delimiter (UX-REVIEW
                // #523). Both surfaces call the shared AppDisplayLabel formatter,
                // so one concept has one wording app-wide; empty `::` components
                // degrade to a meaningful label instead of a dangling dash. The
                // raw values stay on the model; only labels change.
                if (a.modelRef != null)
                  _detailRow(tr('Model'), AppDisplayLabel.modelRef(a.modelRef)),
                if (a.backupModelRef != null)
                  _detailRow(
                    tr('Backup'),
                    AppDisplayLabel.modelRef(a.backupModelRef),
                  ),
                _detailRow(tr('Past Actions'), '${a.maxPastActions}'),
                // The backend includes `created_at` and `updated_at` on every
                // agent record, and the runtime parser already reads them into
                // the model, but the connected UI never showed them: the only
                // way to tell when an agent was last changed was to leave this
                // screen and inspect it elsewhere. Surface both here so that
                // backend-driven data is reachable from the detail view. Reuse
                // the context dialog's timestamp formatter (same ISO-8601 shape
                // as `last_updated`) so the value reads as a clear date/time
                // with its zone instead of a raw backend string, and skip an
                // absent field rather than showing a misleading placeholder.
                // Only existing widgets/helpers are involved — no new widget.
                if (a.createdAt != null)
                  _detailRow(
                    tr('Created'),
                    _AgentContextDialogState.formatContextTime(a.createdAt),
                  ),
                if (a.updatedAt != null)
                  _detailRow(
                    tr('Updated'),
                    _AgentContextDialogState.formatContextTime(a.updatedAt),
                  ),
                const Divider(),
                _detailRow(tr('Notes'), '${runtime.notesCount}'),
                _detailRow(tr('Diary Entries'), '${runtime.diaryCount}'),
                _detailRow(tr('Active Alarms'), '${runtime.alarmsCount}'),
                _detailRow(tr('Open Tabs'), '${runtime.openTabs.length}'),
                _detailRow(tr('Installed Apps'), '${runtime.installedAppsCount}'),
                _detailRow(tr('Apps Enabled'), '${runtime.enabledAppsCount}'),
                // The backend deliberately includes a short `recent_actions`
                // timeline in every runtime snapshot (and it is already parsed
                // into `AgentRuntime.recentActions`), but the detail dialog only
                // showed a bare "Past Actions" count — there was no way to see
                // *what* an agent had actually been doing without leaving this
                // screen. Surface that backend-driven activity here, alongside
                // the other per-agent details, with an in-place empty state for
                // agents that have not acted yet. Each row is composed from
                // existing Material widgets and follows the overflow-safe text
                // pattern used by the rest of this dialog so unbounded backend
                // summaries/content cannot blow up the layout at narrow widths
                // or large OS text scaling.
                const Divider(),
                Text(
                  tr('Recent Activity'),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 4),
                if (runtime.recentActions.isEmpty)
                  Text(
                    tr('No recent activity'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  )
                else
                  ...runtime.recentActions.map(_activityRow),
                // The backend also includes each agent's notes in every
                // runtime snapshot (`notes`, already parsed into
                // `AgentRuntime.notes` with id/title/content/created_at). The
                // dialog used to reduce them to a bare "Notes" count, so there
                // was no way to see *what* an agent had written down without
                // leaving this screen. Surface the list here alongside the
                // other per-agent details, with an in-place empty state for
                // agents with no notes. Reuse the same overflow-safe row
                // pattern as Recent Activity/Open Tabs so unbounded backend
                // titles/content cannot blow up the layout at narrow widths or
                // large OS text scaling.
                const Divider(),
                Text(tr('Notes'), style: Theme.of(context).textTheme.labelLarge),
                const SizedBox(height: 4),
                if (runtime.notes.isEmpty)
                  Text(
                    tr('No notes'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  )
                else
                  ...runtime.notes.map(_noteRow),
                // The backend also includes each agent's alarms in every
                // runtime snapshot (`alarms`, already parsed into
                // `AgentRuntime.alarms` with id/alarm_time/time_type/message/
                // triggered/created_at). The dialog used to reduce them to a
                // bare "Active Alarms" count, so there was no way to see
                // *which* alarms were set (or whether they had fired) without
                // leaving this screen. Surface the list here with an in-place
                // empty state for agents with no alarms, following the same
                // overflow-safe row pattern as Recent Activity/Notes/Open Tabs
                // so unbounded backend messages cannot blow up the layout.
                const Divider(),
                Text(tr('Alarms'), style: Theme.of(context).textTheme.labelLarge),
                const SizedBox(height: 4),
                if (runtime.alarms.isEmpty)
                  Text(
                    tr('No alarms'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  )
                else
                  ...runtime.alarms.map(_alarmRow),
                // The backend includes each agent's live app tabs in every
                // runtime snapshot (`open_tabs`, already parsed into
                // `AgentRuntime.openTabs`). The detail dialog used to reduce
                // them to a bare "Open Tabs: N" count, so there was no way to
                // see *which* apps/tabs an agent had open without leaving this
                // screen. Surface the tab list here, following the same
                // overflow-safe pattern as Recent Activity, with an in-place
                // empty state for agents that have no tabs open.
                const Divider(),
                Text(
                  tr('Open Tabs'),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 4),
                if (runtime.openTabs.isEmpty)
                  Text(
                    tr('No open tabs'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  )
                else
                  ...runtime.openTabs.map(_tabRow),
                if (runtime.latestDiary != null) ...[
                  const Divider(),
                  Text(
                    tr('Latest Diary'),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 4),
                  // The backend truncates `latest_diary` to ~200 chars, but that
                  // slice is arbitrary prose and can be a single unbreakable
                  // token (a URL, a code snippet, base64). A bare `Text` here has
                  // no width bound of its own and overflows this Column with a
                  // RenderFlex error — red-screening the app the moment the card
                  // is tapped, with no way back — at narrow widths or large OS
                  // text-scaling. Every other backend string in this dialog
                  // (_detailRow, _activityRow, _noteRow, _alarmRow, _tabRow)
                  // ellipsises for exactly this reason; do the same here so the
                  // full text still soft-wraps but an overlong token cannot blow
                  // up the layout. Uses only the Text already on this screen.
                  Text(
                    runtime.latestDiary!,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () {
              // Ignore a same-frame second tap on Close (see
              // [_isDetailDialogClosing]): the first pop is still settling, so
              // a second one would target the dashboard below this dialog and
              // leave a blank screen. Cleared in [_showAgentDetail]'s finally
              // once the dialog route has closed.
              if (_isDetailDialogClosing) return;
              _isDetailDialogClosing = true;
              Navigator.pop(ctx);
            },
            child: Text(tr('Close')),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(String label, String value) {
    // This used to hand-roll a `Row` of two raw `TextStyle(fontSize: 13)` texts
    // (UX-REVIEW #30, part of global #74). The shared [DetailRow] is the
    // dept's single source of truth for this exact shape: both texts come from
    // `textTheme.bodyMedium` (so they follow the app theme and OS text-size
    // setting), the value flexes/soft-wraps so an unbreakable backend UUID or
    // model path cannot throw a RenderFlex overflow at narrow widths, and one
    // `Semantics` node announces a coherent "$label: $value" phrase instead of
    // two disconnected Text nodes. Visible labels/values are unchanged.
    return DetailRow(label: label, value: value);
  }

  IconData _activityIcon(String role) {
    switch (role) {
      case 'user':
        return Icons.person_outline;
      case 'assistant':
        return Icons.smart_toy_outlined;
      case 'system':
        return Icons.settings_outlined;
      default:
        return Icons.bolt_outlined;
    }
  }

  String _activityRoleLabel(String role) {
    switch (role) {
      case 'user':
        return tr('User');
      case 'assistant':
        return tr('Assistant');
      case 'system':
        return tr('System');
      default:
        return role;
    }
  }

  /// Render one `recent_actions` entry from the backend. Both `summary` and
  /// `content` are unbounded strings from the server (content is pre-truncated
  /// to ~200 chars, summary is not), so keep them inside an `Expanded` column
  /// and clip/ellipsise instead of letting a long value widen the row and
  /// overflow the dialog. `created_at` is an ISO-8601 timestamp; format it the
  /// same way the context dialog does so it reads as a plain date/time.
  Widget _activityRow(RecentAction action) {
    final theme = Theme.of(context);
    final role = action.role;
    final summary = action.summary.trim();
    final content = action.content.trim();
    final createdAt = action.createdAt;
    final roleLabel = _activityRoleLabel(role);
    // Prefer the human-readable summary as the headline; fall back to the
    // role label, then a generic label when the backend sends neither.
    final title = summary.isNotEmpty
        ? summary
        : (roleLabel.isNotEmpty ? roleLabel : tr('Action'));
    // Show the raw content only when it actually adds information over the
    // headline, so a backend that repeats the summary in `content` does not
    // render the same text twice.
    final showContent = content.isNotEmpty && content != summary;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(_activityIcon(role), size: 16, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (showContent) ...[
                  const SizedBox(height: 2),
                  Text(
                    content,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (createdAt != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    _AgentContextDialogState.formatContextTime(createdAt),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Render one `notes` entry from the backend runtime snapshot. The record
  /// carries note id/title/content (pre-truncated to ~200 chars) and
  /// `created_at` (see the runtime enrichment in agents_router). Both `title`
  /// and `content` are unbounded backend strings, so keep them in an Expanded
  /// column and ellipsise instead of letting a long value widen the row and
  /// overflow the dialog — the same guard [_activityRow]/[_tabRow] apply.
  Widget _noteRow(RuntimeNote note) {
    final theme = Theme.of(context);
    final title = note.title.trim();
    final content = note.content.trim();
    final createdAt = note.createdAt;
    // Prefer the title as the headline; fall back to the content, then a
    // generic label when the backend sends neither. Show the body only when it
    // actually adds information over the headline.
    final headline = title.isNotEmpty
        ? title
        : (content.isNotEmpty ? content : tr('Note'));
    final showContent = content.isNotEmpty && content != headline;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.sticky_note_2_outlined,
            size: 16,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (showContent) ...[
                  const SizedBox(height: 2),
                  Text(
                    content,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (createdAt != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    _AgentContextDialogState.formatContextTime(createdAt),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Render one `alarms` entry from the backend runtime snapshot. The record
  /// carries id, `agent_id`, `alarm_time`, `time_type`, `message`,
  /// `triggered` and `created_at` (see `batch_list_alarms` in alarm_service).
  /// `message` and `alarm_time` are unbounded backend strings, so keep them in
  /// an Expanded column and ellipsise instead of letting a long value widen the
  /// row and overflow the dialog — the same guard [_noteRow]/[_tabRow] apply.
  /// Fired alarms are shown in a muted style so pending ones stand out.
  Widget _alarmRow(AlarmRecord alarm) {
    final theme = Theme.of(context);
    final message = alarm.message.trim();
    final alarmTime = alarm.alarmTime.trim();
    final timeType = tr(alarm.timeType.trim());
    final createdAt = alarm.createdAt;
    final triggered = alarm.triggered;
    final headline = message.isNotEmpty ? message : tr('Alarm');
    final timeLabel = alarmTime.isNotEmpty
        ? (timeType.isNotEmpty ? '$alarmTime ($timeType)' : alarmTime)
        : timeType;
    final statusLabel = triggered ? tr('Triggered') : tr('Pending');
    final statusColor = triggered
        ? theme.colorScheme.onSurfaceVariant
        : theme.colorScheme.primary;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            triggered ? Icons.alarm_off : Icons.alarm,
            size: 16,
            color: statusColor,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (timeLabel.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    timeLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 2),
                Text(
                  statusLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: statusColor,
                  ),
                ),
                if (createdAt != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    _AgentContextDialogState.formatContextTime(createdAt),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Render one `open_tabs` entry from the backend runtime snapshot. The
  /// record carries `tab_id`, `app_id`, label and the persistent flag (see the
  /// runtime endpoints in agents_router). Both `label` and `app_id` are unbounded
  /// backend strings, so keep them inside an Expanded column and ellipsise
  /// instead of letting a long value widen the row and overflow the dialog —
  /// the same guard [_activityRow] and [_detailRow] apply to backend text.
  /// A persistent tab is marked inline so that bit of backend state is visible
  /// without needing a (not-yet-exposed) persistence toggle.
  Widget _tabRow(TabRecord tab) {
    final theme = Theme.of(context);
    final label = (tab.tabLabel ?? '').trim();
    final appId = tab.appId.trim();
    final persistent = tab.isPersistent;
    final title = label.isNotEmpty ? label : (appId.isNotEmpty ? appId : tr('Tab'));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            persistent ? Icons.push_pin : Icons.open_in_new,
            size: 16,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (appId.isNotEmpty && appId != title) ...[
                  const SizedBox(height: 2),
                  Text(
                    appId,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (persistent)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      tr('Persistent'),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final header = lookHeader(context, [
      for (final r in _runtimes)
        (name: r.agent.name, active: r.agent.status == 'active'),
    ]);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Cognithor'),
            // The connected backend's identity used to live on the onboarding
            // HomeContent screen, which was retired when this dashboard became
            // the connected home. Since then nothing in the primary connected
            // UI showed *which* backend the live session points at: a user
            // juggling dev/prod, or reconnected to a different host via QR,
            // had no on-screen confirmation and had to burrow into
            // Settings → Connection to find out. Surface the live URL here,
            // and keep it to one ellipsised line so a long URL or large OS text
            // scaling can never inflate the app bar and crowd out its actions.
            //
            // Read the URL from the ApiClient, not from
            // `backendService.currentUrl`. BackendConnectionService.tryConnect
            // repoints `currentUrl` to its *candidate* at the start of every
            // connection attempt and deliberately leaves it there on failure.
            // On a rejected Settings → Reconnect the service lands in `failed`
            // with the rejected backend's address, but main.dart intentionally
            // ignores `failed` so this dashboard — and its still-valid session
            // on the *original* backend — stays mounted. main.dart restores the
            // service URL asynchronously, and does not notify on `failed`, so a
            // rebuild in that window (returning from Settings starts a refetch
            // that calls setState here) rendered the rejected host in the
            // connected home. On a self-hosted setup where dev/prod share the
            // admin credentials, that wrong label can send the user to manage
            // the wrong backend with no indication the address changed — a
            // navigation dead-end of its own.
            //
            // ApiClient.baseUrl is only written on a successful hand-off
            // (startup restore, main.dart's genuine-flip listener, or the
            // reconnect route's own onConnected) and is left untouched by a
            // failed probe, so it always describes the authenticated session
            // this dashboard's data belongs to. It is therefore the correct
            // source for the identity shown here. Keep it ellipsised for long
            // URLs / large text scaling.
            Text(
              widget.apiClient.baseUrl,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          // Pull-to-refresh is the only re-fetch path for a *populated* agent
          // list, and it is driven by an overscroll drag gesture. That gesture
          // is unavailable with a mouse on desktop/web (this app targets both),
          // so a stale list there had no way to re-fetch without reopening the
          // app — a dead-end. The empty state already exposes an explicit
          // Refresh button; give the loaded list the same affordance in the app
          // bar. `_refresh` is the exact callback RefreshIndicator uses, so it
          // awaits a real fetch, keeps the list mounted, and surfaces failures
          // in a SnackBar instead of blanking the accessible state.
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: tr('Refresh'),
            // Greyed out while a refresh is in flight (see [_isRefreshing]).
            onPressed: _isRefreshing ? null : _refresh,
          ),
          if (ExperimentalMode.instance.value &&
              OrbitChoices.instance.view == ExperimentalView.orbit)
            IconButton(
              icon: const Icon(Icons.blur_circular),
              tooltip: tr('Orbit'),
              onPressed: _openOrbit,
            ),
          IconButton(
            icon: const Icon(Icons.visibility),
            tooltip: tr('Agent World'),
            onPressed: _openAgentWorld,
          ),
          IconButton(
            icon: const Icon(Icons.bar_chart),
            tooltip: tr('Token Stats'),
            onPressed: _openStats,
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: tr('Settings'),
            onPressed: _openSettings,
          ),
          IconButton(
            icon: const Icon(Icons.link_off),
            tooltip: tr('Disconnect'),
            onPressed: _confirmDisconnect,
          ),
        ],
      ),
      body: StateAnnouncer(
        // The shimmer already owns the "Loading dashboard…" live region;
        // keep this node empty until the swap so it cannot announce twice
        // (UX-REVIEW #446, mirroring the Settings shell's #469 fix).
        message: _loading
            ? ''
            : _error != null
            ? tr('Failed to load dashboard')
            : _runtimes.isEmpty
            ? tr('No agents configured')
            : tr('Dashboard loaded'),
        child: _loading
            ? const DashboardShimmer()
            : _error != null
            // Backend failures are surfaced through friendlyFetchError, but
            // an ApiException's backend `detail` passes through and can still
            // embed a long body (e.g. a verbose validation message). ErrorWithRetry
            // is a non-scrolling Center → Column, so an unbounded message
            // overflows the viewport at narrow widths or large OS text scaling
            // and can push its Retry button off-screen — a dead-end with no
            // way to retry. main.dart already wraps its init error this way;
            // do the same here so Retry always stays reachable.
            ? SingleChildScrollView(
                child: ErrorWithRetry(message: _error!, onRetry: _load),
              )
            : _runtimes.isEmpty
            // The empty state used to be a bare Center with no way to
            // re-fetch: an empty snapshot (e.g. a transient backend
            // hiccup that returned no agents, or agents added from
            // another client) left the user with only "Open Settings".
            // Route that recovery through Settings just to trigger the
            // reload on return is indirect and non-obvious. Give the
            // empty state the same pull-to-refresh as the populated list,
            // plus an explicit Refresh button for discoverability.
            // [_refresh] awaits a real fetch and surfaces failures in a
            // SnackBar, so a retry never blanks the accessible state.
            ? LayoutBuilder(
                builder: (context, constraints) => RefreshIndicator(
                  onRefresh: _refresh,
                  child: SingleChildScrollView(
                    // Always scrollable so the pull gesture works even
                    // though there is no content to scroll normally.
                    physics: const AlwaysScrollableScrollPhysics(),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight,
                      ),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.smart_toy_outlined,
                              size: 64,
                              color: Theme.of(context).colorScheme.outline,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              tr('No agents configured'),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            // UX-REVIEW #519: this CTA used to open
                            // Settings at Connection (index 0) while the
                            // copy told the user to go to Agents — a
                            // partial dead-end where the destination had
                            // to be discovered unaided. `_openSettings`
                            // now deep-links to the Agents tab, so the
                            // instruction and the landing page agree.
                            Text(
                              tr('Create agents in Settings to get started'),
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              icon: const Icon(Icons.settings),
                              label: Text(tr('Open Settings')),
                              onPressed: () => _openSettings(
                                tab: SettingsScreen.agentsTabIndex,
                              ),
                            ),
                            TextButton.icon(
                              icon: const Icon(Icons.refresh, size: 18),
                              label: Text(
                                _isRefreshing ? tr('Refreshing...') : tr('Refresh'),
                              ),
                              onPressed: _isRefreshing ? null : _refresh,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              )
            : Column(
                children: [
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: _refresh,
                      child: ListView.builder(
                        // Pull-to-refresh is the only way to re-fetch agents
                        // from the populated dashboard — the app bar offers
                        // Stats/Settings/Disconnect but no Refresh action. With
                        // a short list (a single card, or a few cards on a tall
                        // display) the content is shorter than the viewport, so
                        // default scroll physics give no overscroll for the
                        // drag: RefreshIndicator never sees the gesture and the
                        // advertised refresh silently does nothing, leaving a
                        // stale agent list with no way to re-fetch — a dead-end
                        // the user cannot escape except by reopening the app.
                        // Always allow scrolling so the pull gesture is
                        // recognized at any content height, mirroring the stats
                        // list and this screen's own refreshable empty state.
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.only(top: 8, bottom: 24),
                        itemCount: _runtimes.length + (header == null ? 0 : 1),
                        itemBuilder: (context, index) {
                          if (header != null && index == 0) return header;
                          final r = _runtimes[index - (header == null ? 0 : 1)];
                          return AgentCard(
                            runtime: r,
                            onStatusChange: _setAgentStatus,
                            onTap: () => _showAgentDetail(r),
                            onViewContext: () => _viewContext(r),
                            isBusy: _busyAgentIds.contains(r.agent.agentId),
                          );
                        },
                      ),
                    ),
                  ),
                  _PageFooter(
                    backendInfo: widget.backendService.backendInfo,
                    backendUrl: widget.backendService.currentUrl,
                  ),
                ],
              ),
      ),
    );
  }
}

/// Quiet page footer that closes the dashboard.
///
/// With a one-agent fleet the card list and its summary ended around a third
/// of the viewport, leaving ~500 px of bare background under them at
/// 1440×900 — the page read as still loading (findings-visual #1). Centring
/// the stack was tried and rejected: it moved the dead band under the app bar,
/// where it looked even more like an unfinished load. A page footer is page
/// chrome, not content: it sits on the viewport floor, states only facts the
/// dashboard already has (the connected backend's name, version and URL), and
/// gives the background a deliberate end without inventing a second world.
class _PageFooter extends StatelessWidget {
  final BackendInfo? backendInfo;
  final String? backendUrl;

  const _PageFooter({this.backendInfo, this.backendUrl});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final version = backendInfo?.version.trim() ?? '';
    final url = backendUrl?.trim() ?? '';
    final label = version.isEmpty
        ? tr('Connected · Cognithor API')
        : tr('Connected · Cognithor API v{0}', [version]);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontSize: 12,
    );
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
      // One line where it fits. The label plus host measures ~346 px inside
      // the 20 px gutters, so from 390 px up it sits on one line. Below that
      // the host used to be dropped entirely (VUX63 §10 kept the line short,
      // but VUX64 §9 then found the endpoint silently missing at 360): the
      // connected URL is world state, and which backend the page is talking to
      // must stay on screen. Narrower widths wrap the host onto a second
      // centred line. The label does not carry a trailing `·` for the wrap
      // (VUX65 §9): a separator left at the end of the first line and nothing
      // after it on the second read as a typo, so the two lines are simply two
      // centred clauses, exactly like the gap-joined pair on one wide line.
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 2,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  color: Color(0xFF2E7D32),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(label, style: style),
            ],
          ),
          if (url.isNotEmpty) Text(url, style: style),
        ],
      ),
    );
  }
}

/// Closing panel for the dashboard list.
///
/// A fleet of one agent left most of the page as a bare gradient with no next
/// step (VUX9-06). This follows the Agent World empty-state pattern — icon,
/// title, one explanatory sentence, actions — and summarizes the statuses
/// already present in the fetched snapshot. It deliberately adds no new
/// backend call and no live claim: the numbers are the same ones rendered on
/// the cards above.
class _AgentContextDialog extends StatefulWidget {
  final String agentName;
  final Future<Map<String, dynamic>> Function() load;

  const _AgentContextDialog({required this.agentName, required this.load});

  @override
  State<_AgentContextDialog> createState() => _AgentContextDialogState();
}

class _AgentContextDialogState extends State<_AgentContextDialog> {
  // `GET /agents/{id}/context` is an ApiClient request bounded only by its
  // 60s default. A backend that answers the dashboard's runtime probe but
  // stalls on this endpoint left this dialog's loading branch up for a full
  // minute with no Retry on that state — the only escape was the close button,
  // which discarded the dialog entirely instead of recovering in place. The
  // dashboard and stats loads are already bounded so a stall lands in their
  // catch and surfaces ErrorWithRetry (with Retry); bound this load the same
  // way. [_retry] issues a fresh request through the same provider, so a
  // timeout becomes a recoverable error in place rather than a dead-end.
  static const _loadTimeout = Duration(seconds: 30);

  String? _content;
  String? _lastUpdated;
  String? _error;
  bool _loading = true;
  // The error-state Retry and empty-state Refresh buttons are built into the
  // dialog tree, so their `onPressed` is evaluated at build time. `_retry` sets
  // `_loading`/`_error` via setState, which schedules a rebuild but does NOT
  // swap the already-built button: a second tap delivered before the next frame
  // still calls `_retry` and starts a second overlapping context request. Two
  // loads then race over the same State, and whichever answers last writes its
  // snapshot (or its error) over the other — the user can land on a stale or
  // wrongly-failed context view with no way to tell. Hold a synchronous guard
  // from the first tap until the load settles (the same pattern used by every
  // other dialog/navigation entry point in this screen), so a same-frame second
  // tap is a no-op. The generation counter additionally drops any response that
  // is no longer the latest one. Uses no new widget — the existing spinner,
  // error and empty states stay exactly as they are.
  bool _isLoadActive = false;
  int _loadGeneration = 0;
  // This dialog is pushed with `barrierDismissible: false` (see [_viewContext]),
  // so the header's close button is its ONLY dismissal path. That button's
  // `onPressed` is evaluated at build time: a second tap delivered before the
  // first pop settles the route still reaches the still-mounted button and calls
  // `Navigator.pop` again. Because this dialog sits on top of the dashboard —
  // the app's *home* route — that second pop takes the dashboard itself off the
  // navigator and leaves the app on a blank screen with no way back (and can
  // assert in debug against the deactivating dialog context). Every other
  // dialog/navigation action on this screen carries a synchronous re-entry
  // guard; the close button alone did not. Hold one here so a same-frame second
  // tap is a no-op. It is a plain field (not a setState-driven busy flag), so it
  // needs no `mounted` check and dies with this State once the dialog is gone.
  // Uses no new widget — just the close button already on this header.
  bool _isClosing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Dismiss this dialog once, ignoring a same-frame second tap (see
  /// [_isClosing]). The guard is deliberately never reset: the pop disposes this
  /// dialog's State, and a dismissal driven from outside (a connection change
  /// popping every route back to the home) disposes it too, so the flag cannot
  /// outlive the button it protects.
  void _close() {
    if (_isClosing) return;
    _isClosing = true;
    Navigator.pop(context);
  }

  /// Start a fresh context request, resetting the result/error first so both
  /// the error-state Retry and the empty-state Refresh issue a new request
  /// instead of re-reading an already-completed (failed or empty) future.
  /// Ignores a same-frame second tap while a load is already in flight (see
  /// [_isLoadActive]); the visible button is disabled only on the next frame.
  void _retry() {
    if (!mounted || _isLoadActive) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    _load();
  }

  /// Read a string from the raw backend context map without a build-time cast.
  ///
  /// `GET /agents/{id}/context` is decoded straight from JSON, and these values
  /// are backend-controlled. A bare `data[key] as String?` throws a TypeError
  /// when a key is present but not a String — e.g. `last_updated` moving from an
  /// ISO-8601 string to a unix-epoch number, or `context` becoming a structured
  /// object. That throw landed in [_load]'s catch and parked the dialog on its
  /// error state; because the error-state Retry re-issues the *same* request
  /// against the same payload, it could never recover — a permanent dead-end
  /// whose only escape was dismissing the dialog and losing the context view.
  /// Treat a non-string value as absent so the existing empty/absent fallbacks
  /// keep the dialog renderable. Mirrors the dashboard detail dialog's
  /// `_jsonString` guard; this State is a separate class, so it carries its own
  /// copy. No new widget is needed.
  static String? _jsonString(Map<String, dynamic> json, String key) {
    final value = json[key];
    return value is String ? value : null;
  }

  Future<void> _load() async {
    // Guard the entry point synchronously: `onPressed` on the Retry/Refresh
    // buttons is evaluated at build time, so a same-frame second tap reaches
    // here even after `_retry`'s setState scheduled the spinner. The flag is
    // set before the first await and cleared in `finally`, so exactly one load
    // is ever in flight for this dialog. This is a plain field (not a
    // setState-driven busy flag), so clearing it in `finally` needs no
    // `mounted` check — a connection change can dispose this dialog mid-load.
    if (_isLoadActive) return;
    _isLoadActive = true;
    // Stamp this load so a response from a superseded request cannot write its
    // snapshot/error over a newer one (mirrors the `_fetchGeneration` guards
    // on the dashboard and stats loads). Only `_load` bumps the counter.
    final generation = ++_loadGeneration;
    try {
      // Each call starts a new request, so the error-state Retry actually
      // re-fetches instead of re-reading an already-failed future. Bound the
      // request so a backend that stalls on this endpoint resolves into the
      // catch's retryable error instead of holding the spinner open until
      // ApiClient's own 60s timeout fires with no in-place recovery.
      final data = await widget.load().timeout(_loadTimeout);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _content = _jsonString(data, 'context') ?? '';
        _lastUpdated = _jsonString(data, 'last_updated');
        _loading = false;
      });
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _error = friendlyFetchError(e);
        _loading = false;
      });
    } finally {
      _isLoadActive = false;
    }
  }

  /// Render a backend context timestamp for the "Last updated" line.
  ///
  /// `GET /agents/{id}/context` reports `last_updated` as a UTC ISO-8601
  /// string, e.g. `2026-11-19T10:30:45.123456+00:00`. The old inline chain
  /// used `replaceFirst(RegExp(r'\..*'), '')`, which stripped everything from
  /// the first dot onward — fractional seconds *and the `+00:00` UTC offset*.
  /// That showed a UTC wall-clock time with no zone marker, so a user outside
  /// UTC read it as local time and judged "when was this updated" hours off.
  /// Drop only the fractional seconds and keep (and label) the zone instead.
  /// Parsing is done on the raw text rather than with `DateTime.parse`, which
  /// would shift the wall-clock time into the device's local zone and make the
  /// same backend value read differently on different devices.
  static String formatContextTime(String? raw) {
    if (raw == null || raw.isEmpty) return '—';
    final text = raw.replaceFirst('T', ' ').replaceFirst(RegExp(r'\.\d+'), '');
    final zone = RegExp(r'(Z|[+-]\d{2}:?\d{2})$').firstMatch(text)?.group(1);
    if (zone == null) return text;
    final label =
        (zone == 'Z' || zone == '+00:00' || zone == '+0000' || zone == '-00:00')
        ? 'UTC'
        : zone;
    return '${text.substring(0, text.length - zone.length).trimRight()} $label';
  }

  @override
  Widget build(BuildContext context) {
    // A bare `Dialog` had no route name, so assistive tech announced an
    // unnamed dialog (UX-REVIEW #309). Name it for the agent whose context it
    // shows. `namesRoute` alone needs no explicit child nodes, so the visible
    // header text and the Close/Retry actions stay individually reachable.
    // The dialog is deliberately not barrier-dismissible (a stray tap outside
    // must not discard loaded context), but Escape is the standard "close this
    // sheet" key and did nothing: ModalRoute only wires Escape through the
    // barrier-tap dismissal path, so with barrierDismissible: false the only
    // way out was the small X. Bind Escape explicitly while keeping the
    // outside tap inert, and give the shortcut host the initial focus so it
    // works without clicking the sheet first.
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          Navigator.of(context).maybePop();
        },
      },
      child: Focus(
        autofocus: true,
        // A bare `Dialog` had no route name, so assistive tech announced an
        // unnamed dialog (UX-REVIEW #309). Name it for the agent whose context it
        // shows. `namesRoute` alone needs no explicit child nodes, so the visible
        // header text and the Close/Retry actions stay individually reachable.
        child: Semantics(
          role: SemanticsRole.dialog,
          namesRoute: true,
          label: tr('Context — {0}', [widget.agentName]),
          child: Dialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 24,
              vertical: 40,
            ),
            // Without this the dialog was a full-width Column: the empty state's
            // expanding Center forced it to ~1543×826 at 1591×908, so three lines of
            // copy floated in ~85 % empty surface. Bound the sheet to a reading
            // size; content still scrolls inside the 480 px cap.
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480, maxHeight: 640),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: Theme.of(context).dividerColor,
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        // Decorative glyph: the adjacent labelled header already
                        // names the pane, so keep it out of the semantics tree
                        // (UX-REVIEW #302) instead of announcing a stray "visibility".
                        ExcludeSemantics(
                          child: Icon(
                            Icons.visibility,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            tr('Context — {0}', [widget.agentName]),
                            // Agent names come from the backend and are unbounded.
                            // `Expanded` bounds the width, but a single unbreakable
                            // name (no spaces) still overflows its box at narrow widths
                            // or large OS text-scaling — the same RenderFlex crash the
                            // agent detail dialog's title and the dashboard cards
                            // already guard against. Ellipsise it here too so a long
                            // name can never inflate this header and push the context
                            // body (with its Retry / Close actions) out of reach.
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          // This dialog is pushed with `barrierDismissible: false`
                          // (see [_viewContext]), so this button is its ONLY dismissal
                          // path. Unlike every other IconButton in this file (the app
                          // bar's Refresh/Stats/Settings/Disconnect all carry tooltips),
                          // it had no label: sighted users got no hover hint that the
                          // glyph closes the dialog, and screen readers announced a
                          // context-free "button" for the one control that can get a
                          // user out of a modal they cannot tap away. A tooltip names
                          // the action for both audiences. Uses only the existing
                          // button — no new widget (UX-REVIEW #62).
                          tooltip: tr('Close context'),
                          onPressed: _close,
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    // UX-REVIEW #403: the spinner -> content/error/empty swap was silent
                    // to assistive technology — "Loading context..." simply unmounted
                    // and nothing announced the outcome. A dedicated StateAnnouncer
                    // sibling speaks the new state while leaving the resolved content's
                    // own controls (SelectableText, Retry/Refresh, Close) fully operable;
                    // an ExcludeSemantics wrapper would strip them from the tree.
                    child: StateAnnouncer(
                      message: _loading
                          ? tr('Loading context…')
                          : _error != null
                          ? tr('Failed to load context')
                          : _content!.isEmpty
                          ? tr('Context is empty')
                          : tr('Context loaded'),
                      child: _loading
                          ? Padding(
                              padding: const EdgeInsets.all(40),
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    // UX-REVIEW #473: an indeterminate spinner loops
                                    // forever regardless of the OS "reduce motion"
                                    // setting. Freeze it to a static in-progress mark
                                    // under reduce motion; the StateAnnouncer above keeps
                                    // the single "Loading context…" live region, so no
                                    // second (or fabricated) progress is spoken.
                                    CircularProgressIndicator(
                                      value: AppMotion.resolvedProgress(
                                        context,
                                        null,
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                    Text(tr('Loading context...')),
                                  ],
                                ),
                              ),
                            )
                          : _error != null
                          // The context request's error can still carry a long
                          // backend message (ApiException detail passes through the
                          // friendly translation) inside a height-bounded Flexible,
                          // so a long message overflows the dialog. Let it scroll so Retry is
                          // never clipped out of reach, matching the dashboard and
                          // stats error states.
                          ? SingleChildScrollView(
                              child: ErrorWithRetry(
                                message: _error!,
                                onRetry: _retry,
                              ),
                            )
                          : _content!.isEmpty
                          // An empty context used to be a bare, non-recoverable
                          // label: an agent whose context had not been generated
                          // yet (or was cleared) left the user with no way to
                          // re-fetch without dismissing and reopening the dialog.
                          // Give the empty state the same in-place refresh the
                          // error state has, so a context generated moments after
                          // the dialog opened can be picked up without losing
                          // the dialog. [_retry] issues a fresh request through
                          // the same provider the error-state Retry uses.
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    tr('Context is empty'),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodyMedium,
                                  ),
                                  const SizedBox(height: 8),
                                  OutlinedButton.icon(
                                    onPressed: _retry,
                                    icon: const Icon(Icons.refresh, size: 18),
                                    label: Text(tr('Refresh')),
                                  ),
                                ],
                              ),
                            )
                          : SingleChildScrollView(
                              padding: const EdgeInsets.all(20),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (_lastUpdated != null)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: Text(
                                        tr('Last updated: {0}', [_AgentContextDialogState.formatContextTime(_lastUpdated)]),
                                        // UX-REVIEW #213/#74: derive the metadata
                                        // size from the text theme (bodySmall)
                                        // instead of a raw fontSize: 11 literal.
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: Theme.of(
                                                context,
                                              ).colorScheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ),
                                  // UX-REVIEW #80/#74: the context body used a
                                  // bare SelectableText with a hardcoded
                                  // `TextStyle(fontSize: 13, height: 1.5)`. The
                                  // shared [AppSelectableText] keeps it
                                  // selectable/copyable but takes its typography
                                  // from the `bodyMedium` text theme token and
                                  // its colour from the ambient ColorScheme, so
                                  // it follows the app theme and OS text scaling.
                                  AppSelectableText(_content!),
                                ],
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
