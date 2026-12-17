import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/design/tokens.dart';
import 'wordmark_sticker.dart';

/// Peel's launch: the wordmark sits on the launch screen like a sticker.
/// Once the app underneath has loaded, it peels off that background from
/// the L's curled corner and is pulled away to the left. As the last of
/// it lets go, the background opens from the middle, like a ripple, onto
/// the app, and the sticker flies off over it.
///
/// Wrap the app with it once, above MaterialApp: the app builds and loads
/// under it from the first frame, and it plays only on a cold start.
///
/// The system launch screens hand over to it without a jump:
/// - iOS shows the same wordmark (LaunchScreen.storyboard, drawn by
///   tool/render_launch_art_test.dart), so the first frame starts with it.
/// - Android's is plain paper (Android 12+ would force an icon into a
///   circle), so the wordmark sticks on first.
class PeelLaunch extends StatefulWidget {
  const PeelLaunch({
    super.key,
    required this.child,
    this.nativeWordmark,
    this.waitFor,
  });

  final Widget child;

  /// Whether the system launch screen already shows the wordmark. Defaults
  /// to true on iOS.
  final bool? nativeWordmark;

  /// What the app loads before it can show itself. The wordmark holds
  /// until it's done and drawn, for at most half a second or so, so that
  /// work doesn't land during the peel.
  final Future<void> Function(BuildContext context)? waitFor;

  /// Width of [WordmarkSticker.box] on screen, in logical pixels.
  static const wordmarkWidth = 220.0;

  @visibleForTesting
  static const overlayKey = Key('peel-launch');

  @override
  State<PeelLaunch> createState() => _PeelLaunchState();
}

class _PeelLaunchState extends State<PeelLaunch> with TickerProviderStateMixin {
  late final bool _stickOn =
      !(widget.nativeWordmark ?? defaultTargetPlatform == TargetPlatform.iOS);

  /// The shortest and longest hold before the peel, in milliseconds: long
  /// enough to read the wordmark, longer only while the app is loading.
  /// Android's includes the landing.
  late final int _minHold = _reduced
      ? (_stickOn ? 400 : 200)
      : (_stickOn ? _Land.ms + 750 : 750);
  late final int _maxHold = _reduced
      ? (_stickOn ? 650 : 500)
      : (_stickOn ? _Land.ms + 1250 : 1250);

  /// Reduced motion is handled here (a fade), so none of these may be sped
  /// up by Flutter's own reduced-motion scaling.
  AnimationController _controller(int ms) => AnimationController(
    vsync: this,
    duration: Duration(milliseconds: ms),
    animationBehavior: AnimationBehavior.preserve,
  );

  late final _land = _controller(_Land.ms);
  late final _hold = _controller(_maxHold);
  late final _tease = _controller(_Tease.ms);
  late final _peel = _controller(1000);
  late final _reveal = _controller(_reduced ? 300 : _Reveal.ms);
  late final _skip = _controller(150);

