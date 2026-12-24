import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Small illustrations shared by the first run and the source picker.
enum StickerSourceArt { photo, video, camera, microphone, audioFile }

class SourceArt extends StatelessWidget {
  const SourceArt(this.source, {super.key, this.size = 56});
  final StickerSourceArt source;
  final double size;

  @override
  Widget build(BuildContext context) => Transform.rotate(
    angle: switch (source) {
      StickerSourceArt.video || StickerSourceArt.audioFile => 0.10,
      _ => -0.10,
    },
    child: CustomPaint(
      size: Size.square(size),
      painter: _SourcePainter(source),
    ),
  );
}

class _SourcePainter extends CustomPainter {
  const _SourcePainter(this.source);
  final StickerSourceArt source;
  static const _black = Color(0xff17161c);
  static const _yellow = Color(0xffffd429);
  static const _blue = Color(0xff4263ff);
  static const _pink = Color(0xffff579e);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 56);
    final pen = Paint()
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..color = _black;
    void block(Rect rect, double radius, Color color) {
      final shape = RRect.fromRectAndRadius(rect, Radius.circular(radius));
      canvas.drawRRect(shape, Paint()..color = color);
      canvas.drawRRect(shape, pen);
    }

    void dot(double x, double y, double r, Color color) =>
        canvas.drawCircle(Offset(x, y), r, Paint()..color = color);
    switch (source) {
      case StickerSourceArt.photo:
        canvas.save();
        canvas.translate(30, 26);
        canvas.rotate(0.32);
        block(const Rect.fromLTWH(-19, -19, 38, 38), 5, _yellow);
        canvas.restore();
        block(const Rect.fromLTWH(5, 10, 40, 40), 5, Colors.white);
        canvas.save();
        canvas.clipRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(9, 14, 32, 29),
            const Radius.circular(2),
          ),
        );
        canvas.drawColor(const Color(0xff9cddff), BlendMode.srcOver);
        dot(32, 21, 4, _yellow);
        canvas.drawPath(
          Path()
            ..moveTo(8, 38)
            ..lineTo(19, 23)
            ..lineTo(37, 44)
            ..lineTo(8, 44),
          Paint()..color = const Color(0xff26b55c),
        );
        canvas.drawPath(
          Path()
            ..moveTo(17, 44)
            ..lineTo(36, 28)
            ..lineTo(44, 37)
            ..lineTo(44, 46),
          Paint()..color = _blue,
        );
        canvas.restore();
      case StickerSourceArt.video:
        block(const Rect.fromLTWH(6, 16, 44, 33), 6, _pink);
        canvas.save();
        canvas.translate(5, 12);
        canvas.rotate(-math.pi / 18);
        block(const Rect.fromLTWH(0, 0, 44, 10), 3, _black);
        for (final x in [3.0, 16.0, 29.0]) {
          canvas.drawPath(
            Path()
              ..moveTo(x, 9)
              ..lineTo(x + 5, 1)
              ..relativeLineTo(7, 0)
              ..relativeLineTo(-5, 8),
            Paint()..color = Colors.white,
          );
        }
        canvas.restore();
        final play = Path()
          ..moveTo(24, 26)
          ..lineTo(35, 32.5)
          ..lineTo(24, 39)
          ..close();
        canvas.drawPath(play, Paint()..color = _black);
        canvas.drawPath(play, pen);
      case StickerSourceArt.microphone:
        // A small studio mic with a slotted grille and a red tally light.
        pen.strokeCap = StrokeCap.round;
        block(const Rect.fromLTWH(25, 35, 6, 14), 2, _blue);
        block(const Rect.fromLTWH(15, 46, 26, 5), 2.5, _blue);
        final bracket = Path()
          ..moveTo(11, 21)
          ..lineTo(11, 25)
          ..cubicTo(11, 46, 45, 46, 45, 25)
          ..lineTo(45, 21);
        canvas.drawPath(bracket, pen..strokeWidth = 5.5);
        canvas.drawPath(
          bracket,
          pen
            ..strokeWidth = 1.5
            ..color = Colors.white,
        );
        pen
          ..strokeWidth = 2.5
          ..color = _black;
        block(const Rect.fromLTWH(16, 4, 24, 31), 12, _yellow);
        for (final y in [13.0, 18.0]) {
          canvas.drawLine(Offset(17, y), Offset(23, y), pen);
          canvas.drawLine(Offset(33, y), Offset(39, y), pen);
        }
        dot(28, 27, 3.8, _black);
        dot(28, 27, 2.0, _pink);
      case StickerSourceArt.audioFile:
        // A folded sheet and a beam connecting two notes.
        final page = Path()
          ..moveTo(15, 5)
          ..lineTo(35, 5)
          ..lineTo(47, 17)
          ..lineTo(47, 46)
          ..quadraticBezierTo(47, 51, 42, 51)
          ..lineTo(15, 51)
          ..quadraticBezierTo(10, 51, 10, 46)
          ..lineTo(10, 10)
          ..quadraticBezierTo(10, 5, 15, 5)
          ..close();
        canvas.drawPath(page, Paint()..color = _blue);
        canvas.drawPath(page, pen);
        final fold = Path()
          ..moveTo(35, 5)
          ..lineTo(35, 14)
          ..quadraticBezierTo(35, 17, 38, 17)
          ..lineTo(47, 17)
          ..close();
        canvas.drawPath(fold, Paint()..color = Colors.white);
        canvas.drawPath(fold, pen);
        final notes = Paint()..color = Colors.white;
        canvas.drawPath(
          Path()
            ..moveTo(23, 40)
            ..lineTo(23, 23)
            ..lineTo(39, 20)
            ..lineTo(39, 37)
            ..lineTo(36, 37)
            ..lineTo(36, 26)
            ..lineTo(26, 28)
            ..lineTo(26, 40)
            ..close(),
          notes,
        );
        for (final center in [const Offset(21, 40), const Offset(34, 37)]) {
          canvas.drawOval(
            Rect.fromCenter(center: center, width: 10, height: 8),
            notes,
          );
        }
      case StickerSourceArt.camera:
        block(const Rect.fromLTWH(17, 8, 22, 12), 3, _black);
        block(const Rect.fromLTWH(5, 14, 46, 33), 7, _yellow);
        dot(28, 30, 12, _black);
        dot(28, 30, 9, Colors.white);
        dot(28, 30, 7, _blue);
        dot(30, 27, 2.4, Colors.white);
        dot(44, 21, 2.5, _black);
    }
  }

  @override
  bool shouldRepaint(_SourcePainter old) => source != old.source;
}
