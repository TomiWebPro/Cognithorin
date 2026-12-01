import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/api_service/api_client.dart';
import '../services/api_service/agent_service.dart';
import '../services/api_service/runtime_service.dart';
import '../services/api_service/models.dart';
import '../services/backend_service.dart';
import '../services/cache_service.dart';
import '../services/data_preloader.dart';
import '../reuseable_widgets/error_with_retry.dart';
import '../reuseable_widgets/shimmer_widget.dart';
import '../settings/settings_screen.dart';
import 'agent_card.dart';
import 'agent_world_screen.dart';
import 'error_copy.dart';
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

  /// Identity (URL + authenticated token) of the session a fetch is for.
  ///
  /// `DataCache` is a process-wide singleton keyed only by names like
  /// `dashboard:runtimes`; it has no notion of which backend/session produced
  /// an entry. main.dart invalidates the whole cache whenever the session
  /// changes (explicit Reconnect, or an in-place token swap from an
  /// unauthorized recovery), but a fetch started *before* that moment can
  /// still be in flight and land its write *after* the invalidation —
  /// repopulating the cache with the previous session's agents. The next
  /// screen to take the cached fast-path then renders another backend's data
  /// with no way to tell it is stale. Capture the fingerprint when a fetch
  /// starts and drop its write if the session (or the connection) changed by
  /// the time it finishes, mirroring main.dart's `_prefetchDashboard` guard.
  String _sessionFingerprint() =>
      '${widget.backendService.currentUrl}|${widget.backendService.token}';
  bool _isSessionCurrent(String fingerprint) =>
      widget.backendService.isConnected &&
      fingerprint == _sessionFingerprint();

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
    if (widget.backendService.isConnected && _error != null) {
      _error = null;
      _load();
    }
  }

  Future<void> _prefetchSettings() async {
    final preloader = DataPreloader(widget.apiClient);
    await preloader.preloadSettingsData();
  }

  Future<void> _load() async {
    // `_load` is also called by `_openSettings` after its pushed route pops.
    // Disconnecting from within Settings swaps the app's home away from this
    // screen (disposing it) and pops that route, so by the time the awaited
    // push returns this State can be unmounted. Bail out before the first
    // `setState` to avoid "setState() called after dispose()".
    if (!mounted) return;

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
      _refreshInBackground();
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });
    final fingerprint = _sessionFingerprint();
    try {
      final runtimes = await _runtimeService.getAllRuntimes();
      // A Reconnect / token swap may have invalidated the cache while this
      // request was in flight. Only write if it still belongs to the session
      // that is live now, so a late response cannot reseed another session's
      // agents into a cache main.dart already cleared.
      if (_isSessionCurrent(fingerprint)) {
        _cache.set('dashboard:runtimes', runtimes, group: 'runtimes');
      }
      if (!mounted) return;
      setState(() {
        _runtimes = runtimes;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = humanErrorCopy(e, context: 'Dashboard load');
      });
    }
  }

  Future<void> _refreshInBackground() async {
    final fingerprint = _sessionFingerprint();
    try {
      final runtimes = await _runtimeService.getAllRuntimes();
      // See `_load`: a background refresh that outlives a session change must
      // not write the old session's snapshot back into the freshly cleared
      // cache (or into the new session's cache).
      if (_isSessionCurrent(fingerprint)) {
        _cache.set('dashboard:runtimes', runtimes, group: 'runtimes');
      }
      if (mounted) setState(() => _runtimes = runtimes);
    } catch (_) {
      // This refresh is what replaces an instantly-shown cached snapshot with
      // live data. Swallowing its failure left stale — or wrongly empty —
      // agents on screen with no indication: an empty cached list rendered
      // "No agents configured" even when the backend had agents and only the
      // refresh failed. Keep the (still interactive) content mounted and
      // surface the failure in a SnackBar, mirroring `_refresh`, so the user
      // knows the list may be stale and can pull-to-refresh / tap Refresh to
      // retry instead of trusting a misleading empty or outdated view.
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not refresh agents — showing cached data'),
        ),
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
    final fingerprint = _sessionFingerprint();
    try {
      final runtimes = await _runtimeService.getAllRuntimes();
      // See `_load`: guard the cache write against a session change that
      // happened while the pull-to-refresh request was in flight.
      if (_isSessionCurrent(fingerprint)) {
        _cache.set('dashboard:runtimes', runtimes, group: 'runtimes');
      }
      if (!mounted) return;
      setState(() {
        _runtimes = runtimes;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not refresh agents. ${humanErrorCopy(e, context: 'Dashboard refresh')}',
          ),
        ),
      );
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

    setState(() {
      target.agent.status = newStatus;
      _busyAgentIds.add(agentId);
    });

    try {
      await _agentService.updateAgent(agentId, {'status': newStatus});
      _cache.invalidate('dashboard:runtimes');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_statusMessage(newStatus)),
          backgroundColor: Colors.green.shade600,
        ),
      );
    } catch (e) {
      // The request can fail after this screen has been disposed — e.g. the
      // user disconnects while the update is in flight, swapping the app's home
      // away from this widget. Guard the optimistic-status revert just like the
      // success path and the rest of the async handlers, otherwise a failed
      // status change throws "setState() called after dispose()".
      if (!mounted) return;
      // A background refresh (pull-to-refresh, or returning from Settings)
      // replaces `_runtimes` with a freshly fetched list while this request is
      // in flight, so the captured [idx] is no longer trustworthy: it can now
      // point at a different agent or be out of range, and reverting through it
      // either corrupts another card or throws a RangeError. Resolve the agent
      // again by its stable id, and only roll back the optimistic value if it
      // is still the one we set — a refresh that already reconciled the server
      // state must not be clobbered with a stale local status.
      final currentIdx =
          _runtimes.indexWhere((r) => r.agent.agentId == agentId);
      if (currentIdx >= 0 && _runtimes[currentIdx].agent.status == newStatus) {
        setState(() {
          _runtimes[currentIdx].agent.status = oldStatus;
        });
      }
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          icon: const Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 36),
          title: const Text('Operation Failed'),
          content: Text(humanErrorCopy(e, context: 'Agent status change')),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } finally {
      // Clear the busy flag on every outcome — success, failure, or a
      // disconnect that disposed this screen mid-request — so the card can
      // never keep a stuck spinner and a later retry stays possible. Guard
      // setState because the early `!mounted` returns above still run this.
      if (mounted) {
        setState(() => _busyAgentIds.remove(agentId));
      }
    }
  }

  String _statusMessage(String status) {
    switch (status) {
      case 'paused':
        return 'Agent paused';
      case 'idle':
        return 'Agent set to idle';
      default:
        return 'Agent resumed';
    }
  }

  Future<void> _viewContext(AgentRuntime runtime) async {
    if (_contextDialogOpen) return;
    _contextDialogOpen = true;
    final a = runtime.agent;
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _AgentContextDialog(
        agentName: a.name,
        // Pass a provider, not a one-shot Future: the dialog's retry button
        // must issue a fresh request. A pre-built future re-awaits the same
        // completed (failed) result, so retry can never recover.
        load: () => _runtimeService.getAgentContext(a.agentId),
      ),
    ).then((_) {
      if (mounted) _contextDialogOpen = false;
    });
  }

  Future<void> _openStats() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StatsScreen(
          apiClient: widget.apiClient,
          backendService: widget.backendService,
        ),
      ),
    );
  }

  void _confirmDisconnect() {
    // The dashboard is the app's home, but the only way to end a session was
    // buried in Settings → Connection. That is an indirect, non-obvious path
    // for a destructive action users expect to reach directly from the connected
    // screen (the retired onboarding HomeContent had exactly such an action).
    // Expose `onDisconnect` here — the same callback main.dart already threads
    // into SettingsScreen — behind a confirmation so a stray tap cannot drop
    // the session. On confirm, disconnect() swaps the app's home back to the
    // connect screen and notifies listeners, which pops any routes pushed on
    // top of this one, so no further navigation is needed here.
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.link_off),
        title: const Text('Disconnect'),
        content: const Text(
            'Are you sure you want to disconnect from the backend?'),
        // Both actions measured 32 px tall inside the dialog — under the 44 px
        // touch target and smaller than every other dashboard control. A button
        // style's minimumSize is reduced again by the compact dialog density,
        // so pin the layout box itself to 44 px.
        actions: [
          SizedBox(
            height: _dialogActionHeight,
            child: TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
          ),
          SizedBox(
            height: _dialogActionHeight,
            child: FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                widget.onDisconnect();
              },
              child: const Text('Disconnect'),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openSettings() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SettingsScreen(
          apiClient: widget.apiClient,
          backendService: widget.backendService,
          onDisconnect: widget.onDisconnect,
        ),
      ),
    );
    // The Connection tab starts the health monitor on entry but stops it again
    // on dispose. That stop cancels the monitor this screen (or main.dart)
    // started, so simply visiting Settings and coming back leaves the app with
    // no health checks: a later backend drop is never detected, the
    // connection-change listener never fires, and the user is stranded on a
    // dead dashboard with no pop back to the connect screen. Restart monitoring
    // on the way out so connection loss stays detectable. Skip it when the
    // session ended inside Settings (Disconnect): that path already called
    // `disconnect()` (which stops monitoring) and swapped the app's home away
    // from this screen, and `_load` below bails out via its `mounted` guard.
    if (widget.backendService.isConnected) {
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

  /// Labelled header actions.
  ///
  /// The three icon buttons had 44 px targets but no visible labels: Token
  /// Stats, Settings and Disconnect were only distinguishable by tooltip,
  /// which a touch user never sees (VUX10-09). Labels are used at every width
  /// now: on desktop the glyph-only row sat far from the title and read as
  /// decoration (VUX11-09). Each control has a ≥44 px tap target.
  ///
  /// On a phone the glyph is dropped and the label alone is drawn. The brand
  /// now shares this row (below), and icon+label buttons for Stats, Settings
  /// and Disconnect measured ≈302 px on their own at 390 px — enough to force
  /// "Cognithor" into an ellipsis. Labels are what identify each control, so
  /// the label stays and only the redundant glyph goes.
  Widget _headerButton({
    IconData? icon,
    required String label,
    required VoidCallback onPressed,
  }) {
    // The compact (phone) form trims the horizontal padding and density: with
    // the button defaults (64 px minimum, 12–24 px padding) the three labels
    // alone still measured ≈213 px at 390 px, which left "Cognithor" only
    // ~125 px at 360 px and cut it to "Cognit…". The label itself is
    // untouched; only the empty air around it goes.
    final compact = icon == null;
    final style = TextButton.styleFrom(
      minimumSize: const Size(0, 44),
      padding: compact ? const EdgeInsets.symmetric(horizontal: 8) : null,
      // `adaptivePlatformDensity` resolves to *compact* on Linux desktop/web
      // and takes 8 px off the painted height, so the 44 px minimum above
      // still drew 36 px targets (VUX41 §7). Pin the density to standard so
      // the requested minimum is what the user actually gets to tap.
      visualDensity: VisualDensity.standard,
    );
    if (icon == null) {
      return TextButton(
        onPressed: onPressed,
        style: style,
        child: Text(label),
      );
    }
    return TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      label: Text(label),
      style: style,
    );
  }

  /// The labelled header actions, shared by every width.
  ///
  /// [compact] drops the glyphs so the three labels fit beside the brand on a
  /// phone's single header row (see [_headerButton]).
  List<Widget> _headerActions({required bool compact}) {
    return [
      _headerButton(
        icon: compact ? null : Icons.bar_chart,
        label: 'Stats',
        onPressed: _openStats,
      ),
      // A visible label *is* the hit rect, so two adjacent TextButtons leave
      // no inert space at all: measured `Stats` ending at 1 191 and `Settings`
      // starting at 1 191, so a near-miss on either edge opened the wrong
      // screen (VUX43 §7). An 8 px gutter separates the two actions without
      // changing their 44 px heights.
      const SizedBox(width: 8),
      _headerButton(
        icon: compact ? null : Icons.settings,
        label: 'Settings',
        onPressed: _openSettings,
      ),
      // Keep the destructive action physically apart from Settings (VUX6-10).
      const SizedBox(width: 12),
      _headerButton(
        icon: compact ? null : Icons.link_off,
        label: 'Disconnect',
        onPressed: _confirmDisconnect,
      ),
    ];
  }



  /// Selecting an agent enters its world. The old counter-only dialog hid the
  /// runtime lists and reported the past-action *limit* as if it were a count,
  /// so it was neither inspectable nor honest.
  Future<void> _openAgentWorld(AgentRuntime runtime) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AgentWorldScreen(
          apiClient: widget.apiClient,
          initialRuntime: runtime,
        ),
      ),
    );
    // The world can refresh state the dashboard's cached snapshot predates
    // (e.g. new notes or a status change made elsewhere). Drop the snapshot so
    // returning to the list fetches again instead of re-rendering old counts;
    // [_refresh] keeps the list mounted while it waits instead of flashing the
    // full-page shimmer.
    _cache.invalidate('dashboard:runtimes');
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    // One header row at every width: brand on the left, the three labelled
    // actions on the right. At 390 px the dashboard used to stack the actions
    // *above* the title (PageAppBar), so "Cognithor" sat underneath its own
    // navigation and the bar read as two accidental tiers (VUX32 §4). Dropping
    // the action glyphs on phones frees the width the brand needs on one row;
    // the header is then the same 55 px bar the desktop already shows.
    final compactHeader = MediaQuery.sizeOf(context).width < 600;
    return Scaffold(
      appBar: AppBar(
        // `scaleDown` instead of the AppBar's default ellipsis: at 320 px the
        // brand has ~107 px beside the three labels and "Cognithor" needs ~112,
        // so it was cut to "Cogn…". A half-point smaller brand keeps the name
        // whole; at every other width the text is drawn at its natural size.
        title: const FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text('Cognithor'),
        ),
        // The title sits at the default 16 px inset, but an AppBar's
        // trailing action only insets its glyph by 12 px inside its target,
        // so the last action read as 10 px from the edge at 390 px — visibly
        // tighter than the left gutter. Nudge the actions in so the header is
        // optically symmetric at narrow widths.
        actionsPadding: const EdgeInsets.only(right: 6),
        actions: _headerActions(compact: compactHeader),
      ),
      body: _loading
          ? const DashboardShimmer()
          : _error != null
              // Backend failures are humanised by [humanErrorCopy], but a long
              // message (a verbose backend detail, or guidance such as
              // "Reconnect in Settings › Connection") can still wrap past the
              // viewport at narrow widths or large OS text scaling.
              // ErrorWithRetry is a non-scrolling Center → Column, so that
              // would push its Retry button off-screen — a dead-end with no
              // way to retry. main.dart already wraps its init error this way;
              // do the same here so Retry always stays reachable.
              ? SingleChildScrollView(
                  child: ErrorWithRetry(
                    message: _error!,
                    onRetry: _load,
                  ),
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
                            constraints: BoxConstraints(minHeight: constraints.maxHeight),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.smart_toy_outlined,
                                      size: 64, color: Theme.of(context).colorScheme.outline),
                                  const SizedBox(height: 16),
                                  Text('No agents configured',
                                      style: Theme.of(context).textTheme.titleMedium),
                                  const SizedBox(height: 8),
                                  Text('Create agents in Settings to get started',
                                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                                          )),
                                  const SizedBox(height: 16),
                                  FilledButton.icon(
                                    icon: const Icon(Icons.settings),
                                    label: const Text('Open Settings'),
                                    onPressed: _openSettings,
                                  ),
                                  TextButton.icon(
                                    icon: const Icon(Icons.refresh, size: 18),
                                    label: const Text('Refresh'),
                                    onPressed: _refresh,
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
                            // A sparse fleet was centered to close the empty
                            // space below it, but that only moved the dead band
                            // above the first card: at 1591×908 the list began
                            // ~285 px below the header and read as unfinished
                            // (findings-visual #6). Start the list directly
                            // under the app bar instead; the footer still
                            // closes the list with its next step, and the
                            // status bar below pins the connection identity to
                            // the page floor. Longer fleets simply take their
                            // natural height and scroll, and pull-to-refresh
                            // works because the view is always scrollable.
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final cards = <Widget>[
                                  for (final r in _runtimes)
                                    AgentCard(
                                      runtime: r,
                                      onStatusChange: _setAgentStatus,
                                      onTap: () => _openAgentWorld(r),
                                      onViewContext: () => _viewContext(r),
                                      isBusy: _busyAgentIds
                                          .contains(r.agent.agentId),
                                    ),
                                ];
                                final footer = _FleetFooter(
                                  runtimes: _runtimes,
                                  onOpenSettings: _openSettings,
                                  onRefresh: _refresh,
                                );
                                // Keep the cards top-aligned so a sparse fleet
                                // does not start below a dead band
                                // (findings-visual #6), and let the footer
                                // follow the last card instead of being pinned
                                // to the viewport floor (VUX12-13). The
                                // floor-pinned version turned one agent into two
                                // islands with ~500 px of empty background
                                // between the card and the summary at 1440×900.
                                // A single top-anchored stack reads as one page;
                                // the summary still closes the list with its next
                                // step, and the space below it is ordinary page
                                // margin. Pull-to-refresh works because the view
                                // stays scrollable.
                                return SingleChildScrollView(
                                  physics:
                                      const AlwaysScrollableScrollPhysics(),
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                        minHeight: constraints.maxHeight),
                                    child: Align(
                                      alignment: Alignment.topCenter,
                                      child: ConstrainedBox(
                                        // One agent used to stretch its card to
                                        // the full 1,408 px viewport width for
                                        // four short rows, leaving most of the
                                        // page empty (findings-visual #9). Bound
                                        // the fleet to the Agent World's 920 px
                                        // reading column so both routes share a
                                        // measure; below 920 this is the plain
                                        // full-width list. The cards carry an
                                        // outer 16 px gutter each, so the column
                                        // is widened by that gutter: at 1440 the
                                        // painted cards then sit at x 260 and
                                        // span 920 px, exactly like the world's
                                        // sections (VUX68 §9 had them 31 px
                                        // narrower and 15 px to the right).
                                        constraints: const BoxConstraints(
                                            maxWidth: 952),
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.start,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [...cards, footer],
                                        ),
                                      ),
                                    ),
                                  ),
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
        ? 'Connected · Cognithor API'
        : 'Connected · Cognithor API v$version';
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
class _FleetFooter extends StatelessWidget {
  final List<AgentRuntime> runtimes;
  final VoidCallback onOpenSettings;
  final Future<void> Function() onRefresh;

