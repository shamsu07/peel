import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/physics.dart';

import '../../core/design/tokens.dart';

/// The PEEL wordmark as a die-cut sticker, drawn from the brand's vector
/// source (design/brand/source/wordmark.svg, made by make_svgs.py) so it
/// stays sharp at any size and can peel.
///
/// Units are the SVG's. At rest it is the logo exactly: the L's corner
/// already turned up. [WordmarkArt] draws it; [PeelMotion] moves it.
abstract final class WordmarkSticker {
  /// The wordmark and its shadow, as framed by wordmark-tight.svg and
  /// assets/brand/peel_logo.png.
  static const box = Rect.fromLTWH(-62, -338, 810, 446);

  /// Half the white die-cut edge (the SVG's 54-unit stroke).
  static const _edge = 27.0;

  static final List<_Letter> _letters = [
    _Letter(
      _glyphP,
      const Color(0xFFFF3DA5),
      at: const Offset(-10, 0),
      degrees: -6,
      pivot: const Offset(92.5, -102.5),
    ),
    _Letter(
      _glyphE,
      const Color(0xFFFF7A00),
      at: const Offset(150, -10),
      degrees: 4,
      pivot: const Offset(94, -102.5),
    ),
    _Letter(
      _glyphE,
      const Color(0xFF2FB344),
      at: const Offset(312, 6),
      degrees: -3,
      pivot: const Offset(94, -102.5),
    ),
    _Letter(
      _glyphL,
      const Color(0xFF3D5AFE),
      at: const Offset(470, -4),
      degrees: 5,
      pivot: const Offset(91, -102.5),
      foot: RRect.fromLTRBR(121, -44, 227, 2, const Radius.circular(10.1)),
    ),
  ];

  /// The L's own frame, where the logo's fold is the line x + y = 145.82.
  static final _lFrame = _Affine.place(
    const Offset(470, -4),
    5,
    const Offset(91, -102.5),
  );

  /// The logo's fold, at its middle, and its direction (towards the
  /// corner). The crease then travels left along [_travel] per unit of
  /// lift, turning upright so the sticker rolls back from its right end.
  static final _restPoint = _lFrame.apply(const Offset(166.8241, -21));
  static const _travel = Offset(-250, -20);
  static const _restAngle = 50 * math.pi / 180;
  static const _rollAngle = 4 * math.pi / 180;

  /// The logo's flap shadow offset, (-6.6, -8.8) in the L's frame.
  static final _restFlapShadow =
      _lFrame.apply(const Offset(-6.6, -8.8)) - _lFrame.apply(Offset.zero);

  /// Points along every letter's outline, to find how far a flap reaches.
  static final List<Offset> _outline = [
    for (final letter in _letters)
      for (final part in letter.parts)
        for (final metric in part.computeMetrics())
          for (var i = 0; i < 48; i++)
            metric.getTangentForOffset(metric.length * i / 48)!.position,
  ];

  static final Rect _bounds = _letters
      .expand((l) => l.parts)
      .map((p) => p.getBounds())
      .reduce((a, b) => a.expandToInclude(b))
      .inflate(_edge);

  /// The lift at which the last of the sticker comes free.
  static final double detachLift = () {
    var lo = 0.0, hi = 12.0;
    for (var i = 0; i < 40; i++) {
      final mid = (lo + hi) / 2;
      if (_Fold.at(mid).stuck() > 0) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return hi;
  }();

  /// Where the point [p] of the sticker is with the fold at [lift].
  static Offset folded(Offset p, double lift) {
    final fold = _Fold.at(lift);
    return fold.normal.dx * p.dx + fold.normal.dy * p.dy > fold.offset
        ? fold.flap(fold.squash).apply(p)
        : p;
  }

  /// The whole sticker, folded back on itself at [lift] (past
  /// [detachLift]).
  static Rect foldedBounds(double lift) {
    final fold = _Fold.at(lift);
    return fold.flap(fold.squash).mapRect(_bounds);
  }

  /// Fills the whole die-cut shape, white edge included.
  static void _silhouette(Canvas canvas, Paint paint) {
    final edge = Paint()
      ..color = paint.color
      ..style = PaintingStyle.stroke
      ..strokeWidth = _edge * 2
      ..strokeJoin = StrokeJoin.round;
    for (final letter in _letters) {
      for (final part in letter.parts) {
        canvas
          ..drawPath(part, paint)
          ..drawPath(part, edge);
      }
    }
  }

  /// The flat sticker's face: white die-cut edge, then the letters.
  static void _face(Canvas canvas) {
    _silhouette(canvas, Paint()..color = PeelColors.white);
    for (final letter in _letters) {
      letter.paintFace(canvas);
    }
  }
}

/// How the sticker sits at one moment.
class StickerPose {
  const StickerPose({
    this.lift = 0,
    this.height = 0,
    this.curl = 0,
    this.hover = 0,
    this.flight = Offset.zero,
    this.turn = 0,
    this.pivot = Offset.zero,
  });

