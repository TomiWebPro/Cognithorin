import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import '../services/api_service/api_client.dart';
import '../services/api_service/stats_service.dart';
import '../services/api_service/models.dart';
import '../services/backend_service.dart';
import '../services/cache_service.dart';
import '../reuseable_widgets/error_with_retry.dart';
import '../reuseable_widgets/shimmer_widget.dart';
import 'friendly_error.dart';

class StatsScreen extends StatefulWidget {
  final ApiClient apiClient;
  final BackendConnectionService backendService;
  const StatsScreen({
    super.key,
    required this.apiClient,
    required this.backendService,
  });

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  late final StatsService _statsService;
  final DataCache _cache = DataCache.instance;
  String _selectedPeriod = '24h';
  static const _allPeriods = ['1h', '3h', '12h', '24h', '7d', 'all'];
  // The initial load awaits three sequential requests. ApiClient bounds each
  // one at 60s, so a backend that answers the connection probe but then stalls
  // on /stats could keep the plain shimmer up for ~180s with no Retry or
  // RefreshIndicator on that state — the user could only back out and reopen.
  // Bound the whole load so a stall lands in `_load`'s catch, which surfaces
  // the existing ErrorWithRetry (with Retry) for the no-data case. The fetch is
  // best-effort and the screens refetch on Retry, so a timeout here costs one
  // extra tap rather than leaving an unbounded, unrecoverable loading screen.
  static const _loadTimeout = Duration(seconds: 30);

  PeriodTokenUsage? _tokenUsage;
  TimingBreakdown? _timing;
  List<_AgentStat> _agents = [];
  // Per-agent timing is a separate backend endpoint (`/stats/timing/by-agent`).
  // It is fetched best-effort alongside the three payloads the screen always
  // needs, so a backend that does not expose it cannot take the whole Stats
  // screen down to ErrorWithRetry.
  List<_AgentTimingStat> _agentTimings = [];
  bool _loading = true;
  String? _error;
  bool _dataFullyLoaded = false;
  // Identity (URL + authenticated token) of the session the in-memory maps
  // below describe. main.dart invalidates the process-wide DataCache when the
  // session changes, but a background token recovery swaps the token in place
  // without flipping `isConnected`, so it does not pop this pushed route. Track
  // the session ourselves so an open Stats screen cannot keep rendering another
  // session's snapshot with no indication it is stale.
  String? _dataSessionFingerprint;
  // A force refresh can be triggered from two places — the app-bar button and
  // pull-to-refresh — with no loading indication or re-entry guard. Repeated
  // taps launched several concurrent stats fetches that each swapped the
  // in-memory maps and wrote the shared cache, so an older response could
  // overwrite a newer one and each failure raised its own SnackBar. Keep one
  // refresh in flight and disable the app-bar button while it runs.
  bool _isRefreshing = false;
  // Monotonic tick for stats loads. `_fetchStats` is bounded with
  // `Future.timeout`, which does not cancel the underlying HTTP requests, so a
  // load that timed out into ErrorWithRetry can still answer later — after a
  // Retry or a session change started a newer load — and its older numbers
  // would pass [_dropStaleFetch] and overwrite the fresh ones. Every load
  // captures the tick before awaiting and drops its result once superseded.
  // Mirrors the dashboard's stale-fetch guards; no new widget needed.
  int _fetchGeneration = 0;
  /// Identity (URL + authenticated token) reported by the live backend service.
  /// Volatile by design: `tryConnect` repoints `currentUrl` to a candidate at the
  /// start of every (re)connect attempt and leaves it there on failure, and
  /// `isConnected` is false during `connecting`/`failed`. Use this ONLY to detect
  /// a committed session swap in [_onBackendChanged], which runs on those
  /// notifications.
  String _sessionFingerprint() =>
      '${widget.backendService.currentUrl}|${widget.backendService.token}';

  /// Identity of the *committed* session these stats belong to.
  ///
  /// The ApiClient's base URL and token are written only on a successful
  /// hand-off and are left untouched by a rejected probe, so they are the
  /// authoritative source for a fetch baseline and its stale check. Comparing
  /// the live [BackendConnectionService] getters instead misfires on a rejected
  /// Settings → Reconnect: `tryConnect` repoints `currentUrl` to the candidate
  /// and leaves the service in `failed` with our still-valid token, while
  /// main.dart ignores that transient state and keeps this Stats route mounted.
  /// A fetch for the unchanged session was then dropped as "stale" and left a
  /// misleading "Connection changed … Tap Retry" error that Retry could not
  /// clear until the health monitor healed the rejected attempt. Only a real
  /// swap (new URL/token) or a genuine disconnect (no token) invalidates a
  /// fetch now. Mirrors the dashboard's equivalent fix; no new widget.
  String _committedSessionFingerprint() =>
      '${widget.apiClient.baseUrl}|${widget.apiClient.token}';

  // main.dart invalidates the process-wide DataCache whenever the session
  // identity changes (explicit Reconnect, or an in-place token swap from an
  // unauthorized recovery). A fetch started before that moment can still be in
  // flight when it happens, so its cache write would land *after* the
  // invalidation and reseed `stats:*` with the previous session's numbers. Gate
  // the in-memory swap, the cache writes and the fingerprint stamp on the
  // committed session that was live when the fetch began, mirroring the
  // dashboard's `_isSessionCurrent` guard.
  bool _isSessionCurrent(String fingerprint) =>
      widget.apiClient.token != null &&
      fingerprint == _committedSessionFingerprint();

  /// Whether a load with [generation] is still the most recent one. A load that
  /// lands after a newer one started must not apply its result — the session is
  /// unchanged, so [_dropStaleFetch] alone cannot detect it.
  bool _isFetchCurrent(int generation) => generation == _fetchGeneration;

  /// Drop a fetch whose session changed while it was in flight and make sure
  /// the screen never stays stuck on its non-recoverable loading state.
  ///
  /// A background unauthorized recovery swaps the token in place without ever
  /// leaving `connected`, so main.dart keeps this pushed route mounted. When
  /// that lands during the *initial* load, the result belongs to the old
  /// session and must be discarded. Previously both call sites did a bare
  /// `return`, leaving `_loading` true forever: `build` then kept rendering
  /// `_buildLoading()`, a plain scroll view with no RefreshIndicator and no
  /// Retry, so the only escape was backing out and reopening Stats.
  /// `_onBackendChanged` cannot heal it either — during an initial load there
  /// is no `_dataSessionFingerprint` baseline and no error, so it returns
  /// early. Leave a retryable error instead so the current session can be
  /// loaded in place (and so a later backend notification heals it).
  bool _dropStaleFetch(String fingerprint) {
    if (_isSessionCurrent(fingerprint)) return false;
    // Only the initial/no-cache load sets `_loading`; a forced refresh keeps
    // its content mounted, so there is no shimmer to clear in that case and
    // the last good snapshot must be left untouched.
    if (mounted && _loading) {
      setState(() {
        _loading = false;
        // Stamp the committed session, not the volatile service value: the
        // mismatch that brought us here may be only a rejected reconnect's
        // candidate URL, and a later heal must still be the same session
        // (see [_committedSessionFingerprint]).
        _dataSessionFingerprint = _committedSessionFingerprint();
        _error =
            tr('Connection changed while loading stats. Tap Retry to load the current session.');
      });
    }
    return true;
  }

