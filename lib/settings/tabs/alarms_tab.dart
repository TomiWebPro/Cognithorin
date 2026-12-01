import 'package:flutter/material.dart';
import '../../services/api_service/alarm_service.dart';
import '../../services/api_service/api_client.dart';
import '../../services/api_service/models.dart';
import '../../services/cancel_token.dart';

class AlarmsTab extends StatefulWidget {
  final ApiClient apiClient;
  final List<AgentRecord> agents;

  const AlarmsTab({
    super.key,
    required this.apiClient,
    required this.agents,
  });

  @override
  State<AlarmsTab> createState() => _AlarmsTabState();
}

class _AlarmsTabState extends State<AlarmsTab> {
  String? _selectedAgentId;
  List<Map<String, dynamic>> _alarms = [];
  bool _loading = false;
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    if (widget.agents.isNotEmpty) {
      _selectedAgentId = widget.agents.first.agentId;
      _loadAlarms();
    }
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
      final alarms = (data['alarms'] as List<dynamic>?)
              ?.map((e) => e as Map<String, dynamic>)
              .toList() ??
          [];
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

  void _createAlarm() {
    final timeCtrl = TextEditingController();
    final msgCtrl = TextEditingController();
    String timeType = 'agent';
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Create Alarm'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: timeCtrl,
                decoration: const InputDecoration(
                    labelText: 'Time', hintText: '2026-06-09T10:00:00+00:00',
                    border: OutlineInputBorder(), isDense: true)),
            const SizedBox(height: 8),
            TextField(
                controller: msgCtrl,
                decoration: const InputDecoration(
                    labelText: 'Message', border: OutlineInputBorder(), isDense: true)),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: timeType,
              decoration: const InputDecoration(
                  labelText: 'Time Type', border: OutlineInputBorder(), isDense: true),
              items: const [
                DropdownMenuItem(value: 'agent', child: Text('Agent Time')),
                DropdownMenuItem(value: 'real', child: Text('Real Time')),
              ],
              onChanged: (v) => timeType = v ?? 'agent',
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final tempId = '__temp_${DateTime.now().millisecondsSinceEpoch}';
              final tempAlarm = <String, dynamic>{
                'id': tempId,
                'message': msgCtrl.text,
                'alarm_time': timeCtrl.text,
                'time_type': timeType,
                'triggered': false,
              };
              setState(() => _alarms.insert(0, tempAlarm));
              try {
                await widget.apiClient.post('/agents/$_selectedAgentId/alarms', body: {
                  'time': timeCtrl.text,
                  'message': msgCtrl.text,
                  'time_type': timeType,
                });
                _loadAlarms();
              } catch (e) {
                setState(() => _alarms.removeWhere((a) => a['id'] == tempId));
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(e.toString())));
                }
              }
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }

  Future<void> _cancelAlarm(String alarmId) async {
    final idx = _alarms.indexWhere((a) => a['id'] == alarmId);
    if (idx < 0) return;
    final agentId = _selectedAgentId;
    // The backend owner-scopes cancellation (`DELETE /alarms/{id}` requires
    // `?agent_id=`; Issue #145) and answers 422 without it. Route through the
    // typed service so the query param is always supplied.
    if (agentId == null) return;
    final removed = _alarms.removeAt(idx);
    setState(() {});
    try {
      await AlarmService(widget.apiClient)
          .cancelAlarm(alarmId, agentId: agentId);
      _loadAlarms();
    } catch (e) {
      _alarms.insert(idx, removed);
      setState(() {});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.agents.isEmpty) {
      return const Center(child: Text('No agents available'));
    }

    return Stack(
      children: [
        Column(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              // Same capped measure as the notes/diary pickers (VUX31-12).
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: DropdownButtonFormField<String>(
                    initialValue: _selectedAgentId,
                    decoration: const InputDecoration(
                        labelText: 'Agent', border: OutlineInputBorder(), isDense: true),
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
                                Text('No alarms',
                                    style: Theme.of(context).textTheme.titleMedium),
                                const SizedBox(height: 4),
                                Text(
                                  'Nothing scheduled for this agent. Tap + to create its first alarm.',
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
                            final triggered = alarm['triggered'] == true;
                            final isTemp = (alarm['id'] as String?)?.startsWith('__temp') ?? false;
                            return Opacity(
                              opacity: isTemp ? 0.6 : 1.0,
                              child: Card(
                                child: ListTile(
                                  leading: Icon(
                                  triggered ? Icons.alarm_off : Icons.alarm,
                                  color: triggered ? Colors.grey : Colors.orange,
                                ),
                                title: Text(alarm['message'] as String? ?? '',
                                    style: const TextStyle(fontWeight: FontWeight.w600)),
                                subtitle: Text(
                                  '${alarm['alarm_time'] ?? alarm['time'] ?? ''}  ·  ${alarm['time_type'] ?? 'agent'}',
                                  style: const TextStyle(fontSize: 12),
                                ),
                                trailing: triggered
                                    ? const Text('Triggered',
                                        style: TextStyle(fontSize: 12, color: Colors.grey))
                                    : IconButton(
                                        icon: const Icon(Icons.cancel, color: Colors.red),
                                        onPressed: () => _cancelAlarm(alarm['id'] as String),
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
            tooltip: 'Create alarm',
            onPressed: _createAlarm,
            child: const Icon(Icons.add),
          ),
        ),
      ],
    );
  }
}