  static const rest = StickerPose();

  /// How far the crease has travelled: 0 is the logo as drawn.
  final double lift;

  /// How high the lifted part is: its shadow drops and softens.
  final double height;

  /// 0–1, how fast it's peeling: a faster peel has a rounder curl.
  final double curl;

  /// 0–1, the whole sticker held up off the surface (landing on Android).
  final double hover;

  /// Once free, the folded sticker's drift and turn (about [pivot]), in
  /// wordmark units.
  final Offset flight;
  final double turn;
  final Offset pivot;
}

/// How the sticker peels, as physics: an unseen finger pulls the corner
/// left, speeding up gently, until the last of it lets go. Then it keeps
/// its momentum (left, a little up), slowing with drag, settling with a
/// hint of gravity and turning towards the pull, until it's off screen.
///
/// [leftEdge] is the screen's left edge in wordmark units.
class PeelMotion {
  PeelMotion({required double leftEdge}) {
    final detach = WordmarkSticker.detachLift;
    _speed = detach / (_free - _ease * (1 - math.exp(-_free / _ease)));
    final speed = _speedAt(_free);
    // The folded sticker's velocity as it lets go, so flight carries on
    // exactly where the pull left it.
    const probe = Offset(400, -100);
    const dt = 1e-4;
    final v =
        (WordmarkSticker.folded(probe, detach) -
            WordmarkSticker.folded(probe, detach - speed * dt)) /
        dt;
    _x = FrictionSimulation(_drag, 0, v.dx);
    _y = FrictionSimulation(_drag, 0, v.dy);
    _height = FrictionSimulation(_drag, detach, speed);
    final shape = WordmarkSticker.foldedBounds(detach);
    _pivot = shape.center;
    _curlAtFree = speed / _speed;

    // Off screen once its right side and shadow clear the left edge.
    var t = 0.0;
    while (t < 1.2) {
      final pose = at(_free + t);
      final corners = [
        shape.topRight,
        shape.bottomRight,
      ].map((c) => _turn(c, pose.turn) + pose.flight);
      if (corners.every((c) => c.dx + 120 < leftEdge)) break;
      t += 1 / 240;
    }
    duration = Duration(microseconds: ((_free + t) * 1e6).round());
  }

  /// Seconds until it comes free, and how quickly the pull speeds up.
  static const _free = 0.9;
  static const _ease = 0.45;

  /// Share of speed left after a second of flight, and the gravity.
  static const _drag = 0.3;
  static const _gravity = 160.0;

  late final double _speed;
  late final FrictionSimulation _x, _y, _height;
  late final Offset _pivot;
  late final double _curlAtFree;
  final _spin = SpringSimulation(
    SpringDescription.withDampingRatio(mass: 1, stiffness: 36, ratio: 1),
    0,
    0.14,
    0,
  );

  /// From the first lift until it's off screen.
  late final Duration duration;

  /// The time it lets go, in seconds.
  double get freeAt => _free;

  double _speedAt(double t) => _speed * (1 - math.exp(-t / _ease));

  Offset _turn(Offset p, double turn) {
    final d = p - _pivot;
    final c = math.cos(turn), s = math.sin(turn);
    return _pivot + Offset(c * d.dx - s * d.dy, s * d.dx + c * d.dy);
  }