  final Map<String, PeriodTokenUsage> _allTokenData = {};
  final Map<String, TimingBreakdown> _allTimingData = {};
  final Map<String, List<_AgentStat>> _allAgentData = {};
  final Map<String, List<_AgentTimingStat>> _allAgentTimingData = {};

  @override
  void initState() {
    super.initState();
    _statsService = StatsService(widget.apiClient);
    widget.backendService.addListener(_onBackendChanged);
    // Mirror the dashboard's cached fast-path: reuse the last snapshot so
    // reopening Stats shows data immediately instead of a blank shimmer, and a
    // transient backend failure degrades to that snapshot instead of a full
    // screen error with no content. main.dart invalidates the whole cache on a
    // genuine connection/session change, so a restored snapshot can only ever
    // belong to the current session. Refresh in the background so a stale
    // snapshot is replaced as soon as fresh data arrives.
    final restored = _restoreFromCache();
    _load(force: restored);
  }

  /// Copy the last cached snapshot into this screen's in-memory maps and apply
  /// it to the selected period. Returns true when usable data was restored.
  /// The cached maps belong to the previous StatsScreen State, so copy their
  /// entries into this State's maps instead of aliasing them — the in-place
  /// `clear()`/`addAll()` a refresh performs would otherwise also wipe the very
  /// cache entry we are falling back to.
  bool _restoreFromCache() {
    final cachedTokens =
        _cache.get<Map<String, PeriodTokenUsage>>('stats:all');
    final cachedTiming =
        _cache.get<Map<String, TimingBreakdown>>('stats:timing');
    final cachedAgents =
        _cache.get<Map<String, List<_AgentStat>>>('stats:agents');
    // Timing-by-agent is optional (older backends may not expose it), so a
    // missing cache entry is fine — only the three core payloads are required
    // for a usable restored snapshot.
    final cachedAgentTiming =
        _cache.get<Map<String, List<_AgentTimingStat>>>('stats:agent_timing');
    if (cachedTokens == null ||
        cachedTiming == null ||
        cachedAgents == null) {
      return false;
    }
    if (cachedTokens.isEmpty &&
        cachedTiming.isEmpty &&
        cachedAgents.isEmpty) {
      return false;
    }
    _allTokenData.addAll(cachedTokens);
    _allTimingData.addAll(cachedTiming);
    _allAgentData.addAll(cachedAgents);
    if (cachedAgentTiming != null) {
      _allAgentTimingData.addAll(cachedAgentTiming);
    }
    _dataFullyLoaded = true;
    // A cache restore belongs to the committed session (the ApiClient), which
    // a rejected reconnect's transient candidate URL cannot change.
    _dataSessionFingerprint = _committedSessionFingerprint();
    _applyPeriod();
    return true;
  }

  @override
  void dispose() {
    widget.backendService.removeListener(_onBackendChanged);
    super.dispose();
  }

