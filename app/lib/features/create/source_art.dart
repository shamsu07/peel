import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Small illustrations shared by the first run and the source picker.
enum StickerSourceArt { photo, video, camera }

class SourceArt extends StatelessWidget {
  const SourceArt(this.source, {super.key, this.size = 56});
  final StickerSourceArt source;
  final double size;

  @override
  Widget build(BuildContext context) => Transform.rotate(
    angle: source == StickerSourceArt.video ? 0.10 : -0.10,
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