  StickerPose at(double seconds) {
    if (seconds <= _free) {
      final t = math.max(0.0, seconds);
      final lift = _speed * (t - _ease * (1 - math.exp(-t / _ease)));
      return StickerPose(lift: lift, height: lift, curl: _speedAt(t) / _speed);
    }
    final t = seconds - _free;
    return StickerPose(
      lift: WordmarkSticker.detachLift,
      height: _height.x(t),
      curl: _curlAtFree,
      flight: Offset(_x.x(t), _y.x(t) + _gravity * t * t / 2),
      turn: _spin.x(t),
      pivot: _pivot,
    );
  }
}

/// The colours that make the peel sit naturally on each launch background.
class _Look {
  const _Look({
    required this.drop,
    required this.dropOpacity,
    required this.lifted,
    required this.liftedOpacity,
    required this.contactOpacity,
    required this.farOpacity,
    required this.back,
  });

  /// Light paper: the brand's warm shadows and white paper back.
  static const light = _Look(
    drop: Color(0xFF3A2A1A),
    dropOpacity: 0.16,
    lifted: Color(0xFF2A1E14),
    liftedOpacity: 0.4,
    contactOpacity: 0.22,
    farOpacity: 0.3,
    back: [
      Color(0xFFD9DAE2),
      Color(0xFFFFFFFF),
      Color(0xFFF1F1F5),
      Color(0xFFC9CBD6),
    ],
  );

  /// Graphite: deeper shadows, and a paper back in less light.
  static const dark = _Look(
    drop: Color(0xFF000000),
    dropOpacity: 0.5,
    lifted: Color(0xFF000000),
    liftedOpacity: 0.62,
    contactOpacity: 0.4,
    farOpacity: 0.42,
    back: [
      Color(0xFFB9BBC7),
      Color(0xFFF0F0F4),
      Color(0xFFDCDDE4),
      Color(0xFFA2A4B3),
    ],
  );

  final Color drop;
  final double dropOpacity;
  final Color lifted;
  final double liftedOpacity;
  final double contactOpacity;

  /// The lifted part's soft shadow, further from the fold and in flight.
  final double farOpacity;

  /// The paper back from the crease to the tip.
  final List<Color> back;
}

/// The sticker drawn once into images at one scale, so a frame of the peel
/// only draws images, clips and gradients.
class WordmarkArt {
  /// [scale] is device pixels per wordmark unit, and [origin] is where the
  /// wordmark's (0, 0) lands in device pixels at rest. The images sit on
  /// whole pixels there, so the resting sticker draws 1:1.
  factory WordmarkArt({required double scale, required Offset origin}) {
    final mask = _Raster.render(
      WordmarkSticker._bounds,
      scale,
      origin,
      (c) => WordmarkSticker._silhouette(c, Paint()..color = PeelColors.white),
    );
    return WordmarkArt._(
      _Raster.render(
        WordmarkSticker._bounds,
        scale,
        origin,
        WordmarkSticker._face,
      ),
      mask,
      mask.blurred(13.2),
      mask.blurred(19.8),
      mask.blurred(42),
    );
  }

  WordmarkArt._(this._face, this._mask, this._shadow, this._drop, this._soft);

  final _Raster _face, _mask, _shadow, _drop, _soft;

  void dispose() {
    for (final r in [_face, _mask, _shadow, _drop, _soft]) {
      r.image.dispose();
    }
  }

