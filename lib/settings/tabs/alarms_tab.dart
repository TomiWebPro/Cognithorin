import 'package:flutter/material.dart';
import '../../l10n/l10n.dart';
import '../agent_section_nav.dart';
import '../no_agents_view.dart';
import '../../services/api_service/api_client.dart';
import '../../services/api_service/models.dart';
import '../../services/cancel_token.dart';

class AlarmsTab extends StatefulWidget {
  final ApiClient apiClient;
  final List<AgentRecord> agents;
  /// Agent to select initially, e.g. handed over from the Agents tab.
  final String? initialAgentId;
  /// Changes on every hand-off so a repeat selection re-focuses this tab.
  final int focusToken;
  /// Reused by [AgentSectionNav] to jump to a sibling agent-data tab.
  final void Function(String agentId, String section)? onOpenAgentSection;

  /// Opens the global Time tab. Alarm times are validated against the agent
  /// clock from GET /time/config, so a rejected `agent` alarm must be fixable
  /// without bouncing back through the sidebar first.
  final VoidCallback? onOpenTime;

  /// Incremented by the host when the Time tab writes /time/config. When it
  /// changes, [AlarmsTab] re-reads the clock so its example time, inline
  /// validator and displayed ratio reflect the backend's current values — the
  /// tab stays alive inside TabBarView, so initState alone is not enough.
  final int clockVersion;

  /// Opens the Agents tab so an empty Alarms view is not a dead end — agents
  /// can only be created there.
  final VoidCallback? onOpenAgents;

  const AlarmsTab({
    super.key,
    required this.apiClient,
    required this.agents,
    this.initialAgentId,
    this.focusToken = 0,
    this.onOpenAgentSection,
    this.onOpenTime,
    this.clockVersion = 0,
    this.onOpenAgents,
  });

  @override
  State<AlarmsTab> createState() => _AlarmsTabState();
}

class _AlarmsTabState extends State<AlarmsTab> {
  String? _selectedAgentId;
  List<Map<String, dynamic>> _alarms = [];
  bool _loading = false;
  CancelToken? _cancelToken;

  /// GET /time/config drives the agent clock. AlarmService.set_alarm checks a
  /// new alarm's `time` against this clock for time_type='agent' (and converts
  /// the real-time delta for 'real'), so keep it to seed a valid example and to
  /// reject past times inline instead of round-tripping a 422 from the backend.
  Map<String, dynamic>? _timeConfig;

  /// The backend is inconsistent about an alarm's id key: list responses use
  /// `id` while POST /agents/{id}/alarms returns `alarm_id`. Every alarm action
  /// must read whichever key the record carries — a stale or cached record
  /// with only one of them used to crash the cancel button's `as String` cast,
  /// and could produce an `/alarms/null` request elsewhere. Returning null
  /// lets callers skip the action instead of sending a bad id.
  static String? _alarmId(Map<String, dynamic> alarm) {
    final id = alarm['alarm_id'] ?? alarm['id'];
    return id is String && id.isNotEmpty ? id : null;
  }

  /// GET /agents/{id}/alarms returns `alarms` as a list. A stale or hand-edited
  /// payload can carry a non-list value, or a single non-map element, and a bare
  /// `as List<dynamic>?` / `as Map<String, dynamic>` throws a TypeError on either
  /// (it does not yield null). Both casts run in [_loadAlarms]' try/catch, so one
  /// bad row used to discard the *whole* refresh and leave the list showing
  /// stale data. Skip malformed entries so every valid alarm still surfaces,
  /// matching the settings screen's `_alarmRecords` helper.
  static List<Map<String, dynamic>>? _alarmRecords(dynamic value) {
    if (value is! List) return null;
    return value.whereType<Map<String, dynamic>>().toList();
  }

  /// Reads an alarm's text fields (`message`, `time_type`) as strings. The list
  /// rows feed these straight into build(), and `as String?` throws a type error
  /// — it does not yield null — on a non-String, so a stale or cached payload
  /// carrying e.g. a number would take down the whole Settings screen. Every
  /// other wire reader in this tab already goes through toString()/tryParse;
  /// apply the same rule here, matching the Notes tab's title/content readers.
  static String _alarmText(Map<String, dynamic> alarm, String key) =>
      alarm[key]?.toString() ?? '';

