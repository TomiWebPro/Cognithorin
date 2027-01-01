import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/api_service/api_client.dart';
import '../services/api_service/app_service.dart';
import 'error_copy.dart';
import 'page_app_bar.dart';

/// UI half of backend issue #354: communication parity.
///
/// The agent can talk through `agent_mail` / `agent_chat`, so the user gets a
/// normal message composer that drives the SAME backend path — the scoped
/// human-action gateway (`POST /agents/{id}/apps/{app}/actions/{action}` in
/// `AppService.runHumanAction`) — with the same install/enable gate, handler
/// `execute`, validation, auth and messaging. No parallel path, no special
/// member identity, no delegation protocol, no ask-user tool.
///
/// Communication tools only: the allowlist below mirrors the backend's
/// `HUMAN_ACTION_ALLOWLIST` exactly. `write_to_file`, `terminal`,
/// `edit_file`, code execution and the destructive mail/chat ops (`delete`,
/// `clear`) stay agent-only and are never offered here.

// The composer is an explicit adapter for the backend's two communication tools.
const _mailAppId = 'agent_mail'; // no-app-id:allow
const _chatAppId = 'agent_chat'; // no-app-id:allow

/// The communication ops a human may drive, per app.
///
/// Mirrors the backend gateway allowlist
/// (`api_service/routers/apps_router.py::HUMAN_ACTION_ALLOWLIST`). The UI
/// never offers anything outside this map; the backend 403s it anyway.
const Map<String, Set<String>> humanActionAllowlist = {
  _mailAppId: {'inbox', 'sent', 'read', 'ack', 'send', 'reply'},
  _chatAppId: {'poll', 'send'},
};

/// True when the composer may drive [op] on [appId] through the gateway.
bool isHumanDrivable(String appId, [String? op]) {
  final allowed = humanActionAllowlist[appId];
  if (allowed == null) return false;
  if (op == null) return true;
  return allowed.contains(op);
}

/// Injectable gateway call so widget tests can run without a backend.
///
/// Defaults to [AppService.runHumanAction]; tests supply a fake.
typedef HumanActionRunner =
    Future<Map<String, dynamic>> Function(
      String appId,
      String action,
      Map<String, dynamic> params,
    );

/// Parsed view of one gateway result: delivery status plus visible state.
///
/// Both dispatch paths (agent `execute` and the human gateway) return the
/// handler's result dict, so a UI-sent message and an agent-sent message with
/// the same bus content parse to equal view-models — that is the parity the
/// frontend parity test pins ([HumanActionResult.sameVisibleStateAs]).
class HumanActionResult {
  final bool success;
  final String op;
  final String? id;
  final String? thread;
  final List<Map<String, dynamic>> messages;
  final Map<String, dynamic>? message;
  final int? unreadCount;
  final int? newCount;
  final String? lastId;
  final String? waitHint;
  final bool truncated;
  final String? error;

  const HumanActionResult({
    required this.success,
    required this.op,
    this.id,
    this.thread,
    this.messages = const [],
    this.message,
    this.unreadCount,
    this.newCount,
    this.lastId,
    this.waitHint,
    this.truncated = false,
    this.error,
  });