  /// Paints the sticker in wordmark units.
  void paint(Canvas canvas, StickerPose pose, {required bool dark}) {
    final look = dark ? _Look.dark : _Look.light;
    final fold = _Fold.at(pose.lift);
    final n = fold.normal;
    final crease = n * fold.offset;
    final stuck = fold.stuck();

    if (stuck > 0) {
      // The drop shadow of the part still stuck down, softly cut at the
      // crease and gone with the last of it.
      final dropShift = Offset(0, 15.4 + 36 * pose.hover);
      final held = _smooth((stuck / 60).clamp(0, 1));
      final opacity = look.dropOpacity * (1 - 0.3 * pose.hover) * held;
      _masked(
        canvas,
        _soft.rect.shift(dropShift),
        mask: ui.Gradient.linear(crease - n * 18, crease + n * 18, const [
          Color(0xFF000000),
          Color(0x00000000),
        ]),
        draw: () {
          final tint = look.drop.withValues(alpha: opacity);
          _drop.draw(
            canvas,
            offset: dropShift,
            color: tint,
            mix: 1 - pose.hover,
          );
          _soft.draw(canvas, offset: dropShift, color: tint, mix: pose.hover);
        },
      );

      // Where it still meets the surface, the peel line is in the lifted
      // part's shade: a contact shadow on the sticker, fading away from it.
      final contact =
          look.contactOpacity * held * _smooth((pose.lift / 0.6).clamp(0, 1));
      if (contact > 0) canvas.saveLayer(_face.rect, Paint());
      canvas.save();
      canvas.clipPath(fold.side(away: false));
      _face.draw(canvas);
      canvas.restore();
      if (contact > 0) {
        final shade = look.lifted.withValues(alpha: contact);
        canvas
          ..drawRect(
            _face.rect,
            Paint()
              ..blendMode = BlendMode.srcATop
              ..shader = ui.Gradient.linear(crease, crease - n * 26, [
                shade,
                shade.withValues(alpha: 0),
              ]),
          )
          ..restore();
      }
    }

    final reach = fold.reach();
    if (reach <= 0) return;

    canvas.save();
    if (pose.turn != 0 || pose.flight != Offset.zero) {
      canvas
        ..translate(pose.flight.dx, pose.flight.dy)
        ..translate(pose.pivot.dx, pose.pivot.dy)
        ..rotate(pose.turn)
        ..translate(-pose.pivot.dx, -pose.pivot.dy);
    }

    // The lifted part's shadow, lit from the top left. By the fold, where
    // the flap is just off the surface, it's tight and dark; further out,
    // where it's higher, it falls further down and right, softer and
    // lighter. Once free it drifts off the sticker as it rises, and fades.
    final rise = 1 - math.exp(-pose.height / 1.5);
    final air = pose.flight == Offset.zero
        ? 0.0
        : _smooth(
            ((pose.height / WordmarkSticker.detachLift - 1) / 0.45).clamp(0, 1),
          );
    final shadowFlap = fold.flap(math.min(1.0, fold.squash + 0.12 * rise));
    // Only the part that lifts casts it, so it fades in across the crease.
    Color at(double a) => Color.fromRGBO(0, 0, 0, a);
    final near = 1 - air;
    if (near > 0) {
      final shift = _restShadow + const Offset(8, 12) * rise;
      final tint = look.lifted.withValues(alpha: look.liftedOpacity * near);
      final from = math.max(28.0, 0.2 * reach), to = math.max(48.0, reach);
      canvas.save();
      canvas.translate(shift.dx, shift.dy);
      canvas.transform(shadowFlap.storage);
      _masked(
        canvas,
        _soft.rect,
        // At rest, exactly the logo's own curl shadow.
        mask: rise == 0
            ? ui.Gradient.linear(crease - n * 14, crease + n * 14, [
                at(0),
                at(1),
              ])
            : ui.Gradient.linear(
                crease - n * 14,
                crease + n * to,
                [at(0), at(1), at(1), at(1 - rise)],
                [0, 28 / (to + 14), (from + 14) / (to + 14), 1],
              ),
        draw: () => _shadow.draw(canvas, color: tint),
      );
      canvas.restore();
    }
    final far = look.farOpacity * rise * (1 - 0.45 * air);
    if (far > 0.004) {
      final shift =
          _restShadow * (1 - rise) +
          const Offset(30, 52) * rise +
          const Offset(50, 90) * air;
      final soften = 1 - math.exp(-pose.height / 1.2);
      final tint = look.lifted.withValues(alpha: far);
      canvas.save();
      canvas.translate(shift.dx, shift.dy);
      canvas.transform(shadowFlap.storage);
      _masked(
        canvas,
        _soft.rect,
        mask: ui.Gradient.linear(
          crease - n * 14,
          crease + n * math.max(40.0, 0.5 * reach * (1 - air)),
          [at(0), at(1)],
        ),
        draw: () {
          _shadow.draw(canvas, color: tint, mix: (1 - soften) * (1 - air));
          _soft.draw(canvas, color: tint, mix: 1 - (1 - soften) * (1 - air));
        },
      );
      canvas.restore();
    }

    // The paper back, shaded like a curl: dark in the bend, a highlight one
    // curl radius out, then flatter paper to the tip.
    final radius = 16 + 14 * pose.curl;
    final highlight = math.min(radius / reach, 0.4);
    canvas.save();
    canvas.transform(fold.flap(fold.squash).storage);
    canvas.clipPath(fold.side(away: true));
    canvas.saveLayer(_mask.rect, Paint());
    _mask.draw(canvas);
    canvas.drawRect(
      _mask.rect,
      Paint()
        ..blendMode = BlendMode.srcIn
        ..shader = ui.Gradient.linear(crease, crease + n * reach, look.back, [
          0,
          highlight,
          math.max(highlight + 0.05, math.min(0.6, 3.4 * highlight)),
          1,
        ]),
    );
    canvas.restore();
    canvas.restore();

    canvas.restore();
  }

