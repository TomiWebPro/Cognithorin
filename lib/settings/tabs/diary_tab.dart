import 'package:flutter/material.dart';
import '../../l10n/l10n.dart';
import '../agent_section_nav.dart';
import '../no_agents_view.dart';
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

  /// Opens the Agents tab so an empty Diary view is not a dead end — agents
  /// can only be created there.
  final VoidCallback? onOpenAgents;

  const DiaryTab({
    super.key,
    required this.apiClient,
    required this.agents,
    this.initialAgentId,
    this.focusToken = 0,
    this.onOpenAgentSection,
    this.onOpenAgents,
  });

  @override
  State<DiaryTab> createState() => _DiaryTabState();
}

class _DiaryTabState extends State<DiaryTab> {
  String? _selectedAgentId;
  List<DiaryEntry> _entries = [];
  bool _loading = false;
  final _dateCtrl = TextEditingController();
  final _dateFilterFormKey = GlobalKey<FormState>();
  CancelToken? _cancelToken;

  /// GET /agents/{id}/diary filters with `?date=YYYY-MM-DD` and the backend
  /// stores diary dates in exactly that zero-padded form (see
  /// DiaryService._today / list_entries, which compare the string verbatim).
  /// The old bare TextField happily accepted `2026-6-9` or a stray character:
  /// the request still went out, matched nothing, and left the user staring at
  /// "No diary entries" with no clue the filter was the cause. Validate the
  /// shape (and that it is a real calendar date) inline before filtering.
  static String? _validateDateFilter(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)) {
      return tr('Use YYYY-MM-DD');
    }
    final parsed = DateTime.tryParse(text);
    if (parsed == null ||
        parsed.year.toString().padLeft(4, '0') != text.substring(0, 4) ||
        parsed.month.toString().padLeft(2, '0') != text.substring(5, 7) ||
        parsed.day.toString().padLeft(2, '0') != text.substring(8, 10)) {
      return tr('Enter a valid date');
    }
    return null;
  }

  /// GET /agents/{id}/diary returns `entries` as a list. A stale or hand-edited
  /// payload can carry a non-list value, or a single non-map element, and a bare
  /// `as List<dynamic>?` / `as Map<String, dynamic>` throws a TypeError on either
  /// (it does not yield null). Both casts run in [_loadEntries]' try/catch, so
  /// one bad row used to discard the *whole* refresh and leave the list showing
  /// stale data. Skip malformed entries so every valid entry still surfaces,
  /// matching the Notes/Alarms tab readers and the settings screen's
  /// `_alarmRecords` helper.
  static List<Map<String, dynamic>>? _entryRecords(dynamic value) {
    if (value is! List) return null;
    return value.whereType<Map<String, dynamic>>().toList();
  }

  /// GET /agents/{id}/diary returns both `created_at` and `updated_at` on every
  /// entry, but the Diary tab used to render only `updated_at` — and that raw
  /// — leaving the creation timestamp with no surface anywhere in the UI. The
  /// Notes and Alarms tabs already surface their backend timestamps; do the
  /// same here. Render defensively: a null/absent value (e.g. the optimistic
  /// temp entry when no clocks are seeded) shows a dash, and an unparseable
  /// timestamp is echoed verbatim rather than blanked.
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
    if (widget.agents.isNotEmpty) {
      _selectedAgentId = widget.initialAgentId ?? widget.agents.first.agentId;
      _loadEntries();
    }
  }

  @override
  void didUpdateWidget(DiaryTab old) {
    super.didUpdateWidget(old);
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
    if (next != null) _loadEntries();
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
    // dialog open. The write itself can still fail (network/backend error): keep
    // the dialog mounted until it succeeds, otherwise the popped controllers
    // would throw away the entry the user just typed with no way to retry.
    final formKey = GlobalKey<FormState>();
    final contentCtrl = TextEditingController();
    var saving = false;
    String? error;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(tr('Append Diary Entry')),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  controller: contentCtrl,
                  decoration: InputDecoration(
                    labelText: tr('Content'),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  maxLines: 5,
                  autofocus: true,
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? tr('Required') : null,
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(tr('Failed to append entry: {0}', [error]),
                      style: TextStyle(
                          fontSize: 12, color: Theme.of(ctx).colorScheme.error)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: Text(tr('Cancel')),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (!formKey.currentState!.validate()) return;
                      setDialogState(() {
                        saving = true;
                        error = null;
                      });
                      final content = contentCtrl.text.trim();
                      final now = DateTime.now();
                      final today =
                          '${now.year.toString().padLeft(4, '0')}-'
                          '${now.month.toString().padLeft(2, '0')}-'
                          '${now.day.toString().padLeft(2, '0')}';
                      // Seed both backend timestamps on the optimistic row so
                      // the new entry shows them immediately instead of blank
                      // values until the reload resolves.
                      final nowIso = now.toUtc().toIso8601String();
                      final tempEntry = DiaryEntry(
                        date: today,
                        content: content,
                        createdAt: nowIso,
                        updatedAt: nowIso,
                      );
                      setState(() => _entries.insert(0, tempEntry));
                      try {
                        await widget.apiClient.post(
                          '/agents/$agentId/diary',
                          body: {'content': content},
                        );
                        await _loadEntries();
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(tr('Diary entry appended')),
                              backgroundColor: Colors.green,
                            ),
                          );
                        }
                      } catch (e) {
                        if (mounted) {
                          setState(() => _entries.removeWhere(
                              (entry) => identical(entry, tempEntry)));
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
                  : Text(tr('Append')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _loadEntries() async {
    if (_selectedAgentId == null) return;
    _cancelToken?.cancel();
    _cancelToken = CancelToken();
    if (!_loading) setState(() => _loading = true);
    try {
      var path = '/agents/$_selectedAgentId/diary';
      final dateFilter = _dateCtrl.text.trim();
      // Only send a well-formed date as the query param. A half-typed or
      // malformed filter must not leak into the URL (where `&`/`#` would break
      // the request) nor silently filter everything out. The Filter button
      // surfaces the inline validation error; other callers simply fall back
      // to the unfiltered list.
      if (dateFilter.isNotEmpty && _validateDateFilter(dateFilter) == null) {
        path += '?date=${Uri.encodeQueryComponent(dateFilter)}';
      }
      final data = await widget.apiClient.get(path, cancelToken: _cancelToken);
      final entries = _entryRecords(data['entries'])
              ?.map((e) => DiaryEntry.fromJson(e))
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

  /// Filter button / keyboard submit: reject a malformed date inline instead
  /// of issuing a query that can never match (or worse, breaks the URL).
  void _applyDateFilter() {
    if (!(_dateFilterFormKey.currentState?.validate() ?? false)) return;
    _loadEntries();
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
                        labelText: tr('Agent'),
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
              child: Form(
                key: _dateFilterFormKey,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _dateCtrl,
                        decoration: InputDecoration(
                          labelText: tr('Date filter (YYYY-MM-DD)'),
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        style: const TextStyle(fontSize: 13),
                        autovalidateMode: AutovalidateMode.onUserInteraction,
                        validator: _validateDateFilter,
                        onFieldSubmitted: (_) => _applyDateFilter(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: FilledButton(
                        onPressed: _applyDateFilter,
                        child: Text(tr('Filter')),
                      ),
                    ),
                    if (_dateCtrl.text.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: TextButton(
                          onPressed: () {
                            _dateCtrl.clear();
                            _dateFilterFormKey.currentState?.reset();
                            _loadEntries();
                          },
                          child: Text(tr('Clear')),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _entries.isEmpty
                  ? Center(child: Text(tr('No diary entries')))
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
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      e.date,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                      ),
                                    ),
                                    const Spacer(),
                                    // Both timestamps are returned by
                                    // GET /agents/{id}/diary. The creation time
                                    // had no surface at all before; render it
                                    // alongside the update time, matching the
                                    // Notes and Alarms tabs' timestamp style.
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        if (e.createdAt != null)
                                          Text(
                                            tr('Created: {0}', [_formatTimestamp(e.createdAt)]),
                                            style: const TextStyle(
                                              fontSize: 10,
                                              color: Colors.grey,
                                            ),
                                          ),
                                        if (e.updatedAt != null)
                                          Text(
                                            tr('Updated: {0}', [_formatTimestamp(e.updatedAt)]),
                                            style: const TextStyle(
                                              fontSize: 10,
                                              color: Colors.grey,
                                            ),
                                          ),
                                      ],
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
