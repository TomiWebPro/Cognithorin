import 'package:flutter/material.dart';

import '../dashboard/friendly_error.dart';
import '../l10n/l10n.dart';
import '../services/api_service/api_client.dart';
import '../services/api_service/app_service.dart';
import '../services/api_service/run_service.dart';

const _mailApp = 'agent_mail'; // no-app-id:allow
const _chatApp = 'agent_chat'; // no-app-id:allow

class _Line {
  final bool mine;
  final String text;
  final String at;

  const _Line({required this.mine, required this.text, required this.at});
}

/// The user writes to an agent as a person in its world, under the address
/// `player`, and reads what the agent wrote back.
class PlayerScreen extends StatefulWidget {
  final ApiClient apiClient;
  final String agentId;
  final String agentName;

  const PlayerScreen({
    super.key,
    required this.apiClient,
    required this.agentId,
    required this.agentName,
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  final _subject = TextEditingController();
  final _body = TextEditingController();
  late final _apps = AppService(widget.apiClient);
  bool _mail = true;
  bool _wake = true;
  bool _busy = false;
  String? _error;
  List<_Line> _lines = const [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _subject.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> _call(
    String action, [
    Map<String, dynamic> params = const {},
  ]) async {
    final result = await _apps.runPlayerAction(
      _mail ? _mailApp : _chatApp,
      action,
      params,
    );
    if (result['success'] == false) {
      throw ApiException(200, '${result['error']}');
    }
    return result;
  }

  List<Map<String, dynamic>> _rows(Map<String, dynamic> result) =>
      (result['messages'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();

  Future<List<_Line>> _conversation() async {
    if (!_mail) {
      final result = await _call('poll', {'max_rows': 50});
      return [
        for (final m in _rows(result))
          if (m['from'] == widget.agentId)
            _Line(mine: false, text: '${m['body']}', at: '${m['created_at']}'),
        // Chat only hands back what was received, so keep what was sent here.
        for (final line in _lines)
          if (line.mine) line,
      ];
    }
    final lines = <_Line>[];
    for (final box in const ['inbox', 'sent']) {
      final mine = box == 'sent';
      for (final row in _rows(await _call(box, {'max_rows': 50}))) {
        if (row[mine ? 'to' : 'from'] != widget.agentId) continue;
        lines.add(
          _Line(
            mine: mine,
            text: '${row['subject']}\n${row['body'] ?? ''}',
            at: '${row['created_at']}',
          ),
        );
      }
    }
    return lines;
  }

  Future<void> _guard(Future<void> Function() work) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } catch (e) {
      if (mounted) setState(() => _error = friendlyFetchError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() async {
    final lines = await _conversation();
    lines.sort((a, b) => a.at.compareTo(b.at));
    if (mounted) setState(() => _lines = lines);
  }

  Future<void> _refresh() => _guard(_load);

  Future<void> _send() => _guard(() async {
    final text = _body.text.trim();
    if (text.isEmpty) return;
    final subject = _subject.text.trim();
    final sent = await _call('send', {
      'to': widget.agentId,
      'body': text,
      if (_mail) 'subject': subject.isEmpty ? tr('Hello') : subject,
    });
    _body.clear();
    _subject.clear();
    if (!_mail && mounted) {
      setState(
        () => _lines = [
          ..._lines,
          _Line(mine: true, text: text, at: '${sent['created_at'] ?? '~'}'),
        ],
      );
    }
    // Sending does not wake the agent; a run does.
    if (_wake) {
      final kind = _mail ? 'mail' : 'chat message';
      await RunService(widget.apiClient).startRun(
        widget.agentId,
        goal:
            'A human, whose address is "player", sent you a $kind. '
            'Read it, and reply to "player" the same way.',
      );
    }
    await _load();
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('You and {0}', [widget.agentName])),
        actions: [
          IconButton(
            tooltip: tr('Refresh'),
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: true, label: Text(tr('Mail'))),
                ButtonSegment(value: false, label: Text(tr('Chat'))),
              ],
              selected: {_mail},
              onSelectionChanged: _busy
                  ? null
                  : (choice) {
                      setState(() {
                        _mail = choice.first;
                        _lines = const [];
                      });
                      _refresh();
                    },
            ),
            Expanded(
              child: _lines.isEmpty
                  ? Center(child: Text(tr('No messages between you yet')))
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        for (final line in _lines)
                          Align(
                            alignment: line.mine
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: Card(
                              color: line.mine
                                  ? theme.colorScheme.primaryContainer
                                  : null,
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: SelectableText(line.text),
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                children: [
                  if (_mail)
                    TextField(
                      controller: _subject,
                      decoration: InputDecoration(labelText: tr('Subject')),
                    ),
                  TextField(
                    controller: _body,
                    minLines: 1,
                    maxLines: 5,
                    decoration: InputDecoration(labelText: tr('Message')),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Wake the agent now')),
                    value: _wake,
                    onChanged: (value) => setState(() => _wake = value),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: _busy ? null : _send,
                      child: Text(tr('Send')),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