  static Offset get _restShadow => WordmarkSticker._restFlapShadow;

  /// Draws [draw] into a layer over [bounds], then keeps it only where
  /// [mask] is opaque.
  static void _masked(
    Canvas canvas,
    Rect bounds, {
    required Shader mask,
    required VoidCallback draw,
  }) {
    canvas.saveLayer(bounds, Paint());
    draw();
    canvas.drawRect(
      bounds,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = mask,
    );
    canvas.restore();
  }

  static double _smooth(double t) => t * t * (3 - 2 * t);
}

/// An image of part of the sticker and the wordmark-unit rect it covers.
class _Raster {
  _Raster(this.image, this.rect, this.scale);

  /// Draws [paint] (in wordmark units) into an image covering [bounds] on
  /// whole device pixels.
  factory _Raster.render(
    Rect bounds,
    double scale,
    Offset origin,
    void Function(Canvas) paint,
  ) {
    final left = (origin.dx + bounds.left * scale).floorToDouble();
    final top = (origin.dy + bounds.top * scale).floorToDouble();
    final width = (origin.dx + bounds.right * scale).ceil() - left.toInt();
    final height = (origin.dy + bounds.bottom * scale).ceil() - top.toInt();
    final rect = Rect.fromLTWH(
      (left - origin.dx) / scale,
      (top - origin.dy) / scale,
      width / scale,
      height / scale,
    );
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..scale(scale)
      ..translate(-rect.left, -rect.top);
    paint(canvas);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(width, height);
    picture.dispose();
    return _Raster(image, rect, scale);
  }

  final ui.Image image;
  final Rect rect;
  final double scale;

  /// This image blurred by [sigma] wordmark units, on a larger canvas.
  _Raster blurred(double sigma) {
    final pad = (sigma * scale * 3).ceil();
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawImage(
      image,
      Offset(pad.toDouble(), pad.toDouble()),
      Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: sigma * scale,
          sigmaY: sigma * scale,
          tileMode: TileMode.decal,
        ),
    );
    final picture = recorder.endRecording();
    final out = picture.toImageSync(
      image.width + pad * 2,
      image.height + pad * 2,
    );
    picture.dispose();
    return _Raster(out, rect.inflate(pad / scale), scale);
  }

  /// Draws it in place, tinted to [color] if given, at [mix] strength.
  void draw(
    Canvas canvas, {
    Offset offset = Offset.zero,
    Color? color,
    double mix = 1,
  }) {
    if (mix <= 0) return;
    final paint = Paint()..filterQuality = FilterQuality.medium;
    if (color != null) {
      paint.colorFilter = ColorFilter.mode(
        color.withValues(alpha: color.a * mix),
        BlendMode.srcIn,
      );
    }
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      rect.shift(offset),
      paint,
    );
  }
}

/// One letter of the wordmark, placed as in the SVG.
class _Letter {
  _Letter(
    String glyph,
    this.color, {
    required Offset at,
    required double degrees,
    required Offset pivot,
    RRect? foot,
  }) : parts = [
         for (final part in [
           _parseSvgPath(glyph),
           if (foot != null) Path()..addRRect(foot),
         ])
           part.transform(_Affine.place(at, degrees, pivot).storage),
       ];

  final Color color;

  /// The glyph, and the L's squared-off foot, in wordmark units. Kept as
  /// separate paths so their windings never cancel out.
  final List<Path> parts;

  void paintFace(Canvas canvas) {
    final fill = Paint()..color = color;
    final edge = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeJoin = StrokeJoin.round;
    for (final part in parts) {
      canvas
        ..drawPath(part, fill)
        ..drawPath(part, edge);
    }
  }
}

/// Where the sticker folds back on itself.
class _Fold {
  _Fold(this.normal, this.offset, this.squash);

