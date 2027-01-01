import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import '../services/api_service/models.dart';
import '../services/api_service/stats_service.dart';
import 'agent_section_nav.dart';

/// Windows offered by the backend stats routers (DEFAULT_PERIODS in
/// api_service/routers/stats_router.py).
const _statsPeriods = <String>['1h', '3h', '12h', '24h', '7d', 'all'];

/// Dropdown sentinel for a user-supplied window. The routers pass `periods`
/// straight through to Tracker._period_to_hours (endpoint/database.py), which
/// accepts any `<number>h` / `<number>d` window — not just the six defaults —
/// so the selector must be able to reach those values too.
const customStatsPeriod = '__custom__';

/// Mirrors Tracker._period_to_hours: `all`, or a number followed by `h`/`d`.
/// Reject anything else so the UI never sends a window the backend silently
/// maps to None (and returns no data for).
bool isValidStatsPeriod(String value) {
  final text = value.trim();
  if (text.isEmpty) return false;
  if (text == 'all') return true;
  return RegExp(r'^\d+(\.\d+)?[hd]$').hasMatch(text);
}

/// Exposes the backend's *global* stats capabilities, which previously had no
/// control in the settings UI:
///
///   GET /stats/tokens -> {"periods": {"24h": {input_tokens,
///                                             output_tokens, cost, runs}}}
///   GET /stats/timing -> {"periods": {"24h": {generating_ms, harness_ms,
///                                             wait_requested_ms, total_ms,
///                                             runs}},
///                          "idle": {idle_ms, waiting_ms, total_gap_ms}}
///
/// The Fleet Runtime overview uses the per-agent (`/by-agent`) variants; these
/// endpoints aggregate across every agent and accept an optional `agent_id`
/// filter. The period selector and agent filter mirror the query parameters
/// the routers accept. Both requests are best-effort and independent: a stats
/// outage in one section never hides the other, and stale responses for an
/// older period/agent never overwrite the current selection.
class FleetStatsDialog extends StatefulWidget {
  final StatsService statsService;
  final List<AgentRecord> agents;
  /// When an agent is selected, the stats dialog is effectively an agent-data
  /// view. Every other such view (the Apps/Notes/Diary/Alarms tabs and the
  /// Context/Runtime dialogs) offers [AgentSectionNav]; without this callback
  /// the stats view was a navigation dead end — a user who spotted a spike for
  /// one agent had no way to reach that agent's notes, diary, alarms or runtime
  /// without closing the dialog and hunting back through the Agents tab.
  final void Function(String agentId, String section)? onOpenAgentSection;
  /// Preselects the agent whose Stats view was opened from another agent-data
  /// view through [AgentSectionNav]. Without it the dialog always opened on
  /// "All agents", so the new 'stats' chip offered no way back to a specific
  /// agent's numbers. An id that is no longer in [agents] falls back to all.
  final String? initialAgentId;

  const FleetStatsDialog({
    super.key,
    required this.statsService,
    required this.agents,
    this.onOpenAgentSection,
    this.initialAgentId,
  });

  @override
  State<FleetStatsDialog> createState() => _FleetStatsDialogState();
}

class _FleetStatsDialogState extends State<FleetStatsDialog> {
  String _period = '24h';
  final _customPeriodCtrl = TextEditingController();
  bool _customOpen = false;
  String? _customError;
  String? _agentId; // null = all agents
  bool _loading = false;
  PeriodTokenUsage? _tokens;
  TimingBreakdown? _timing;
  Map<String, dynamic>? _idle;
  String? _tokenError;
  String? _timingError;

  /// The routers accept a comma-separated `periods` list and return **every**
  /// requested window in one response (see stats_router.py). The single-window
  /// selector above could only ever send one period, so that capability had no
  /// surface in the UI. Compare mode requests all backend default periods in a
  /// single call per endpoint and renders them side by side, so short and long
  /// windows can be read together without reopening the dialog six times.
  bool _comparePeriods = false;
  Map<String, PeriodTokenUsage> _tokensByPeriod = {};
  Map<String, TimingBreakdown> _timingByPeriod = {};