  void _onBackendChanged() {
    if (!mounted) return;
    // A 401 from a stats request fires BackendConnectionService.onUnauthorized,
    // which swaps in a fresh token via a background recovery. That recovery
    // never leaves `connected`, so main.dart's home gate does not swap this
    // pushed route away. Two stale states can result, both dead-ends the user
    // could otherwise only escape by manually pulling to refresh:
    //   1. a failed request leaves its auth error on screen even though the
    //      session is healthy again;
    //   2. even when no error was visible, the in-memory maps still describe
    //      the previous session (main.dart invalidated the process-wide cache,
    //      but not this screen's copies), so the screen keeps rendering another
    //      backend's stats with no indication they are stale.
    // On a live connection, refetch whenever the session identity changed or a
    // stale error is showing. Drop the old maps first so a failed refetch
    // surfaces ErrorWithRetry instead of silently keeping the stale snapshot.
    if (!widget.backendService.isConnected) return;
    final fingerprint = _sessionFingerprint();
    // A baseline can be absent: a freshly opened Stats screen whose *first*
    // fetch failed with an auth error has `_error` set but never reached a
    // successful load or cache restore, so `_dataSessionFingerprint` is still
    // null. Requiring a baseline here made this handler return early after a
    // background token recovery, leaving that auth error on screen until the
    // user manually retried — the exact dead-end this listener exists to fix.
    // Only the *swap* check needs a baseline; the error heal does not.
    final sessionChanged = _dataSessionFingerprint != null &&
        fingerprint != _dataSessionFingerprint;
    if (!sessionChanged && _error == null) return;
    _error = null;
    _dataFullyLoaded = false;
    if (sessionChanged) {
      // A different session owns none of the current maps. Drop them so a
      // failed refetch shows ErrorWithRetry rather than silently keeping the
      // previous backend's snapshot. For a same-session error heal, leave them
      // in place so a transient failure degrades to the last good data.
      _allTokenData.clear();
      _allTimingData.clear();
      _allAgentData.clear();
      _allAgentTimingData.clear();
      _tokenUsage = null;
      _timing = null;
      _agents = [];
      _agentTimings = [];
    }
    // Record the session whose data `_load` is about to fetch — whether this
    // was a swap, a same-session error heal, or a fresh screen that had no
    // snapshot at all. Without this, the no-baseline heal would keep a null
    // fingerprint and skip every later session-change heal, stranding the
    // screen on the next stale error.
    _dataSessionFingerprint = fingerprint;
    // Defer the refetch until after this frame, mirroring the dashboard's
    // equivalent listener fix (09dd68e). On an in-place reconnect
    // (Settings → Connection → Reconnect to a *different* backend), tryConnect
    // swaps the service's URL/token and emits `connected` synchronously, while
    // the pushed route's own onConnected — the only code that repoints the
    // ApiClient for a no-flip reconnect (main.dart deliberately does not, see
    // its _onConnectionChanged) — runs only after tryConnect's await resumes,
    // i.e. in a microtask. Refetching from this listener right now captured the
    // new session's fingerprint but issued the four stats requests through an
    // ApiClient still aimed at the previous backend; that backend answered with
    // *its* numbers, which _dropStaleFetch accepted (the service already reports
    // the new fingerprint) and we cached/displayed as the new session's stats
    // with no indication they are stale. By the next frame the await has resumed
    // and onConnected has repointed the ApiClient, so the deferred load fetches
    // the correct backend. A genuine connection flip pops this pushed route via
    // main.dart's post-frame pop, and the mounted guard here covers that case.
    // No new widget is needed — the existing shimmer/error/empty states cover
    // the one-frame gap.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  /// Fetch one core stats payload, degrading a wrong-shaped 200 response to an
  /// empty map instead of throwing.
  ///
  /// `ApiClient.get` decodes the whole body with
  /// `jsonDecode(response.body) as Map<String, dynamic>`, so a version-skewed
  /// backend — or a proxy/error page served with a 200 — that answers one of
  /// the three core endpoints with a JSON list, a different envelope or a
  /// malformed body throws a TypeError/FormatException *before* this screen's
  /// field guards ([_jsonMap], [_jsonInt], [_jsonNum]) ever run. That throw
  /// lands in `_load`'s catch with `_hasLoadedData()` false, and its Retry
  /// reissues the identical request against the identical payload — throwing
  /// identically forever, a permanent dead-end with no stats ever rendered.
  /// Treat an undecodable body as "no data" so the existing per-card empty
  /// states (inside the always-scrollable RefreshIndicator) and the app-bar
  /// Refresh stay reachable. Catch only parse/shape errors: a genuine API
  /// failure (non-2xx ApiException, timeout, unreachable host) must still
  /// propagate to `_load`'s Retry-backed error state. Mirrors
  /// `DashboardScreen._fetchRuntimes` and the agent-context dialog's loader;
  /// no new widget.
  Future<Map<String, dynamic>> _fetchStatsPayload(
    Future<Map<String, dynamic>> Function() fetch,
  ) async {
    try {
      return await fetch();
    } on TypeError {
      return <String, dynamic>{};
    } on FormatException {
      return <String, dynamic>{};
    }
  }

  /// Fetch all three stats payloads in sequence. Kept as a single future so
  /// `_load` can bound the whole load with `.timeout` — a stall on any one
  /// endpoint then resolves the entire load into the catch's retryable error
  /// state instead of holding the shimmer open for the sum of all timeouts.
  Future<(
    Map<String, dynamic>,
    Map<String, dynamic>,
    Map<String, dynamic>,
    Map<String, dynamic>
  )> _fetchStats() async {
    final tokRes = await _fetchStatsPayload(
        () => _statsService.getTokenUsage(periods: _allPeriods));
    final timRes = await _fetchStatsPayload(
        () => _statsService.getTiming(periods: _allPeriods));
    final agentRes = await _fetchStatsPayload(
        () => _statsService.getTokenUsageByAgent(periods: _allPeriods));
    // Timing-by-agent is best-effort: swallow a failure (e.g. a backend that
    // predates `/stats/timing/by-agent`, or a transient error on that one
    // endpoint) so it never costs the user the three core stats payloads. Bound
    // it with its own short timeout as well — otherwise a stalled optional
    // request would trip the caller's 30s outer timeout and fail the *whole*
    // Stats load, which is exactly what "best-effort" must not do.
    final agentTimingRes = await _statsService
        .getTimingByAgent(periods: _allPeriods)
        .timeout(const Duration(seconds: 8),
            onTimeout: () => <String, dynamic>{})
        .catchError((Object _) => <String, dynamic>{});
    return (tokRes, timRes, agentRes, agentTimingRes);
  }

  /// Whether any stats payload is available to render. The [_load] fast path
  /// (and the graceful-degradation check in its catch) must not treat a
  /// completed-but-empty load as usable data: a backend that legitimately
  /// reports no data for any period still sets `_dataFullyLoaded`, and a later
  /// failed refresh then shows ErrorWithRetry with a Retry button. That Retry
  /// calls [_load] with `force: false`, so without this check the fast path
  /// would just re-apply the empty period and clear the error — Retry silently
  /// did nothing, leaving the app-bar Refresh button as the only way to
  /// actually refetch. Requiring real data here makes Retry issue a fresh
  /// request whenever there is nothing on screen.
  bool _hasLoadedData() =>
      _allTokenData.isNotEmpty ||
      _allTimingData.isNotEmpty ||
      // `_load` writes one entry into each of these maps for *every* period on
      // every successful load, even when the backend reported no agents (the
      // value is just an empty list). Testing the map itself with `isNotEmpty`
      // therefore always returned true after the first successful load, no
      // matter how empty the response — which defeated this helper's whole
      // purpose. Retry from the resulting error state then took `_load`'s fast
      // path, re-applied the empty period, cleared the error and never issued
      // a fresh request: a dead-end whose only escape was the app-bar Refresh.
      // Look at the per-period lists instead so a completed-but-empty load is
      // correctly reported as having no usable data, and Retry refetches.
      _allAgentData.values.any((agents) => agents.isNotEmpty) ||
      _allAgentTimingData.values.any((timings) => timings.isNotEmpty);

  /// Read a backend JSON object without a build-time cast. The stats endpoints
  /// are decoded straight from JSON, so every map/string below is
  /// backend-controlled. A wrong-typed value used to throw inside `_load`'s
  /// parse and strand the screen on an error Retry could never clear (see the
  /// parse loop in `_load`). Returning an empty map for a non-object value lets
  /// the existing card-level "No data" states render instead. Mirrors the
  /// dashboard's raw-JSON `_jsonString` guard; no new widget is involved.
  static Map<String, dynamic> _jsonMap(Object? value) =>
      value is Map<String, dynamic> ? value : const <String, dynamic>{};

  /// Read an agent's display name from a raw backend entry. The backend stores
  /// `_name` as the agent's recorded name, falling back to its id, but the id
  /// can be numeric for legacy agents — in which case a missing name leaves a
  /// non-string `_name` in the payload. A bare `as String?` threw a TypeError
  /// and took the whole Stats screen to an unrecoverable ErrorWithRetry; use
  /// the entry's own key (the agent id the backend indexed it under) as the
  /// fallback so the tile always renders with a usable label.
  static String _jsonName(Map<String, dynamic> json, String fallback) {
    final name = json['_name'];
    return name is String && name.isNotEmpty ? name : fallback;
  }

  /// Read a count from a raw backend JSON map without a build-time cast.
  ///
  /// [_jsonMap]/[_jsonName] guard the *shape* of a period payload, but the
  /// values they hand to `PeriodTokenUsage.fromJson` / `TimingBreakdown.fromJson`
  /// are still raw backend maps whose scalar fields those factories cast with
  /// `as int?`. A frontend/backend version skew can encode a count as a JSON
  /// float (`3.0`) or a string, and that cast then throws a TypeError. The
  /// throw lands in `_load`'s catch, which parks a first-load Stats screen on
  /// ErrorWithRetry — and its Retry reissues the exact same request against
  /// the same unchanged payload, so the screen can never recover. Coerce an
  /// int or an integer-valued double to int and default anything else to 0,
  /// so a drifted scalar degrades to the card-level "No data" states instead
  /// of a permanent full-screen error. Mirrors [_jsonMap]/[_jsonName]; no new
  /// widget is involved.
  static int _jsonInt(Map<String, dynamic> json, String key) {
    final value = json[key];
    if (value is int) return value;
    // A drifted backend can send a valid JSON number that decodes to a
    // non-finite double — `1e999` (or an oversized integer literal) parses to
    // `double.infinity`. `double.toInt()` throws UnsupportedError on Infinity
    // and NaN, so the unguarded cast here reintroduced the very first-load
    // dead-end these helpers exist to prevent: the throw lands in `_load`'s
    // catch and Retry reissues the same payload forever. Default a non-finite
    // value to 0 like any other unusable scalar so the card-level "No data"
    // states render instead.
    if (value is double && value.isFinite) return value.toInt();
    return 0;
  }

  /// Read a duration/cost from a raw backend JSON map without a build-time
  /// cast. Mirrors [_jsonInt] but accepts any [num] (the model factories cast
  /// these fields with `as num?`, which throws on a string or bool) and
  /// defaults to 0.0 so a drifted value cannot dead-end the first load.
  static double _jsonNum(Map<String, dynamic> json, String key) {
    final value = json[key];
    // `value is num` alone still lets non-finite doubles through: a drifted
    // `1e999` decodes to `double.infinity`, and an oversized JSON integer can
    // round to infinity on `toDouble()`. Those values flow into the timing
    // painters, where e.g. `inf / inf` produces NaN; NaN defeats the
    // `total <= 0` / `frac <= 0` checks in `_TimingStackPainter` and reaches
    // `Rect.fromLTWH` as a NaN width. Coerce after conversion and default a
    // non-finite result to 0.0 so the existing card-level states render.
    if (value is num) {
      final result = value.toDouble();
      return result.isFinite ? result : 0.0;
    }
    return 0.0;
  }

  /// Build one [PeriodTokenUsage] from a raw backend value, guarding both its
  /// map shape and its scalar fields (see [_jsonMap], [_jsonInt], [_jsonNum]).
  /// Used in place of `PeriodTokenUsage.fromJson(_jsonMap(...))` so a wrong-typed
  /// scalar cannot throw out of the parse loop.
  static PeriodTokenUsage _periodTokenUsage(Object? value) {
    final json = _jsonMap(value);
    return PeriodTokenUsage(
      inputTokens: _jsonInt(json, 'input_tokens'),
      outputTokens: _jsonInt(json, 'output_tokens'),
      cost: _jsonNum(json, 'cost'),
      runs: _jsonInt(json, 'runs'),
    );
  }

  /// Build one [TimingBreakdown] from a raw backend value, guarding its map
  /// shape and scalar fields exactly like [_periodTokenUsage].
  static TimingBreakdown _timingBreakdown(Object? value) {
    final json = _jsonMap(value);
    return TimingBreakdown(
      generatingMs: _jsonNum(json, 'generating_ms'),
      harnessMs: _jsonNum(json, 'harness_ms'),
      waitRequestedMs: _jsonNum(json, 'wait_requested_ms'),
      totalMs: _jsonNum(json, 'total_ms'),
      runs: _jsonInt(json, 'runs'),
    );
  }

  Future<void> _load({bool force = false}) async {
    // `_load` can be reached from a post-frame callback scheduled by
    // `_onBackendChanged` (and from the error/period callbacks). A genuine
    // connection flip makes main.dart pop this pushed Stats route, so by the
    // time the callback runs this State can already be disposed. Both branches
    // below call setState synchronously before the first await — the cached
    // fast path via `_applyPeriod()`, and the non-force loading branch — so
    // without this guard that late call throws "setState() called after
    // dispose()" on top of an otherwise healthy connect/dashboard hand-off.
    // The dashboard's `_load` carries the same guard; mirror it here. The
    // deferred caller already checks `mounted`, so this is defence in depth
    // for the other entry points. No new widget is involved.
    if (!mounted) return;

    if (_dataFullyLoaded && !force && _hasLoadedData()) {
      _applyPeriod();
      return;
    }

    // Supersede any still-in-flight load whose timeout already surfaced
    // ErrorWithRetry. Its late response must not overwrite this load's result.
    final generation = ++_fetchGeneration;
    // Remember the session this fetch is for. If it changes before the three
    // requests finish, the result must be discarded rather than written to the
    // cache — main.dart has already dropped the old session's cache entries, and
    // re-adding them here would make a reopened Stats screen restore stale data
    // under the new session's fingerprint. Use the committed identity so a
    // rejected reconnect's transient candidate URL cannot discard a valid fetch
    // (see [_committedSessionFingerprint]).
    final fingerprint = _committedSessionFingerprint();

    if (!force) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      // Pull-to-refresh must actually re-fetch. Keep the existing content
      // mounted (no `_loading = true`) while the future is pending: swapping
      // the body for a spinner here would dispose the RefreshIndicator before
      // `onRefresh` completes. Crucially, do NOT clear the in-memory maps here.
      // The cache stores those same map objects by reference, so clearing them
      // in place would also destroy the snapshot we fall back to on failure.
      // Fetch into fresh locals and swap them in only once the whole request
      // succeeds, so a failed refresh can never discard the last good data (or
      // keep showing a period the backend no longer reports).
      //
      // The one exception is a force refresh started from the full-screen
      // error state (the app-bar Refresh button — there is no RefreshIndicator
      // over `ErrorWithRetry`). There is no content to keep mounted there, and
      // `_error` was previously only cleared as a plain field assignment, so
      // the stale error banner and its Retry button stayed on screen for the
      // whole bounded load with no progress cue; a second tap on that Retry
      // started a competing non-force load. Show the same skeleton the initial
      // load uses so the in-flight refresh is visible and recoverable. Uses
      // only [_buildLoading]/ShimmerWidget already on this screen — no new
      // widget. A force refresh over existing data (pull-to-refresh or the
      // app-bar button with data on screen) keeps the body mounted as before,
      // so its RefreshIndicator can still complete.
      final errorWasVisible = _error != null;
      _error = null;
      if (errorWasVisible) setState(() => _loading = true);
    }

    final tokenData = <String, PeriodTokenUsage>{};
    final timingData = <String, TimingBreakdown>{};
    final agentData = <String, List<_AgentStat>>{};
    final agentTimingData = <String, List<_AgentTimingStat>>{};

    try {
      // Bound all requests together (not individually) so a backend that
      // stalls part-way through cannot leave the shimmer up until every
      // per-request timeout expires. A timeout throws into the catch below,
      // which already clears the shimmer and shows ErrorWithRetry with Retry
      // for the no-data case — the loading state becomes recoverable in place.
      final (tokRes, timRes, agentRes, agentTimingRes) =
          await _fetchStats().timeout(_loadTimeout);

      if (!mounted) return;
      // A newer load (Retry, session change, period/refresh) started while this
      // one was in flight. Its data is authoritative; a late response from a
      // previously timed-out load must not overwrite it or clear its error.
      if (!_isFetchCurrent(generation)) return;
      // A Reconnect / token swap may have invalidated the cache while these
      // requests were in flight. Only commit data that still belongs to the
      // session that started this fetch: swapping the maps, writing `stats:*`
      // and stamping `_dataSessionFingerprint` with the *new* fingerprint would
      // hide the swap from `_onBackendChanged` and serve another backend's
      // stats. [_dropStaleFetch] discards the result and leaves a retryable
      // state so the current session can be loaded in place.
      if (_dropStaleFetch(fingerprint)) return;

      // These payloads come straight from the backend and are decoded from JSON
      // with no schema validation. A bare `as Map<String, dynamic>` (or
      // `as String?` for `_name`, `as int?`/`as num?` for the metric fields)
      // throws a TypeError when a value is present but has the wrong shape —
      // e.g. an agent whose id is numeric and has no recorded name gets a
      // non-string `_name`, a field changes from an object to a list, or a count
      // arrives as a JSON float. That throw lands in `_load`'s catch and parks
      // the screen on ErrorWithRetry; its Retry reissues the *same* request
      // against the *same* payload and fails identically, so the screen can
      // never recover — a dead-end. Treat a wrong-typed value as absent/default
      // so the existing per-card "No data" states render instead. [_jsonMap]
      // guards the shapes, [_jsonName] the labels, and [_periodTokenUsage]/
      // [_timingBreakdown] the scalar fields. Mirrors the dashboard's
      // `_jsonString` guard for raw backend JSON values.
      final tokPeriods = _jsonMap(tokRes['periods']);
      final timPeriods = _jsonMap(timRes['periods']);
      final agentMap = _jsonMap(agentRes['agents']);
      // Mirrors the tokens-by-agent shape: each agent entry holds a
      // `TimingBreakdown`-shaped map per period plus a `_name`. An older
      // backend returns an empty/absent map here, which simply yields no
      // per-agent timing card.
      final agentTimingMap = _jsonMap(agentTimingRes['agents']);

      for (final period in _allPeriods) {
        if (tokPeriods[period] != null) {
          tokenData[period] = _periodTokenUsage(tokPeriods[period]);
        }
        if (timPeriods[period] != null) {
          timingData[period] = _timingBreakdown(timPeriods[period]);
        }
        agentData[period] = agentMap.entries.map((e) {
          final v = _jsonMap(e.value);
          return _AgentStat(
            name: _jsonName(v, e.key),
            agentId: e.key,
            tokenUsage: v[period] != null
                ? _periodTokenUsage(v[period])
                : PeriodTokenUsage(),
          );
        }).toList()
          ..sort((a, b) =>
              (b.tokenUsage.inputTokens + b.tokenUsage.outputTokens)
                  .compareTo(a.tokenUsage.inputTokens + a.tokenUsage.outputTokens));
        agentTimingData[period] = agentTimingMap.entries.map((e) {
          final v = _jsonMap(e.value);
          return _AgentTimingStat(
            name: _jsonName(v, e.key),
            agentId: e.key,
            timing: _timingBreakdown(v[period]),
          );
        }).toList()
          ..sort((a, b) => b.timing.totalMs.compareTo(a.timing.totalMs));
      }

      _allTokenData
        ..clear()
        ..addAll(tokenData);
      _allTimingData
        ..clear()
        ..addAll(timingData);
      _allAgentData
        ..clear()
        ..addAll(agentData);
      _allAgentTimingData
        ..clear()
        ..addAll(agentTimingData);

      _cache.set('stats:all', _allTokenData, group: 'stats');
      _cache.set('stats:timing', _allTimingData, group: 'stats');
      _cache.set('stats:agents', _allAgentData, group: 'stats');
      _cache.set('stats:agent_timing', _allAgentTimingData, group: 'stats');

      _dataFullyLoaded = true;
      _dataSessionFingerprint = fingerprint;
      _applyPeriod();
    } catch (e) {
      if (!mounted) return;
      // A superseded load's failure must not raise a SnackBar or write an error
      // over a newer load that is already resolving the state.
      if (!_isFetchCurrent(generation)) return;
      // The session can also change while a failing fetch is in flight. Drop
      // the stale result (and clear the stuck shimmer with a retryable error)
      // rather than writing a stale-session error onto the current screen.
      if (_dropStaleFetch(fingerprint)) return;
      // A transient backend failure (typical of a pull-to-refresh during a
      // brief outage) must not replace every card with a full-screen error when
      // a good snapshot is still available. The fetch above only swaps data on
      // success, so the in-memory maps still hold the last good values here —
      // including on the force path, where the cache shares those map objects
      // by reference. Keep showing that data and reserve ErrorWithRetry for the
      // no-data case, mirroring the dashboard's graceful degradation. For a
      // refresh, surface the failure in a SnackBar so the user knows the data
      // is stale rather than silently unchanged.
      if (_hasLoadedData()) {
        _error = null;
        if (force) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tr('Could not refresh stats — {0}', [friendlyFetchError(e)])),
            ),
          );
        }
        _applyPeriod();
      } else {
        setState(() {
          _loading = false;
          // A stalled/failed fetch must not dump a raw `TimeoutException ...`
          // or socket error into the full-screen ErrorWithRetry. Show short,
          // actionable guidance instead; Retry remains the recovery path.
          _error = friendlyFetchError(e);
        });
      }
    }
  }

  void _applyPeriod() {
    setState(() {
      _tokenUsage = _allTokenData[_selectedPeriod];
      _timing = _allTimingData[_selectedPeriod];
      _agents = _allAgentData[_selectedPeriod] ?? [];
      _agentTimings = _allAgentTimingData[_selectedPeriod] ?? [];
      _loading = false;
      // A stale error can outlive the fetch that produced it. A pull-to-refresh
      // (force load) can be in flight when a session swap lands: the swap's
      // listener starts a fresh load, and the *older* force load then finishes
      // with a changed session, so `_dropStaleFetch` writes its "Connection
      // changed ... Tap Retry" error *after* the new load already cleared its
      // own error. When that fresh load succeeds it marks the data fully loaded
      // but, without clearing the error, `build` swaps the freshly loaded cards
      // for ErrorWithRetry. Tapping Retry then takes `_load`'s
      // `_dataFullyLoaded && !force` fast path, which calls this method and
      // returns — leaving the error in place. Retry re-renders the same banner
      // forever, a dead-end even though current-session data is on hand.
      // Applying a period means there is data to show and the full-screen error
      // is resolved, so clear it on every path that reaches here (successful
      // loads, period selection, and the Retry fast path alike). This mirrors
      // the dashboard's cached fast-path, which clears `_error` when it applies
      // a usable snapshot. `_dropStaleFetch` never calls this, so a genuine
      // no-data error is still surfaced and stays retryable.
      _error = null;
    });
  }

  void _selectPeriod(String period) {
    setState(() => _selectedPeriod = period);
    if (_dataFullyLoaded) {
      _applyPeriod();
    } else {
      _load();
    }
  }

  /// User-triggered refresh from the app-bar button or pull-to-refresh. The
  /// [RefreshIndicator] already shows its own spinner for the gesture, but the
  /// app-bar button had no busy state and neither path prevented a second fetch
  /// from starting while the first was still in flight. Guard both through this
  /// single entry point and disable the button until the refresh settles. Retry
  /// on the error state still calls `_load` directly (a non-force load), so it
  /// is unaffected by this flag.
  Future<void> _forceRefresh() async {
    if (_isRefreshing) return;
    if (mounted) setState(() => _isRefreshing = true);
    try {
      await _load(force: true);
    } finally {
      // Clear on every outcome — success, failure, or a disconnect that
      // disposed this screen mid-fetch — so the button never stays disabled.
      if (mounted) setState(() => _isRefreshing = false);
    }
  }

  /// A shape-matched placeholder for the initial stats fetch. The dashboard and
  /// settings screens both show a shimmer while loading, but stats used to drop
  /// a lone [CircularProgressIndicator] into an otherwise empty body. That made
  /// the three-second, three-request load feel like the screen had failed to
  /// render, with no hint of the cards that were on the way. Compose the same
  /// [ShimmerWidget] the other screens use into a skeleton that mirrors the
  /// period selector and the three result cards, so the loading state reads as
  /// "content is coming" instead of a blank screen.
  Widget _buildLoading() {
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Six fixed-width (52 + 8) chips total 360px. The real period
            // selector is a horizontal scroll view, so it never overflows, but
            // this skeleton Row has no such scroll: on 360-393dp devices the
            // available width (screen - 32px padding) is narrower than 360px,
            // so the Row overflowed with a RenderFlex error while the initial
            // stats load was showing. Let each placeholder flex and shrink to
            // fit (width defaults to infinity inside the Expanded) so the
            // shimmer mirrors the six period chips without ever overflowing —
            // the same Expanded/flex guard used by DashboardShimmer's rows.
            Row(
              children: List.generate(
                6,
                (_) => const Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: ShimmerWidget(height: 32, borderRadius: 16),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            const ShimmerWidget(height: 210, borderRadius: 12),
            const SizedBox(height: 16),
            const ShimmerWidget(height: 200, borderRadius: 12),
            const SizedBox(height: 16),
            const ShimmerWidget(height: 180, borderRadius: 12),
            const SizedBox(height: 16),
            const ShimmerWidget(height: 180, borderRadius: 12),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Token Usage Stats')),
        // Pull-to-refresh is the only re-fetch path for stats, driven by an
        // overscroll drag gesture that is unavailable with a mouse on
        // desktop/web (both are target platforms). A stale snapshot there had
        // no way to refresh short of backing out and reopening — a dead-end.
        // Expose the same force-load RefreshIndicator calls in the app bar so
        // the gesture is not the only entry point. `_load(force: true)` keeps
        // the current cards mounted and reports failures in a SnackBar.
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: tr('Refresh'),
            // Greyed out while a force refresh is in flight (see
            // [_isRefreshing]); pull-to-refresh goes through the same guard.
            onPressed: _isRefreshing ? null : _forceRefresh,
          ),
        ],
      ),
      body: _loading
          ? _buildLoading()
          : _error != null
              // Stats errors are translated to friendly text, but an
              // ApiException's verbose backend detail still passes through and
              // can overflow the non-scrolling ErrorWithRetry, pushing Retry
              // off-screen. main.dart's init
              // error is already wrapped this way — do the same so Retry stays
              // reachable at narrow widths / large text scaling.
              ? SingleChildScrollView(
                  child: ErrorWithRetry(message: _error!, onRetry: _load),
                )
              : RefreshIndicator(
                  onRefresh: _forceRefresh,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    // Pull-to-refresh is the only way to re-fetch stats (there
                    // is no explicit Refresh button in the app bar). When the
                    // three cards don't fill the viewport — e.g. all periods
                    // report no data, so each card is just a short "No data
                    // for this period" message — a bare ListView has no scroll
                    // extent, so RefreshIndicator never sees the drag gesture
                    // and the user has no way to refresh stale/empty data (a
                    // dead-end). Always allow scrolling so the pull gesture is
                    // recognized at any content height, mirroring the
                    // dashboard's refreshable empty state.
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      _periodSelector(),
                      const SizedBox(height: 16),
                      _tokenUsageCard(),
                      const SizedBox(height: 16),
                      _timingCard(),
                      const SizedBox(height: 16),
                      _perAgentCard(),
                      const SizedBox(height: 16),
                      _agentTimingCard(),
                      const SizedBox(height: 32),
                    ],
                  ),
                ),
    );
  }

  Widget _periodSelector() {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: _allPeriods.map((p) {
          final selected = p == _selectedPeriod;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilterChip(
              label: Text(p.toUpperCase(),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                  )),
              selected: selected,
              onSelected: (_) => _selectPeriod(p),
              selectedColor: theme.colorScheme.primaryContainer,
              checkmarkColor: theme.colorScheme.onPrimaryContainer,
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _tokenUsageCard() {
    final usage = _tokenUsage;
    if (usage == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: Text(tr('No token usage data for this period'),
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
        ),
      );
    }
    // Scale all three bars against the same total. Using max(input, output)
    // here made the Total bar (input + output) always >= 100%, so it was clamped
    // to a completely full track for every non-zero period and carried no
    // comparative information. Against the total, Input/Output show their share
    // and Total fills the track as the reference amount. Fall back to 1 when
    // both counts are zero so [_tokenBar]'s division stays well-defined (pct 0).
    final totalTokens = usage.inputTokens + usage.outputTokens;
    final barMax = totalTokens > 0 ? totalTokens : 1;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Token Usage'),
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 16),
            _tokenBar(tr('Input'), usage.inputTokens, barMax,
                Theme.of(context).colorScheme.primary),
            const SizedBox(height: 10),
            _tokenBar(tr('Output'), usage.outputTokens, barMax,
                Theme.of(context).colorScheme.tertiary),
            const SizedBox(height: 10),
            _tokenBar(tr('Total'), totalTokens, barMax,
                Theme.of(context).colorScheme.secondary),
            const Divider(height: 24),
            _infoRow(tr('Cost'), '\$${usage.cost.toStringAsFixed(4)}'),
            _infoRow(tr('Runs'), '${usage.runs}'),
          ],
        ),
      ),
    );
  }

  Widget _tokenBar(String label, int value, int maxVal, Color color) {
    final pct = maxVal > 0 ? value / maxVal : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
            Text(_fmtTokens(value),
                style: const TextStyle(fontSize: 13)),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: CustomPaint(
            size: const Size(double.infinity, 14),
            painter: _TokenBarPainter(pct: pct, color: color),
          ),
        ),
      ],
    );
  }

  Widget _timingCard() {
    final timing = _timing;
    if (timing == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: Text(tr('No timing data for this period'),
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Timing Breakdown'),
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 16),
            SizedBox(
              height: 20,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: CustomPaint(
                  size: const Size(double.infinity, 20),
                  painter: _TimingStackPainter(
                    genPct: timing.generatingPct / 100,
                    harnessPct: timing.harnessPct / 100,
                    waitPct: timing.waitPct / 100,
                    idlePct: timing.idlePct / 100,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            _timingLegend(tr('Generating'), timing.generatingLabel,
                timing.generatingPct, Colors.blue),
            _timingLegend(tr('Harness'), timing.harnessLabel,
                timing.harnessPct, Colors.green),
            _timingLegend(tr('Waiting'), timing.waitLabel,
                timing.waitPct, Colors.orange),
            // `TimingBreakdown.idleLabel` reports `total - generating - harness`,
            // which still contains the requested wait time, while `idlePct`
            // subtracts wait as well. That made this row read as, e.g.,
            // "Idle 12s 40%" where the 12s already included the wait shown in the
            // row above — a self-contradictory breakdown. The backend defines
            // idle as the inter-run gap *minus* waiting (get_idle_breakdown:
            // idle_ms = total_gap_ms - waiting_ms), so derive the displayed
            // duration from the same components `idlePct` uses, keeping the
            // value and the percentage in agreement.
            _timingLegend(tr('Idle'), _idleLabel(timing),
                timing.idlePct, Colors.grey),
            const Divider(height: 24),
            _infoRow(tr('Total Duration'), timing.totalLabel),
            _infoRow(tr('Total Runs'), '${timing.runs}'),
          ],
        ),
      ),
    );
  }

  /// Render a backend-driven timing percentage for the legend row.
  ///
  /// `_TimingStackPainter` already coerces a non-finite/clamped fraction before
  /// using these percentages as geometry (see its `_fraction` helper), but this
  /// label rendered the raw value with `pct.toStringAsFixed(1)`. A drifted
  /// payload that pairs a huge duration field with a tiny total makes
  /// `TimingBreakdown.generatingPct`/`harnessPct`/`waitPct` (plain
  /// `component / total * 100` getters with no bound) resolve to infinity, which
  /// `toStringAsFixed` prints as "Infinity%" — user-visible garbage that also
  /// contradicts the bar above it, where the painter drew no segment for that
  /// value. A component slightly larger than the total (e.g. 105) likewise read
  /// as an impossible "105.0%". Coerce non-finite values to 0 and clamp the rest
  /// to 0..100 so the legend always shows a sensible percentage consistent with
  /// the bar. Uses only the existing `Text` on this row — no new widget.
  static String _pctLabel(double pct) =>
      '${(pct.isFinite ? pct.clamp(0.0, 100.0) : 0.0).toStringAsFixed(1)}%';

  Widget _timingLegend(
      String label, String value, double pct, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
                color: color, borderRadius: BorderRadius.circular(3)),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 90,
            child: Text(label,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
          ),
          Expanded(
            child: Text(value,
                style: const TextStyle(fontSize: 13)),
          ),
          Text(_pctLabel(pct),
              style: TextStyle(
                  fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }

  Widget _perAgentCard() {
    if (_agents.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: Text(tr('No agent data for this period'),
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Per Agent Breakdown'),
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            ..._agents.map((a) => _agentTile(a)),
          ],
        ),
      ),
    );
  }

  /// Per-agent timing breakdown from the backend's `/stats/timing/by-agent`
  /// endpoint. This mirrors [_perAgentCard]'s shape (one expandable tile per
  /// agent) and reuses the same timing legend/row helpers, so it composes only
  /// widgets already on this screen. An empty list — because the backend did
  /// not return the optional payload, or no agent has run in this period — gets
  /// the same in-card empty state as the other cards.
  Widget _agentTimingCard() {
    if (_agentTimings.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: Text(tr('No per-agent timing for this period'),
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Timing by Agent'),
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            ..._agentTimings.map(_agentTimingTile),
          ],
        ),
      ),
    );
  }

  Widget _agentTimingTile(_AgentTimingStat agent) {
    final t = agent.timing;
    return Padding(
      // Key the tile by the agent's stable id so its internal expansion state
      // follows the *agent*, not its row position. `_agentTimings` is re-sorted
      // by total time on every load and reassigned from
      // `_allAgentTimingData[_selectedPeriod]` on each period switch, so which
      // agent occupies a given row changes. ExpansionTile is stateful and these
      // tiles are otherwise keyless siblings, so Flutter reuses the element at
      // each index and carries its `_expanded` flag onto whichever agent now
      // sits there: an agent the user never expanded appeared expanded with
      // another agent's timing numbers, and the one they did expand collapsed
      // — easy to misread as the wrong agent's data. A ValueKey keeps each
      // agent bound to its own tile across re-sorts. Mirrors _agentTile.
      key: ValueKey(agent.agentId),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 0),
        childrenPadding: const EdgeInsets.only(left: 8, bottom: 8),
        title: Row(
          children: [
            Icon(Icons.schedule, size: 18,
                color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                agent.name,
                // Agent names come from the backend and are unbounded. An
                // unbreakable name (no spaces) still overflows its box at
                // narrow widths or large OS text-scaling even inside Expanded
                // — the same RenderFlex crash fixed on dashboard cards. The
                // full name stays available via the backend/agent detail.
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
              ),
            ),
            Text(t.totalLabel,
                style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ],
        ),
        children: [
          _timingLegend(tr('Generating'), t.generatingLabel,
              t.generatingPct, Colors.blue),
          _timingLegend(tr('Harness'), t.harnessLabel,
              t.harnessPct, Colors.green),
          _timingLegend(tr('Waiting'), t.waitLabel, t.waitPct, Colors.orange),
          _timingLegend(tr('Idle'), _idleLabel(t), t.idlePct, Colors.grey),
          _infoRow(tr('Runs'), '${t.runs}'),
        ],
      ),
    );
  }

  Widget _agentTile(_AgentStat agent) {
    return Padding(
      // Key by the agent's stable id so expansion state follows the agent
      // across period switches. `_agents` is re-sorted by token total on every
      // load and replaced from `_allAgentData[_selectedPeriod]` in
      // `_applyPeriod`, so row positions change between periods. Without a key
      // Flutter reuses each stateless Padding (and its stateful ExpansionTile
      // child) by position, leaving the old `_expanded` flag attached to a
      // different agent — expanding Alpha in 24h then switching to 7d could
      // show Beta expanded (with Beta's Input/Output/Cost/Runs) while Alpha
      // appeared collapsed, so the user could readily read the wrong agent's
      // breakdown. ValueKey binds the state to the agent, not the row.
      key: ValueKey(agent.agentId),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 0),
        childrenPadding: const EdgeInsets.only(left: 8, bottom: 8),
        title: Row(
          children: [
            Icon(Icons.person, size: 18,
                color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                agent.name,
                // Mirror the per-agent timing tile and dashboard cards:
                // backend agent names are unbounded, so ellipsise a single
                // unbreakable name instead of letting it overflow the tile at
                // narrow widths or large OS text-scaling.
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
              ),
            ),
            Text(_fmtTokens(agent.tokenUsage.inputTokens + agent.tokenUsage.outputTokens),
                style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ],
        ),
        children: [
          _infoRow(tr('Input'), _fmtTokens(agent.tokenUsage.inputTokens)),
          _infoRow(tr('Output'), _fmtTokens(agent.tokenUsage.outputTokens)),
          _infoRow(tr('Cost'), '\$${agent.tokenUsage.cost.toStringAsFixed(4)}'),
          _infoRow(tr('Runs'), '${agent.tokenUsage.runs}'),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    // Some values come straight from the backend (e.g. timing.totalLabel is a
    // formatted duration that grows with long runs). A bare `Text` as the
    // second child of a `Row` is unbounded, so a long value at narrow widths or
    // large OS text-scaling overflows the card with a RenderFlex error — the
    // same crash already guarded against in the connect card and agent detail
    // dialog. Let the value flex and ellipsise so it can never overflow.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(fontSize: 13, color: Colors.grey)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  String _fmtTokens(int n) {
    if (n < 1000) return '$n';
    // Pick the unit from the *rounded* label, not the raw threshold. The old
    // boundary checks (`n >= 1000` -> K, `n >= 1000000` -> M) ran before
    // `toStringAsFixed(1)`, so a count just below a boundary rounded up past
    // it while keeping the smaller unit: 999999 became "1000.0K" and
    // 999999999 became "1000.0M". Those labels read as one unit larger than
    // the value and contradicted the Input/Output/Total bars, which scale
    // their lengths from the raw ints. Backend counts are unbounded ints
    // (see _jsonInt), so both boundaries are reachable in normal use.
    // Promote the unit whenever rounding to one decimal reaches 1000 at the
    // current scale, and repeat for the larger units so the label never
    // prints a 1000.0 at any step. Uses only this helper's existing formatter
    // — no new widget or dependency.
    var scaled = n / 1000;
    var suffix = 'K';
    while (double.parse(scaled.toStringAsFixed(1)) >= 1000) {
      scaled /= 1000;
      suffix = switch (suffix) {
        'K' => 'M',
        'M' => 'B',
        'B' => 'T',
        _ => 'T',
      };
      if (suffix == 'T') break;
    }
    return '${scaled.toStringAsFixed(1)}$suffix';
  }

  /// Idle duration consistent with [TimingBreakdown.idlePct]: the portion of
  /// total time left after generating, harness and requested wait are removed.
  /// Mirrors the backend's idle definition (gap minus waiting) and the model's
  /// own duration formatting so the legend's value and percentage match.
  String _idleLabel(TimingBreakdown t) {
    // [_jsonNum] guarantees each *input* field is finite, but the subtraction
    // can still overflow to infinity: a version-skewed payload pairing a huge
    // `totalMs` with a large negative component yields `inf`, and an
    // inf - inf pair yields NaN. `.clamp(0.0, double.infinity)` leaves both
    // non-finite values untouched (and NaN survives it as NaN), so the
    // `toStringAsFixed` calls below printed "Infinitym"/"NaNms" for the Idle
    // row — user-visible garbage that contradicted the bar above it, where
    // the painter coerces non-finite segments to 0. Coerce a non-finite derived
    // duration to 0 before the existing clamp/format path so the legend always
    // shows a sensible value consistent with [_pctLabel] and the painter. Uses
    // only the existing Text on this row — no new widget.
    final derived =
        t.totalMs - t.generatingMs - t.harnessMs - t.waitRequestedMs;
    final ms = (derived.isFinite ? derived : 0.0).clamp(0.0, double.infinity);
    if (ms >= 60000) return '${(ms / 60000).toStringAsFixed(1)}m';
    if (ms >= 1000) return '${(ms / 1000).toStringAsFixed(1)}s';
    return '${ms.toStringAsFixed(0)}ms';
  }
}

