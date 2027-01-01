import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'orbit_engine.dart';
import 'orbit_trail.dart';

IconData orbitSign(OrbitDoing? doing) => switch (doing) {
  OrbitDoing.thinking => Icons.more_horiz,
  OrbitDoing.message => Icons.arrow_forward,
  OrbitDoing.note => Icons.sticky_note_2_outlined,
  OrbitDoing.search => Icons.search,
  OrbitDoing.tool => Icons.tune,
  OrbitDoing.done => Icons.check,
  OrbitDoing.failed => Icons.error_outline,
  null => Icons.circle_outlined,
};

/// The chain of thought of one agent: how its time was spent, then every step
/// in plain words along a line, the newest on top.
class OrbitDrawer extends StatelessWidget {
  const OrbitDrawer({
    super.key,
    required this.name,
    required this.model,
    required this.color,
    required this.trail,
    required this.nameOf,
    required this.colorOf,
    required this.onClose,
    this.rewordedBy,
    this.withoutModel = false,
  });

  final String name;
  final String model;
  final Color color;
  final OrbitTrail? trail;
  final String Function(String id) nameOf;
  final Color Function(String id) colorOf;
  final VoidCallback onClose;

  /// The light model that reworded the thoughts, if one did.
  final String? rewordedBy;

  /// Whether rewording is on but no light model could be used.
  final bool withoutModel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), trail = this.trail;
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final steps = trail?.steps ?? const <OrbitStep>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 8, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 6),
                    Semantics(
                      header: true,
                      child: Text(name, style: theme.textTheme.titleLarge),
                    ),
                    if (model.isNotEmpty)
                      Text(
                        model,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: quiet,
                      ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 20),
                tooltip: tr('Close'),
                onPressed: onClose,
              ),
            ],
          ),
        ),
        if (trail == null || steps.isEmpty)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              tr('This agent has not worked on anything yet.'),
              style: quiet,
            ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (trail.goal.isNotEmpty) ...[
                  Text(
                    trail.goal,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 14),
                ],
                _Share(steps: steps, color: color),
                if (rewordedBy != null || withoutModel) ...[
                  const SizedBox(height: 10),
                  Text(
                    withoutModel
                        ? tr(
                            'No light model could be used here, so fixed rules do the wording.',
                          )
                        : tr('Put into plain words by {0}', [rewordedBy]),
                    style: quiet,
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              itemCount: steps.length,
              itemBuilder: (context, at) {
                final index = steps.length - 1 - at, step = steps[index];
                return _StepTile(
                  key: ValueKey((trail.runId, index)),
                  step: step,
                  color: color,
                  now: at == 0 && trail.running,
                  last: index == 0,
                  turn: index == 0 || steps[index - 1].turn != step.turn
                      ? step.turn
                      : null,
                  receiver: step.to == null ? null : nameOf(step.to!),
                  receiverColor: step.to == null ? null : colorOf(step.to!),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}

/// A thin bar that shows how the steps divide into thinking, acting and
/// talking to other agents.
class _Share extends StatelessWidget {
  const _Share({required this.steps, required this.color});

  final List<OrbitStep> steps;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var thought = 0, sent = 0, acted = 0;
    for (final step in steps) {
      switch (step.doing) {
        case OrbitDoing.thinking:
          thought++;
        case OrbitDoing.message:
          sent++;
        case OrbitDoing.done:
          break;
        default:
          acted++;
      }
    }
    final parts = [
      (tr('Thoughts'), thought, color),
      (tr('Actions'), acted, color.withValues(alpha: .5)),
      (tr('Messages'), sent, Colors.white),
    ].where((p) => p.$2 > 0).toList();
    if (parts.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Row(
            children: [
              for (final (i, (_, count, ink)) in parts.indexed) ...[
                if (i > 0) const SizedBox(width: 2),
                Expanded(
                  flex: count,
                  child: Container(height: 3, color: ink),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            for (final (name, count, ink) in parts)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(width: 6, height: 6, color: ink),
                  const SizedBox(width: 6),
                  Text('$name $count', style: theme.textTheme.bodySmall),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

/// A thought that is a sequence, drawn as one: what comes first, then what.
class _Parts extends StatelessWidget {
  const _Parts(this.parts, {required this.color});

  final List<String> parts;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final (i, part) in parts.indexed) ...[
            if (i > 0)
              Icon(
                Icons.arrow_forward,
                size: 12,
                color: color.withValues(alpha: .7),
              ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                border: Border.all(color: color.withValues(alpha: .4)),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(part, style: theme.textTheme.bodySmall),
            ),
          ],
        ],
      ),
    );
  }
}

class _StepTile extends StatefulWidget {
  const _StepTile({
    super.key,
    required this.step,
    required this.color,
    required this.now,
    required this.last,
    this.turn,
    this.receiver,
    this.receiverColor,
  });

  final OrbitStep step;
  final Color color;
  final bool now;
  final bool last;

  /// Number of the round of thinking that starts with this step.
  final int? turn;
  final String? receiver;
  final Color? receiverColor;

  @override
  State<_StepTile> createState() => _StepTileState();
}

class _StepTileState extends State<_StepTile> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), step = widget.step;
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final more = step.raw.isNotEmpty && step.raw.trim() != step.shown;
    final ink = step.ok ? widget.color : theme.colorScheme.error;
    final body = Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  step.shown,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(
                      alpha: widget.now ? 1 : .82,
                    ),
                  ),
                ),
              ),
              if (more)
                Icon(
                  _open ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                  color: theme.colorScheme.onSurfaceVariant,
                  semanticLabel: tr('Show the original words'),
                ),
            ],
          ),
          if (step.parts.isNotEmpty) _Parts(step.parts, color: widget.color),
          if (widget.receiver != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(width: 22, height: 1, color: widget.color),
                  Container(width: 22, height: 1, color: widget.receiverColor),
                  const SizedBox(width: 8),
                  Flexible(child: Text(widget.receiver!, style: quiet)),
                ],
              ),
            ),
          if (more)
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              alignment: Alignment.topLeft,
              child: !_open
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: SelectableText(step.raw.trim(), style: quiet),
                    ),
            ),
        ],
      ),
    );
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 24,
            child: Column(
              children: [
                Icon(
                  orbitSign(step.doing),
                  size: 18,
                  color: widget.now ? ink : ink.withValues(alpha: .75),
                ),
                if (!widget.last)
                  Expanded(
                    child: Container(
                      width: 1,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      color: widget.color.withValues(alpha: .3),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: more
                ? InkWell(
                    onTap: () => setState(() => _open = !_open),
                    child: body,
                  )
                : body,
          ),
          if (widget.turn != null && widget.turn! > 0)
            Padding(
              padding: const EdgeInsets.only(left: 8, top: 2),
              child: Text(tr('Round {0}', [widget.turn]), style: quiet),
            ),
        ],
      ),
    );
  }
}
