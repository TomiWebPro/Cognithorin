import 'package:flutter/material.dart';
import '../../services/api_service/api_client.dart';
import '../../services/api_service/models.dart';
import '../../services/cancel_token.dart';

class DiaryTab extends StatefulWidget {
  final ApiClient apiClient;
  final List<AgentRecord> agents;

  const DiaryTab({
    super.key,
    required this.apiClient,
    required this.agents,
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
      _selectedAgentId = widget.agents.first.agentId;
      _loadEntries();
    }
  }

  @override
  void dispose() {
    _dateCtrl.dispose();
    _cancelToken?.cancel();
    super.dispose();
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
      final entries = (data['entries'] as List<dynamic>?)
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

    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          // The agent picker stretched the full ~1200 px card to hold a
          // ~20-character value (VUX31-12); cap the measure, left-aligned.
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
                  _loadEntries();
                },
              ),
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _dateCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Date filter (YYYY-MM-DD)',
                          border: OutlineInputBorder(),
                          isDense: true),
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
                                    Text(e.date,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold, fontSize: 12)),
                                    const Spacer(),
                                    if (e.updatedAt != null)
                                      // The 10 px grey meta only reached ~2.4:1
                                      // (VUX31-03) and duplicated the raw ISO
                                      // date next to it (VUX31-05). Use the
                                      // theme's secondary text and the same
                                      // human format as the rest of the app.
                                      Text(_formatDiaryTime(e.updatedAt!),
                                          style: TextStyle(
                                              fontSize: 11,
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .onSurfaceVariant)),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(e.content, style: const TextStyle(fontSize: 13)),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }

  static const _monthNames = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  /// Human diary meta (`Nov 30, 2026 · 00:23 UTC`) instead of the raw
  /// microsecond ISO the card duplicated next to the date (VUX31-05).
  /// Unparseable input falls back to the date passed separately.
  String _formatDiaryTime(String raw) {
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;
    final time = parsed.toUtc();
    final month = _monthNames[time.month - 1];
    final hour = time.hour.toString().padLeft(2, '0');
    final minute = time.minute.toString().padLeft(2, '0');
    return '$month ${time.day}, ${time.year} · $hour:$minute UTC';
  }
}
