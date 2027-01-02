import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import 'orbit_choices.dart';
import 'orbit_feed.dart';

/// What the places to write in have in common.
mixin OrbitWriting<T extends StatefulWidget> on State<T> {
  OrbitFeed get feed;
  String get receiver;
  TextEditingController get draft;
  void send();

  /// Puts words that could not be sent back into the field.
  void takeBack([String? words]) {
    words ??= feed.takeReturned(receiver);
    if (words == null) return;
    final all = [words, draft.text].where((t) => t.trim().isNotEmpty);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final text = all.join('\n');
      draft.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    });
  }

  /// Enter sends, Shift and Enter begins a new line. While an input method is
  /// still putting a word together, Enter belongs to it.
  KeyEventResult onKey(FocusNode node, KeyEvent event) {
    final enter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    final composing = draft.value.composing;
    if (event is! KeyDownEvent ||
        !enter ||
        HardwareKeyboard.instance.isShiftPressed ||
        composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    send();
    return KeyEventResult.handled;
  }
}

/// Where the person in front of the screen writes to one agent.
class OrbitComposer extends StatefulWidget {
  const OrbitComposer({
    super.key,
    required this.feed,
    required this.id,
    required this.draft,
    required this.onSelf,
  });

  final OrbitFeed feed;
  final String id;

  /// Kept outside, so that closing the drawer loses nothing.
  final TextEditingController draft;

  /// Opens the person's own strand.
  final VoidCallback onSelf;

  @override
  State<OrbitComposer> createState() => _OrbitComposerState();
}

class _OrbitComposerState extends State<OrbitComposer>
    with OrbitWriting<OrbitComposer> {
  bool _note = false;

  @override
  OrbitFeed get feed => widget.feed;
  @override
  String get receiver => widget.id;
  @override
  TextEditingController get draft => widget.draft;

  @override
  void initState() {
    super.initState();
    takeBack();
  }

  @override
  void didUpdateWidget(OrbitComposer old) {
    super.didUpdateWidget(old);
    takeBack();
  }

  @override
  void send() {
    final words = widget.draft.text;
    if (words.trim().isEmpty) return;
    if (_note) {
      unawaited(widget.feed.leaveNote(widget.id, words));
    } else if (!widget.feed.say(widget.id, words)) {
      return;
    }
    widget.draft.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), id = widget.id;
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final trail = feed.trail(id), choices = OrbitChoices.instance;
    final running = trail?.running ?? false;
    final waiting = feed.waitingFor(id), trouble = feed.trouble[id];
    final seesNotes = feed.runtime(id)?.agent.showNotes ?? true;
    if (!seesNotes) _note = false;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (waiting != null) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        waiting,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium,
                      ),
                      Text(
                        running
                            ? tr(
                                'Goes out when this work is done, as long as Cogito stays open.',
                              )
                            : tr('On its way…'),
                        style: quiet,
                      ),
                    ],
                  ),
                ),
                if (!feed.isSending(id))
                  IconButton(
                    icon: const Icon(Icons.undo, size: 18),
                    tooltip: tr('Take it back'),
                    onPressed: () => takeBack(feed.withdraw(id)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          if (trouble != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  trouble,
                  style: quiet?.copyWith(color: theme.colorScheme.error),
                ),
              ),
            ),
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: onKey,
            child: TextField(
              controller: widget.draft,
              minLines: 1,
              maxLines: 5,
              maxLength: OrbitFeed.longest,
              style: theme.textTheme.bodyMedium,
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                hintText: _note
                    ? tr('A note, seen at its next step')
                    : tr('Write to {0}', [feed.nameOf(id)]),
                hintMaxLines: 1,
                hintStyle: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                contentPadding: const EdgeInsets.fromLTRB(12, 12, 0, 12),
                enabledBorder: const OutlineInputBorder(
                  borderSide: BorderSide(color: Color(0xFF3A3A3B)),
                ),
                focusedBorder: const OutlineInputBorder(
                  borderSide: BorderSide(color: Color(0xFF8A8A8A)),
                ),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.arrow_upward, size: 18),
                  tooltip: tr('Send'),
                  onPressed: send,
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton(
                onPressed: choices.joined
                    ? widget.onSelf
                    : () => choices.setJoined(true),
                style: _small,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (choices.joined) ...[
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: choices.humanColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Text(
                        choices.joined
                            ? choices.humanName
                            : tr('Join the strands'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              Wrap(
                children: [
                  if (seesNotes)
                    for (final note in const [false, true])
                      Semantics(
                        selected: _note == note,
                        child: TextButton(
                          onPressed: () => setState(() => _note = note),
                          style: _note == note ? _small : _dim,
                          child: Text(note ? tr('Note') : tr('Message')),
                        ),
                      ),
                  if (running)
                    TextButton(
                      onPressed: trail!.stopping ? null : () => feed.stop(id),
                      style: _small,
                      child: Text(
                        trail.stopping ? tr('Stopping') : tr('Stop it'),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  static final ButtonStyle _small = TextButton.styleFrom(
    foregroundColor: const Color(0xFFF1F0EE),
    textStyle: const TextStyle(fontSize: 12.5),
    padding: const EdgeInsets.symmetric(horizontal: 8),
    minimumSize: const Size(40, 40),
  );
  static final ButtonStyle _dim = _small.copyWith(
    foregroundColor: const WidgetStatePropertyAll(Color(0xFF8E8D8A)),
  );
}
