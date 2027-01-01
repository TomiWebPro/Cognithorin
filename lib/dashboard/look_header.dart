import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/app_look.dart';
import '../theme/look_tag.dart';
import '../theme/theme.dart';
import '../theme/theme_1999.dart';
import 'cast_poster.dart';

/// What a dashboard header may state about one agent, in list order.
typedef HeaderAgent = ({String name, bool active});

/// The header the current look puts above the agent list, or null for the
/// standard look, which has none.
///
/// Every version states only what the dashboard already knows: how many agents
/// there are, how many are active, and their names.
Widget? lookHeader(BuildContext context, List<HeaderAgent> agents) {
  final active = agents.where((agent) => agent.active).length;
  if (Theme1999.isActive(context)) {
    return CastPoster(
      names: [for (final agent in agents) agent.name],
      active: active,
    );
  }
  final header = switch (LookTag.of(context)) {
    null || AppLook.standard => null,
    AppLook.appleDefault => _LargeTitle(active: active, total: agents.length),
    AppLook.defaultPremium => _ValvePlate(agents: agents, active: active),
  };
  if (header == null) return null;
  return Semantics(
    container: true,
    header: true,
    label: tr('Agents: {0} of {1} active', [active, agents.length]),
    child: ExcludeSemantics(child: header),
  );
}

/// Apple Default: the system's large title, with one ring that closes when
/// every agent is active.
class _LargeTitle extends StatelessWidget {
  const _LargeTitle({required this.active, required this.total});

