import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/design/tokens.dart';
import '../../core/widgets/design_sticker.dart';
import '../../core/widgets/peel_press.dart';

/// A little stack of reactions to try while the library is empty.
class SampleSticker extends StatefulWidget {
  const SampleSticker({super.key});

  @override
  State<SampleSticker> createState() => _SampleStickerState();
}

class _SampleStickerState extends State<SampleSticker>
    with SingleTickerProviderStateMixin {
  static const _reactions = [
    (DesignSticker.lolSame, 'Laughing face, lol, same'),
    (DesignSticker.nope, 'Unimpressed face, nope'),
    (DesignSticker.brb, 'Winking face, be right back'),
  ];
  int _index = 0;
  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    value: 1,
  );

  void _next() {
    HapticFeedback.selectionClick();
    setState(() => _index = (_index + 1) % _reactions.length);
    if (!MediaQuery.disableAnimationsOf(context)) _turn.forward(from: 0);
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (art, label) = _reactions[_index];
    return Semantics(
      label: label,
      button: true,
      hint: 'Show another sample sticker',
      excludeSemantics: true,
      onTap: _next,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _next,
        child: PeelPress(
          child: FittedBox(
            child: SizedBox(
              width: 330,
              height: 246,
              child: AnimatedBuilder(
                animation: _turn,
                builder: (context, _) {
                  final t = _turn.value;
                  final wave = math.sin(t * math.pi * 2) * (1 - t);
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: 63,
                        top: 15,
                        child: Transform.rotate(
                          angle: -0.18 + wave * 0.38,
                          child: Transform.scale(
                            scale: 1 + wave * 0.13,
                            child: CustomPaint(
                              size: const Size.square(200),
                              painter: _Face(_index),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: -3,
                        bottom: -23 + wave * 16,
                        width: 188,
                        child: Transform.rotate(
                          angle: -0.085 - wave * 0.2,
                          child: FittedBox(child: DesignStickerImage(art)),
                        ),
                      ),
                      Positioned(
                        right: 0,
                        top: 11 - wave * 12,
                        width: 112,
                        child: Transform.rotate(
                          angle: 0.31 - wave * 0.5,
                          child: const FittedBox(
                            child: DesignStickerImage(DesignSticker.heartOk),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(painter: _Doodles(PeelColors.ink)),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Face extends CustomPainter {
  const _Face(this.mood);
  final int mood;

  @override
  void paint(Canvas canvas, Size size) {
    const ink = Color(0xff181413);
    const sun = Color(0xffffd429);
    const pink = Color(0xffff517f);
    const circle = Rect.fromLTWH(0, 0, 200, 200);
    // The bottom right corner turns up along x + y = 309.
    final shape = Path.combine(
      PathOperation.intersect,
      Path()..addOval(circle),
      Path()
        ..lineTo(200, 0)
        ..lineTo(200, 109)
        ..lineTo(109, 200)
        ..lineTo(0, 200)
        ..close(),
    );
    canvas.drawShadow(shape, const Color(0x663e2817), 10, false);
    canvas.drawPath(shape, Paint()..color = PeelColors.white);
    canvas.save();
    canvas.clipPath(shape);
    canvas.drawOval(circle.deflate(7), Paint()..color = sun);
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 7
      ..color = ink;
    void eye(double x, {bool shut = false}) {
      if (shut) {
        canvas.drawPath(
          Path()
            ..moveTo(x - 13, 85)
            ..quadraticBezierTo(x, 65, x + 13, 85),
          outline,
        );
      } else {
        canvas.drawOval(
          Rect.fromCenter(center: Offset(x, 78), width: 17, height: 38),
          Paint()..color = ink,
        );
      }
    }

    eye(70, shut: mood == 0);
    eye(130, shut: mood != 1);
    for (final x in [44.0, 156.0]) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, 103), width: 23, height: 12),
        Paint()..color = const Color(0xffff8e52),
      );
    }
    if (mood == 0) {
      final mouth = Path()
        ..moveTo(60, 111)
        ..quadraticBezierTo(100, 120, 140, 111)
        ..cubicTo(132, 178, 68, 178, 60, 111)
        ..close();
      canvas.drawPath(mouth, Paint()..color = ink);
      canvas.save();
      canvas.clipPath(mouth);
      canvas.drawOval(
        const Rect.fromLTWH(68, 135, 62, 46),
        Paint()..color = pink,
      );
      canvas.restore();
      canvas.drawPath(mouth, outline..strokeWidth = 5);
    } else if (mood == 1) {
      canvas.drawLine(const Offset(75, 130), const Offset(125, 130), outline);
    } else {
      canvas.drawPath(
        Path()
          ..moveTo(54, 113)
          ..cubicTo(73, 158, 127, 158, 146, 113),
        outline,
      );
    }
    // The underside is a reflected arc of the missing corner.
    final curl = Path()
      ..moveTo(200, 109)
      ..lineTo(109, 200)
      ..arcToPoint(
        const Offset(200, 109),
        radius: const Radius.circular(100),
        clockwise: true,
      )
      ..close();
    canvas.drawShadow(curl, const Color(0x99191107), 5, false);
    final paper = const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xffc2bfd0), Color(0xfffefeff), Color(0xffe4e2eb)],
      stops: [0, 0.65, 1],
    ).createShader(const Rect.fromLTRB(138, 138, 154.5, 154.5));
    canvas.drawPath(curl, Paint()..shader = paper);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Face old) => mood != old.mood;
}

class _Doodles extends CustomPainter {
  const _Doodles(this.ink);
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 4;
    canvas.drawPath(
      Path()
        ..moveTo(65, 53)
        ..quadraticBezierTo(56, 44, 46, 38)
        ..moveTo(82, 39)
        ..lineTo(75, 21)
        ..moveTo(54, 73)
        ..lineTo(37, 70),
      pen,
    );
    void sparkle(double x, double y, double r) {
      canvas.drawPath(
        Path()
          ..moveTo(x, y - r)
          ..quadraticBezierTo(x + 1, y - 1, x + r * 0.74, y)
          ..quadraticBezierTo(x + 1, y + 1, x, y + r)
          ..quadraticBezierTo(x - 1, y + 1, x - r * 0.74, y)
          ..quadraticBezierTo(x - 1, y - 1, x, y - r),
        Paint()..color = ink,
      );
    }

    sparkle(279, 175, 17);
    sparkle(295, 154, 8);
    sparkle(36, 126, 10);
  }

  @override
  bool shouldRepaint(_Doodles old) => ink != old.ink;
}
