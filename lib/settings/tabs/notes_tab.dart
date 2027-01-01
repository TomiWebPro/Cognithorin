import 'package:flutter/material.dart';
import '../../l10n/l10n.dart';
import '../agent_section_nav.dart';
import '../no_agents_view.dart';
import '../../services/api_service/api_client.dart';
import '../../services/api_service/models.dart';
import '../../services/cancel_token.dart';

class NotesTab extends StatefulWidget {
  final ApiClient apiClient;
  final List<AgentRecord> agents;
  /// Agent to select initially, e.g. handed over from the Agents tab.
  final String? initialAgentId;
  /// Changes on every hand-off so a repeat selection re-focuses this tab.
  final int focusToken;
  /// Reused by [AgentSectionNav] to jump to a sibling agent-data tab.
  final void Function(String agentId, String section)? onOpenAgentSection;

  /// Opens the Agents tab so an empty Notes view is not a dead end — agents
  /// can only be created there.
  final VoidCallback? onOpenAgents;

  const NotesTab({
    super.key,
    required this.apiClient,
    required this.agents,
    this.initialAgentId,
    this.focusToken = 0,
    this.onOpenAgentSection,
    this.onOpenAgents,
  });

  @override
  State<NotesTab> createState() => _NotesTabState();
}

class _NotesTabState extends State<NotesTab> {
  String? _selectedAgentId;
  List<Map<String, dynamic>> _notes = [];
  bool _loading = false;
  CancelToken? _cancelToken;

  // POST /agents/{id}/notes and POST /notes/{id}/extend both store
  // max_interactions verbatim. A value below 1 makes the note already expired
  // (interaction_count 0 >= max), so both the Create and Extend forms validate
  // it here instead of silently ignoring bad input or round-tripping a write
  // that produces a permanently-dead note.
  static String? _validateMaxInteractions(String? value) {
    final parsed = int.tryParse(value?.trim() ?? '');
    if (parsed == null || parsed < 1) {
      return tr('Enter a whole number of at least 1');
    }
    return null;
  }

  /// The backend renamed a note's id from `id` to `note_id` (issue #144).
  /// Every note action must read whichever key the record carries: a stale or
  /// cached record with only `id` used to crash the delete button's
  /// `as String` cast, and could produce a `/notes/null` request elsewhere.
  /// Returning null lets callers skip the action instead of sending a bad id.
  static String? _noteId(Map<String, dynamic> note) {
    final id = note['note_id'] ?? note['id'];
    return id is String && id.isNotEmpty ? id : null;
  }

  /// Reads one of a note's lifetime counters as a number, tolerating a cached
  /// or older payload that stringified it. `as int?` throws on a String (it does
  /// not yield null), so it must never be used on wire data: the Extend dialog
  /// used to crash the whole Settings screen when `max_interactions` arrived as
  /// e.g. `"10"`. Returns null when the value is absent or not numeric so every
  /// caller has a safe fallback.
  static num? _lifetimeCount(Map<String, dynamic> note, String key) =>
      num.tryParse(note[key]?.toString() ?? '');

  /// A note is temporal memory with a lifetime: the backend counts it out once
  /// `interaction_count` reaches `max_interactions` (notes_handler.py's
  /// `_check_and_delete_expired` / `cleanup_expired`), after which it no longer
  /// contributes to the agent. The list only showed a plain "N/M" count in the
  /// detail dialog, so an exhausted note looked identical to a live one. Detect
  /// it defensively here — a cached or older payload may stringify the numbers,
  /// which must never throw in build — so the row can flag it and offer Extend.
  static bool _isExhausted(Map<String, dynamic> note) {
    final max = _lifetimeCount(note, 'max_interactions');
    final count = _lifetimeCount(note, 'interaction_count');
    if (max == null || count == null || max <= 0) return false;
    return count >= max;
  }

  /// GET /agents/{agent_id}/notes and GET /notes/{note_id} both return
  /// `created_at` / `updated_at`, but the note detail dialog used to drop them —
  /// the only backend fields with no surface anywhere in the Notes tab. Render
  /// them defensively: a null/absent value (e.g. the optimistic temp note) shows
  /// a dash, an unparseable timestamp is echoed verbatim rather than blanked.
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

