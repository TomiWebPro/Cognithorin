import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/theme_1999.dart';

/// The dashboard's title card in the 1999 look.
///
/// One lit object carries the picture: a card index on a desk, whose tabbed
/// cards are also the open tabs an agent works from. The type lives in the dark
/// half of the room and states only what the dashboard already knows.
class CastPoster extends StatelessWidget {
  const CastPoster({super.key, required this.names, required this.active});

  final List<String> names;
  final int active;

  static const int _billed = 3;

  String get _summary => active == 0
      ? tr('{0} on the bill, none active', [names.length])
      : tr('{0} on the bill, {1} active', [names.length, active]);

  String get _credits {
    final rest = names.length - _billed;
    return tr('Starring {0}{1}', [names.take(_billed).join(', '), rest > 0 ? tr(' and {0} more', [rest]) : '']);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      header: true,
      label: tr('Agents: {0}', [_summary]),
      child: ExcludeSemantics(
        // Display type is already large; the picture has a fixed height.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 600;
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: SizedBox(
                  height: wide ? 248 : 208,
                  child: CustomPaint(
                    painter: const _CardIndexPainter(),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: wide ? 0.5 : 0.62,
                        child: Padding(
                          padding: EdgeInsets.only(left: wide ? 28 : 16),
                          child: _TitleBlock(
                            size: wide ? 68 : 38,
                            summary: _summary,
                            credits: _credits,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _TitleBlock extends StatelessWidget {
  const _TitleBlock({
    required this.size,
    required this.summary,
    required this.credits,
  });

  final double size;
  final String summary;
  final String credits;

  @override
  Widget build(BuildContext context) {
    final title = TextStyle(
      fontFamily: Theme1999.displayFamily,
      fontSize: size,
      height: 1.1,
      letterSpacing: size * 0.05,
      color: Theme1999.ivory,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('AGE', style: title),
              // The one deliberate misprint of the sheet: a mirrored letter.
              Transform.flip(flipX: true, child: Text('N', style: title)),
              SizedBox(width: size * 0.05),
              Text('TS', style: title),
            ],
          ),
        ),
        SizedBox(height: size * 0.12),
        Text(
          summary,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: Theme1999.displayFamily,
            fontStyle: FontStyle.italic,
            fontSize: size > 50 ? 20 : 16,
            height: 1.25,
            color: Theme1999.sand,
          ),
        ),
        SizedBox(height: size * 0.3),
        Text(
          credits.toUpperCase(),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: Theme1999.labelFamily,
            fontFamilyFallback: Theme.of(
              context,
            ).textTheme.bodySmall?.fontFamilyFallback,
            fontSize: 12,
            height: 1.5,
            letterSpacing: 2.2,
            color: Theme1999.sand,
          ),
        ),
      ],
    );
  }
}

/// Paints the room, the lamp disc on its wall, and the card index on the desk.
class _CardIndexPainter extends CustomPainter {
  const _CardIndexPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final frame = Offset.zero & size;
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(frame, const Radius.circular(2)));

    final h = size.height;
    final wide = size.width >= 560;
    final centre = Offset(size.width * (wide ? 0.74 : 0.83), h * 0.46);
    final deskY = h * 0.8;