  @override
  void initState() {
    super.initState();
    final initial = widget.initialAgentId;
    if (initial != null && widget.agents.any((a) => a.agentId == initial)) {
      _agentId = initial;
    }
    _fetch();
  }

  @override
  void dispose() {
    _customPeriodCtrl.dispose();
    super.dispose();
  }

  /// Reads the `periods` map of a `GET /stats/tokens` / `GET /stats/timing`
  /// response defensively. Both routers proxy the tracker's nested dicts
  /// verbatim with no validation, so a stale/cached payload (or a hand-edited
  /// stats row) can carry a non-map `periods` value. `as Map<String, dynamic>?`
  /// throws a TypeError on a wrong type rather than yielding null — and because
  /// the whole fetch sits inside a try/catch, that one bad value discards every
  /// period this dialog could otherwise show and surfaces a raw cast error.
  /// Yielding an empty map instead keeps the rest of the (valid) response
  /// usable, matching the per-agent stats hardening in SettingsScreen.
  static Map<String, dynamic> _statsPeriodMap(dynamic value) =>
      value is Map<String, dynamic> ? value : const <String, dynamic>{};

  Future<void> _fetch() async {
    final period = _period;
    final agentId = _agentId;
    final compare = _comparePeriods;
    setState(() {
      _loading = true;
      _tokenError = null;
      _timingError = null;
    });

    await Future.wait([
      _fetchTokens(period, agentId, compare),
      _fetchTiming(period, agentId, compare),
    ]);
    // Only the most recent selection owns the loading indicator. Compare mode
    // is part of the request identity so a slower single-window response cannot
    // clear the spinner for a freshly started comparison (or vice versa).
    if (mounted &&
        _period == period &&
        _agentId == agentId &&
        _comparePeriods == compare) {
      setState(() => _loading = false);
    }
  }

  /// Requests one window in normal mode, or all default periods in compare
  /// mode. Both are single calls: the backend splits the comma-joined list and
  /// returns a `{"periods": {<window>: {...}}}` map for every requested window.
  Future<void> _fetchTokens(
      String period, String? agentId, bool compare) async {
    try {
      final data = await widget.statsService.getTokenUsage(
        periods: compare ? _statsPeriods : [period],
        agentId: agentId,
      );
      final periods = _statsPeriodMap(data['periods']);
      if (!mounted ||
          _period != period ||
          _agentId != agentId ||
          _comparePeriods != compare) {
        return;
      }
      if (compare) {
        final parsed = <String, PeriodTokenUsage>{};
        for (final p in _statsPeriods) {
          final raw = periods[p];
          if (raw is Map<String, dynamic>) {
            parsed[p] = PeriodTokenUsage.fromJson(raw);
          }
        }
        setState(() {
          _tokensByPeriod = parsed;
          _tokens = null;
        });
      } else {
        final raw = periods[period];
        setState(() {
          _tokens = raw is Map<String, dynamic>
              ? PeriodTokenUsage.fromJson(raw)
              : null;
          _tokensByPeriod = {};
        });
      }
    } catch (e) {
      if (!mounted ||
          _period != period ||
          _agentId != agentId ||
          _comparePeriods != compare) {
        return;
      }
      setState(() {
        _tokens = null;
        _tokensByPeriod = {};
        _tokenError = e.toString();
      });
    }
  }