  /// GET /agents/{id}/notes returns `notes` as a list. A stale or hand-edited
  /// payload can carry a non-list value, or a single non-map element, and a bare
  /// `as List<dynamic>?` / `as Map<String, dynamic>` throws a TypeError on either
  /// (it does not yield null). Both casts run in [_loadNotes]' try/catch, so one
  /// bad row used to discard the *whole* refresh and leave the list showing
  /// stale data. Skip malformed entries so every valid note still surfaces,
  /// matching the `_alarmRecords` helper and the Apps tab's open-tabs reader.
  static List<Map<String, dynamic>>? _noteRecords(dynamic value) {
    if (value is! List) return null;
    return value.whereType<Map<String, dynamic>>().toList();
  }

  /// Reads a note's `title`/`content` as text. Every other wire reader above
  /// goes through toString()/num.tryParse so a cached or older payload carrying
  /// a non-string value cannot throw, but the list rows and detail dialog still
  /// used `as String?` — which throws a type error (it does not yield null) on a
  /// non-String and runs inside build()/dialog construction, taking down the
  /// whole Settings screen. Apply the same defensive rule here.
  static String _noteText(Map<String, dynamic> note, String key) =>
      note[key]?.toString() ?? '';

  static String _noteTitle(Map<String, dynamic> note) {
    final title = _noteText(note, 'title');
    return title.isEmpty ? tr('Note') : title;
  }

  /// First 80 characters of a note's content for the list row, with an ellipsis
  /// when truncated. Reading through [_noteText] also keeps a non-string value
  /// from throwing in build().
  static String _notePreview(Map<String, dynamic> note) {
    final content = _noteText(note, 'content');
    if (content.length <= 80) return content;
    return '${content.substring(0, 80)}...';
  }

  @override
  void initState() {
    super.initState();
    if (widget.agents.isNotEmpty) {
      _selectedAgentId = widget.initialAgentId ?? widget.agents.first.agentId;
      _loadNotes();
    }
  }