  const _FleetFooter({
    required this.runtimes,
    required this.onOpenSettings,
    required this.onRefresh,
  });

  int _count(String status) =>
      runtimes.where((r) => r.agent.status == status).length;

  Color _dot(String status) {
    switch (status) {
      case 'active':
        return Colors.green;
      case 'paused':
        return Colors.red;
      case 'idle':
        return Colors.orange;
      default:
        return Colors.grey;
    }
  }

  Widget _statusCount(ThemeData theme, String status, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: _dot(status),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '${_count(status)} ',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              TextSpan(text: label),
            ],
          ),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontSize: 12,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final header = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: theme.colorScheme.primary.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            Icons.travel_explore,
            size: 22,
            color: theme.colorScheme.primary,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                runtimes.length == 1
                    ? '1 agent on this backend'
                    : '${runtimes.length} agents on this backend',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              // Cap the measure at wide widths: uncapped, the sentence ran the
              // full ~1,300 px card as one line and was hard to track back to
              // the next one, unlike the Agent World's ~920 px reading column.
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: Text(
                  'Select a card to open its Agent World: current status, '
                  'open tabs, rebuilt context, memory, time and alarms, '
                  'capability state, and action history. Install apps for '
                  'an agent in Settings\u00A0›\u00A0Apps.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );

    // Same fleet counts the cards above show, aggregated. Zero values stay
    // visible so the three real backend states are always enumerated rather
    // than only the non-zero ones.
    final counts = Wrap(
      spacing: 16,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _statusCount(theme, 'active', 'active'),
        _statusCount(theme, 'paused', 'paused'),
        _statusCount(theme, 'idle', 'idle'),
      ],
    );

    final actions = Wrap(
      // Same 4 px gutter problem as the header: `Open Settings` ended at
      // 1 279 and `Refresh list` began at 1 283, leaving a 4 px near-miss
      // between two different routes (VUX43 §7). 8 px is the minimum inert
      // gap; the buttons themselves stay 44 px tall.
      spacing: 8,
      runSpacing: 0,
      children: [
        // Both pills painted 32 px tall: TextButton's default minimum plus the
        // platform's compact density. The fleet summary is the recovery route
        // on a phone, so hold it to the same 44 px target as the header
        // (VUX41 §7), with the density pinned for the same reason.
        TextButton.icon(
          onPressed: onOpenSettings,
          icon: const Icon(Icons.settings, size: 18),
          label: const Text('Open Settings'),
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 44),
            visualDensity: VisualDensity.standard,
          ),
        ),
        TextButton.icon(
          onPressed: onRefresh,
          icon: const Icon(Icons.refresh, size: 18),
          label: const Text('Refresh list'),
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 44),
            visualDensity: VisualDensity.standard,
          ),
        ),
      ],
    );

    return Card(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Wide screens keep the explanation on a readable column and move
            // the summary/actions beside it instead of leaving the right half
            // of the card empty.
            if (constraints.maxWidth >= 720) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: header),
                  const SizedBox(width: 24),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      counts,
                      const SizedBox(height: 4),
                      actions,
                    ],
                  ),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                header,
                const SizedBox(height: 12),
                counts,
                const SizedBox(height: 4),
                actions,
              ],
            );
          },
        ),
      ),
    );
  }
}

