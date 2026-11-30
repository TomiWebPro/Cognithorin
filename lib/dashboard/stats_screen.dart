import 'package:flutter/material.dart';
import '../services/api_service/api_client.dart';
import '../services/api_service/stats_service.dart';
import '../services/api_service/models.dart';
import '../services/backend_service.dart';
import '../services/cache_service.dart';
import '../reuseable_widgets/error_with_retry.dart';
import '../reuseable_widgets/shimmer_widget.dart';
import 'error_copy.dart';
import 'page_app_bar.dart';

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

  PeriodTokenUsage? _tokenUsage;
  TimingBreakdown? _timing;
  List<_AgentStat> _agents = [];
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
  String _sessionFingerprint() =>
      '${widget.backendService.currentUrl}|${widget.backendService.token}';
  // main.dart invalidates the process-wide DataCache whenever the session
  // identity changes (explicit Reconnect, or an in-place token swap from an
  // unauthorized recovery). A fetch started before that moment can still be in
  // flight when it happens, so its cache write would land *after* the
  // invalidation and reseed `stats:*` with the previous session's numbers. Gate
  // the in-memory swap, the cache writes and the fingerprint stamp on the
  // session that was live when the fetch began, mirroring the dashboard's
  // `_isSessionCurrent` guard.
  bool _isSessionCurrent(String fingerprint) =>
      widget.backendService.isConnected &&
      fingerprint == _sessionFingerprint();
  final Map<String, PeriodTokenUsage> _allTokenData = {};
  final Map<String, TimingBreakdown> _allTimingData = {};
  final Map<String, List<_AgentStat>> _allAgentData = {};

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
    _dataFullyLoaded = true;
    _dataSessionFingerprint = _sessionFingerprint();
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
      _tokenUsage = null;
      _timing = null;
      _agents = [];
    }
    // Record the session whose data `_load` is about to fetch — whether this
    // was a swap, a same-session error heal, or a fresh screen that had no
    // snapshot at all. Without this, the no-baseline heal would keep a null
    // fingerprint and skip every later session-change heal, stranding the
    // screen on the next stale error.
    _dataSessionFingerprint = fingerprint;
    _load();
  }

  Future<void> _load({bool force = false}) async {
    if (_dataFullyLoaded && !force) {
      _applyPeriod();
      return;
    }

    // Remember the session this fetch is for. If it changes before the three
    // requests finish, the result must be discarded rather than written to the
    // cache — main.dart has already dropped the old session's cache entries, and
    // re-adding them here would make a reopened Stats screen restore stale data
    // under the new session's fingerprint.
    final fingerprint = _sessionFingerprint();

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
      _error = null;
    }

    final tokenData = <String, PeriodTokenUsage>{};
    final timingData = <String, TimingBreakdown>{};
    final agentData = <String, List<_AgentStat>>{};

    try {
      final tokRes = await _statsService.getTokenUsage(periods: _allPeriods);
      final timRes = await _statsService.getTiming(periods: _allPeriods);
      final agentRes = await _statsService.getTokenUsageByAgent(periods: _allPeriods);

      if (!mounted) return;
      // A Reconnect / token swap may have invalidated the cache while these
      // requests were in flight. Only commit data that still belongs to the
      // session that started this fetch: swapping the maps, writing `stats:*`
      // and stamping `_dataSessionFingerprint` with the *new* fingerprint would
      // hide the swap from `_onBackendChanged` and serve another backend's
      // stats. The session-change listener issues its own refetch, so dropping
      // this result leaves the screen to heal from the current session.
      if (!_isSessionCurrent(fingerprint)) return;

      final tokPeriods = (tokRes['periods'] as Map<String, dynamic>?) ?? {};
      final timPeriods = (timRes['periods'] as Map<String, dynamic>?) ?? {};
      final agentMap = (agentRes['agents'] as Map<String, dynamic>?) ?? {};

      for (final period in _allPeriods) {
        if (tokPeriods[period] != null) {
          tokenData[period] = PeriodTokenUsage.fromJson(
              tokPeriods[period] as Map<String, dynamic>);
        }
        if (timPeriods[period] != null) {
          timingData[period] = TimingBreakdown.fromJson(
              timPeriods[period] as Map<String, dynamic>);
        }
        agentData[period] = agentMap.entries.map((e) {
          final v = e.value as Map<String, dynamic>;
          return _AgentStat(
            name: v['_name'] as String? ?? e.key,
            agentId: e.key,
            tokenUsage: v[period] != null
                ? PeriodTokenUsage.fromJson(v[period] as Map<String, dynamic>)
                : PeriodTokenUsage(),
          );
        }).toList()
          ..sort((a, b) =>
              (b.tokenUsage.inputTokens + b.tokenUsage.outputTokens)
                  .compareTo(a.tokenUsage.inputTokens + a.tokenUsage.outputTokens));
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

      _cache.set('stats:all', _allTokenData, group: 'stats');
      _cache.set('stats:timing', _allTimingData, group: 'stats');
      _cache.set('stats:agents', _allAgentData, group: 'stats');

      _dataFullyLoaded = true;
      _dataSessionFingerprint = fingerprint;
      _applyPeriod();
    } catch (e) {
      if (!mounted) return;
      // The session can also change while a failing fetch is in flight. Leave
      // the error/fallback handling to the session-change listener's refetch
      // rather than writing a stale-session error onto the current screen.
      if (!_isSessionCurrent(fingerprint)) return;
      // A transient backend failure (typical of a pull-to-refresh during a
      // brief outage) must not replace every card with a full-screen error when
      // a good snapshot is still available. The fetch above only swaps data on
      // success, so the in-memory maps still hold the last good values here —
      // including on the force path, where the cache shares those map objects
      // by reference. Keep showing that data and reserve ErrorWithRetry for the
      // no-data case, mirroring the dashboard's graceful degradation. For a
      // refresh, surface the failure in a SnackBar so the user knows the data
      // is stale rather than silently unchanged.
      if (_allTokenData.isNotEmpty ||
          _allTimingData.isNotEmpty ||
          _allAgentData.isNotEmpty) {
        _error = null;
        if (force) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Could not refresh stats. ${humanErrorCopy(e, context: 'Stats refresh')}',
              ),
            ),
          );
        }
        _applyPeriod();
      } else {
        setState(() {
          _loading = false;
          _error = humanErrorCopy(e, context: 'Stats load');
        });
      }
    }
  }

  void _applyPeriod() {
    setState(() {
      _tokenUsage = _allTokenData[_selectedPeriod];
      _timing = _allTimingData[_selectedPeriod];
      _agents = _allAgentData[_selectedPeriod] ?? [];
      _loading = false;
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

  /// The widest the stats cards are allowed to grow.
  ///
  /// Unbounded, a desktop row such as `Input … 0` stretched across 1,367 px
  /// (VUX30 §14), and the page's cards ran edge to edge while the Agent World
  /// held a 920 px reading column. Reuse the world's measure so the two pages
  /// that show long label/value pairs share one reading width (VUX30 §9).
  static const double _maxContentWidth = 920;

  /// Horizontal inset that keeps the content on that measure. Below the cap it
  /// is the page's normal 16 px gutter.
  static double _sidePadding(double viewportWidth) {
    if (viewportWidth <= _maxContentWidth + 32) return 16;
    return (viewportWidth - _maxContentWidth) / 2;
  }

  /// Margin of the stats cards.
  ///
  /// A Material [Card] carries an implicit 4 px margin on every side, so the
  /// cards sat 4 px inside the column the title and the period chips are drawn
  /// on: at 1440 the title began at x=260 while the card edges began at x=264,
  /// and at 390 the title began at x=16 while the cards began at x=20. The gap
  /// between cards is already carried by the explicit 16 px `SizedBox`es, so
  /// dropping the implicit margin puts the card edge on exactly the same line
  /// as the heading, the chips and the loading skeleton (VUX36 §10).
  static const EdgeInsets _cardMargin = EdgeInsets.zero;

  /// A shape-matched placeholder for the initial stats fetch. The dashboard and
  /// settings screens both show a shimmer while loading, but stats used to drop
  /// a lone [CircularProgressIndicator] into an otherwise empty body. That made
  /// the three-second, three-request load feel like the screen had failed to
  /// render, with no hint of the cards that were on the way. Compose the same
  /// [ShimmerWidget] the other screens use into a skeleton that mirrors the
  /// period selector and the three result cards, so the loading state reads as
  /// "content is coming" instead of a blank screen.
  Widget _buildLoading(double sidePad) {
    return SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.fromLTRB(sidePad, 16, sidePad, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Mirror the period chips exactly: six 44 px placeholders with the
            // same 8 px spacing, filling one row on a phone and wrapping like
            // the real selector on a wide screen. The old 32 px placeholders
            // mirrored a chip that no longer exists.
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: List.generate(
                6,
                (_) => const ShimmerWidget(
                  height: 44,
                  width: 52,
                  borderRadius: 22,
                ),
              ),
            ),
            const SizedBox(height: 16),
            const ShimmerWidget(height: 210, borderRadius: 12),
            const SizedBox(height: 16),
            const ShimmerWidget(height: 200, borderRadius: 12),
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
    final double sidePad = _sidePadding(MediaQuery.sizeOf(context).width);
    return Scaffold(
      // The default app bar painted the heading after its back button, one
      // leading-button width right of the period chips and cards below it
      // (VUX19-10). Put the heading on the page's content grid instead; on a
      // wide screen that grid is the same centred 920 px column the cards use,
      // so the title is not stranded at the window edge.
      appBar: PageAppBar(title: 'Token Usage Stats', inset: sidePad),
      body: _loading
          ? _buildLoading(sidePad)
          : _error != null
              // Stats errors are humanised in [_load]; even so, a long message
              // (guidance naming Settings ▸ Connection, large text scaling)
              // overflows the non-scrolling ErrorWithRetry and can push Retry
              // off-screen. main.dart's init error is already wrapped this way —
              // do the same so Retry stays reachable at narrow widths.
              ? SingleChildScrollView(
                  child: ErrorWithRetry(message: _error!, onRetry: _load),
                )
              : RefreshIndicator(
                  onRefresh: () => _load(force: true),
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(sidePad, 16, sidePad, 16),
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
                      // The per-agent card's only empty state said "No agent
                      // data for this period" directly under cards already
                      // reporting zero tokens and zero runs. That stated the
                      // same fact a third time. When there are no per-agent
                      // rows, omit the card; the summary above already carries
                      // the honest zero state (VUX4-13).
                      if (_agents.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        _perAgentCard(),
                      ],
                      const SizedBox(height: 32),
                    ],
                  ),
                ),
    );
  }

  Widget _periodSelector() {
    // All six periods must be reachable at every width. The old horizontal
    // SingleChildScrollView kept them on one row, so at 390 px the last chip
    // (`ALL`) was clipped by the viewport edge — with no scrollbar, fade or
    // other hint that the row could be dragged, it read as a missing period
    // rather than a scrollable one. Wrapping onto a second line made every
    // period visible, but `ALL` then sat alone under a row of five, so the
    // six-way control read as broken (VUX13-11). Below ~480 px the chips share
    // one row as equal columns instead; wide screens keep the natural chips.
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 480) {
          return Row(
            children: [
              for (var i = 0; i < _allPeriods.length; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                Expanded(
                  child: _periodChip(_allPeriods[i], compact: true),
                ),
              ],
            ],
          );
        }
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final p in _allPeriods) _periodChip(p),
          ],
        );
      },
    );
  }

  Widget _periodChip(String period, {bool compact = false}) {
    final theme = Theme.of(context);
    final selected = period == _selectedPeriod;
    final labelStyle = TextStyle(
      fontSize: 13,
      fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
      color: selected
          ? theme.colorScheme.onPrimaryContainer
          : theme.colorScheme.onSurface,
    );
    // A `FilterChip` keeps its 48 px tap target but shrink-wraps the visible
    // pill inside an `Expanded` slot, so at 390 the six chips drew 26-50 px
    // wide and 34 px tall: `24H` was visibly wider because of its check mark,
    // the row was ragged, and the last chip stopped ~28 px short of the cards
    // (VUX38 §6). Draw the pill ourselves so the visible control is the tap
    // target at either width: 44 px tall, filling the column on a phone and
    // naturally sized in the wide `Wrap`. The smaller in-label check is kept
    // from VUX19-20 so the selected period is not signalled by fill alone.
    final pill = Material(
      color: selected ? theme.colorScheme.primaryContainer : Colors.transparent,
      shape: StadiumBorder(
        side: BorderSide(
          color: selected
              ? Colors.transparent
              : theme.colorScheme.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _selectPeriod(period),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (selected) ...[
                Icon(
                  Icons.check,
                  size: 12,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
                const SizedBox(width: 1),
              ],
              Text(
                period.toUpperCase(),
                maxLines: 1,
                textAlign: TextAlign.center,
                style: labelStyle,
              ),
            ],
          ),
        ),
      ),
    );
    // Keep both axes at the 44 px tap minimum on the wide `Wrap`: the short
    // labels (`1H`, `3H`, `7D`) shrink-wrapped to 40-41 px wide even though
    // every chip was 44 px tall, so their corners were a smaller target than
    // the rest of the row (VUX45 §9). The minimum widens the pill only; the
    // label stays centred and the 8 px gaps between chips are unchanged.
    return Semantics(
      selected: selected,
      child: SizedBox(
        height: 44,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44),
          child: pill,
        ),
      ),
    );
  }

  Widget _tokenUsageCard() {
    final usage = _tokenUsage;
    if (usage == null) {
      return Card(
        margin: _cardMargin,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: Text('No token usage data for this period',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
        ),
      );
    }
    final maxVal = [usage.inputTokens, usage.outputTokens]
        .reduce((a, b) => a > b ? a : b);
    return Card(
      margin: _cardMargin,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Token Usage',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 16),
            _tokenBar('Input', usage.inputTokens, maxVal,
                Theme.of(context).colorScheme.primary),
            const SizedBox(height: 10),
            _tokenBar('Output', usage.outputTokens, maxVal,
                Theme.of(context).colorScheme.tertiary),
            const SizedBox(height: 10),
            _tokenBar('Total', usage.inputTokens + usage.outputTokens,
                maxVal, Theme.of(context).colorScheme.secondary),
            const Divider(height: 24),
            _infoRow('Cost', _fmtCost(usage.cost)),
            _infoRow('Runs', '${usage.runs}'),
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
        // A zero value used to draw the full-width 15 %-grey track, which on
        // this surface measured ~1.1:1 and read as a disabled control while
        // the value beside it said 0. Draw a track only for real data, so an
        // empty period shows rows without phantom rails (VUX4-17).
        if (value > 0)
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
        margin: _cardMargin,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: Text('No timing data for this period',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
        ),
      );
    }
    // A zero-run period used to paint the full-width empty track (a 1.1:1
    // grey strip) over a legend reading 0.0 % four times, so the bar looked
    // full while the numbers said empty. Collapse the whole bar/legend block
    // to one explanatory line instead of drawing data that does not exist
    // (VUX4-17).
    final hasTiming = timing.generatingPct +
            timing.harnessPct +
            timing.waitPct +
            timing.idlePct >
        0;
    return Card(
      margin: _cardMargin,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Timing Breakdown',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 16),
            if (hasTiming) ...[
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
              _timingLegend('Generating', _fmtDuration(timing.generatingLabel),
                  timing.generatingPct, Colors.blue),
              _timingLegend('Harness', _fmtDuration(timing.harnessLabel),
                  timing.harnessPct, Colors.green),
              _timingLegend('Waiting', _fmtDuration(timing.waitLabel),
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
              _timingLegend('Idle', _idleLabel(timing),
                  timing.idlePct, Colors.grey),
            ] else
              // The empty period's note used to sit directly above the
              // divider and the totals, so it read as a caption for "Total
              // Duration / Total Runs" instead of a placeholder where the
              // breakdown bar would be (VUX13-11). Keep it in the chart's slot,
              // but as an icon-led line rather than a full-width grey pill:
              // at 1440 the fill stretched ~1 360 px for 30 characters and
              // read as a disabled field or a failed load, not as "nothing
              // happened in this period" (VUX19-17).
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(Icons.bar_chart_outlined,
                        size: 18,
                        color: Theme.of(context).colorScheme.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'No timed activity in this period.',
                        style: TextStyle(
                            fontSize: 13,
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
            const Divider(height: 24),
            // The run count already sits in the Token Usage card directly
            // above (`Runs`). Repeating it here as `Total Runs` printed the
            // same zero twice in a row on one screen (VUX33 #14); the timing
            // card now carries only the duration it is about.
            _infoRow('Total Duration', _fmtDuration(timing.totalLabel)),
          ],
        ),
      ),
    );
  }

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
          Text('${pct.toStringAsFixed(1)}%',
              style: TextStyle(
                  fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }

  Widget _perAgentCard() {
    if (_agents.isEmpty) {
      return Card(
        margin: _cardMargin,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: Text('No agent data for this period',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
        ),
      );
    }
    return Card(
      margin: _cardMargin,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Per Agent Breakdown',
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

  Widget _agentTile(_AgentStat agent) {
    return Padding(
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
              child: Text(agent.name,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
            ),
            Text(_fmtTokens(agent.tokenUsage.inputTokens + agent.tokenUsage.outputTokens),
                style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ],
        ),
        children: [
          _infoRow('Input', _fmtTokens(agent.tokenUsage.inputTokens)),
          _infoRow('Output', _fmtTokens(agent.tokenUsage.outputTokens)),
          _infoRow('Cost', '\$${agent.tokenUsage.cost.toStringAsFixed(4)}'),
          _infoRow('Runs', '${agent.tokenUsage.runs}'),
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
          // `Colors.grey` (#9E9E9E) on the card surface measured 2.33:1 —
          // below the 4.5:1 text minimum and visibly paler than the adjacent
          // Input/Output labels (VUX6-08). Use the theme's muted token, which
          // is contrast-checked against the surface.
          Text(label,
              style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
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
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}K';
    return '$n';
  }

  /// Insert the missing space between a duration and its unit.
  ///
  /// The backend/model labels are compact (`0ms`, `12.3s`, `1.5m`), which read
  /// as a single token next to a value column (VUX33 #14). Only the trailing
  /// unit is touched so compound values stay intact.
  String _fmtDuration(String label) {
    final m = RegExp(r'^(.*\d)(ms|s|m|h)$').firstMatch(label);
    if (m == null) return label;
    return '${m.group(1)} ${m.group(2)}';
  }

  /// Currency with two decimals, keeping four only for sub-cent costs.
  ///
  /// A run-less period used to print `$0.0000`, four zeros that read as an
  /// unresolved placeholder rather than "nothing spent" (VUX33 #14).
  String _fmtCost(double cost) {
    if (cost == 0) return r'$0.00';
    if (cost < 0.01) return '\$${cost.toStringAsFixed(4)}';
    return '\$${cost.toStringAsFixed(2)}';
  }

  /// Idle duration consistent with [TimingBreakdown.idlePct]: the portion of
  /// total time left after generating, harness and requested wait are removed.
  /// Mirrors the backend's idle definition (gap minus waiting) and the model's
  /// own duration formatting so the legend's value and percentage match.
  String _idleLabel(TimingBreakdown t) {
    final ms = (t.totalMs - t.generatingMs - t.harnessMs - t.waitRequestedMs)
        .clamp(0.0, double.infinity);
    if (ms >= 60000) return '${(ms / 60000).toStringAsFixed(1)} m';
    if (ms >= 1000) return '${(ms / 1000).toStringAsFixed(1)} s';
    return '${ms.toStringAsFixed(0)} ms';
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

  @override
  void paint(Canvas canvas, Size size) {
    final total = genPct + harnessPct + waitPct + idlePct;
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
      (genPct / total, Colors.blue),
      (harnessPct / total, Colors.green),
      (waitPct / total, Colors.orange),
      (idlePct / total, Colors.grey),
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