  /// GET /agents/{id}/alarms returns `triggered` as a real bool, but a cached or
  /// hand-edited payload can carry an integer (0/1) or a string ("true"/"1").
  /// Comparing that directly with `== true` marks a fired alarm as still
  /// pending, so it keeps a Cancel button the router always 404s (cancel
  /// requires triggered=0) and never shows the "Triggered" state. Parse the
  /// common spellings like the other wire readers in this tab so the row stays
  /// correct even on stale data.
  static bool _alarmTriggered(Map<String, dynamic> alarm) {
    final value = alarm['triggered'];
    if (value is bool) return value;
    final raw = value?.toString().trim().toLowerCase();
    return raw == 'true' || raw == '1' || raw == 'yes';
  }

  /// POST /agents/{id}/alarms defaults `message` to "". An alarm created from
  /// the time field alone therefore rendered as a blank row title, with only
  /// the time/type subtitle to identify it. Mirror the Notes tab's title
  /// fallback so every row stays labelled even when the optional text is empty.
  static String _alarmLabel(Map<String, dynamic> alarm) {
    final message = _alarmText(alarm, 'message');
    return message.isEmpty ? tr('Alarm') : message;
  }

  /// GET /agents/{agent_id}/alarms returns `created_at` on every alarm (the
  /// rows are ordered by it), but the Alarms tab used to drop that field — the
  /// only backend timestamp with no surface here. Render it defensively: a
  /// null/absent value (e.g. the optimistic temp alarm) shows a dash, and an
  /// unparseable timestamp is echoed verbatim rather than blanked, matching the
  /// Notes tab's timestamp handling.
  static String _formatTimestamp(dynamic value) {
    final raw = value?.toString() ?? '';
    if (raw.isEmpty) return '-';
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;
    final y = parsed.year.toString().padLeft(4, '0');
    final mo = parsed.month.toString().padLeft(2, '0');
    final d = parsed.day.toString().padLeft(2, '0');
    final h = parsed.hour.toString().padLeft(2, '0');
    final mi = parsed.minute.toString().padLeft(2, '0');
    return '$y-$mo-$d  $h:$mi';
  }

  @override
  void initState() {
    super.initState();
    _loadTimeConfig();
    if (widget.agents.isNotEmpty) {
      _selectedAgentId = widget.initialAgentId ?? widget.agents.first.agentId;
      _loadAlarms();
    }
  }

  /// Best-effort read of GET /time/config. A failure never blocks creating an
  /// alarm: [_nowForTimeType] then falls back to the real UTC clock, which is
  /// exact for time_type='real' and a reasonable default for 'agent'.
  Future<void> _loadTimeConfig() async {
    try {
      final data = await widget.apiClient.get('/time/config');
      if (!mounted) return;
      setState(() => _timeConfig = data);
    } catch (_) {
      // Leave _timeConfig null so _nowForTimeType uses the real clock.
    }
  }

  /// The instant the backend compares a new alarm against: the agent clock for
  /// time_type='agent' (TimeService.now() == agent_epoch + (now - real_epoch)
  /// * ratio) or real UTC for 'real'. Returns a UTC instant so callers can
  /// compare it with a parsed ISO timestamp and build a valid example.
  DateTime _nowForTimeType(String timeType) {
    final realNow = DateTime.now().toUtc();
    if (timeType == 'real' || _timeConfig == null) return realNow;
    final realEpoch = DateTime.tryParse(_timeConfig!['real_epoch']?.toString() ?? '');
    final agentEpoch = DateTime.tryParse(_timeConfig!['agent_epoch']?.toString() ?? '');
    // Tolerate a stringified ratio from a cached/older /time/config payload:
    // `as num?` throws on a String, which would crash alarm-time validation
    // before the user can create anything. Parse through toString() instead.
    final ratio = num.tryParse(_timeConfig!['ratio']?.toString() ?? '')?.toDouble();
    if (realEpoch == null || agentEpoch == null || ratio == null) return realNow;
    final elapsedMicros = realNow.difference(realEpoch).inMicroseconds;
    return agentEpoch.add(Duration(microseconds: (elapsedMicros * ratio).round()));
  }

