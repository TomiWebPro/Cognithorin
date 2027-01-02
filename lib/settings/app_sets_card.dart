import 'dart:async';

import 'package:flutter/material.dart';

import '../dashboard/error_copy.dart';
import '../l10n/l10n.dart';
import '../services/api_service/app_service.dart';
import '../services/api_service/models.dart';

/// Groups of apps that go onto an agent in one step.
///
/// The backend says which groups there are. Without an answer there is no card:
/// older servers do not know the question.
class AppSetsCard extends StatefulWidget {
  const AppSetsCard({
    super.key,
    required this.service,
    required this.agent,
    required this.apps,
    required this.installed,
    required this.onAdded,
  });

  final AppService service;
  final AgentRecord agent;

  /// Every app the backend knows.
  final List<AppRecord> apps;

  /// The ids of the apps the agent has, or null while that is unknown.
  final Set<String>? installed;

  /// Called with the number of apps that were added.
  final ValueChanged<int> onAdded;

  @override
  State<AppSetsCard> createState() => _AppSetsCardState();
}

class _AppSetsCardState extends State<AppSetsCard> {
  List<AppSet> _sets = const [];
  String? _open, _busy;
  Object? _failed;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(AppSetsCard old) {
    super.didUpdateWidget(old);
    if (old.agent.agentId != widget.agent.agentId) _failed = null;
  }

  Future<void> _load() async {
    try {
      final sets = await widget.service.getAppSets();
      if (mounted) setState(() => _sets = sets);
    } catch (error) {
      debugPrint('No app sets: $error');
    }
  }

  Future<void> _add(AppSet set) async {
    setState(() {
      _busy = set.id;
      _failed = null;
    });
    try {
      final added = await widget.service.installAppSet(
        widget.agent.agentId,
        set.id,
      );
      if (mounted) widget.onAdded(added.length);
    } catch (error) {
      if (mounted) setState(() => _failed = error);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_sets.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context), failed = _failed;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.widgets_outlined,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr('App sets for {0}', [widget.agent.name]),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            for (final set in _sets) _row(theme, set),
            if (failed != null)
              Text(
                humanErrorCopy(failed),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _row(ThemeData theme, AppSet set) {
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final open = _open == set.id, installed = widget.installed;
    final apps = [
      for (final id in set.appIds)
        for (final app in widget.apps)
          if (app.appId == id) app,
    ];
    final missing = installed == null
        ? null
        : apps
              .where((a) => a.isAvailable && !installed.contains(a.appId))
              .length;
    return Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: () => setState(() => _open = open ? null : set.id),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          _name(set),
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                      Icon(
                        open ? Icons.expand_less : Icons.expand_more,
                        size: 18,
                        color: quiet?.color,
                      ),
                    ],
                  ),
                  Text(_about(set), style: quiet),
                  if (open) ...[
                    const SizedBox(height: 4),
                    Text(apps.map((a) => a.name).join(' · '), style: quiet),
                  ],
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        if (_busy == set.id)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else if (missing == 0)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(tr('Added'), style: quiet),
          )
        else if (missing != null)
          TextButton(
            onPressed: _busy == null ? () => _add(set) : null,
            child: Text(tr('Add {0} {0|app|apps}', [missing])),
          ),
      ],
    );
  }

  /// The backend writes English. A set it has got since keeps its own words.
  String _name(AppSet set) => switch (set.id) {
    'everyday' => tr('Everyday'),
    'coding' => tr('Coding'),
    'research' => tr('Research'),
    _ => set.name,
  };

  String _about(AppSet set) => switch (set.id) {
    'everyday' => tr('Files, the web, sums and reminders. No command line.'),
    'coding' => tr(
      'Read, change and check a project, with Git and the command line.',
    ),
    'research' => tr(
      'Search, read and weigh sources, then write a report that cites them.',
    ),
    _ => set.description,
  };
}