  static int? _coerceInt(Object? v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is double) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }

  static String? _coerceString(Object? v) => v?.toString();

  static List<Map<String, dynamic>> _coerceMessages(Object? v) {
    if (v is! List) return const [];
    return v
        .whereType<Map<String, dynamic>>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  }

  /// Tolerant parse: the backend echoes handler dicts verbatim, so any field
  /// may arrive in an unexpected JSON shape rather than failing the screen.
  factory HumanActionResult.fromJson(Map<String, dynamic> json) {
    return HumanActionResult(
      success: json['success'] as bool? ?? false,
      op: _coerceString(json['op']) ?? '',
      id: _coerceString(json['id']),
      thread: _coerceString(json['thread']),
      messages: _coerceMessages(json['messages']),
      message: json['message'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(json['message'] as Map)
          : null,
      unreadCount: _coerceInt(json['unread_count']),
      newCount: _coerceInt(json['new_count']),
      lastId: _coerceString(json['last_id']),
      waitHint: _coerceString(json['wait_hint']),
      truncated: json['truncated'] as bool? ?? false,
      error: _coerceString(json['error']),
    );
  }

  /// Visible-state equality: same delivery outcome, same message rows, same
  /// counts. Used by the parity test to prove a UI-sent message and an
  /// agent-sent message produce the same backend state and visible result.
  bool sameVisibleStateAs(HumanActionResult other) {
    if (success != other.success ||
        op != other.op ||
        id != other.id ||
        thread != other.thread ||
        unreadCount != other.unreadCount ||
        newCount != other.newCount ||
        truncated != other.truncated ||
        error != other.error) {
      return false;
    }
    if (messages.length != other.messages.length) return false;
    for (var i = 0; i < messages.length; i++) {
      final a = messages[i];
      final b = other.messages[i];
      if (a['id']?.toString() != b['id']?.toString() ||
          a['from']?.toString() != b['from']?.toString() ||
          (a['subject']?.toString() ?? '') !=
              (b['subject']?.toString() ?? '') ||
          (a['body']?.toString() ?? '') != (b['body']?.toString() ?? '')) {
        return false;
      }
    }
    return true;
  }
}

/// A normal message composer + conversation view for the allowlisted
/// communication apps, driven by their backend schemas.
///
/// * Mail tab (`agent_mail`): To / Subject / Body / Thread fields per the
///   manifest parameters; Inbox / Sent lists; Read / Reply / Ack per message.
/// * Chat tab (`agent_chat`): To / Body fields; Poll transcript with
///   `last_id` cursor, `new_count` and the turn-driven `wait_hint`.
///
/// Every send goes through [HumanActionRunner] (the gateway by default), and
/// every result card shows delivery status (success, id/thread, error) plus
/// the resulting world changes (unread/new counts before → after, new rows).
class MessageComposerScreen extends StatefulWidget {
  final ApiClient apiClient;
  final String agentId;
  final String agentName;

  /// Overrides the gateway call (widget tests). Defaults to the real
  /// `AppService(apiClient).runHumanAction(agentId, ...)`.
  final HumanActionRunner? runner;

  const MessageComposerScreen({
    super.key,
    required this.apiClient,
    required this.agentId,
    required this.agentName,
    this.runner,
  });

  @override
  State<MessageComposerScreen> createState() => _MessageComposerScreenState();
}

class _MessageComposerScreenState extends State<MessageComposerScreen> {
  String _appId = _mailAppId;
  String _mailBox = 'inbox';
  final TextEditingController _toController = TextEditingController();
  final TextEditingController _subjectController = TextEditingController();
  final TextEditingController _bodyController = TextEditingController();
  final TextEditingController _threadController = TextEditingController();
  final TextEditingController _messageIdController = TextEditingController();
  String? _chatLastId;
  final List<Map<String, dynamic>> _chatMessages = [];

  bool _busy = false;
  String? _error;
  HumanActionResult? _lastResult;
  int? _unreadBefore;
  int? _newBefore;

  @override
  void dispose() {
    _toController.dispose();
    _subjectController.dispose();
    _bodyController.dispose();
    _threadController.dispose();
    _messageIdController.dispose();
    super.dispose();
  }

  Future<HumanActionRunner> get _runner async =>
      widget.runner ??
      (appId, action, params) => AppService(
        widget.apiClient,
      ).runHumanAction(widget.agentId, appId, action, params);