  @override
  void didUpdateWidget(AlarmsTab old) {
    super.didUpdateWidget(old);
    // The Time tab can change real_epoch/agent_epoch/ratio at any time (even
    // through this tab's own "Configure time" link). TabBarView keeps this tab
    // alive, so a clock change would otherwise leave _timeConfig — and with it
    // the hint, the past-time validator and the ratio row — stale. Re-read it
    // whenever the host signals a new config version.
    if (widget.clockVersion != old.clockVersion) {
      _loadTimeConfig();
    }
    final requested = widget.initialAgentId;
    final handoff = requested != null &&
        widget.focusToken != old.focusToken &&
        _selectedAgentId != requested;
    // The selected agent can be deleted from the Agents tab without a hand-off
    // (it was picked in this tab's own dropdown, so the focus token did not
    // change). DropdownButtonFormField asserts when its value is no longer one
    // of its items — re-point to a surviving agent before build runs instead of
    // crashing the whole Settings screen. Also seed a selection when agents
    // arrive after this tab was created with an empty list.
    final stale = _selectedAgentId != null &&
        !widget.agents.any((a) => a.agentId == _selectedAgentId);
    final missing = _selectedAgentId == null && widget.agents.isNotEmpty;
    if (!handoff && !stale && !missing) return;
    final next = widget.agents.isEmpty
        ? null
        : (handoff && widget.agents.any((a) => a.agentId == requested))
            ? requested
            : widget.agents.first.agentId;
    setState(() => _selectedAgentId = next);
    if (next != null) _loadAlarms();
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _loadAlarms() async {
    if (_selectedAgentId == null) return;
    _cancelToken?.cancel();
    _cancelToken = CancelToken();
    if (!_loading) setState(() => _loading = true);
    try {
      final data = await widget.apiClient.get(
        '/agents/$_selectedAgentId/alarms',
        cancelToken: _cancelToken,
      );
      final alarms = _alarmRecords(data['alarms']) ?? [];
      if (!mounted) return;
      setState(() {
        _alarms = alarms;
        _loading = false;
      });
    } catch (_) {
      if (mounted && _cancelToken?.isCancelled != true) {
        setState(() => _loading = false);
      }
    }
  }

  /// Alarms fire on the backend's clock, so their state changes with no action
  /// in this tab: GET /agents/{id}/alarms can return newly-fired rows and flip
  /// existing ones to `triggered` between visits. The list otherwise reloads
  /// only on agent switch / create / cancel, leaving a fired alarm showing a
  /// Cancel button that always 404s (the router's cancel requires triggered=0)
  /// and hiding alarms that just fired. Offer an explicit refresh; re-read the
  /// clock config alongside it so the ratio hint matches the fresh rows.
  Future<void> _refresh() async {
    await Future.wait([_loadAlarms(), _loadTimeConfig()]);
  }

  void _createAlarm() {
    final formKey = GlobalKey<FormState>();
    final timeCtrl = TextEditingController();
    final msgCtrl = TextEditingController();
    String timeType = 'agent';
    // Keep the dialog up while the POST is in flight. Popping first (as this
    // used to) disposed the controllers on a rejected write — e.g. a 422 when
    // the agent's clock advanced — and lost the time/message the user typed.
    // The inline error and disabled button let them correct it and retry.
    var saving = false;
    String? error;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          // Build the example from the same clock the backend checks against.
          // A real-clock "+1h" hint is in the agent's past whenever the Time
          // tab shifted agent_epoch (or set a ratio != 1), so copying it was
          // reliably rejected. Rebuild it when time_type changes.
          final exampleTime = _nowForTimeType(timeType)
              .add(const Duration(hours: 1))
              .toUtc()
              .toIso8601String();
          return AlertDialog(
            title: Text(tr('Create Alarm')),
            content: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                      controller: timeCtrl,
                      decoration: InputDecoration(
                          labelText: tr('Time'), hintText: exampleTime,
                          border: OutlineInputBorder(), isDense: true),
                      autofocus: true,
                      // POST /agents/{id}/alarms parses `time` with
                      // datetime.fromisoformat. Reject empty and unparseable
                      // values here so bad input gets inline feedback instead of
                      // a failed round-trip. The backend only rejects a *past*
                      // time for agent-type alarms — see the validator below.
                      validator: (v) {
                        final value = v?.trim() ?? '';
                        if (value.isEmpty) return tr('Required');
                        final parsed = DateTime.tryParse(value);
                        if (parsed == null) return tr('Use an ISO date-time');
                        // core/time/alarm_service.py::set_alarm only returns
                        // None (which POST surfaces as 422 "Alarm time is in
                        // the past") in its `agent` branch, where alarm_dt is
                        // compared to the agent clock. For `real` it merely
                        // converts the real-time delta — including a negative
                        // one — to agent time and stores the alarm, so the
                        // backend accepts a past real time with a 200. Applying
                        // the future check to both types rejected input the
                        // router accepts and showed a misleading inline error.
                        // Scope it to agent time so the form mirrors the router.
                        if (timeType == 'agent' &&
                            !parsed.isAfter(_nowForTimeType(timeType))) {
                          return tr('Time must be in the future (agent time)');
                        }
                        return null;
                      }),
                  const SizedBox(height: 8),
                  TextField(
                      controller: msgCtrl,
                      decoration: InputDecoration(
                          labelText: tr('Message'), border: OutlineInputBorder(), isDense: true)),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: timeType,
                    decoration: InputDecoration(
                        labelText: tr('Time Type'), border: OutlineInputBorder(), isDense: true),
                    items: [
                      DropdownMenuItem(value: 'agent', child: Text(tr('Agent Time'))),
                      DropdownMenuItem(value: 'real', child: Text(tr('Real Time'))),
                    ],
                    onChanged: (v) => setDialogState(() => timeType = v ?? 'agent'),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(tr('Failed to create alarm: {0}', [error]),
                        style: TextStyle(
                            fontSize: 12, color: Theme.of(ctx).colorScheme.error)),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                  onPressed: saving ? null : () => Navigator.pop(ctx),
                  child: Text(tr('Cancel'))),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (!formKey.currentState!.validate()) return;
                        setDialogState(() {
                          saving = true;
                          error = null;
                        });
                        final tempId = '__temp_${DateTime.now().millisecondsSinceEpoch}';
                        final tempAlarm = <String, dynamic>{
                          'id': tempId,
                          'message': msgCtrl.text,
                          'alarm_time': timeCtrl.text,
                          'time_type': timeType,
                          'triggered': false,
                          'created_at': DateTime.now().toUtc().toIso8601String(),
                        };
                        setState(() => _alarms.insert(0, tempAlarm));
                        try {
                          await widget.apiClient.post('/agents/$_selectedAgentId/alarms', body: {
                            'time': timeCtrl.text,
                            'message': msgCtrl.text,
                            'time_type': timeType,
                          });
                          _loadAlarms();
                          if (ctx.mounted) Navigator.pop(ctx);
                        } catch (e) {
                          // Roll back the optimistic row but keep the dialog and
                          // its inputs alive so the user can fix the time and retry.
                          if (mounted) {
                            setState(() => _alarms
                                .removeWhere((a) => _alarmId(a) == tempId));
                          }
                          if (ctx.mounted) {
                            setDialogState(() {
                              saving = false;
                              error = e.toString();
                            });
                          }
                        }
                      },
                child: saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(tr('Create')),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _cancelAlarm(String alarmId) async {
    // Issue #145: the cancel route is owner-scoped and requires the owning
    // agent id as a query param (foreign/missing owner -> 404/422).
    final ownerId = _selectedAgentId;
    if (ownerId == null) return;
    final idx = _alarms.indexWhere((a) => _alarmId(a) == alarmId);
    if (idx < 0) return;
    final agentId = _selectedAgentId;
    // The backend owner-scopes cancellation (`DELETE /alarms/{id}` requires
    // `?agent_id=`; Issue #145) and answers 422 without it. Route through the
    // typed service so the query param is always supplied.
    if (agentId == null) return;
    final removed = _alarms.removeAt(idx);
    setState(() {});
    try {
      await widget.apiClient.delete('/alarms/$alarmId?agent_id=$ownerId');
      _loadAlarms();
    } catch (e) {
      if (mounted) {
        _alarms.insert(idx, removed);
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.agents.isEmpty) {
      return NoAgentsView(onOpenAgents: widget.onOpenAgents);
    }

    return Stack(
      children: [
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _selectedAgentId,
                      decoration: InputDecoration(
                          labelText: tr('Agent'), border: OutlineInputBorder(), isDense: true),
                      items: widget.agents
                          .map((a) => DropdownMenuItem(
                              value: a.agentId, child: Text('${a.name} (${a.agentId})')))
                          .toList(),
                      onChanged: (v) {
                        setState(() => _selectedAgentId = v);
                        _loadAlarms();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.refresh, size: 20),
                    tooltip: tr('Refresh alarms'),
                    // _loadAlarms drives the existing loading indicator, so
                    // disable while it runs to avoid overlapping reads.
                    onPressed: _loading ? null : _refresh,
                  ),
                ],
              ),
            ),
            if (widget.onOpenAgentSection != null && _selectedAgentId != null)
              AgentSectionNav(
                agentId: _selectedAgentId!,
                current: 'alarms',
                onOpen: widget.onOpenAgentSection!,
              ),
            // GET /time/config drives the agent clock that `agent` alarm times
            // are checked against. Surface the live ratio here and link to the
            // Time tab (index 8) so a rejected "time is in the past" alarm has a
            // direct path to the clock instead of a dead end. The ratio is
            // displayed via toString() because older/cached payloads may carry
            // it as a string rather than a num.
            if (widget.onOpenTime != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Row(
                  children: [
                    const Icon(Icons.schedule, size: 14, color: Colors.grey),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        tr('Agent clock ratio: {0}', [_timeConfig?['ratio'] ?? '…']),
                        style: const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                    ),
                    TextButton(
                      onPressed: widget.onOpenTime,
                      child: Text(tr('Configure time'),
                          style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _alarms.isEmpty
                      // One floating sentence with no icon, no explanation
                      // and no hint that the + button creates one
                      // (VUX31-11). Follow the Agent World empty-state
                      // pattern: icon, title, one sentence, next step.
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(32),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.alarm_off_outlined,
                                    size: 48,
                                    color: Theme.of(context).colorScheme.outline),
                                const SizedBox(height: 12),
                                Text(tr('No alarms'),
                                    style: Theme.of(context).textTheme.titleMedium),
                                const SizedBox(height: 4),
                                Text(
                                  tr('Nothing scheduled for this agent. Tap + to create its first alarm.'),
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                                      ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.builder(
                          // Bottom inset clears the FAB (VUX31-09).
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                          itemCount: _alarms.length,
                          itemBuilder: (context, index) {
                            final alarm = _alarms[index];
                            final alarmId = _alarmId(alarm);
                            final message = _alarmLabel(alarm);
                            final timeType = _alarmText(alarm, 'time_type');
                            final triggered = _alarmTriggered(alarm);
                            final isTemp = alarmId?.startsWith('__temp') ?? false;
                            return Opacity(
                              opacity: isTemp ? 0.6 : 1.0,
                              child: Card(
                                child: ListTile(
                                  leading: Icon(
                                  triggered ? Icons.alarm_off : Icons.alarm,
                                  color: triggered ? Colors.grey : Colors.orange,
                                ),
                                title: Text(message,
                                    style: const TextStyle(fontWeight: FontWeight.w600)),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${alarm['alarm_time'] ?? alarm['time'] ?? ''}  |  ${timeType.isEmpty ? 'agent' : timeType}',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    Text(
                                      tr('Created: {0}', [_formatTimestamp(alarm['created_at'])]),
                                      style: const TextStyle(
                                          fontSize: 10, color: Colors.grey),
                                    ),
                                  ],
                                ),
                                trailing: triggered
                                    ? Text(tr('Triggered'),
                                        style: TextStyle(fontSize: 12, color: Colors.grey))
                                    : IconButton(
                                        icon: const Icon(Icons.cancel, color: Colors.red),
                                        onPressed: () {
                                          final id = _alarmId(alarm);
                                          if (id != null) _cancelAlarm(id);
                                        },
                                      ),
                                ),
                              ),
                            );
                          },
                        ),
             ),
           ],
         ),
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton(
            heroTag: 'add_alarm',
            tooltip: tr('Create alarm'),
            onPressed: _createAlarm,
            child: const Icon(Icons.add),
          ),
        ),
      ],
    );
  }
}