  Future<void> _fetchTiming(
      String period, String? agentId, bool compare) async {
    try {
      final data = await widget.statsService.getTiming(
        periods: compare ? _statsPeriods : [period],
        agentId: agentId,
      );
      final periods = _statsPeriodMap(data['periods']);
      final idle = data['idle'];
      if (!mounted ||
          _period != period ||
          _agentId != agentId ||
          _comparePeriods != compare) {
        return;
      }
      if (compare) {
        final parsed = <String, TimingBreakdown>{};
        for (final p in _statsPeriods) {
          final raw = periods[p];
          if (raw is Map<String, dynamic>) {
            parsed[p] = TimingBreakdown.fromJson(raw);
          }
        }
        setState(() {
          _timingByPeriod = parsed;
          _timing = null;
          // GET /stats/timing computes `idle` from the first requested window
          // (`period_list[0]`), which is the first default period in compare
          // mode. Keep it and label it with that window in the view below.
          _idle = idle is Map<String, dynamic> ? idle : null;
        });
      } else {
        final raw = periods[period];
        setState(() {
          _timing = raw is Map<String, dynamic>
              ? TimingBreakdown.fromJson(raw)
              : null;
          _timingByPeriod = {};
          _idle = idle is Map<String, dynamic> ? idle : null;
        });
      }
    } catch (e) {
      if (!mounted ||
          _period != period ||
          _agentId != agentId ||
          _comparePeriods != compare) {
        return;
      }
      setState(() {
        _timing = null;
        _timingByPeriod = {};
        _idle = null;
        _timingError = e.toString();
      });
    }
  }

  void _toggleCompare(bool value) {
    if (value == _comparePeriods) return;
    // A pending custom-window draft is irrelevant in compare mode; close it so
    // the control row does not show two competing period UIs at once.
    setState(() {
      _comparePeriods = value;
      _customOpen = false;
    });
    _fetch();
  }

  void _changePeriod(String? value) {
    if (value == null) return;
    if (value == customStatsPeriod) {
      // Reveal the input instead of changing the window: an unapplied draft
      // must not overwrite the data currently on screen.
      setState(() {
        _customOpen = true;
        _customPeriodCtrl.text =
            _statsPeriods.contains(_period) ? '' : _period;
        _customError = null;
      });
      return;
    }
    final changed = value != _period;
    setState(() {
      _customOpen = false;
      _period = value;
    });
    if (changed) _fetch();
  }

  void _applyCustomPeriod() {
    final text = _customPeriodCtrl.text.trim();
    if (!isValidStatsPeriod(text)) {
      setState(() => _customError = tr('Use 6h, 30d, 0.5h, or all'));
      return;
    }
    final changed = text != _period;
    setState(() {
      _customError = null;
      _customOpen = false;
      _period = text;
    });
    if (changed) _fetch();
  }

