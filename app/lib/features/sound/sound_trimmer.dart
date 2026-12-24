import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';

import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';

/// Picks the part of a sound or video to use, the way the Photos app trims.
///
/// The strip shows the whole sound, with handles just outside the chosen
/// part, so even a tiny part keeps two handles to hold. Drag a handle to
/// trim, and rest on it for a moment to zoom the strip in around it for
/// fine trimming; it zooms back out when you let go. Drag the middle to move
/// the part, or tap the strip to move it there. A line follows playback.
///
/// [levels] is the recording's loudness over time (0–1); without it the bar
/// is a plain timeline. [frames] shows a video instead of bars.
class SoundTrimmer extends StatefulWidget {
  const SoundTrimmer({
    super.key,
    required this.totalMs,
    required this.startMs,
    required this.lengthMs,
    required this.minMs,
    required this.maxMs,
    required this.onChanged,
    this.onDragStart,
    this.levels = const [],
    this.playheadMs,
    this.frames,
  });

  final int totalMs;
  final int startMs;
  final int lengthMs;
  final int minMs;
  final int maxMs;
  final void Function(int startMs, int lengthMs) onChanged;

  /// Called when a drag or tap begins, e.g. to stop playback.
  final VoidCallback? onDragStart;
  final List<double> levels;

  /// Video frames spread evenly over the whole video: frame i shows the
  /// i-th of `frames.length` equal slices. Null entries are still loading.
  final List<Uint8List?>? frames;

  /// Where playback is, from the start of the whole sound; null when quiet.
  final int? playheadMs;

  @override
  State<SoundTrimmer> createState() => _SoundTrimmerState();
}

enum _Grab { start, end, part }

/// The stretch of the sound the strip shows, in ms.
typedef _Window = ({double origin, double span});

