import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'orbit_choices.dart';
import 'orbit_feed.dart';
import 'orbit_trail.dart';

/// Name and colour of the person who joined the strands.
class OrbitSelf extends StatefulWidget {
  const OrbitSelf({super.key});

  @override
  State<OrbitSelf> createState() => _OrbitSelfState();
}

class _OrbitSelfState extends State<OrbitSelf> {
  final OrbitChoices _choices = OrbitChoices.instance;
  late final TextEditingController _name = TextEditingController(
    text: _choices.humanName,
  );

  static List<(String, Color)> get _colors => [
    (tr('Sand'), OrbitChoices.defaultColor),
    (tr('Coral'), const Color(0xFFD49A8B)),
    (tr('Rose'), const Color(0xFFD095A7)),
    (tr('Lilac'), const Color(0xFFB99FCB)),
    (tr('Mist'), const Color(0xFF93B4CC)),
    (tr('Jade'), const Color(0xFF86BEA4)),
    (tr('Moss'), const Color(0xFFA9BA84)),
    (tr('Pearl'), const Color(0xFFDAD7D0)),
  ];

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _choices,
      builder: (context, _) {
        final now = _choices.humanColor, hue = HSVColor.fromColor(now).hue;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              maxLength: OrbitChoices.longestName,
              onChanged: _choices.setHumanName,
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                labelText: tr('Your name'),
                hintText: OrbitChoices.defaultName,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            Text(tr('Your colour'), style: theme.textTheme.bodyMedium),
            Wrap(
              children: [
                for (final (name, color) in _colors)
                  Semantics(
                    button: true,
                    selected: now == color,
                    label: name,
                    child: Tooltip(
                      message: name,
                      excludeFromSemantics: true,
                      child: InkResponse(
                        radius: 20,
                        onTap: () => _choices.setHumanColor(color),
                        child: SizedBox.square(
                          dimension: 40,
                          child: Center(
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              width: now == color ? 26 : 18,
                              height: now == color ? 26 : 18,
                              decoration: BoxDecoration(
                                color: color,
                                shape: BoxShape.circle,
                                border: now == color
                                    ? Border.all(
                                        color: theme.colorScheme.surface,
                                        width: 3,
                                      )
                                    : null,
                                boxShadow: [
                                  if (now == color)
                                    BoxShadow(color: color, spreadRadius: 1),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  height: 3,
                  margin: const EdgeInsets.symmetric(horizontal: 20),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        for (var h = 0; h <= 360; h += 30)
                          HSVColor.fromAHSV(1, h % 360, .34, .82).toColor(),
                      ],
                    ),
                  ),
                ),
                SliderTheme(
                  data: SliderThemeData(
                    trackHeight: 3,
                    activeTrackColor: Colors.transparent,
                    inactiveTrackColor: Colors.transparent,
                    thumbColor: now,
                    overlayColor: now.withValues(alpha: .16),
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 7,
                    ),
                  ),
                  child: Slider(
                    max: 360,
                    value: hue.clamp(0, 360).toDouble(),
                    semanticFormatterCallback: (value) =>
                        tr('Hue {0}', [value.round()]),
                    onChanged: (value) => _choices.setHumanColor(
                      HSVColor.fromAHSV(1, value % 360, .34, .82).toColor(),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// The person's own side of the view: who they are among the strands, and whom
/// they can write to.
class OrbitSelfDrawer extends StatelessWidget {
  const OrbitSelfDrawer({
    super.key,
    required this.feed,
    required this.colorOf,
    required this.onOpen,
    required this.onClose,
  });

  final OrbitFeed feed;
  final Color Function(String id) colorOf;
  final ValueChanged<String> onOpen;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), choices = OrbitChoices.instance;
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 8, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  choices.humanName,
                  style: theme.textTheme.titleLarge,
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close, size: 20),
              tooltip: tr('Close'),
              onPressed: onClose,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 12, right: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const OrbitSelf(),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: () => choices.setJoined(!choices.joined),
                  child: Text(
                    choices.joined
                        ? tr('Leave the strands')
                        : tr('Join the strands'),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Text(tr('Write to'), style: quiet),
              const SizedBox(height: 4),
              for (final agent in feed.agents)
                InkWell(
                  onTap: () => onOpen(agent.agentId),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          margin: const EdgeInsets.only(top: 6, right: 12),
                          decoration: BoxDecoration(
                            color: colorOf(agent.agentId),
                            shape: BoxShape.circle,
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                agent.name,
                                style: theme.textTheme.bodyMedium,
                              ),
                              if (_last(agent.agentId) case final step?)
                                Text(
                                  step.shown,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: quiet,
                                ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          size: 18,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// What was last said between the person and an agent.
  OrbitStep? _last(String id) => feed.trail(id)?.talk.lastOrNull;
}