  void _changeAgent(String? value) {
    if (value == _agentId) return;
    setState(() => _agentId = value);
    _fetch();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Backend Statistics')),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                // Compare mode drives its own window list (all backend
                // defaults), so the single-period selector is hidden to avoid
                // implying that its choice still applies.
                if (!_comparePeriods) ...[
                  Text(tr('Period'), style: TextStyle(fontSize: 12)),
                  const SizedBox(width: 8),
                  DropdownButton<String>(
                    value: _customOpen || !_statsPeriods.contains(_period)
                        ? customStatsPeriod
                        : _period,
                    items: [
                      for (final p in _statsPeriods)
                        DropdownMenuItem(value: p, child: Text(p)),
                      DropdownMenuItem(
                        value: customStatsPeriod,
                        child: Text(tr('Custom…')),
                      ),
                    ],
                    onChanged: _changePeriod,
                  ),
                  const SizedBox(width: 12),
                ],
                Text(tr('Agent'), style: TextStyle(fontSize: 12)),
                const SizedBox(width: 8),
                Flexible(
                  child: DropdownButton<String?>(
                    value: _agentId,
                    isExpanded: true,
                    items: [
                      DropdownMenuItem<String?>(
                        value: null,
                        child: Text(tr('All agents')),
                      ),
                      ...widget.agents.map(
                        (a) => DropdownMenuItem<String?>(
                          value: a.agentId,
                          child: Text(a.name, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                    ],
                    onChanged: _changeAgent,
                  ),
                ),
              ],
            ),
            // A single-agent filter turns this into an agent-data view, so
            // offer the same section jump bar the other agent views do — the
            // stats only say *which* agent is busy; the nav reaches *why*.
            // Guard on the agent still existing: a background reload can drop
            // it while the dialog is open, and navigating to a deleted agent
            // would leave the destination tab pointing at a stale id.
            if (_agentId != null &&
                widget.onOpenAgentSection != null &&
                widget.agents.any((a) => a.agentId == _agentId))
              AgentSectionNav(
                agentId: _agentId!,
                current: 'stats',
                onOpen: widget.onOpenAgentSection!,
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: FilterChip(
                avatar: const Icon(Icons.compare_arrows, size: 14),
                label: Text(tr('Compare all periods'),
                    style: TextStyle(fontSize: 12)),
                tooltip:
                    tr('Request every backend period in one call and compare them'),
                selected: _comparePeriods,
                visualDensity: VisualDensity.compact,
                onSelected: _toggleCompare,
              ),
            ),
            if (_customOpen)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _customPeriodCtrl,
                        decoration: InputDecoration(
                          labelText: tr('Window (e.g. 6h, 30d, 0.5h, all)'),
                          errorText: _customError,
                          isDense: true,
                        ),
                        onSubmitted: (_) => _applyCustomPeriod(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _applyCustomPeriod,
                      child: Text(tr('Apply')),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_comparePeriods)
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_tokenError != null) _error(_tokenError!),
                      if (_timingError != null) _error(_timingError!),
                      if (_tokenError == null &&
                              _tokensByPeriod.isEmpty &&
                              _timingError == null &&
                              _timingByPeriod.isEmpty)
                        _empty()
                      else
                        _comparisonTable(),
                      // GET /stats/timing computes `idle` from the first
                      // requested window, which is the first default period in
                      // compare mode. Label it with that window instead of
                      // leaving an unqualified idle block beside the table.
                      if (_idle != null) ...[
                        const SizedBox(height: 12),
                        _section(tr('Idle breakdown ({0})', [_statsPeriods.first]), [
                          _row(tr('Idle gap'), _formatMs(_idle!['idle_ms'])),
                          _row(tr('Waiting gap'), _formatMs(_idle!['waiting_ms'])),
                          _row(tr('Total gap'), _formatMs(_idle!['total_gap_ms'])),
                        ]),
                      ],
                    ],
                  ),
                ),
              )
            else
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _section(tr('Tokens ({0})', [_period]), [
                        if (_tokenError != null)
                          _error(_tokenError!)
                        else if (_tokens == null)
                          _empty()
                        else ...[
                          _row(tr('Input tokens'), _tokens!.inputTokens.toString()),
                          _row(tr('Output tokens'), _tokens!.outputTokens.toString()),
                          _row(tr('Runs'), _tokens!.runs.toString()),
                          _row(tr('Cost'), '\$${_tokens!.cost.toStringAsFixed(4)}'),
                        ],
                      ]),
                      const SizedBox(height: 12),
                      _section(tr('Timing ({0})', [_period]), [
                        if (_timingError != null)
                          _error(_timingError!)
                        else if (_timing == null)
                          _empty()
                        else ...[
                          _row(tr('Generating'), _timing!.generatingLabel),
                          _row(tr('Harness'), _timing!.harnessLabel),
                          _row(tr('Wait requested'), _timing!.waitLabel),
                          _row(tr('Idle'), _timing!.idleLabel),
                          _row(tr('Total'), _timing!.totalLabel),
                          // GET /stats/timing includes `runs` (the number of
                          // runs aggregated into these totals), and Dart's
                          // TimingBreakdown already parses it — but the Timing
                          // section never rendered it, so the value was dead.
                          // Show it alongside the other timing figures, just as
                          // the Tokens section shows the token-stats run count.
                          _row(tr('Runs'), _timing!.runs.toString()),
                        ],
                      ]),
                      // GET /stats/timing returns `idle` next to `periods`, but
                      // the backend computes it independently of the per-period
                      // timing totals (get_idle_breakdown over the window's
                      // hours). A period with no recorded runs therefore has a
                      // null `_timing` yet can still carry a real idle breakdown.
                      // Rendering the idle rows inside the timing branch hid
                      // that data behind a "No data" line; give it its own
                      // section so every value the router returns is reachable.
                      if (_idle != null) ...[
                        const SizedBox(height: 12),
                        _section(tr('Idle breakdown ({0})', [_period]), [
                          _row(tr('Idle gap'), _formatMs(_idle!['idle_ms'])),
                          _row(tr('Waiting gap'), _formatMs(_idle!['waiting_ms'])),
                          _row(tr('Total gap'), _formatMs(_idle!['total_gap_ms'])),
                        ]),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Close')),
        ),
      ],
    );
  }

  /// Renders the multi-period response as a compact matrix: one column per
  /// backend period, one row per token/timing metric. A period with no recorded
  /// runs is still present in the response with zeroed values, so cells show
  /// real zeros rather than dashes; only a period the backend omitted (or a
  /// malformed entry) shows '-'. Horizontal scrolling keeps all default
  /// windows reachable in the dialog's constrained width.
  Widget _comparisonTable() {
    const cellStyle = TextStyle(fontSize: 11);
    const headerStyle = TextStyle(fontSize: 11, fontWeight: FontWeight.bold);
    final header = <Widget>[
      Padding(
          padding: EdgeInsets.all(4),
          child: Text(tr('Metric'), style: headerStyle)),
      for (final p in _statsPeriods)
        Padding(padding: const EdgeInsets.all(4), child: Text(p, style: headerStyle)),
    ];
    final rows = <List<String>>[
      [
        tr('Tokens in'),
        for (final p in _statsPeriods)
          _tokensByPeriod[p]?.inputTokens.toString() ?? '-',
      ],
      [
        tr('Tokens out'),
        for (final p in _statsPeriods)
          _tokensByPeriod[p]?.outputTokens.toString() ?? '-',
      ],
      [
        tr('Token runs'),
        for (final p in _statsPeriods) _tokensByPeriod[p]?.runs.toString() ?? '-',
      ],
      [
        tr('Cost'),
        for (final p in _statsPeriods)
          _tokensByPeriod[p] == null
              ? '-'
              : '\$${_tokensByPeriod[p]!.cost.toStringAsFixed(4)}',
      ],
      [
        tr('Generating'),
        for (final p in _statsPeriods)
          _timingByPeriod[p]?.generatingLabel ?? '-',
      ],
      [
        tr('Harness'),
        for (final p in _statsPeriods) _timingByPeriod[p]?.harnessLabel ?? '-',
      ],
      [
        tr('Wait'),
        for (final p in _statsPeriods) _timingByPeriod[p]?.waitLabel ?? '-',
      ],
      [
        tr('Total'),
        for (final p in _statsPeriods) _timingByPeriod[p]?.totalLabel ?? '-',
      ],
      [
        tr('Timing runs'),
        for (final p in _statsPeriods) _timingByPeriod[p]?.runs.toString() ?? '-',
      ],
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        defaultColumnWidth: const FixedColumnWidth(72),
        border: TableBorder.all(
          color: Theme.of(context).dividerColor.withValues(alpha: 0.4),
        ),
        children: [
          TableRow(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLowest,
            ),
            children: header,
          ),
          for (final row in rows)
            TableRow(
              children: [
                for (final cell in row)
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: Text(cell, style: cellStyle),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _section(String title, List<Widget> children) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          const SizedBox(height: 6),
          ...children,
        ],
      );

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label,
                style:
                    const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
            Text(value, style: const TextStyle(fontSize: 12)),
          ],
        ),
      );

  Widget _error(String message) => Text(
        tr('Failed to load: {0}', [message]),
        style: const TextStyle(fontSize: 12, color: Colors.red),
      );

  Widget _empty() => Text(tr('No data'),
      style: TextStyle(fontSize: 12, color: Colors.grey));

  static String _formatMs(dynamic value) {
    // A cached or older payload can carry an idle duration as a string. `as
    // num?` throws a type error on a String (it does not yield null), and this
    // helper runs inside build() — a bad value would take down the whole stats
    // dialog. Parse through toString() like the note-counter readers do.
    final ms = num.tryParse(value?.toString() ?? '')?.toDouble();
    if (ms == null) return '-';
    if (ms >= 60000) return '${(ms / 60000).toStringAsFixed(1)}m';
    if (ms >= 1000) return '${(ms / 1000).toStringAsFixed(1)}s';
    return '${ms.toStringAsFixed(0)}ms';
  }
}
