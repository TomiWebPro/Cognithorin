import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/api_service/models.dart';

/// A row of the app list: a group, or an app that may belong to the open group
/// above it.
typedef AppRow = ({AppGroup? group, AppRecord? app, bool inGroup});

/// The rows of the app list, with each group at the place of its first app. A
/// group with one app would only hide that app, so it stays on its own.
List<AppRow> groupedApps(
  List<AppRecord> apps,
  List<AppGroup> groups,
  Set<String> open,
) {
  final groupOf = {
    for (final group in groups)
      for (final id in group.appIds) id: group,
  };
  final members = <AppGroup, List<AppRecord>>{};
  for (final app in apps) {
    if (groupOf[app.appId] case final AppGroup group) {
      (members[group] ??= []).add(app);
    }
  }
  final rows = <AppRow>[];
  for (final app in apps) {
    final group = groupOf[app.appId];
    final all = members[group] ?? const <AppRecord>[];
    if (group == null || all.length < 2) {
      rows.add((group: null, app: app, inGroup: false));
    } else if (identical(all.first, app)) {
      rows.add((group: group, app: null, inGroup: false));
      if (open.contains(group.id)) {
        rows.addAll([
          for (final one in all) (group: null, app: one, inGroup: true),
        ]);
      }
    }
  }
  return rows;
}

/// One line for a group of apps. A tap shows them.
class AppGroupTile extends StatelessWidget {
  const AppGroupTile({
    super.key,
    required this.group,
    required this.open,
    required this.onTap,
    this.installed,
  });

  final AppGroup group;
  final bool open;
  final VoidCallback onTap;

  /// The apps of the chosen agent; null while they are not known.
  final Set<String>? installed;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    clipBehavior: Clip.antiAlias,
    child: ListTile(
      onTap: onTap,
      title: Text(_name, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(
        [
          _about,
          if (installed case final Set<String> has)
            tr('{0} of {1} added', [
              group.appIds.where(has.contains).length,
              group.appIds.length,
            ]),
        ].join('\n'),
        style: const TextStyle(fontSize: 12),
      ),
      trailing: Icon(open ? Icons.expand_less : Icons.expand_more),
    ),
  );

  String get _name => switch (group.id) {
    'code_reading' => tr('Code reading'),
    'code_changing' => tr('Code changing'),
    'code_checking' => tr('Code checking'),
    'searching' => tr('Searching'),
    'sources' => tr('Sources'),
    'claims' => tr('Claims'),
    'run_planning' => tr('Run planning'),
    'run_watching' => tr('Run watching'),
    'tables' => tr('Tables'),
    'documents' => tr('Documents'),
    'agent_messages' => tr('Agent messages'),
    'timing' => tr('Timing'),
    _ => group.name,
  };

  String get _about => switch (group.id) {
    'code_reading' => tr('Find your way in a project before you change it.'),
    'code_changing' => tr('Plan, write and describe a change.'),
    'code_checking' => tr('Check a change and find out why something fails.'),
    'searching' => tr('Steer a search over several rounds.'),
    'sources' => tr('Weigh what a search found.'),
    'claims' => tr('Make sure a statement holds.'),
    'run_planning' => tr('Prepare a run of several steps.'),
    'run_watching' => tr('Keep a long run on course.'),
    'tables' => tr('Work with rows and databases.'),
    'documents' => tr('Read what is not plain text.'),
    'agent_messages' => tr('Talk to other agents.'),
    'timing' => tr('Do something later, or when something changes.'),
    _ => group.description,
  };
}