class _AgentStat {
  final String name;
  final String agentId;
  final PeriodTokenUsage tokenUsage;
  _AgentStat({
    required this.name,
    required this.agentId,
    required this.tokenUsage,
  });
}

/// Timing breakdown for one agent in one selected period, parsed from the
/// backend's `/stats/timing/by-agent` response (same shape as the token
/// per-agent payload, but each period is a [TimingBreakdown]).
class _AgentTimingStat {
  final String name;
  final String agentId;
  final TimingBreakdown timing;
  _AgentTimingStat({
    required this.name,
    required this.agentId,
    required this.timing,
  });
}

class _TokenBarPainter extends CustomPainter {
  final double pct;
  final Color color;
  _TokenBarPainter({required this.pct, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()..color = Colors.grey.withValues(alpha: 0.15);
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(0, 0, size.width, size.height),
            const Radius.circular(4)),
        bgPaint);

    if (pct <= 0) return;
    final fillPaint = Paint()..color = color;
    final fillWidth = size.width * pct.clamp(0.0, 1.0);
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(0, 0, fillWidth, size.height),
            const Radius.circular(4)),
        fillPaint);
  }

  @override
  bool shouldRepaint(covariant _TokenBarPainter old) =>
      old.pct != pct || old.color != color;
}

class _TimingStackPainter extends CustomPainter {
  final double genPct;
  final double harnessPct;
  final double waitPct;
  final double idlePct;
  _TimingStackPainter({
    required this.genPct,
    required this.harnessPct,
    required this.waitPct,
    required this.idlePct,
  });