  @override
  void didUpdateWidget(NotesTab old) {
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
    if (next != null) _loadNotes();
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _loadNotes() async {
    if (_selectedAgentId == null) return;
    _cancelToken?.cancel();
    _cancelToken = CancelToken();
    if (!_loading) setState(() => _loading = true);
    try {
      final data = await widget.apiClient.get(
        '/agents/$_selectedAgentId/notes',
        cancelToken: _cancelToken,
      );
      final notes = _noteRecords(data['notes']) ?? [];
      if (!mounted) return;
      setState(() {
        _notes = notes;
        _loading = false;
      });
    } catch (_) {
      if (mounted && _cancelToken?.isCancelled != true) {
        setState(() => _loading = false);
      }
    }
  }

  void _createNote() {
    // POST /agents/{id}/notes stores max_interactions verbatim. A typo or a
    // value < 1 silently becomes a permanently-expired note (count 0 already
    // >= max), and the old `int.tryParse(...) ?? 10` hid the typo behind the
    // default. Validate in the form so bad input is reported here instead.
    final formKey = GlobalKey<FormState>();
    final titleCtrl = TextEditingController();
    final contentCtrl = TextEditingController();
    final maxIntCtrl = TextEditingController(text: '10');
    // The POST can be rejected (e.g. the agent was removed elsewhere) or fail on
    // the network. Popping the dialog before awaiting it used to dispose these
    // controllers on failure, silently destroying the title/content/lifetime the
    // user had typed. Keep the dialog mounted until the write succeeds, and show
    // the error inline so the values stay editable for a retry.
    var saving = false;
    String? error;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(tr('Create Note')),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                    controller: titleCtrl,
                    decoration: InputDecoration(
                        labelText: tr('Title'), border: OutlineInputBorder(), isDense: true),
                    autofocus: true,
                    validator: (v) => v == null || v.trim().isEmpty
                        ? tr('Required')
                        : null),
                const SizedBox(height: 8),
                TextFormField(
                    controller: contentCtrl,
                    decoration: InputDecoration(
                        labelText: tr('Content'), border: OutlineInputBorder(), isDense: true),
                    maxLines: 3),
                const SizedBox(height: 8),
                TextFormField(
                    controller: maxIntCtrl,
                    decoration: InputDecoration(
                        labelText: tr('Max Interactions'), border: OutlineInputBorder(), isDense: true),
                    keyboardType: TextInputType.number,
                    validator: _validateMaxInteractions),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(tr('Failed to create note: {0}', [error]),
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
                      final maxInteractions = int.parse(maxIntCtrl.text.trim());
                      setDialogState(() {
                        saving = true;
                        error = null;
                      });
                      final tempNote = <String, dynamic>{
                        'note_id': '__temp_${DateTime.now().millisecondsSinceEpoch}',
                        'title': titleCtrl.text.trim(),
                        'content': contentCtrl.text,
                        'max_interactions': maxInteractions,
                        'interaction_count': 0,
                      };
                      setState(() => _notes.insert(0, tempNote));
                      try {
                        await widget.apiClient.post('/agents/$_selectedAgentId/notes', body: {
                          'title': titleCtrl.text.trim(),
                          'content': contentCtrl.text,
                          'max_interactions': maxInteractions,
                        });
                        _loadNotes();
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (e) {
                        // Roll the optimistic row back, but leave the dialog and
                        // its controllers alive so the user can fix and retry.
                        if (mounted) {
                          setState(() => _notes
                              .removeWhere((n) => n['note_id'] == tempNote['note_id']));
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
        ),
      ),
    );
  }

  /// GET /notes/{note_id} (issue #144: owner-scoped, hence the agent_id query
  /// param) returns the authoritative full note record. The list is loaded once
  /// per agent selection, so a title/content edit made in another session left
  /// the cached row stale — opening the detail dialog showed that old text and
  /// saving PUT it straight back, silently overwriting the newer value. Refresh
  /// from the detail endpoint first so every field the backend offers (title,
  /// content, lifetime counters and both timestamps) is current. Best-effort:
  /// a failed lookup keeps the list row as a usable fallback.
  Future<void> _refreshNote(String noteId, Map<String, dynamic> note) async {
    final agentId = _selectedAgentId;
    if (agentId == null) return;
    try {
      final data = await widget.apiClient.get(
        '/notes/${Uri.encodeComponent(noteId)}'
        '?agent_id=${Uri.encodeComponent(agentId)}',
      );
      if (!mounted) return;
      // Keep the same map identity: the Save/Extend handlers below mutate
      // `note` optimistically, and it is the row stored in `_notes`. Folding the
      // fresh values in also keeps that row in sync after the dialog closes.
      note.addAll(data);
      setState(() {});
    } catch (_) {
      // The list row remains a usable fallback.
    }
  }

  Future<void> _viewNote(Map<String, dynamic> note) async {
    // Accept either the current `note_id` or a stale `id` so a malformed/stale
    // record can never produce a `/notes/null` request.
    final noteId = _noteId(note);
    if (noteId == null) return;
    // Read the authoritative record before seeding the editors (see
    // [_refreshNote]); the list row may be stale when another session edited it.
    await _refreshNote(noteId, note);
    if (!mounted) return;
    // Backend PUT /notes/{note_id} accepts both `content` and `title`. Expose
    // title editing here so every writable field on the note is reachable.
    final titleCtrl = TextEditingController(text: _noteText(note, 'title'));
    final contentCtrl = TextEditingController(text: _noteText(note, 'content'));
    // A rejected PUT (e.g. the note was deleted elsewhere) or a network failure
    // used to dispose these controllers via an eager Navigator.pop, silently
    // discarding whatever the user had typed. Keep the dialog mounted until the
    // write succeeds and surface the error inline so the edits stay retryable —
    // the same pattern the Create and Extend dialogs already use.
    var saving = false;
    String? error;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(_noteTitle(note)),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                    controller: titleCtrl,
                    decoration: InputDecoration(
                        labelText: tr('Title'), border: OutlineInputBorder(), isDense: true)),
                const SizedBox(height: 8),
                TextField(
                    controller: contentCtrl,
                    decoration: InputDecoration(
                        labelText: tr('Content'), border: OutlineInputBorder(), isDense: true),
                    maxLines: 5),
                const SizedBox(height: 8),
                Text(tr('Interactions: {0}/{1}', [note['interaction_count'], note['max_interactions']]),
                    style: const TextStyle(fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 4),
                Text(tr('Created: {0}', [_formatTimestamp(note['created_at'])]),
                    style: const TextStyle(fontSize: 11, color: Colors.grey)),
                Text(tr('Updated: {0}', [_formatTimestamp(note['updated_at'])]),
                    style: const TextStyle(fontSize: 11, color: Colors.grey)),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(tr('Failed to save note: {0}', [error]),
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
            TextButton.icon(
              icon: const Icon(Icons.update, size: 16),
              label: Text(tr('Extend')),
              onPressed: saving
                  ? null
                  : () {
                      Navigator.pop(ctx);
                      _showExtendDialog(noteId, note);
                    },
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      final newTitle = titleCtrl.text.trim();
                      final oldContent = note['content'];
                      final oldTitle = note['title'];
                      setDialogState(() {
                        saving = true;
                        error = null;
                      });
                      note['content'] = contentCtrl.text;
                      // Always mirror the typed title into the optimistic row,
                      // including an empty value: `_noteTitle()` renders an
                      // empty title as "Note", so clearing is a supported state
                      // the list can show immediately. The rollback below
                      // restores `oldTitle` if the write fails.
                      note['title'] = newTitle;
                      setState(() {});
                      try {
                        await widget.apiClient.put(
                          '/notes/$noteId?agent_id=$_selectedAgentId',
                          body: {
                            'content': contentCtrl.text,
                            // PUT /notes/{note_id} forwards the payload's title
                            // to notes_manager.update_note, which treats an
                            // omitted/None title as "keep existing" but an
                            // explicit "" as "clear it". Sending the trimmed
                            // text unconditionally makes clearing the Title
                            // field actually persist instead of being a silent
                            // no-op (the old `if (newTitle.isNotEmpty)` guard
                            // dropped the key, so the backend kept the old
                            // title while this dialog reported success). An
                            // unchanged title is harmless to echo back.
                            'title': newTitle,
                          },
                        );
                        _loadNotes();
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (e) {
                        // Roll the optimistic row back, but leave the dialog and
                        // its controllers alive so the user can fix and retry.
                        if (mounted) {
                          note['content'] = oldContent;
                          note['title'] = oldTitle;
                          setState(() {});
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
                  : Text(tr('Save')),
            ),
          ],
        ),
      ),
    );
  }

  void _showExtendDialog(String noteId, Map<String, dynamic> note) {
    // The backend extend route sets a new absolute max_interactions and resets
    // interaction_count to 0 — i.e. it renews the note's lifetime. It stores the
    // value verbatim, so validate it in the form: the old `tryParse` check
    // silently did nothing on bad input and a value < 1 created a note that is
    // expired the moment it is renewed.
    // Seed from the note's current lifetime using the same defensive reader as
    // the exhausted-row detection. A stale/cached payload may carry the counter
    // as a string; the old `as int?` cast threw a type error and took down the
    // Settings screen, and even a non-throwing fallback of 0 would silently
    // offer "10" instead of the correct "current + 10" renewal value.
    final currentMax = _lifetimeCount(note, 'max_interactions')?.toInt() ?? 0;
    final maxCtrl = TextEditingController(text: (currentMax + 10).toString());
    final formKey = GlobalKey<FormState>();
    // A rejected POST (e.g. the note was deleted elsewhere) or a network failure
    // used to pop this dialog before awaiting, disposing maxCtrl and losing the
    // renewal value the user typed. Keep it mounted until the write succeeds and
    // show the error inline so the value stays editable for a retry — the same
    // pattern the Create and Save dialogs already use.
    var saving = false;
    String? error;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(tr('Extend Note')),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Renews the note: the interaction counter resets to 0.'),
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: maxCtrl,
                  decoration: InputDecoration(
                    labelText: tr('New Max Interactions'),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  keyboardType: TextInputType.number,
                  autofocus: true,
                  validator: _validateMaxInteractions,
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(tr('Failed to extend note: {0}', [error]),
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
                      final newMax = int.parse(maxCtrl.text.trim());
                      setDialogState(() {
                        saving = true;
                        error = null;
                      });
                      final oldMax = note['max_interactions'];
                      final oldCount = note['interaction_count'];
                      note['max_interactions'] = newMax;
                      note['interaction_count'] = 0;
                      if (mounted) setState(() {});
                      try {
                        await widget.apiClient.post(
                          '/notes/$noteId/extend?agent_id=$_selectedAgentId',
                          body: {'max_interactions': newMax},
                        );
                        _loadNotes();
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(tr('Note extended to {0} interactions', [newMax])),
                            backgroundColor: Colors.green.shade600,
                          ));
                        }
                      } catch (e) {
                        // Roll the optimistic row back, but leave the dialog and
                        // its controller alive so the value stays editable.
                        if (mounted) {
                          note['max_interactions'] = oldMax;
                          note['interaction_count'] = oldCount;
                          setState(() {});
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
                  : Text(tr('Extend')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteNote(String noteId) async {
    final idx = _notes.indexWhere((n) => _noteId(n) == noteId);
    if (idx < 0) return;
    final removed = _notes.removeAt(idx);
    setState(() {});
    try {
      await widget.apiClient.delete('/notes/$noteId?agent_id=$_selectedAgentId');
      _loadNotes();
    } catch (e) {
      if (mounted) {
        _notes.insert(idx, removed);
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
            Align(
              alignment: Alignment.centerLeft,
              // Same capped measure as the diary/alarms pickers (VUX31-12).
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: DropdownButtonFormField<String>(
                    initialValue: _selectedAgentId,
                    decoration: InputDecoration(
                        labelText: tr('Agent'), border: OutlineInputBorder(), isDense: true),
                    items: widget.agents
                        .map((a) => DropdownMenuItem(value: a.agentId, child: Text('${a.name} (${a.agentId})')))
                        .toList(),
                    onChanged: (v) {
                      setState(() => _selectedAgentId = v);
                      _loadNotes();
                    },
                  ),
                ),
              ),
            ),
            if (widget.onOpenAgentSection != null && _selectedAgentId != null)
              AgentSectionNav(
                agentId: _selectedAgentId!,
                current: 'notes',
                onOpen: widget.onOpenAgentSection!,
              ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _notes.isEmpty
                      ? Center(child: Text(tr('No notes')))
                      : ListView.builder(
                          // Bottom inset clears the FAB (VUX31-09).
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                          itemCount: _notes.length,
                          itemBuilder: (context, index) {
                            final note = _notes[index];
                            final noteId = _noteId(note);
                            final isTemp = noteId?.startsWith('__temp') ?? false;
                            final exhausted = !isTemp && _isExhausted(note);
                            return Opacity(
                              opacity: isTemp ? 0.6 : 1.0,
                              child: Card(
                                child: ListTile(
                                  title: Text(_noteTitle(note),
                                      style: const TextStyle(fontWeight: FontWeight.w600)),
                                  subtitle: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _notePreview(note),
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                      // The backend retires a note once its
                                      // interaction budget is spent. Make that
                                      // state visible here instead of hiding it
                                      // in the detail dialog's "N/M" line, and
                                      // point at the one action that revives it.
                                      if (exhausted)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 2),
                                          child: Text(
                                            tr('Exhausted — no longer active; extend to renew'),
                                            style: TextStyle(
                                                fontSize: 11,
                                                color: Colors.orange.shade800),
                                          ),
                                        ),
                                    ],
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      // POST /notes/{id}/extend resets the
                                      // counter and sets a new lifetime. Expose
                                      // it on the exhausted row itself so the
                                      // backend's renewal capability is reachable
                                      // without opening the detail dialog first.
                                      if (exhausted && noteId != null)
                                        IconButton(
                                          icon: Icon(Icons.update,
                                              size: 18,
                                              color: Colors.orange.shade800),
                                          tooltip: tr('Extend note lifetime'),
                                          onPressed: () =>
                                              _showExtendDialog(noteId, note),
                                        ),
                                      IconButton(
                                          icon: const Icon(Icons.edit, size: 18),
                                          onPressed: () => _viewNote(note)),
                                      IconButton(
                                          icon: const Icon(Icons.delete, size: 18, color: Colors.red),
                                          onPressed: () {
                                            final id = _noteId(note);
                                            if (id != null) _deleteNote(id);
                                          }),
                                    ],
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
            heroTag: 'add_note',
            tooltip: tr('Create note'),
            onPressed: _createNote,
            child: const Icon(Icons.add),
          ),
        ),
      ],
    );
  }
}
