import 'package:flutter/material.dart';

/// A compact, reusable row of chips that jumps between one agent's data tabs
/// (Apps / Notes / Diary / Alarms).
///
/// Settings used to hand an agent over to these tabs only *from* the Agents
/// tab, leaving no way to move between an agent's Notes, Diary, Alarms and Apps
/// without bouncing back through Agents first. This bar closes that navigation
/// gap. The hosting tab passes its own key in [current] so that chip renders as
/// selected and non-interactive.
class AgentSectionNav extends StatelessWidget {
  final String agentId;
  final String current;
  final void Function(String agentId, String section) onOpen;

  const AgentSectionNav({
    super.key,
    required this.agentId,
    required this.current,
    required this.onOpen,
  });

  static const List<_NavSection> _sections = [
    _NavSection('apps', 'Apps', Icons.apps),
    _NavSection('notes', 'Notes', Icons.note),
    _NavSection('diary', 'Diary', Icons.book),
    _NavSection('alarms', 'Alarms', Icons.alarm),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Wrap(
        spacing: 8,
        children: [
          for (final section in _sections)
            FilterChip(
              avatar: Icon(section.icon, size: 14),
              label: Text(section.label, style: const TextStyle(fontSize: 12)),
              selected: section.key == current,
              visualDensity: VisualDensity.compact,
              onSelected: section.key == current
                  ? null
                  : (_) => onOpen(agentId, section.key),
            ),
        ],
      ),
    );
  }
}

class _NavSection {
  final String key;
  final String label;
  final IconData icon;

  const _NavSection(this.key, this.label, this.icon);
}