class _SoundTrimmerState extends State<SoundTrimmer>
    with TickerProviderStateMixin {
  static const _grip = 22.0;
  static const _height = 64.0;

  /// The strip sits this far inside the frame's top and bottom, with these
  /// rounded corners. The frame's opening follows the same corners.
  static const _trackInset = 3.0;
  static const _corner = 14.0;

  /// How long a finger rests on a handle before the strip zooms in, and how
  /// far it may wander meanwhile.
  static const _dwell = Duration(milliseconds: 400);
  static const _dwellSlop = 6.0;

  /// Near the strip's ends a zoomed strip scrolls by itself.
  static const _edgeZone = 24.0;

  late final AnimationController _zoom;
  late final Ticker _scroll;

  /// The zoom runs from [_from] to [_to]; null is the whole sound.
  _Window? _from;
  _Window? _to;
  bool _zoomed = false;

  _Grab? _grab;
  int _fromStart = 0;
  int _fromLength = 0;
  (int, int) _sent = (0, 0);

  /// Where the grabbed edge would be if nothing held it back, in ms. It
  /// follows the finger at the strip's current scale.
  double _at = 0;
  double _atStart = 0;
  double _width = 0;
  Timer? _dwellTimer;
  double _dwellX = 0;
  Duration _scrolledAt = Duration.zero;

  int get _total => math.max(1, widget.totalMs);
  int get _min => math.min(widget.minMs, _total);
  int get _max => math.min(widget.maxMs, _total);

  _Window get _whole => (origin: 0.0, span: _total.toDouble());

  _Window get _window {
    final a = _from ?? _whole;
    final b = _to ?? _whole;
    final v = Curves.easeOutCubic.transform(_zoom.value);
    final total = _total.toDouble();
    final span = (a.span + (b.span - a.span) * v).clamp(1.0, total);
    final origin = (a.origin + (b.origin - a.origin) * v).clamp(
      0.0,
      total - span,
    );
    return (origin: origin, span: span);
  }

  static double _trackWidth(double width) => math.max(1.0, width - 2 * _grip);

  @override
  void initState() {
    super.initState();
    _zoom = AnimationController(vsync: this, value: 1)
      ..addListener(_repaint)
      ..addStatusListener(_zoomSettled);
    _scroll = createTicker(_scrollTick);
  }

  @override
  void dispose() {
    _dwellTimer?.cancel();
    _scroll.dispose();
    _zoom.dispose();
    super.dispose();
  }

  void _repaint() {
    if (mounted) setState(() {});
  }

  void _zoomSettled(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    if (_to == null) _from = null;
    _syncScroll();
  }

  void _animateZoom() {
    _zoom.duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    _zoom.forward(from: 0);
  }

  /// Keeps a part inside the sound and between the shortest and longest.
  (int, int) _fit(int start, int length) {
    final len = length.clamp(_min, _max).toInt();
    return (start.clamp(0, _total - len).toInt(), len);
  }

  /// The part after moving [grab] by [ms] from a part at [start], [length].
  (int, int) _moved(_Grab grab, int start, int length, int ms) {
    final end = start + length;
    switch (grab) {
      case _Grab.part:
        return _fit(start + ms, length);
      case _Grab.start:
        final s = (start + ms)
            .clamp(math.max(0, end - _max), math.max(0, end - _min))
            .toInt();
        return (s, end - s);
      case _Grab.end:
        final e = (end + ms)
            .clamp(
              math.min(_total, start + _min),
              math.min(_total, start + _max),
            )
            .toInt();
        return (start, e - start);
    }
  }

  /// The part the current drag has made.
  (int, int) _dragged(_Grab grab) =>
      _moved(grab, _fromStart, _fromLength, (_at - _atStart).round());

  void _begin(_Grab grab, double x, double width) {
    // One handle at a time; a second finger elsewhere is ignored.
    if (_grab != null) return;
    widget.onDragStart?.call();
    setState(() => _grab = grab);
    _fromStart = widget.startMs;
    _fromLength = widget.lengthMs;
    _sent = (_fromStart, _fromLength);
    _at = _atStart = (grab == _Grab.end ? _fromStart + _fromLength : _fromStart)
        .toDouble();
    _width = width;
    _dwellX = x;
    _dwellTimer?.cancel();
    _dwellTimer = Timer(_dwell, _zoomIn);
  }

  void _drag(_Grab grab, double dx, double x) {
    if (_grab != grab) return;
    final window = _window;
    _at += dx * window.span / _trackWidth(_width);
    // The edge stops at the ends of the strip rather than leaving it; a
    // zoomed strip then slides along under it.
    final last = window.origin + window.span;
    final shown = grab == _Grab.part ? last - _fromLength : last;
    if (shown >= window.origin) _at = _at.clamp(window.origin, shown);
    if ((x - _dwellX).abs() > _dwellSlop) {
      _dwellX = x;
      if (!_zoomed) {
        _dwellTimer?.cancel();
        _dwellTimer = Timer(_dwell, _zoomIn);
      }
    }
    _send();
    _syncScroll();
  }

  void _send() {
    final grab = _grab;
    if (grab == null) return;
    final part = _dragged(grab);
    if (part == _sent) return;
    _sent = part;
    final (start, length) = part;
    final limit = grab == _Grab.part
        ? start == 0 || start + length == _total
        : length == _min || length == _max;
    if (limit) HapticFeedback.selectionClick();
    widget.onChanged(start, length);
  }

  void _end(_Grab grab) {
    if (_grab != grab) return;
    _dwellTimer?.cancel();
    _scroll.stop();
    setState(() => _grab = null);
    if (_zoomed) {
      // Back out to the whole sound.
      _zoomed = false;
      _from = _window;
      _to = null;
      _animateZoom();
    }
  }

  /// The finger rested: zoom in so the chosen part fills much of the strip,
  /// both handles in view. The grabbed edge stays where it is on screen when
  /// the whole part still fits that way; otherwise the strip slides just
  /// enough to fit it.
  void _zoomIn() {
    final grab = _grab;
    if (grab == null || _zoomed || !mounted) return;
    final total = _total.toDouble();
    final (start, length) = _dragged(grab);
    final end = start + length;
    // Room for the part and some either side, but at least two seconds.
    final span = math.max(length * 2.5, 2000.0);
    if (span * 1.4 > total) return; // Already about as close as it gets.
    final now = _window;
    final anchor = switch (grab) {
      _Grab.start => start.toDouble(),
      _Grab.end => end.toDouble(),
      _Grab.part => start + length / 2,
    };
    final at = ((anchor - now.origin) / now.span).clamp(0.0, 1.0);
    // A little room beyond each end of the part. The part is at most 40% of
    // the span, so the range below is never empty.
    final room = span * 0.1;
    final origin = (anchor - at * span)
        .clamp(end + room - span, start - room)
        .clamp(0.0, total - span);
    HapticFeedback.selectionClick();
    setState(() {
      _zoomed = true;
      _from = now;
      _to = (origin: origin, span: span);
    });
    _animateZoom();
  }

  /// How hard the grabbed edge presses into an end of a zoomed strip: -1 to
  /// 1, 0 when it isn't near one or the strip can't scroll that way.
  double _push() {
    final grab = _grab;
    if (grab == null || !_zoomed || _zoom.isAnimating || _width <= 0) return 0;
    final window = _window;
    final tw = _trackWidth(_width);
    double x(int ms) => _grip + (ms - window.origin) / window.span * tw;
    final (start, length) = _dragged(grab);
    final lo = x(grab == _Grab.end ? start + length : start);
    final hi = x(grab == _Grab.start ? start : start + length);
    final left = _grip + _edgeZone;
    final right = _width - _grip - _edgeZone;
    if (lo < left && window.origin > 0) {
      return -((left - lo) / _edgeZone).clamp(0.0, 1.0);
    }
    if (hi > right && window.origin + window.span < _total) {
      return ((hi - right) / _edgeZone).clamp(0.0, 1.0);
    }
    return 0;
  }

  void _syncScroll() {
    final scroll = _push() != 0;
    if (scroll && !_scroll.isActive) {
      _scrolledAt = Duration.zero;
      _scroll.start();
    } else if (!scroll && _scroll.isActive) {
      _scroll.stop();
    }
  }

  void _scrollTick(Duration elapsed) {
    final dt = ((elapsed - _scrolledAt).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _scrolledAt = elapsed;
    final push = _push();
    if (push == 0) {
      _scroll.stop();
      return;
    }
    final window = _window;
    final origin = (window.origin + push * window.span * 0.8 * dt).clamp(
      0.0,
      _total - window.span,
    );
    final moved = origin - window.origin;
    if (moved == 0) return;
    setState(() => _from = _to = (origin: origin, span: window.span));
    // The edge stays under the finger while the strip slides past.
    _at += moved;
    _send();
  }

  void _jump(int at) {
    final (start, length) = _fit(at - widget.lengthMs ~/ 2, widget.lengthMs);
    widget.onChanged(start, length);
  }

  // Use the same clamping for spoken values, screen reader adjustments and
  // gestures.
  Widget _adjustable({
    required _Grab grab,
    required String label,
    required Widget child,
  }) {
    const step = 100;
    final start = widget.startMs;
    final length = widget.lengthMs;
    final less = _moved(grab, start, length, -step);
    final more = _moved(grab, start, length, step);
    String value((int, int) part) =>
        clock(part.$1 + (grab == _Grab.end ? part.$2 : 0));
    void move((int, int) part) {
      widget.onDragStart?.call();
      widget.onChanged(part.$1, part.$2);
    }

    return Semantics(
      container: true,
      excludeSemantics: true,
      slider: true,
      label: label,
      value: value((start, length)),
      increasedValue: value(more),
      decreasedValue: value(less),
      onIncrease: more == (start, length) ? null : () => move(more),
      onDecrease: less == (start, length) ? null : () => move(less),
      child: child,
    );
  }

  /// Takes the touch as soon as it lands, so a scrolling page or sheet
  /// around the trimmer can't take a slightly slanted drag.
  Widget _dragTarget(_Grab grab, String label, double width) => _adjustable(
    label: label,
    grab: grab,
    child: RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        _EagerHorizontalDrag:
            GestureRecognizerFactoryWithHandlers<_EagerHorizontalDrag>(
              () => _EagerHorizontalDrag(debugOwner: this),
              (r) => r
                ..dragStartBehavior = DragStartBehavior.down
                ..onStart = (e) {
                  _begin(grab, e.globalPosition.dx, width);
                }
                ..onUpdate = (e) {
                  _drag(grab, e.primaryDelta ?? 0, e.globalPosition.dx);
                }
                ..onEnd = (_) {
                  _end(grab);
                }
                ..onCancel = () {
                  _end(grab);
                },
            ),
      },
      child: const SizedBox.expand(),
    ),
  );

  Widget _track(double from, double to, _Window window, double tw) {
    final ink = PeelColors.ink;
    final dim = PeelColors.paper.withValues(alpha: 0.72);
    final frames = widget.frames;
    return ClipRSuperellipse(
      borderRadius: BorderRadius.circular(_corner),
      child: ColoredBox(
        color: PeelColors.surface,
        child: frames == null
            ? CustomPaint(
                painter: _BarsPainter(
                  levels: widget.levels,
                  origin: window.origin / _total,
                  span: window.span / _total,
                  lit: ink,
                  dim: ink.withValues(alpha: 0.22),
                  fromX: from,
                  toX: to,
                ),
              )
            : Stack(
                fit: StackFit.expand,
                children: [
                  _filmstrip(frames, window, tw),
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: from.clamp(0.0, tw),
                    child: ColoredBox(color: dim),
                  ),
                  Positioned(
                    left: to.clamp(0.0, tw),
                    right: 0,
                    top: 0,
                    bottom: 0,
                    child: ColoredBox(color: dim),
                  ),
                ],
              ),
      ),
    );
  }

  /// The video's frames where their moments fall on the strip. Zoomed in,
  /// a frame repeats across the stretch it stands for, like a film strip.
  Widget _filmstrip(List<Uint8List?> frames, _Window window, double tw) {
    final n = frames.length;
    if (n == 0) return const SizedBox.expand();
    final total = _total.toDouble();
    final copy = tw / n; // A frame's width with the whole video showing.
    double x(double ms) => (ms - window.origin) / window.span * tw;
    return Stack(
      children: [
        for (var i = 0; i < n; i++)
          if (x((i + 1) * total / n) case final b when b > 0)
            if (x(i * total / n) case final a when a < tw)
              Positioned(
                left: a,
                width: b - a,
                top: 0,
                bottom: 0,
                child: switch (frames[i]) {
                  null => ColoredBox(color: PeelPairs.lilac.fill),
                  final bytes => Stack(
                    children: [
                      for (
                        var j = math.max(0, (-a / copy).floor());
                        j * copy < math.min(b, tw) - a - 0.01;
                        j++
                      )
                        Positioned(
                          left: j * copy,
                          width: copy,
                          top: 0,
                          bottom: 0,
                          child: Image.memory(
                            bytes,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            excludeFromSemantics: true,
                          ),
                        ),
                    ],
                  ),
                },
              ),
      ],
    );
  }

  Widget _gripLine(bool held) => SizedBox(
    width: _grip,
    child: Center(
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 110),
        width: 3,
        height: held ? 30 : 18,
        decoration: BoxDecoration(
          color: PeelColors.surface,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    ),
  );

  Widget _strip(double width) {
    final tw = _trackWidth(width);
    final window = _window;
    double x(int ms) => _grip + (ms - window.origin) / window.span * tw;
    final start = widget.startMs;
    final end = start + widget.lengthMs;
    final l = x(start);
    final r = x(end);
    // A little of the part's inside also grabs a handle, as fingers land a
    // bit off; a narrow part keeps most of its middle for moving it.
    final inset = math.min(12.0, (r - l) / 4);
    const reach = PeelSpace.minTouch;
    final partWidth = math.max(reach, r - l);
    final playhead = widget.playheadMs;
    final sound = widget.frames == null;
    final ink = PeelColors.ink;
    return SizedBox(
      height: _height,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              excludeFromSemantics: true,
              behavior: HitTestBehavior.opaque,
              onTapUp: (e) {
                if (_grab != null) return;
                widget.onDragStart?.call();
                final ms =
                    window.origin +
                    (e.localPosition.dx - _grip) / tw * window.span;
                _jump(ms.round());
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: _grip,
                  vertical: _trackInset,
                ),
                child: _track(l - _grip, r - _grip, window, tw),
              ),
            ),
          ),
          // An end beyond the strip's edge: the frame stops at the edge
          // rather than hanging past it.
          Positioned.fill(
            child: ClipRect(
              clipper: _Band(
                l >= _grip - 0.5 ? 0 : _grip,
                r <= width - _grip + 0.5 ? width : width - _grip,
              ),
              child: Stack(
                children: [
                  Positioned(
                    left: l - _grip,
                    width: r - l + 2 * _grip,
                    top: 0,
                    bottom: 0,
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _FramePainter(ink),
                        child: Row(
                          children: [
                            _gripLine(_grab == _Grab.start),
                            const Spacer(),
                            _gripLine(_grab == _Grab.end),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: (l + r - partWidth) / 2,
            width: partWidth,
            top: 0,
            bottom: 0,
            child: _dragTarget(
              _Grab.part,
              'Chosen part, ${_seconds(widget.lengthMs)} of ${_seconds(_total)}',
              width,
            ),
          ),
          Positioned(
            left: l - reach,
            width: reach + inset,
            top: 0,
            bottom: 0,
            child: _dragTarget(
              _Grab.start,
              sound ? 'Start of the sound' : 'Start of clip',
              width,
            ),
          ),
          Positioned(
            left: r - inset,
            width: reach + inset,
            top: 0,
            bottom: 0,
            child: _dragTarget(
              _Grab.end,
              sound ? 'End of the sound' : 'End of clip',
              width,
            ),
          ),
          if (playhead != null &&
              playhead >= window.origin &&
              playhead <= window.origin + window.span)
            Positioned(
              left: x(playhead) - 1.5,
              top: 0,
              bottom: 0,
              width: 3,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: PeelColors.electric,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final style = PeelType.body().copyWith(
      fontSize: 15,
      fontWeight: FontWeight.w500,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return LayoutBuilder(
      builder: (_, box) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _strip(box.maxWidth),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                '${clock(widget.startMs)} – ${clock(widget.startMs + widget.lengthMs)}',
                style: style,
              ),
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: _seconds(widget.lengthMs),
                      style: PeelType.label().copyWith(fontSize: 16),
                    ),
                    TextSpan(text: ' of ${_seconds(_total)}'),
                  ],
                ),
                style: style,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The frame around the chosen part: a grip on each side, joined by a thin
/// bar above and below. Its opening has the strip's own rounded corners, so
/// at either end of the strip the two meet without a gap.
class _FramePainter extends CustomPainter {
  _FramePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const grip = _SoundTrimmerState._grip;
    const inset = _SoundTrimmerState._trackInset;
    // A hair inside the strip's edge, so no light seam shows between them.
    const overlap = 0.5;
    final paint = Paint()..color = color;
    final outer = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(12),
    );
    final hole = Rect.fromLTRB(
      grip + overlap,
      inset + overlap,
      size.width - grip - overlap,
      size.height - inset - overlap,
    );
    if (hole.width <= 0 || hole.height <= 0) {
      canvas.drawRRect(outer, paint);
      return;
    }
    final radius = math.min(
      _SoundTrimmerState._corner - overlap,
      hole.shortestSide / 2,
    );
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRRect(outer)
        ..addRSuperellipse(
          RSuperellipse.fromRectAndRadius(hole, Radius.circular(radius)),
        ),
      paint,
    );
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.color != color;
}

/// Keeps what's inside between [left] and [right].
class _Band extends CustomClipper<Rect> {
  const _Band(this.left, this.right);

  final double left;
  final double right;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(left, 0, right, size.height);

  @override
  bool shouldReclip(_Band old) => old.left != left || old.right != right;
}

/// A horizontal drag that wins the touch the moment a finger lands.
class _EagerHorizontalDrag extends HorizontalDragGestureRecognizer {
  _EagerHorizontalDrag({super.debugOwner});

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

/// "0:03.2": minutes, seconds and tenths, rounded across minute boundaries.
String clock(int ms) {
  final tenths = (ms / 100).round();
  final seconds = (tenths ~/ 10 % 60).toString().padLeft(2, '0');
  return '${tenths ~/ 600}:$seconds.${tenths % 10}';
}

String _seconds(int ms) =>
    ms >= 60000 ? clock(ms) : '${(ms / 1000).toStringAsFixed(1)} s';

/// Bars along the strip: loudness for a recording, an even timeline
/// otherwise. [origin] and [span] are the stretch shown, as fractions of the
/// whole sound. Bars in the chosen part are dark, the rest faint.
class _BarsPainter extends CustomPainter {
  _BarsPainter({
    required this.levels,
    required this.origin,
    required this.span,
    required this.lit,
    required this.dim,
    required this.fromX,
    required this.toX,
  });

  final List<double> levels;
  final double origin;
  final double span;
  final Color lit;
  final Color dim;
  final double fromX;
  final double toX;

  @override
  void paint(Canvas canvas, Size size) {
    // Bars sit where their moment is on the timeline, so the part's frame
    // lines up with what it holds.
    const step = 6.0, bar = 3.0;
    if (size.width <= 0) return;
    final count = math.max(1, (size.width / step).floor());
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (var i = 0; i < count; i++) {
      final cx = (i + 0.5) * size.width / count;
      final level = levels.isEmpty
          ? 0.3
          : levels[((origin + cx / size.width * span) * levels.length)
                .floor()
                .clamp(0, levels.length - 1)];
      final h = math.max(4.0, (size.height - 16) * level.clamp(0.08, 1.0));
      paint
        ..color = cx >= fromX && cx <= toX ? lit : dim
        ..strokeWidth = bar;
      canvas.drawLine(
        Offset(cx, size.height / 2 - h / 2),
        Offset(cx, size.height / 2 + h / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.levels != levels ||
      old.origin != origin ||
      old.span != span ||
      old.fromX != fromX ||
      old.toX != toX ||
      old.lit != lit ||
      old.dim != dim;
}
