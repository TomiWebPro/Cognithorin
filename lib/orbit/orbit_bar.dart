import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../services/api_service/models.dart';
import 'orbit_composer.dart';
import 'orbit_feed.dart';

/// The line below the strands: words for one agent, without opening anything.
class OrbitBar extends StatefulWidget {
  const OrbitBar({
    super.key,
    required this.feed,
    required this.to,
    required this.draft,
    required this.colorOf,
    required this.onChoose,
    required this.onOpen,
    required this.onLeave,
    this.opened = false,
  });

  final OrbitFeed feed;
  final AgentRecord to;
  final TextEditingController draft;
  final Color Function(String id) colorOf;
  final ValueChanged<String> onChoose;

  /// Opens the strand of an agent.
  final ValueChanged<String> onOpen;

  /// Gives the keyboard back to the picture.
  final VoidCallback onLeave;

  /// Whether the strand of [to] is open, where everything below is shown too.
  final bool opened;

  /// How much of the lower edge it takes.
  static double roomFor(double textScale) => 30 + 40 * textScale.clamp(1, 2);

  @override
  State<OrbitBar> createState() => _OrbitBarState();
}

class _OrbitBarState extends State<OrbitBar> with OrbitWriting<OrbitBar> {
  /// Agents whose answer is awaited here.
  final Set<String> _asked = {};

  @override
  OrbitFeed get feed => widget.feed;
  @override
  String get receiver => widget.to.agentId;
  @override
  TextEditingController get draft => widget.draft;

  @override
  void initState() {
    super.initState();
    if (!widget.opened) takeBack();
  }

  @override
  void didUpdateWidget(OrbitBar old) {
    super.didUpdateWidget(old);
    if (widget.opened) {
      _asked.remove(receiver);
    } else {
      takeBack();
    }
  }

  @override
  void send() {
    final words = draft.text;
    if (words.trim().isEmpty || !feed.say(receiver, words)) return;
    _asked.add(receiver);
    draft.clear();
  }

  /// What became of the last words, in one line.
  (String, {bool bad, bool mayUndo})? get _news {
    if (widget.opened) return null;
    final trouble = feed.trouble[receiver];
    if (trouble != null) return (trouble, bad: true, mayUndo: false);
    final trail = feed.trail(receiver);
    if (feed.waitingFor(receiver) != null) {
      return (trail?.running ?? false) && !feed.isSending(receiver)
          ? (
              tr('{0} is at work. Your words wait until it is done.', [
                widget.to.name,
              ]),
              bad: false,
              mayUndo: true,
            )
          : (tr('On its way…'), bad: false, mayUndo: false);
    }
    if (!_asked.contains(receiver) || trail == null || trail.running) {
      return null;
    }
    final last = trail.steps.where((s) => s.isTalk).lastOrNull;
    return last == null || last.from != null
        ? null
        : (
            '${widget.to.name}: ${last.text.replaceAll(RegExp(r'\s+'), ' ')}',
            bad: false,
            mayUndo: false,
          );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), news = _news;
    final quiet = theme.colorScheme.onSurfaceVariant;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (news != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: TextButton(
                    onPressed: () => widget.onOpen(receiver),
                    style: TextButton.styleFrom(
                      backgroundColor: _ground,
                      foregroundColor: news.bad
                          ? theme.colorScheme.error
                          : quiet,
                      textStyle: const TextStyle(fontSize: 12.5),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      minimumSize: const Size(40, 36),
                    ),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        news.$1,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
                if (news.mayUndo)
                  IconButton(
                    icon: const Icon(Icons.undo, size: 18),
                    tooltip: tr('Take it back'),
                    onPressed: () => takeBack(feed.withdraw(receiver)),
                  ),
              ],
            ),
          ),
        Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape) {
              widget.onLeave();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Material(
            color: _ground,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
              side: const BorderSide(color: Color(0xFF2E2E2F)),
            ),
            child: Row(
              children: [
                const SizedBox(width: 20),
                Expanded(
                  child: Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: onKey,
                    child: TextField(
                      controller: draft,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: OrbitFeed.longest,
                      style: theme.textTheme.bodyMedium,
                      decoration: InputDecoration(
                        isDense: true,
                        counterText: '',
                        border: InputBorder.none,
                        hintText: tr('Write something'),
                        hintMaxLines: 1,
                        hintStyle: theme.textTheme.bodyMedium?.copyWith(
                          color: quiet,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 13,
                        ),
                      ),
                    ),
                  ),
                ),
                _receiver(theme),
                IconButton(
                  icon: const Icon(Icons.arrow_upward, size: 18),
                  tooltip: tr('Send'),
                  onPressed: send,
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ),
      ],
    );
  }

  static const Color _ground = Color(0xD90B0B0C);

  Widget _dot(String id) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(
      color: widget.colorOf(id),
      shape: BoxShape.circle,
    ),
  );

  Widget _receiver(ThemeData theme) => PopupMenuButton<String>(
    tooltip: tr('Write to'),
    initialValue: receiver,
    onSelected: widget.onChoose,
    color: const Color(0xFF141415),
    constraints: const BoxConstraints(minWidth: 180, maxWidth: 300),
    itemBuilder: (context) => [
      for (final agent in feed.agents)
        PopupMenuItem(
          value: agent.agentId,
          child: Row(
            children: [
              _dot(agent.agentId),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  agent.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (agent.agentId == receiver) const Icon(Icons.check, size: 16),
            ],
          ),
        ),
    ],
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44, maxWidth: 132),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _dot(receiver),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                widget.to.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.expand_more,
              size: 16,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    ),
  );
}