  /// [lift] runs from the logo's own fold (0) leftwards across the sticker.
  /// Every part of it changes smoothly with [lift].
  factory _Fold.at(double lift) {
    final point = WordmarkSticker._restPoint + WordmarkSticker._travel * lift;
    final angle =
        WordmarkSticker._rollAngle +
        (WordmarkSticker._restAngle - WordmarkSticker._rollAngle) *
            math.exp(-1.6 * lift);
    final normal = Offset(math.cos(angle), math.sin(angle));
    return _Fold(
      normal,
      normal.dx * point.dx + normal.dy * point.dy,
      1 - 0.42 * (1 - math.exp(-0.9 * lift)),
    );
  }

  /// Unit vector across the crease, towards the part that lifts.
  final Offset normal;

  /// The crease is every point p with normal · p == offset.
  final double offset;

  /// How flat the flap lies: 1 is pressed flat, less leans it up off the
  /// surface (and so looks shorter from above).
  final double squash;

  double _across(Offset p) => normal.dx * p.dx + normal.dy * p.dy - offset;

  /// How far the flap reaches past the crease, white edge included.
  double reach() =>
      WordmarkSticker._outline.map(_across).reduce(math.max) +
      WordmarkSticker._edge;

  /// How much is still stuck down behind the crease (none at or below 0).
  double stuck() =>
      -WordmarkSticker._outline.map(_across).reduce(math.min) +
      WordmarkSticker._edge;

  /// The half of the plane that stays stuck down, or the half that lifts.
  Path side({required bool away}) {
    const far = 6000.0;
    final base = normal * offset;
    final along = Offset(-normal.dy, normal.dx) * far;
    final out = normal * (away ? far : -far);
    return Path()
      ..moveTo((base + along).dx, (base + along).dy)
      ..lineTo((base - along).dx, (base - along).dy)
      ..lineTo((base - along + out).dx, (base - along + out).dy)
      ..lineTo((base + along + out).dx, (base + along + out).dy)
      ..close();
  }

  /// Folds the lifting half over the crease: a mirror when [flat] is 1,
  /// shorter (leaning up towards you) below that.
  _Affine flap(double flat) {
    final m = 1 + flat;
    final nx = normal.dx, ny = normal.dy;
    return _Affine(
      1 - m * nx * nx,
      -m * nx * ny,
      -m * nx * ny,
      1 - m * ny * ny,
      m * offset * nx,
      m * offset * ny,
    );
  }
}

/// A 2D affine map: x' = a·x + c·y + tx, y' = b·x + d·y + ty.
class _Affine {
  const _Affine(this.a, this.b, this.c, this.d, this.tx, this.ty);

  /// SVG's translate(at) rotate(degrees, pivot).
  factory _Affine.place(Offset at, double degrees, Offset pivot) {
    final r = degrees * math.pi / 180;
    final cos = math.cos(r), sin = math.sin(r);
    return _Affine(
      cos,
      sin,
      -sin,
      cos,
      at.dx + pivot.dx - cos * pivot.dx + sin * pivot.dy,
      at.dy + pivot.dy - sin * pivot.dx - cos * pivot.dy,
    );
  }

  final double a, b, c, d, tx, ty;

  Offset apply(Offset p) =>
      Offset(a * p.dx + c * p.dy + tx, b * p.dx + d * p.dy + ty);

  Rect mapRect(Rect r) {
    final corners = [
      apply(r.topLeft),
      apply(r.topRight),
      apply(r.bottomLeft),
      apply(r.bottomRight),
    ];
    return Rect.fromLTRB(
      corners.map((p) => p.dx).reduce(math.min),
      corners.map((p) => p.dy).reduce(math.min),
      corners.map((p) => p.dx).reduce(math.max),
      corners.map((p) => p.dy).reduce(math.max),
    );
  }

  Float64List get storage =>
      Float64List.fromList([a, b, 0, 0, c, d, 0, 0, 0, 0, 1, 0, tx, ty, 0, 1]);
}