  Future<void> _call(String action, Map<String, dynamic> params) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _unreadBefore = _lastResult?.unreadCount;
      _newBefore = _lastResult?.newCount;
    });
    try {
      final runner = await _runner;
      final raw = await runner(_appId, action, params);
      if (!mounted) return;
      final parsed = HumanActionResult.fromJson(raw);
      setState(() {
        _lastResult = parsed;
        if (_appId == _chatAppId && action == 'poll' && parsed.success) {
          for (final message in parsed.messages) {
            final id = message['id'];
            if (id == null || !_chatMessages.any((row) => row['id'] == id)) {
              _chatMessages.add(message);
            }
          }
          if (parsed.lastId != null && parsed.lastId!.isNotEmpty) {
            _chatLastId = parsed.lastId;
          }
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = humanErrorCopy(e, context: 'Message composer'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<String, dynamic> _sendParams() {
    if (_appId == _chatAppId) {
      return {'to': _toController.text.trim(), 'body': _bodyController.text};
    }
    return {
      'to': _toController.text.trim(),
      'subject': _subjectController.text,
      'body': _bodyController.text,
      if (_threadController.text.trim().isNotEmpty)
        'thread': _threadController.text.trim(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: PageAppBar(
        title: tr('Messages'),
        subtitle:
            tr('{0} · via {1}', [widget.agentName, _appId == _mailAppId ? tr('Agent Mail') : tr('Agent Chat')]),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          SegmentedButton<String>(
            segments: [
              ButtonSegment(
                value: _mailAppId,
                icon: Icon(Icons.mail_outlined),
                label: Text(tr('Mail')),
              ),
              ButtonSegment(
                value: _chatAppId,
                icon: Icon(Icons.chat_outlined),
                label: Text(tr('Chat')),
              ),
            ],
            selected: {_appId},
            onSelectionChanged: _busy
                ? null
                : (selected) {
                    setState(() {
                      _appId = selected.first;
                      _lastResult = null;
                      _error = null;
                    });
                  },
          ),
          const SizedBox(height: 12),
          if (_appId == _mailAppId) _mailBoxPicker(theme),
          if (_appId == _mailAppId) const SizedBox(height: 12),
          _composerCard(theme),
          const SizedBox(height: 12),
          if (_error != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_error!, style: theme.textTheme.bodyMedium),
              ),
            ),
          if (_error != null) const SizedBox(height: 12),
          _resultCard(theme),
          const SizedBox(height: 12),
          _conversationCard(theme),
        ],
      ),
    );
  }

  Widget _mailBoxPicker(ThemeData theme) {
    return Wrap(
      spacing: 8,
      children: [
        for (final box in ['inbox', 'sent'])
          ChoiceChip(
            label: Text(box == 'inbox' ? tr('Inbox') : tr('Sent')),
            selected: _mailBox == box,
            onSelected: _busy
                ? null
                : (selected) {
                    if (!selected) return;
                    setState(() => _mailBox = box);
                    _call(box, {});
                  },
          ),
        ActionChip(
          avatar: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh, size: 18),
          label: Text(tr('Refresh')),
          onPressed: _busy ? null : () => _call(_mailBox, {}),
        ),
      ],
    );
  }

  /// Schema-driven composer fields: To/Subject/Body/Thread for mail
  /// (`send`), To/Body for chat (`send`), matching the backend manifests'
  /// parameter names so the gateway receives exactly what the handler reads.
  Widget _composerCard(ThemeData theme) {
    final isMail = _appId == _mailAppId;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              isMail ? tr('New message') : tr('New chat ping'),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _toController,
              decoration: InputDecoration(
                labelText: tr('To (agent id)'),
                hintText: tr('Recipient agent id'),
                border: OutlineInputBorder(),
              ),
              enabled: !_busy,
            ),
            if (isMail) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _subjectController,
                decoration: InputDecoration(
                  labelText: tr('Subject'),
                  border: OutlineInputBorder(),
                ),
                enabled: !_busy,
              ),
            ],
            const SizedBox(height: 8),
            TextField(
              controller: _bodyController,
              decoration: InputDecoration(
                labelText: tr('Body'),
                border: OutlineInputBorder(),
              ),
              maxLines: 4,
              minLines: 2,
              enabled: !_busy,
            ),
            if (isMail) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _threadController,
                decoration: InputDecoration(
                  labelText: tr('Thread (optional — blank starts a new thread)'),
                  border: OutlineInputBorder(),
                ),
                enabled: !_busy,
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    icon: _busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.send),
                    label: Text(tr('Send')),
                    onPressed: _busy
                        ? null
                        : () => _call('send', _sendParams()),
                  ),
                ),
                if (!isMail) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.sync),
                      label: Text(tr('Poll')),
                      onPressed: _busy
                          ? null
                          : () => _call('poll', {
                              if (_chatLastId != null) 'last_id': _chatLastId,
                            }),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Delivery status of the last gateway call plus the resulting world
  /// changes (unread/new counts before → after), so the user sees what the
  /// send did to the agent's world, not just that it was accepted.
  Widget _resultCard(ThemeData theme) {
    final result = _lastResult;
    if (result == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            tr('No messages loaded yet. {0}', [_appId == _mailAppId ? tr('Pick Inbox or Sent to list messages, or compose one above.') : tr('Poll to read new pings, or send one above.')]),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    final status = result.success
        ? (result.op == 'send' || result.op == 'reply' ? tr('Sent') : tr('Completed'))
        : tr('Failed{0}', [result.error != null ? ': ${result.error}' : '']);
    final changes = <String>[];
    if (_unreadBefore != null && result.unreadCount != null) {
      changes.add(tr('unread {0} → {1}', [_unreadBefore, result.unreadCount]));
    } else if (result.unreadCount != null) {
      changes.add(tr('unread {0}', [result.unreadCount]));
    }
    if (_newBefore != null && result.newCount != null) {
      changes.add(tr('new {0} → {1}', [_newBefore, result.newCount]));
    } else if (result.newCount != null) {
      changes.add(tr('new {0}', [result.newCount]));
    }
    if (result.waitHint != null && result.waitHint!.isNotEmpty) {
      changes.add(result.waitHint!);
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  result.success
                      ? Icons.check_circle_outline
                      : Icons.error_outline,
                  color: result.success
                      ? theme.colorScheme.primary
                      : theme.colorScheme.error,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$status · ${result.op.isEmpty ? _appId : result.op}',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            if (result.id != null) ...[
              const SizedBox(height: 4),
              Text(
                'id ${result.id}'
                '${result.thread != null ? tr(' · thread {0}', [result.thread]) : ''}',
              ),
            ],
            if (changes.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                tr('World changes: {0}{1}', [changes.join(' · '), result.truncated ? tr(' · (list capped by backend)') : '']),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Conversation view: message rows from the last list/poll, each with
  /// Read / Reply / Ack mail actions (the allowlisted ops only).
  Widget _conversationCard(ThemeData theme) {
    final result = _lastResult;
    final rows = _appId == _chatAppId
        ? _chatMessages
        : result?.messages ?? const <Map<String, dynamic>>[];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Conversation'), style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            if (rows.isEmpty)
              Text(
                tr('Nothing here yet.'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              for (var i = 0; i < rows.length; i++)
                _messageRow(theme, rows[i], i),
            if (_appId == _mailAppId) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _messageIdController,
                decoration: InputDecoration(
                  labelText: tr('Message id (for Read / Ack / Reply)'),
                  border: OutlineInputBorder(),
                ),
                enabled: !_busy,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _call('read', {
                            'id': _messageIdController.text.trim(),
                          }),
                    child: Text(tr('Read')),
                  ),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _call('ack', {
                            'id': _messageIdController.text.trim(),
                          }),
                    child: Text(tr('Acknowledge')),
                  ),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _call('reply', {
                            'id': _messageIdController.text.trim(),
                            'body': _bodyController.text,
                          }),
                    child: Text(tr('Reply with composer body')),
                  ),
                ],
              ),
              if (result?.message != null) ...[
                const SizedBox(height: 8),
                Text(
                  _renderFullMessage(result!.message!),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _messageRow(ThemeData theme, Map<String, dynamic> row, int index) {
    final from = row['from']?.toString() ?? tr('unknown');
    final subject = row['subject']?.toString();
    final body = row['body']?.toString() ?? '';
    final id = row['id']?.toString();
    final status = row['status']?.toString();
    final title = subject != null && subject.isNotEmpty ? subject : body;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: CircleAvatar(child: Text('${index + 1}')),
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        tr('from {0}{1}{2}', [from, status != null ? ' · $status' : '', id != null ? ' · $id' : '']),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: id == null || _appId != _mailAppId
          ? null
          : () {
              _messageIdController.text = id;
              _call('read', {'id': id});
            },
    );
  }

  String _renderFullMessage(Map<String, dynamic> message) {
    final buffer = StringBuffer();
    for (final entry in message.entries) {
      buffer.writeln('${entry.key}: ${entry.value}');
    }
    return buffer.toString().trimRight();
  }
}
