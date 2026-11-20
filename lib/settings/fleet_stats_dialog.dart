import 'package:flutter/material.dart';
import '../services/api_service/models.dart';
import '../services/api_service/stats_service.dart';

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

  const FleetStatsDialog({
    super.key,
    required this.statsService,
    required this.agents,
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

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void dispose() {
    _customPeriodCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    final period = _period;
    final agentId = _agentId;
    setState(() {
      _loading = true;
      _tokenError = null;
      _timingError = null;
    });

    await Future.wait([
      _fetchTokens(period, agentId),
      _fetchTiming(period, agentId),
    ]);
    // Only the most recent selection owns the loading indicator.
    if (mounted && _period == period && _agentId == agentId) {
      setState(() => _loading = false);
    }
  }

  Future<void> _fetchTokens(String period, String? agentId) async {
    try {
      final data = await widget.statsService.getTokenUsage(
        periods: [period],
        agentId: agentId,
      );
      final periods = data['periods'] as Map<String, dynamic>? ?? {};
      final raw = periods[period];
      if (!mounted || _period != period || _agentId != agentId) return;
      setState(() {
        _tokens = raw is Map<String, dynamic>
            ? PeriodTokenUsage.fromJson(raw)
            : null;
      });
    } catch (e) {
      if (!mounted || _period != period || _agentId != agentId) return;
      setState(() {
        _tokens = null;
        _tokenError = e.toString();
      });
    }
  }

  Future<void> _fetchTiming(String period, String? agentId) async {
    try {
      final data = await widget.statsService.getTiming(
        periods: [period],
        agentId: agentId,
      );
      final periods = data['periods'] as Map<String, dynamic>? ?? {};
      final raw = periods[period];
      final idle = data['idle'];
      if (!mounted || _period != period || _agentId != agentId) return;
      setState(() {
        _timing = raw is Map<String, dynamic>
            ? TimingBreakdown.fromJson(raw)
            : null;
        _idle = idle is Map<String, dynamic> ? idle : null;
      });
    } catch (e) {
      if (!mounted || _period != period || _agentId != agentId) return;
      setState(() {
        _timing = null;
        _idle = null;
        _timingError = e.toString();
      });
    }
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
      setState(() => _customError = 'Use 6h, 30d, 0.5h, or all');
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
      title: const Text('Backend Statistics'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Text('Period', style: TextStyle(fontSize: 12)),
                const SizedBox(width: 8),
                DropdownButton<String>(
                  value: _customOpen || !_statsPeriods.contains(_period)
                      ? customStatsPeriod
                      : _period,
                  items: [
                    for (final p in _statsPeriods)
                      DropdownMenuItem(value: p, child: Text(p)),
                    const DropdownMenuItem(
                      value: customStatsPeriod,
                      child: Text('Custom…'),
                    ),
                  ],
                  onChanged: _changePeriod,
                ),
                const SizedBox(width: 12),
                const Text('Agent', style: TextStyle(fontSize: 12)),
                const SizedBox(width: 8),
                Flexible(
                  child: DropdownButton<String?>(
                    value: _agentId,
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('All agents'),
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
            if (_customOpen)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _customPeriodCtrl,
                        decoration: InputDecoration(
                          labelText: 'Window (e.g. 6h, 30d, 0.5h, all)',
                          errorText: _customError,
                          isDense: true,
                        ),
                        onSubmitted: (_) => _applyCustomPeriod(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _applyCustomPeriod,
                      child: const Text('Apply'),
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
            else
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _section('Tokens ($_period)', [
                        if (_tokenError != null)
                          _error(_tokenError!)
                        else if (_tokens == null)
                          _empty()
                        else ...[
                          _row('Input tokens', _tokens!.inputTokens.toString()),
                          _row('Output tokens', _tokens!.outputTokens.toString()),
                          _row('Runs', _tokens!.runs.toString()),
                          _row('Cost', '\$${_tokens!.cost.toStringAsFixed(4)}'),
                        ],
                      ]),
                      const SizedBox(height: 12),
                      _section('Timing ($_period)', [
                        if (_timingError != null)
                          _error(_timingError!)
                        else if (_timing == null)
                          _empty()
                        else ...[
                          _row('Generating', _timing!.generatingLabel),
                          _row('Harness', _timing!.harnessLabel),
                          _row('Wait requested', _timing!.waitLabel),
                          _row('Idle', _timing!.idleLabel),
                          _row('Total', _timing!.totalLabel),
                          // GET /stats/timing includes `runs` (the number of
                          // runs aggregated into these totals), and Dart's
                          // TimingBreakdown already parses it — but the Timing
                          // section never rendered it, so the value was dead.
                          // Show it alongside the other timing figures, just as
                          // the Tokens section shows the token-stats run count.
                          _row('Runs', _timing!.runs.toString()),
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
                        _section('Idle breakdown ($_period)', [
                          _row('Idle gap', _formatMs(_idle!['idle_ms'])),
                          _row('Waiting gap', _formatMs(_idle!['waiting_ms'])),
                          _row('Total gap', _formatMs(_idle!['total_gap_ms'])),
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
          child: const Text('Close'),
        ),
      ],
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
        'Failed to load: $message',
        style: const TextStyle(fontSize: 12, color: Colors.red),
      );

  Widget _empty() => const Text('No data',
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