  final int active;
  final int total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final share = total == 0 ? 0.0 : active / total;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 24, 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Agents'),
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontSize: 34,
                    height: 1.15,
                    letterSpacing: -0.8,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  tr('{0} of {1} active', [active, total]),
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: share),
            duration: AppMotion.reduceMotion(context)
                ? Duration.zero
                : const Duration(milliseconds: 900),
            curve: Curves.easeOutCubic,
            builder: (context, value, _) => CustomPaint(
              size: const Size.square(64),
              painter: _RingPainter(
                share: value,
                color: theme.colorScheme.brightness == Brightness.dark
                    ? const Color(0xFF30D158)
                    : const Color(0xFF28B14C),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({required this.share, required this.color});

  final double share;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const width = 10.0;
    final circle = (Offset.zero & size).deflate(width / 2);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    canvas.drawOval(circle, stroke..color = color.withValues(alpha: 0.2));
    if (share <= 0) return;
    canvas.drawArc(
      circle,
      -math.pi / 2,
      math.pi * 2 * share,
      false,
      stroke..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.share != share || oldDelegate.color != color;
}

/// Default Premium: a dark enamel plate with one glass valve per agent, in
/// list order. Its filament burns while the agent is active.
class _ValvePlate extends StatelessWidget {
  const _ValvePlate({required this.agents, required this.active});

  static const int _named = 3;

  final List<HeaderAgent> agents;
  final int active;

  String get _names {
    final rest = agents.length - _named;
    return '${agents.take(_named).map((agent) => agent.name).join(', ')}'
        '${rest > 0 ? tr(' and {0} more', [rest]) : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 600;
          return DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x4D1A0F3D),
                  blurRadius: 28,
                  offset: Offset(0, 12),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: CustomPaint(
                painter: _ValvePainter([for (final a in agents) a.active]),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: wide ? 196 : 164),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: _ValvePainter.textShare,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(wide ? 32 : 20, 20, 12, 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '$active',
                              style: text.titleLarge?.copyWith(
                                fontSize: wide ? 76 : 56,
                                height: 1,
                                fontWeight: FontWeight.w700,
                                letterSpacing: wide ? -3 : -2,
                                color: const Color(0xFFF6F2FF),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            tr('of {0} agents active', [agents.length]),
                            style: text.titleMedium?.copyWith(
                              color: const Color(0xFFDCD2FA),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _names,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodySmall?.copyWith(
                              height: 1.4,
                              color: const Color(0xFFB4A8D6),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ValvePainter extends CustomPainter {
  const _ValvePainter(this.lit);

  /// The part of the plate kept clear for text.
  static const double textShare = 0.54;

  /// Past this many the valves would be thinner than a pixel on a phone.
  static const int _maxValves = 48;

  final List<bool> lit;

  @override
  void paint(Canvas canvas, Size size) {
    final plate = Offset.zero & size;
    canvas.drawRect(
      plate,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2B1D5E), Color(0xFF1A1138), Color(0xFF120B26)],
          stops: [0, 0.55, 1],
        ).createShader(plate),
    );

    final count = math.min(lit.length, _maxValves);
    if (count > 0) _paintValves(canvas, size, count);

    // The plate's own lit edge, drawn last so the glow stays inside it.
    canvas.drawRRect(
      RRect.fromRectAndRadius(plate, const Radius.circular(22)).deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0x80FFFFFF), Color(0x14FFFFFF), Color(0x26FFFFFF)],
        ).createShader(plate),
    );
  }

  void _paintValves(Canvas canvas, Size size, int count) {
    final left = size.width * textShare;
    final room = size.width - left - (size.width >= 600 ? 36 : 20);
    final pitch = math.min(room / count, size.width >= 600 ? 58.0 : 46.0);
    final width = pitch * 0.58;
    final start = left + room - pitch * count + (pitch - width) / 2;
    final top = size.height * 0.2;
    final floor = size.height * 0.78;

    for (var i = 0; i < count; i++) {
      final x = start + pitch * i;
      final glass = RRect.fromLTRBAndCorners(
        x,
        top,
        x + width,
        floor,
        topLeft: Radius.circular(width / 2),
        topRight: Radius.circular(width / 2),
        bottomLeft: Radius.circular(width * 0.16),
        bottomRight: Radius.circular(width * 0.16),
      );
      final centre = x + width / 2;
      if (lit[i]) {
        canvas.drawRRect(
          glass.inflate(1),
          Paint()
            ..color = const Color(0x6B8F6BFF)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
        );
        // Light spilled on the shelf.
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(centre, floor + 10),
            width: width * 2,
            height: 10,
          ),
          Paint()
            ..color = const Color(0x66E9C9A0)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
        );
      }
      canvas.drawRRect(
        glass,
        Paint()
          ..shader = LinearGradient(
            colors: lit[i]
                ? const [
                    Color(0xFF6B4BD6),
                    Color(0xFF9C7EF7),
                    Color(0xFF5B3CC0),
                  ]
                : const [
                    Color(0x29FFFFFF),
                    Color(0x0DFFFFFF),
                    Color(0x1FFFFFFF),
                  ],
            stops: const [0, 0.45, 1],
          ).createShader(glass.outerRect),
      );
      final filament = RRect.fromLTRBR(
        centre - width * 0.08,
        top + width * 0.75,
        centre + width * 0.08,
        floor - width * 0.3,
        Radius.circular(width * 0.08),
      );
      if (lit[i]) {
        canvas
          ..save()
          ..clipRRect(glass)
          ..drawRRect(
            filament.inflate(width * 0.1),
            Paint()
              ..color = const Color(0xCCFFC98A)
              ..maskFilter = MaskFilter.blur(BlurStyle.normal, width * 0.22),
          )
          ..restore();
      }
      canvas.drawRRect(
        filament,
        Paint()..color = Color(lit[i] ? 0xFFFFF4E0 : 0x2EFFFFFF),
      );
      canvas.drawRRect(
        glass.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = Color(lit[i] ? 0x70FFFFFF : 0x40FFFFFF),
      );
      if (width >= 8) {
        // A reflection down the left side makes it read as glass.
        canvas.drawLine(
          Offset(x + width * 0.2, top + width * 0.55),
          Offset(x + width * 0.2, floor - width * 0.45),
          Paint()
            ..strokeWidth = math.max(1, width * 0.05)
            ..strokeCap = StrokeCap.round
            ..color = Color(lit[i] ? 0x80FFFFFF : 0x30FFFFFF),
        );
      }
      // The socket it stands in.
      canvas.drawRRect(
        RRect.fromLTRBR(
          x - width * 0.06,
          floor,
          x + width * 1.06,
          floor + math.min(6, width * 0.3),
          const Radius.circular(1.5),
        ),
        Paint()..color = Color(lit[i] ? 0xFFE0C39B : 0xFF4A3D74),
      );
    }
  }

  @override
  bool shouldRepaint(_ValvePainter oldDelegate) {
    if (oldDelegate.lit.length != lit.length) return true;
    for (var i = 0; i < lit.length; i++) {
      if (oldDelegate.lit[i] != lit[i]) return true;
    }
    return false;
  }
}