    _paintRoom(canvas, size, centre);
    // Off centre, so the box covers the lower left of the disc only.
    _paintLamp(canvas, centre + Offset(wide ? h * 0.14 : 0, 0), h * 0.4);
    _paintDesk(canvas, size, deskY, centre.dx);
    _paintIndex(canvas, Offset(centre.dx, deskY), h * 0.6);
    _paintStar(canvas, Offset(size.width * (wide ? 0.53 : 0.6), h * 0.2), 7);
    _paintVignette(canvas, frame);
    canvas.restore();
  }

  void _paintRoom(Canvas canvas, Size size, Offset lamp) {
    final frame = Offset.zero & size;
    canvas.drawRect(frame, Paint()..color = const Color(0xFF1D1B19));
    // Wallpaper: broad stripes a few levels above the wall.
    final stripe = Paint()..color = const Color(0x09E9DCCD);
    for (var x = 0.0; x < size.width; x += 44) {
      canvas.drawRect(Rect.fromLTWH(x, 0, 22, size.height), stripe);
    }
    // The lamp warms the wall around it.
    canvas.drawRect(
      frame,
      Paint()
        ..shader =
            const RadialGradient(
              colors: [Color(0x80654838), Color(0x3341322A), Color(0x0041322A)],
              stops: [0, 0.55, 1],
            ).createShader(
              Rect.fromCircle(center: lamp, radius: size.height * 1.5),
            ),
    );
  }

  void _paintLamp(Canvas canvas, Offset centre, double radius) {
    canvas.drawCircle(
      centre,
      radius,
      Paint()
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, radius * 0.025)
        ..shader = const RadialGradient(
          colors: [Color(0xFFB9623C), Color(0xFFA24C2B), Color(0xFF7F3A25)],
          stops: [0, 0.6, 1],
        ).createShader(Rect.fromCircle(center: centre, radius: radius)),
    );
    // Halftone: dots shrink away from the lower left of the disc.
    const step = 6.5;
    final dots = Paint()..color = const Color(0x4DE3A78F);
    for (var row = -radius; row < radius; row += step) {
      final shift = (row / step).round().isEven ? 0.0 : step / 2;
      for (var column = -radius; column < radius; column += step) {
        final p = Offset(column + shift, row);
        if (p.distance > radius * 0.94) continue;
        final fade = ((p.dy - p.dx) / radius + 0.1).clamp(0.0, 1.4) / 1.4;
        if (fade > 0.12) canvas.drawCircle(centre + p, 2.1 * fade, dots);
      }
    }
  }

  void _paintDesk(Canvas canvas, Size size, double y, double lampX) {
    final desk = Rect.fromLTRB(0, y, size.width, size.height);
    canvas.drawRect(
      desk,
      Paint()
        ..shader = LinearGradient(
          colors: const [
            Color(0xFF15110E),
            Color(0xFF3A271B),
            Color(0xFF1A130E),
          ],
          stops: [0.1, (lampX / size.width).clamp(0.2, 0.9), 1],
        ).createShader(desk),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, y, size.width, 1),
      Paint()
        ..shader = LinearGradient(
          colors: const [
            Color(0x00BFA27A),
            Color(0x8CBFA27A),
            Color(0x00BFA27A),
          ],
          stops: [0.35, (lampX / size.width).clamp(0.4, 0.9), 1],
        ).createShader(desk),
    );
  }

  /// [foot] is the middle of the box where it meets the desk.
  void _paintIndex(Canvas canvas, Offset foot, double height) {
    final w = height * 1.06;
    final boxH = height * 0.4;
    final box = Rect.fromLTRB(
      foot.dx - w / 2,
      foot.dy - boxH,
      foot.dx + w / 2,
      foot.dy + 5,
    );

    // The lamp is behind and to the right, so shadows fall left and forward.
    canvas.drawPath(
      Path()
        ..moveTo(box.left, box.bottom - 3)
        ..lineTo(box.right, box.bottom - 3)
        ..lineTo(box.right - w * 0.2, box.bottom + height * 0.17)
        ..lineTo(box.left - w * 0.34, box.bottom + height * 0.17)
        ..close(),
      Paint()
        ..color = const Color(0xB30C0D0C)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );

    // Cards from back to front: (rise, tab position, tilt, colour).
    const cards = <(double, double, double, Color)>[
      (0.84, 0.70, 0.0, Color(0xFF9C8566)),
      (0.98, 0.12, -0.035, Theme1999.paper),
      (0.76, 0.42, 0.012, Color(0xFFB7A284)),
      (0.69, 0.68, 0.0, Color(0xFFCBBFA9)),
      (0.61, 0.14, 0.0, Color(0xFFBBAA8E)),
    ];
    for (final (rise, tab, tilt, color) in cards) {
      _paintCard(canvas, box, height * rise, tab, tilt, color);
    }

    // The box front, lit along its top edge.
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, const Radius.circular(1.5)),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [Color(0xFF6A462E), Color(0xFF3D281B), Color(0xFF24180F)],
        ).createShader(box),
    );
    canvas.drawRect(
      Rect.fromLTWH(box.left + 1, box.top, w - 2, 1.4),
      Paint()..color = const Color(0xB3D9A67C),
    );
    final grain = Paint()
      ..color = const Color(0x1F0C0D0C)
      ..strokeWidth = 1;
    for (var i = 1; i < 6; i++) {
      final y = box.top + boxH * i / 6;
      canvas.drawLine(
        Offset(box.left + 3, y),
        Offset(box.right - 3, y + (i.isEven ? 1.5 : -1)),
        grain,
      );
    }
    // Brass label holder with a paper slip.
    final holder = Rect.fromCenter(
      center: Offset(box.center.dx, box.center.dy - 2),
      width: w * 0.32,
      height: boxH * 0.36,
    );
    canvas.drawRect(holder, Paint()..color = const Color(0xFF8C6A3F));
    final slip = holder.deflate(2.2);
    canvas.drawRect(slip, Paint()..color = const Color(0xFFD2C4A9));
    final ink = Paint()
      ..color = const Color(0xB32B2723)
      ..strokeWidth = 1;
    for (final (y, reach) in const [(0.38, 0.8), (0.66, 0.55)]) {
      final top = slip.top + slip.height * y;
      canvas.drawLine(
        Offset(slip.left + 4, top),
        Offset(slip.left + slip.width * reach, top),
        ink,
      );
    }
  }

  void _paintCard(
    Canvas canvas,
    Rect box,
    double rise,
    double tab,
    double tilt,
    Color color,
  ) {
    final w = box.width * 0.92;
    final left = box.center.dx - w / 2;
    final top = box.bottom - rise;
    final tabW = w * 0.24;
    final tabH = box.height * 0.17;
    final tabX = left + w * tab;
    final outline = Path()
      ..moveTo(left, box.bottom - 6)
      ..lineTo(left, top)
      ..lineTo(tabX, top)
      ..lineTo(tabX + 3, top - tabH)
      ..lineTo(tabX + tabW - 3, top - tabH)
      ..lineTo(tabX + tabW, top)
      ..lineTo(left + w, top)
      ..lineTo(left + w, box.bottom - 6)
      ..close();
    canvas.save();
    canvas.translate(box.center.dx, box.bottom);
    canvas.rotate(tilt);
    canvas.translate(-box.center.dx, -box.bottom);
    canvas.drawPath(
      outline.shift(const Offset(-4, 3)),
      Paint()
        ..color = const Color(0x730C0D0C)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawPath(
      outline,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [color, Color.lerp(color, Theme1999.umber, 0.42)!],
        ).createShader(Rect.fromLTRB(left, top, left + w, box.bottom)),
    );
    final ink = Paint()
      ..color = const Color(0x592B2723)
      ..strokeWidth = 0.9;
    canvas.drawLine(
      Offset(tabX + 8, top - tabH / 2),
      Offset(tabX + tabW - 10, top - tabH / 2),
      ink,
    );
    for (var line = 1; line <= 3; line++) {
      final y = top + line * 6.0;
      if (y > box.top - 3) break;
      canvas.drawLine(
        Offset(left + 9, y),
        Offset(left + w * (line == 3 ? 0.55 : 0.88), y),
        ink,
      );
    }
    canvas.restore();
  }

  void _paintStar(Canvas canvas, Offset centre, double radius) {
    final star = Path();
    for (var i = 0; i < 8; i++) {
      final r = i.isEven ? radius : radius * 0.2;
      final angle = i * math.pi / 4 - math.pi / 2;
      final p = centre + Offset(math.cos(angle), math.sin(angle)) * r;
      i == 0 ? star.moveTo(p.dx, p.dy) : star.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(star..close(), Paint()..color = const Color(0xCCE9DCCD));
  }

  void _paintVignette(Canvas canvas, Rect frame) {
    canvas.drawRect(
      frame,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0x990C0D0C), Color(0x000C0D0C), Color(0x660C0D0C)],
          stops: [0, 0.62, 1],
        ).createShader(frame),
    );
  }

  @override
  bool shouldRepaint(_CardIndexPainter oldDelegate) => false;
}
