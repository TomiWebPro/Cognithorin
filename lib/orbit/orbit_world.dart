import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/api_service/models.dart';
import '../theme/app_time_format.dart';
import 'orbit_words.dart';

/// What an agent has around it, in short: its tabs, notes, diary, alarms and
/// apps. Everything beyond that is one tap away, in Agent World.
class OrbitWorld extends StatelessWidget {
  const OrbitWorld({super.key, required this.runtime, required this.onOpen});

  final AgentRuntime runtime;

  /// Opens Agent World for this agent.
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), r = runtime;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Fact(
          name: tr('Open Tabs'),
          count: '${r.openTabs.length}',
          lines: [
            for (final tab in r.openTabs)
              (
                (tab.tabLabel ?? '').trim().isNotEmpty
                    ? tab.tabLabel!.trim()
                    : OrbitWords.appName(tab.appId) ?? tab.tabId,
                '',
              ),
          ],
        ),
        _Fact(
          name: tr('Notes'),
          count: '${r.notesCount}',
          lines: [for (final note in r.notes) (note.title, note.content)],
        ),
        _Fact(
          name: tr('Diary'),
          count: '${r.diaryCount}',
          lines: [
            if ((r.latestDiary ?? '').trim().isNotEmpty) ('', r.latestDiary!),
          ],
        ),
        _Fact(
          name: tr('Alarms'),
          count: '${r.alarmsCount}',
          lines: [
            for (final alarm in r.alarms)
              (
                AppTimeFormat.serverTime(
                  alarm.alarmTime,
                  fallback: alarm.alarmTime,
                ),
                alarm.message,
              ),
          ],
        ),
        _Fact(
          name: tr('Apps Enabled'),
          count: '${r.enabledAppsCount}/${r.installedAppsCount}',
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: onOpen,
            icon: const Icon(Icons.arrow_outward, size: 16),
            label: Text(tr('Open in Agent World')),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          tr('Its apps, its context and its mail with others are there.'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// One line with a number, and the newest entries behind it on a tap.
class _Fact extends StatefulWidget {
  const _Fact({required this.name, required this.count, this.lines = const []});

  final String name;
  final String count;

  /// A title and a text each; either may be empty.
  final List<(String, String)> lines;

  @override
  State<_Fact> createState() => _FactState();
}

class _FactState extends State<_Fact> {
  static const _most = 5;
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), lines = widget.lines;
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final head = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
      child: Row(
        children: [
          Expanded(child: Text(widget.name, style: theme.textTheme.bodyMedium)),
          Text(widget.count, style: quiet),
          SizedBox(
            width: 28,
            child: lines.isEmpty
                ? null
                : Icon(
                    _open ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
          ),
        ],
      ),
    );
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFF1E1E1F))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          lines.isEmpty
              ? head
              : Semantics(
                  expanded: _open,
                  child: InkWell(
                    onTap: () => setState(() => _open = !_open),
                    child: head,
                  ),
                ),
          if (_open)
            for (final (title, text) in lines.take(_most))
              Padding(
                padding: const EdgeInsets.only(bottom: 10, right: 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (title.trim().isNotEmpty)
                      Text(title.trim(), style: theme.textTheme.bodySmall),
                    if (text.trim().isNotEmpty)
                      Text(
                        text.trim(),
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: quiet,
                      ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}