  final _art = _ArtCache();
  late final Animation<double> _opacity;
  PeelMotion? _motion;
  bool? _reduced0;
  bool get _reduced => _reduced0!;
  bool _appReady = false;
  bool _peeling = false;
  bool _letThrough = false;
  bool _buzzed = false;
  bool _done = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduced0 != null) return;
    _reduced0 =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);

    _hold
      ..addListener(_maybePeel)
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed) _startPeel();
      });
    _peel
      ..addListener(_onPeel)
      ..addStatusListener((s) {
        if (s != AnimationStatus.completed) return;
        if (_reveal.isCompleted) _finish();
        if (_reveal.isDismissed) _reveal.forward();
      });
    _reveal
      ..addListener(() {
        if (!_letThrough && _reveal.value > 0.35) {
          setState(() => _letThrough = true);
        }
      })
      ..addStatusListener((s) {
        // The sticker may still be on its way off.
        if (s == AnimationStatus.completed && !_peel.isAnimating) _finish();
      });
    _skip.addStatusListener((s) {
      if (s == AnimationStatus.completed) _finish();
    });

    _opacity = _reduced
        ? ReverseAnimation(
            CurvedAnimation(parent: _reveal, curve: Curves.easeOut),
          )
        : ReverseAnimation(_skip);
    _tease.addStatusListener((s) {
      if (s != AnimationStatus.completed) return;
      final seconds = _peel.duration!.inMicroseconds / 1e6;
      _peel.forward(from: _Tease.peelSeconds / seconds);
    });

    // Start on the next frame, so a slow first frame (the app building
    // underneath) can't eat into the animation.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_stickOn && !_reduced) _land.forward();
      _hold.forward();
      _waitForApp();
    });
  }

  Future<void> _waitForApp() async {
    try {
      await widget.waitFor?.call(context);
    } catch (_) {
      // The app shows its own error; the launch just carries on.
    }
    // Let the app draw what it loaded before the peel starts.
    for (var i = 0; i < 3 && mounted; i++) {
      await SchedulerBinding.instance.endOfFrame;
    }
    if (!mounted) return;
    _appReady = true;
    _maybePeel();
  }

  void _maybePeel() {
    if (_appReady && _hold.value * _maxHold >= _minHold) _startPeel();
  }

  void _startPeel() {
    if (_peeling || _done) return;
    _peeling = true;
    _hold.stop();
    if (_reduced) {
      _reveal.forward();
      return;
    }
    const box = WordmarkSticker.box;
    final unit = PeelLaunch.wordmarkWidth / box.width;
    final motion = PeelMotion(
      leftEdge: box.center.dx - MediaQuery.sizeOf(context).width / 2 / unit,
    );
    _peel.duration = motion.duration;
    setState(() => _motion = motion);
    _tease.forward();
  }

  void _onPeel() {
    final seconds = _peel.value * _peel.duration!.inMicroseconds / 1e6;
    if (!_buzzed && seconds >= _motion!.freeAt) {
      // It lets go.
      _buzzed = true;
      HapticFeedback.lightImpact();
    }
    // The background starts to open while the last of it is still stuck.
    if (_reveal.isDismissed &&
        _motion!.at(seconds).lift >=
            _Reveal.startLift * WordmarkSticker.detachLift) {
      _reveal.forward();
    }
  }

  void _skipToEnd() {
    if (_reduced) return _finish();
    for (final c in [_land, _hold, _tease, _peel]) {
      c.stop();
    }
    _peeling = true;
    _skip.forward();
    _reveal.animateTo(1, duration: _skip.duration);
    setState(() => _letThrough = true);
  }

  void _finish() {
    if (!mounted || _done) return;
    setState(() => _done = true);
    _art.clear();
  }

  @override
  void dispose() {
    for (final c in [_land, _hold, _tease, _peel, _reveal, _skip]) {
      c.dispose();
    }
    _art.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      textDirection: TextDirection.ltr,
      fit: StackFit.passthrough,
      children: [
        widget.child,
        if (!_done)
          Positioned.fill(
            key: PeelLaunch.overlayKey,
            child: IgnorePointer(
              ignoring: _letThrough,
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (_) => _skipToEnd(),
                child: ExcludeSemantics(
                  child: FadeTransition(
                    opacity: _opacity,
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _LaunchPainter(
                          land: _land,
                          tease: _tease,
                          peel: _peel,
                          reveal: _reveal,
                          motion: _motion,
                          art: _art,
                          stickOn: _stickOn,
                          reduced: _reduced,
                          pixelRatio: MediaQuery.devicePixelRatioOf(context),
                          // The system launch screen follows the phone's
                          // setting, not the app's.
                          dark:
                              MediaQuery.platformBrightnessOf(context) ==
                              Brightness.dark,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Android: the wordmark lands from just above the screen.
abstract final class _Land {
  static const ms = 240;
}

/// The end of the hold: the L's curled corner starts to lift, easing in
/// from still. It plays the peel's first [peelSeconds] over [ms] with a
/// steady acceleration, so it reaches the peel's own speed just as the
/// peel takes over.
abstract final class _Tease {
  static const ms = 250;
  static const peelSeconds = ms / 1000 / 2;

  /// The peel's time at [t] of the way through.
  static double seconds(double t) => peelSeconds * t * t;
}

/// As the sticker comes free, the background opens from the middle like a
/// ripple: fast, then soft until it clears the corners.
abstract final class _Reveal {
  static const ms = 540;
  static const curve = Cubic(0.165, 0.84, 0.44, 1); // easeOutQuart

  /// The share of the lift to coming free at which it starts: about a
  /// quarter of the sticker is still stuck down.
  static const startLift = 0.77;

  /// The opening's edge: a hair of softness, and the paper's faint shadow
  /// on Home just inside it, in logical pixels.
  static const soft = 1.0;
  static const shadow = 14.0;
}

/// The sticker's images, drawn once for the screen they're shown on.
class _ArtCache {
  WordmarkArt? _art;
  Object? _key;

  WordmarkArt of(Size size, double pixelRatio, Offset centre) {
    final key = (size, pixelRatio);
    if (_art == null || _key != key) {
      _art?.dispose();
      const box = WordmarkSticker.box;
      final scale = pixelRatio * PeelLaunch.wordmarkWidth / box.width;
      _art = WordmarkArt(
        scale: scale,
        origin: centre * pixelRatio - box.center * scale,
      );
      _key = key;
    }
    return _art!;
  }

  void clear() {
    _art?.dispose();
    _art = null;
  }
}

class _LaunchPainter extends CustomPainter {
  _LaunchPainter({
    required this.land,
    required this.tease,
    required this.peel,
    required this.reveal,
    required this.motion,
    required this.art,
    required this.stickOn,
    required this.reduced,
    required this.pixelRatio,
    required this.dark,
  }) : super(repaint: Listenable.merge([land, tease, peel, reveal]));

  final AnimationController land, tease, peel, reveal;
  final PeelMotion? motion;
  final _ArtCache art;
  final bool stickOn, reduced;
  final double pixelRatio;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    // The background stays until the sticker has gone, then opens. With
    // reduced motion, the whole overlay fades instead.
    _paintBackground(
      canvas,
      size,
      reduced ? 0 : _Reveal.curve.transform(reveal.value),
    );
    if (reduced && stickOn) return;
    if (peel.isCompleted) return;

    var opacity = 1.0, scale = 1.0, turn = 0.0;
    var pose = StickerPose.rest;
    if (stickOn && !reduced) {
      // Lands from just above the screen, overshooting a touch.
      final t = land.value;
      final landed = Curves.easeOutBack.transform(t);
      opacity = (t * _Land.ms / 90).clamp(0, 1);
      scale = 1.16 - 0.16 * landed;
      turn = -4 * math.pi / 180 * (1 - landed);
      pose = StickerPose(hover: 1 - Curves.easeOutCubic.transform(t));
    }
    if (motion case final motion?) {
      pose = motion.at(
        peel.value > 0
            ? peel.value * peel.duration!.inMicroseconds / 1e6
            : _Tease.seconds(tease.value),
      );
    }
    if (opacity <= 0) return;

    final centre = size.center(Offset.zero);
    final sticker = art.of(size, pixelRatio, centre);
    const box = WordmarkSticker.box;
    final unit = PeelLaunch.wordmarkWidth / box.width * scale;
    canvas.save();
    if (opacity < 1) {
      canvas.saveLayer(
        Rect.fromCenter(
          center: centre,
          width: box.width * unit * 1.6,
          height: box.height * unit * 1.6,
        ),
        Paint()..color = Color.fromRGBO(0, 0, 0, opacity),
      );
    }
    canvas
      ..translate(centre.dx, centre.dy)
      ..rotate(turn)
      ..scale(unit)
      ..translate(-box.center.dx, -box.center.dy);
    sticker.paint(canvas, pose, dark: dark);
    if (opacity < 1) canvas.restore();
    canvas.restore();
  }

  /// The paper, with a circular hole [open] of the way to the farthest
  /// corner. One gradient fill: its soft edge and shadow need no blur.
  void _paintBackground(Canvas canvas, Size size, double open) {
    if (open >= 1) return;
    final paper = PeelColors.paperOf(dark: dark);
    final screen = Offset.zero & size;
    final centre = size.center(Offset.zero);
    final radius = open * centre.distance;
    if (radius < 1) {
      canvas.drawRect(screen, Paint()..color = paper);
      return;
    }
    // The shadow fades as the hole opens, so nothing is left at the end.
    final edge = radius - _Reveal.soft;
    final shade = math.min(_Reveal.shadow, edge * 0.6);
    final shadow = Color.fromRGBO(0, 0, 0, (dark ? 0.3 : 0.09) * (1 - open));
    canvas.drawRect(
      screen,
      Paint()
        ..shader = ui.Gradient.radial(
          centre,
          radius,
          [
            shadow.withValues(alpha: 0),
            shadow.withValues(alpha: shadow.a * 0.3),
            shadow,
            paper,
          ],
          [
            (edge - shade) / radius,
            (edge - shade * 0.45) / radius,
            edge / radius,
            1,
          ],
        ),
    );
  }

  @override
  bool shouldRepaint(_LaunchPainter old) =>
      old.motion != motion ||
      old.dark != dark ||
      old.reduced != reduced ||
      old.pixelRatio != pixelRatio;
}