  /// Keep a backend-driven percentage usable for geometry.
  ///
  /// These values are computed on the backend's raw duration fields by
  /// `TimingBreakdown` (`generatingPct = generatingMs / totalMs * 100`, etc.).
  /// `_jsonNum` guarantees each *input* is finite, but the ratio itself can
  /// still overflow to infinity when a drifted payload pairs a huge component
  /// with a tiny total. Dividing infinities then yields NaN, and feeding NaN
  /// into `Rect.fromLTWH`/`RRect` throws in debug builds (and draws garbage or
  /// throws in release) — red-screening the whole Stats screen with no error
  /// state and no way back. Coerce anything non-finite to 0 and clamp to the
  /// 0..1 fraction range this painter actually consumes, so the existing
  /// "total <= 0" background branch renders instead. Uses no new widget.
  static double _fraction(double pct) =>
      pct.isFinite ? pct.clamp(0.0, 1.0).toDouble() : 0.0;

  @override
  void paint(Canvas canvas, Size size) {
    final gen = _fraction(genPct);
    final harness = _fraction(harnessPct);
    final wait = _fraction(waitPct);
    final idle = _fraction(idlePct);
    final total = gen + harness + wait + idle;
    if (total <= 0) {
      final bgPaint = Paint()..color = Colors.grey.withValues(alpha: 0.15);
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(0, 0, size.width, size.height),
              const Radius.circular(6)),
          bgPaint);
      return;
    }

    final segments = [
      (gen / total, Colors.blue),
      (harness / total, Colors.green),
      (wait / total, Colors.orange),
      (idle / total, Colors.grey),
    ];

    double dx = 0;
    final r = const Radius.circular(6);
    for (var i = 0; i < segments.length; i++) {
      final frac = segments[i].$1;
      if (frac <= 0) continue;
      final w = size.width * frac;
      final isFirst = i == 0;
      final isLast = i == segments.length - 1 || _remainingIsZero(segments, i);
      final paint = Paint()..color = segments[i].$2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(dx, 0, w, size.height),
          Radius.elliptical(
              isFirst ? r.x : 0, isLast || isFirst ? r.y : 0),
        ),
        paint,
      );
      dx += w;
    }
  }

  bool _remainingIsZero(List<(double, Color)> segs, int idx) {
    for (var i = idx + 1; i < segs.length; i++) {
      if (segs[i].$1 > 0) return false;
    }
    return true;
  }

  @override
  bool shouldRepaint(covariant _TimingStackPainter old) =>
      old.genPct != genPct ||
      old.harnessPct != harnessPct ||
      old.waitPct != waitPct ||
      old.idlePct != idlePct;
}