/// Reads the absolute M, L, H, V, Q and Z commands the brand glyphs use.
Path _parseSvgPath(String data) {
  final tokens = RegExp(r'[A-Za-z]|-?(?:\d+\.?\d*|\.\d+)')
      .allMatches(data)
      .map((m) => m[0]!)
      .toList();
  final path = Path();
  var i = 0;
  var command = '';
  var x = 0.0, y = 0.0;
  double next() => double.parse(tokens[i++]);
  bool isCommand(String t) => t.contains(RegExp('[A-Za-z]'));
  while (i < tokens.length) {
    if (isCommand(tokens[i])) command = tokens[i++];
    switch (command) {
      case 'M':
        x = next();
        y = next();
        path.moveTo(x, y);
        command = 'L'; // Further pairs are lines.
      case 'L':
        x = next();
        y = next();
        path.lineTo(x, y);
      case 'H':
        x = next();
        path.lineTo(x, y);
      case 'V':
        y = next();
        path.lineTo(x, y);
      case 'Q':
        final cx = next(), cy = next();
        x = next();
        y = next();
        path.quadraticBezierTo(cx, cy, x, y);
      case 'Z':
        path.close();
        if (i < tokens.length && !isCommand(tokens[i])) {
          throw FormatException('Numbers after Z', data);
        }
      default:
        throw FormatException('Unsupported path command "$command"', data);
    }
  }
  return path;
}

// Fredoka Bold glyphs at 300 units per em, from wordmark.svg.
const _glyphP =
    'M37.8 2.4Q24.3 2.4 18.6 -1.7Q12.9 -5.7 11.7 -12.1Q10.5 -18.6 10.5 -25.2'
    'V-180Q10.5 -186.6 11.7 -192.9Q12.9 -199.2 18.6 -203.2Q24.3 -207.3 38.1 '
    '-207.3H97.8Q109.2 -207.3 122.4 -202.6Q135.6 -198 147.4 -188.4Q159.3 '
    '-178.8 166.8 -164.4Q174.3 -150 174.3 -130.2Q174.3 -110.7 166.8 -96.3'
    'Q159.3 -81.9 147.4 -72.4Q135.6 -63 122.4 -58.3Q109.2 -53.7 97.5 -53.7'
    'H65.4V-24.9Q65.4 -18.3 64.2 -12Q63 -5.7 57.3 -1.7Q51.6 2.4 37.8 2.4Z'
    'M65.4 -108.6H97.8Q101.7 -108.6 106.8 -110.5Q111.9 -112.5 115.8 -117.3'
    'Q119.7 -122.1 119.7 -130.5Q119.7 -136.8 116.7 -141.8Q113.7 -146.7 '
    '108.8 -149.6Q103.8 -152.4 97.5 -152.4H65.4Z';

const _glyphE =
    'M38.7 2.7Q25.2 2.7 19.5 -1.3Q13.8 -5.4 12.6 -11.8Q11.4 -18.3 11.4 -24.9'
    'V-180Q11.4 -195.6 17.6 -201.4Q23.7 -207.3 39.6 -207.3H149.4Q156.3 '
    '-207.3 162.4 -206.1Q168.6 -204.9 172.6 -199.2Q176.7 -193.5 176.7 -179.7'
    'Q176.7 -166.2 172.6 -160.5Q168.6 -154.8 162.3 -153.6Q156 -152.4 149.1 '
    '-152.4H66.3V-125.7H121.8Q128.7 -125.7 134.1 -124.6Q139.5 -123.6 142.8 '
    '-118.8Q146.1 -114 146.1 -102Q146.1 -90.6 142.8 -85.7Q139.5 -80.7 133.8 '
    '-79.8Q128.1 -78.9 121.2 -78.9H66.3V-52.2H149.4Q156.3 -52.2 162.4 -51'
    'Q168.6 -49.8 172.6 -44.1Q176.7 -38.4 176.7 -24.6Q176.7 -11.1 172.6 -5.4'
    'Q168.6 0.3 162.3 1.5Q156 2.7 149.1 2.7Z';

const _glyphL =
    'M42.3 2.7Q28.8 2.7 23.1 -1.3Q17.4 -5.4 16.2 -11.8Q15 -18.3 15 -24.9'
    'V-180Q15 -186.6 16.2 -192.9Q17.4 -199.2 23.1 -203.2Q28.8 -207.3 42.6 '
    '-207.3Q56.4 -207.3 62 -203.2Q67.5 -199.2 68.7 -192.9Q69.9 -186.6 69.9 '
    '-179.7V-44.1H143.1Q148.8 -44.1 154 -43.2Q159.3 -42.3 162.8 -37.3Q166.2 '
    '-32.4 166.2 -20.7Q166.2 -9.3 162.6 -4.3Q159 0.6 153.8 1.6Q148.5 2.7 '
    '142.8 2.7Z';