class _AgentContextDialog extends StatefulWidget {
  final String agentName;
  final Future<Map<String, dynamic>> Function() load;

  const _AgentContextDialog({
    required this.agentName,
    required this.load,
  });

  @override
  State<_AgentContextDialog> createState() => _AgentContextDialogState();
}

class _AgentContextDialogState extends State<_AgentContextDialog> {
  String? _content;
  String? _lastUpdated;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Start a fresh context request, resetting the result/error first so both
  /// the error-state Retry and the empty-state Refresh issue a new request
  /// instead of re-reading an already-completed (failed or empty) future.
  void _retry() {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    _load();
  }

  Future<void> _load() async {
    try {
      // Each call starts a new request, so the error-state Retry actually
      // re-fetches instead of re-reading an already-failed future.
      final data = await widget.load();
      if (!mounted) return;
      setState(() {
        _content = data['context'] as String? ?? '';
        _lastUpdated = data['last_updated'] as String?;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = humanErrorCopy(e, context: 'Context dialog');
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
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
        child: Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      // Without this the dialog was a full-width Column: the empty state's
      // expanding Center forced it to ~1543×826 at 1591×908, so three lines of
      // copy floated in ~85 % empty surface. Bound the sheet to a reading
      // size; content still scrolls inside the 480 px cap.
      //
      // 720 px was still two wide: the same empty-state sentence drew two
      // lines at ~12 px on a 1440 screen, while the 390 px sheet drew four
      // comfortable lines — the dialog got smaller type the larger the screen
      // (VUX41 §11). A 480 px measure with a 14 px body keeps one reading size
      // at every width; the phone sheet is narrower than this cap, so it is
      // unchanged there.
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
          Container(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: Theme.of(context).dividerColor),
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.visibility, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Context — ${widget.agentName}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  // The X had no visible or spoken name: its semantics node was
                  // announced as bare "button" (UX-REVIEW: unnamed close
                  // control). A tooltip supplies both the hover label and the
                  // semantics label.
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          Flexible(
            child: _loading
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 16),
                        Text('Loading context...'),
                      ],
                    ),
                  )
                : _error != null
                    // The context request's error is humanised in [_load] and
                    // sits inside a height-bounded Flexible, so even a long
                    // message can wrap past the dialog. Let it scroll so Retry
                    // is never clipped out of reach.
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
                        ? Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 32, vertical: 36),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                  Icon(Icons.description_outlined,
                                      size: 40,
                                      color: Theme.of(context).colorScheme.outline),
                                  const SizedBox(height: 12),
                                  Text('No rebuilt context yet',
                                      style: Theme.of(context).textTheme.titleSmall),
                                  const SizedBox(height: 6),
                                  // "Context is empty" with no reason read as a
                                  // client bug when the agent clearly had notes
                                  // and past actions. State what the backend
                                  // actually means: the rebuilt context lives
                                  // only on the backend and is produced when
                                  // the agent runs a turn.
                                  Text(
                                    'The backend has not rebuilt this agent\'s context yet. '
                                    'Context is assembled from its tabs, notes and past actions '
                                    'when the agent runs its next turn.',
                                    textAlign: TextAlign.center,
                                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                                          height: 1.4,
                                        ),
                                  ),
                                  const SizedBox(height: 12),
                                  OutlinedButton.icon(
                                    onPressed: _retry,
                                    icon: const Icon(Icons.refresh, size: 18),
                                    label: const Text('Refresh'),
                                    // The dialog's action was drawn at 28 px,
                                    // the smallest target on the surface (UX31
                                    // §17); hold it to the 44 px minimum.
                                    style: OutlinedButton.styleFrom(
                                      minimumSize: const Size(0, 44),
                                      // Desktop/web density is compact and
                                      // would shave 8 px off the painted pill.
                                      visualDensity: VisualDensity.standard,
                                    ),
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
                                      'Last updated: ${_lastUpdated!.replaceFirst('T', ' ').replaceFirst(RegExp(r'\..*'), '')}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                SelectableText(
                                  _content!,
                                  style: const TextStyle(fontSize: 14, height: 1.5),
                                ),
                              ],
                            ),
                          ),
          ),
        ],
        ),
      ),
        ),
      ),
    );
  }
}
