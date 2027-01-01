import 'package:flutter/material.dart';
import '../../l10n/l10n.dart';
import '../../services/api_service/models.dart';

const _statusColor = <String, Color>{
  'active': Colors.green,
  'paused': Colors.red,
  'idle': Colors.orange,
};

/// GET /agents returns `created_at` and `updated_at` on every agent record,
/// but the Agents tab was the last data view still hiding its backend
/// timestamps (Notes, Alarms and Diary already surface theirs). Render them
/// defensively: a null/absent value (e.g. from an older cached payload) shows a
/// dash, and an unparseable timestamp is echoed verbatim rather than blanked —
/// the same rule the other three tabs use.
String _formatTimestamp(dynamic value) {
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

/// Opens an agent-scoped section in another Settings tab. `section` is one of
/// 'apps', 'notes', 'diary' or 'alarms'.
typedef AgentSectionOpener = void Function(String agentId, String section);

class AgentsTab extends StatelessWidget {
  final List<AgentRecord> agents;
  final Future<void> Function(String agentId) onDelete;
  final VoidCallback onAdd;
  final void Function(AgentRecord agent) onEditContextWindow;
  final void Function(AgentRecord agent) onEditPastActions;
  /// Returns true only when the backend accepted the write, so callers can
  /// avoid reporting success for a rejected update.
  final Future<bool> Function(String agentId, Map<String, dynamic> fields) onToggleField;
  final void Function(AgentRecord agent, {required bool backup}) onLinkModel;
  final Future<void> Function(AgentRecord agent) onViewContext;
  final Future<void> Function(AgentRecord agent) onViewRuntime;
  final VoidCallback onViewFleetRuntime;
  final VoidCallback onViewFleetStats;
  final AgentSectionOpener onOpenAgentSection;

  const AgentsTab({
    super.key,
    required this.agents,
    required this.onDelete,
    required this.onAdd,
    required this.onEditContextWindow,
    required this.onEditPastActions,
    required this.onToggleField,
    required this.onLinkModel,
    required this.onViewContext,
    required this.onViewRuntime,
    required this.onViewFleetRuntime,
    required this.onViewFleetStats,
    required this.onOpenAgentSection,
  });

  @override
  Widget build(BuildContext context) {
    if (agents.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tr('No agents configured')),
            const SizedBox(height: 12),
            FilledButton.icon(
              icon: const Icon(Icons.add),
              label: Text(tr('Add Agent')),
              onPressed: onAdd,
            ),
          ],
        ),
      );
    }
    return Stack(
      children: [
        ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
          itemCount: agents.length + 2,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: const Icon(Icons.dashboard_customize),
                  title: Text(tr('Fleet Runtime Overview'),
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(
                      tr('Batched status of all agents (GET /agents/runtime)'),
                      style: TextStyle(fontSize: 12)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: onViewFleetRuntime,
                ),
              );
            }
            if (index == 1) {
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: const Icon(Icons.bar_chart),
                  title: Text(tr('Backend Statistics'),
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(
                      tr('Global token & timing stats (GET /stats/tokens, /stats/timing)'),
                      style: TextStyle(fontSize: 12)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: onViewFleetStats,
                ),
              );
            }
            final a = agents[index - 2];
            final statusColor = _statusColor[a.status] ?? Colors.grey;
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ExpansionTile(
                leading: Icon(Icons.person, size: 24, color: statusColor),
                title: Row(
                  children: [
                    Flexible(child: Text(a.name, style: const TextStyle(fontWeight: FontWeight.w600))),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(tr(a.status),
                          style: TextStyle(fontSize: 10, color: statusColor, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
                subtitle: Text(tr('ID: {0}  |  CW: {1}', [a.agentId, a.contextWindow]),
                    style: const TextStyle(fontSize: 12)),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _agentField(tr('Context Window'), a.contextWindow.toString()),
                        _agentField(tr('Past Actions'), a.maxPastActions.toString()),
                        // The backend stores an unlinked model as an empty
                        // string (COALESCE on PUT), so render it like null.
                        _agentField(tr('Primary Model'),
                            (a.modelRef?.isNotEmpty ?? false) ? a.modelRef! : '(none)'),
                        _agentField(tr('Backup Model'),
                            (a.backupModelRef?.isNotEmpty ?? false) ? a.backupModelRef! : '(none)'),
                        // Both timestamps come from GET /agents (parsed into
                        // AgentRecord.createdAt/updatedAt) and had no surface
                        // anywhere in the settings UI. Match the Notes, Alarms
                        // and Diary tabs by showing them here.
                        _agentField(tr('Created'), _formatTimestamp(a.createdAt)),
                        _agentField(tr('Updated'), _formatTimestamp(a.updatedAt)),
                        const Divider(height: 16),
                        // PUT /agents/{agent_id} only forwards
                        // `agent_can_change_max_past_actions` and `show_time`
                        // of the agent's toggle flags. `show_context_window`,
                        // `show_notes` and `show_diary` are returned by GET but
                        // silently ignored on update — rendering them as
                        // switches would flip the optimistic UI and then snap
                        // back on reload. Surface them as read-only values so
                        // the state stays visible without pretending to be
                        // editable.
                        _agentField(tr('Context Window Tab'), a.showContextWindow ? tr('On') : tr('Off')),
                        _agentField(tr('Notes Tab'), a.showNotes ? tr('On') : tr('Off')),
                        _agentField(tr('Diary Tab'), a.showDiary ? tr('On') : tr('Off')),
                        _buildToggle(context, tr('Agent Edit PA'), a.agentCanChangeMaxPastActions, (v) {
                          onToggleField(a.agentId, {'agent_can_change_max_past_actions': v});
                        }),
                        _buildToggle(context, tr('Time Tab'), a.showTime, (v) {
                          onToggleField(a.agentId, {'show_time': v});
                        }),
                        const Divider(height: 16),
                        _buildStatusSelector(context, a),
                        const Divider(height: 16),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            ActionChip(
                                avatar: const Icon(Icons.edit, size: 14),
                                label: Text(tr('Rename'), style: TextStyle(fontSize: 12)),
                                onPressed: () => _renameAgent(context, a)),
                            ActionChip(
                                label: Text(tr('CW'), style: TextStyle(fontSize: 12)),
                                onPressed: () => onEditContextWindow(a)),
                            ActionChip(
                                label: Text(tr('Past Actions'), style: TextStyle(fontSize: 12)),
                                onPressed: () => onEditPastActions(a)),
                            ActionChip(
                                label: Text(tr('Primary'), style: TextStyle(fontSize: 12)),
                                onPressed: () => onLinkModel(a, backup: false)),
                            ActionChip(
                                label: Text(tr('Backup'), style: TextStyle(fontSize: 12)),
                                onPressed: () => onLinkModel(a, backup: true)),
                            // Per-agent data lives in other tabs, which used to
                            // always open on their own remembered (or first)
                            // agent. Hand the agent over so the destination tab
                            // lands on *this* agent's notes/alarms/apps.
                            ActionChip(
                                avatar: const Icon(Icons.apps, size: 14),
                                label: Text(tr('Apps'), style: TextStyle(fontSize: 12)),
                                onPressed: () => onOpenAgentSection(a.agentId, 'apps')),
                            ActionChip(
                                avatar: const Icon(Icons.note, size: 14),
                                label: Text(tr('Notes'), style: TextStyle(fontSize: 12)),
                                onPressed: () => onOpenAgentSection(a.agentId, 'notes')),
                            ActionChip(
                                avatar: const Icon(Icons.alarm, size: 14),
                                label: Text(tr('Alarms'), style: TextStyle(fontSize: 12)),
                                onPressed: () => onOpenAgentSection(a.agentId, 'alarms')),
                            ActionChip(
                                avatar: const Icon(Icons.visibility, size: 14),
                                label: Text(tr('Context'), style: TextStyle(fontSize: 12)),
                                onPressed: () => onViewContext(a)),
                            ActionChip(
                                avatar: const Icon(Icons.monitor, size: 14),
                                label: Text(tr('Runtime'), style: TextStyle(fontSize: 12)),
                                onPressed: () => onViewRuntime(a)),
                            ActionChip(
                                avatar: const Icon(Icons.book, size: 14),
                                label: Text(tr('Diary'), style: TextStyle(fontSize: 12)),
                                onPressed: () => onOpenAgentSection(a.agentId, 'diary')),
                            ActionChip(
                                label: Text(tr('Delete'), style: TextStyle(fontSize: 12)),
                                onPressed: () => _confirmDelete(context, a)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton(
            heroTag: 'add_agent',
            onPressed: onAdd,
            child: const Icon(Icons.add),
          ),
        ),
      ],
    );
  }

  Future<void> _renameAgent(BuildContext context, AgentRecord agent) async {
    final nameCtrl = TextEditingController(text: agent.name);
    final formKey = GlobalKey<FormState>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Rename Agent')),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: nameCtrl,
            autofocus: true,
            decoration: InputDecoration(
                labelText: tr('Name'), border: OutlineInputBorder(), isDense: true),
            validator: (v) =>
                v == null || v.trim().isEmpty ? tr('Required') : null,
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Cancel'))),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.pop(ctx, true);
            },
            child: Text(tr('Rename')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final newName = nameCtrl.text.trim();
    if (newName.isEmpty || newName == agent.name) return;
    // The backend accepts `name` on PUT /agents/{agent_id}; route it through
    // the shared field updater so the optimistic state and cache behave like
    // every other agent edit.
    await onToggleField(agent.agentId, {'name': newName});
  }

  Widget _agentField(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          Text(value, style: const TextStyle(fontSize: 13)),
        ],
      ),
    );
  }

  /// The backend accepts three agent statuses on PUT /agents/{agent_id}:
  /// `active` (running), `idle` (sleeping — the alarm scheduler wakes it when
  /// an alarm fires) and `paused` (fully stopped — the runner refuses to
  /// execute it). The old binary Pause switch could only reach active/paused,
  /// leaving the documented `idle` state unreachable from the UI. Expose all
  /// three so every backend status can be selected.
  Widget _buildStatusSelector(BuildContext context, AgentRecord agent) {
    // An unrecognised status (e.g. one written by an older client) is not a
    // dropdown item; fall back to `active` so DropdownButton never throws.
    final current = _statusColor.containsKey(agent.status) ? agent.status : 'active';
    final hint = switch (current) {
      'idle' => tr('Sleeping — wakes automatically when an alarm fires'),
      'paused' => tr('Stopped — will not run until resumed'),
      _ => tr('Running normally'),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(tr('Status'),
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            DropdownButton<String>(
              value: current,
              isDense: true,
              items: [
                DropdownMenuItem(
                    value: 'active',
                    child: Text(tr('Active'), style: TextStyle(fontSize: 13))),
                DropdownMenuItem(
                    value: 'idle',
                    child: Text(tr('Idle (sleep)'), style: TextStyle(fontSize: 13))),
                DropdownMenuItem(
                    value: 'paused',
                    child: Text(tr('Paused'), style: TextStyle(fontSize: 13))),
              ],
              onChanged: (v) {
                if (v == null || v == agent.status) return;
                onToggleField(agent.agentId, {'status': v});
              },
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(hint,
              style: const TextStyle(fontSize: 11, color: Colors.grey)),
        ),
      ],
    );
  }

  Widget _buildToggle(BuildContext context, String label, bool value, ValueChanged<bool> onChanged) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
        Switch(value: value, onChanged: onChanged, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
      ],
    );
  }

  void _confirmDelete(BuildContext context, AgentRecord agent) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Delete Agent')),
        content: Text(tr('Delete "{0}" ({1})?', [agent.name, agent.agentId])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              onDelete(agent.agentId);
            },
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            child: Text(tr('Delete')),
          ),
        ],
      ),
    );
  }
}
