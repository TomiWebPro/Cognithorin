import 'package:flutter/material.dart';
import '../agent_section_nav.dart';
import '../../services/api_service/api_client.dart';
import '../../services/api_service/models.dart';
import '../../services/cancel_token.dart';

class DiaryTab extends StatefulWidget {
  final ApiClient apiClient;
  final List<AgentRecord> agents;
  /// Agent to select initially, e.g. handed over from the Agents tab.
  final String? initialAgentId;
  /// Changes on every hand-off so a repeat selection re-focuses this tab.
  final int focusToken;
  /// Reused by [AgentSectionNav] to jump to a sibling agent-data tab.
  final void Function(String agentId, String section)? onOpenAgentSection;

  const DiaryTab({
    super.key,
    required this.apiClient,
    required this.agents,
    this.initialAgentId,
    this.focusToken = 0,
    this.onOpenAgentSection,
  });

  @override
  State<DiaryTab> createState() => _DiaryTabState();
}

class _DiaryTabState extends State<DiaryTab> {
  String? _selectedAgentId;
  List<DiaryEntry> _entries = [];
  bool _loading = false;
  final _dateCtrl = TextEditingController();
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    if (widget.agents.isNotEmpty) {
      _selectedAgentId = widget.initialAgentId ?? widget.agents.first.agentId;
      _loadEntries();
    }
  }

  @override
  void didUpdateWidget(DiaryTab old) {
    super.didUpdateWidget(old);
    final requested = widget.initialAgentId;
    if (requested != null &&
        widget.focusToken != old.focusToken &&
        _selectedAgentId != requested) {
      setState(() => _selectedAgentId = requested);
      _loadEntries();
    }
  }

  @override
  void dispose() {
    _dateCtrl.dispose();
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _appendEntry() async {
    final agentId = _selectedAgentId;
    if (agentId == null) return;

    // POST /agents/{id}/diary rejects empty content with 422. Validate it in
    // the form so an empty/whitespace entry shows inline feedback and keeps the
    // dialog open instead of silently closing and doing nothing.
    final formKey = GlobalKey<FormState>();
    final contentCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Append Diary Entry'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: contentCtrl,
            decoration: const InputDecoration(
              labelText: 'Content',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            maxLines: 5,
            autofocus: true,
            validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Append'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final content = contentCtrl.text.trim();

    final now = DateTime.now();
    final today =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    final tempEntry = DiaryEntry(date: today, content: content);
    setState(() => _entries.insert(0, tempEntry));

    try {
      await widget.apiClient.post(
        '/agents/$agentId/diary',
        body: {'content': content},
      );
      await _loadEntries();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Diary entry appended'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _entries.removeWhere((entry) => identical(entry, tempEntry)),
        );
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString()),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    }
  }

  Future<void> _loadEntries() async {
    if (_selectedAgentId == null) return;
    _cancelToken?.cancel();
    _cancelToken = CancelToken();
    if (!_loading) setState(() => _loading = true);
    try {
      var path = '/agents/$_selectedAgentId/diary';
      final dateFilter = _dateCtrl.text.trim();
      if (dateFilter.isNotEmpty) {
        path += '?date=$dateFilter';
      }
      final data = await widget.apiClient.get(path, cancelToken: _cancelToken);
      final entries =
          (data['entries'] as List<dynamic>?)
              ?.map((e) => DiaryEntry.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _loading = false;
      });
    } catch (_) {
      if (mounted && _cancelToken?.isCancelled != true) {
        setState(() => _loading = false);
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
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _selectedAgentId,
                      decoration: const InputDecoration(
                        labelText: 'Agent',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: widget.agents
                          .map(
                            (a) => DropdownMenuItem(
                              value: a.agentId,
                              child: Text('${a.name} (${a.agentId})'),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        setState(() => _selectedAgentId = v);
                        _loadEntries();
                      },
                    ),
                  ),
                ],
              ),
            ),
            if (widget.onOpenAgentSection != null && _selectedAgentId != null)
              AgentSectionNav(
                agentId: _selectedAgentId!,
                current: 'diary',
                onOpen: widget.onOpenAgentSection!,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _dateCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Date filter (YYYY-MM-DD)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _loadEntries,
                    child: const Text('Filter'),
                  ),
                  if (_dateCtrl.text.isNotEmpty)
                    TextButton(
                      onPressed: () {
                        _dateCtrl.clear();
                        _loadEntries();
                      },
                      child: const Text('Clear'),
                    ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _entries.isEmpty
                  ? const Center(child: Text('No diary entries'))
                  : ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: _entries.length,
                      itemBuilder: (context, index) {
                        final e = _entries[index];
                        return Card(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      e.date,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                      ),
                                    ),
                                    const Spacer(),
                                    if (e.updatedAt != null)
                                      Text(
                                        e.updatedAt!,
                                        style: const TextStyle(
                                          fontSize: 10,
                                          color: Colors.grey,
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  e.content,
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ],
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
            heroTag: 'add_diary',
            onPressed: _appendEntry,
            child: const Icon(Icons.add),
          ),
        ),
      ],
    );
  }
}
