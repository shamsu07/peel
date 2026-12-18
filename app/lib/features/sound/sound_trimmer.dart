import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';

import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';

/// Picks the part of a sound to use, like the video trimmer: drag the ends
/// to trim, drag the middle to move the part, or tap the bar to move it
/// there. A line follows the sound while it plays.
///
/// [levels] is the recording's loudness over time (0–1); without it the bar
/// is a plain timeline.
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
    this.timeline,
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

  /// Video thumbnails spanning the full duration, in place of the audio bars.
  final Widget? timeline;

  /// Where playback is, from the start of the whole sound; null when quiet.
  final int? playheadMs;

  @override
  State<SoundTrimmer> createState() => _SoundTrimmerState();
}

enum _Grab { start, end, part }

class _SoundTrimmerState extends State<SoundTrimmer> {
  static const _grip = 22.0;
  static const _windowMs = 20000;
  static const _height = 64.0;

  _Grab? _grab;
  int _fromStart = 0;
  int _fromLength = 0;
  double _dx = 0;

  int get _total => math.max(1, widget.totalMs);
  int? _dragOrigin;
  int? _dragSpan;

  // Zoom the time scale itself. Enlarging only the outline would suggest
  // that a 0.5 s slice of a long video includes unrelated frames.
  int _span(double width) {
    final fit = (widget.lengthMs * width / (PeelSpace.minTouch * 3)).floor();
    final normal = math.min(_windowMs, _total);
    return math.max(widget.lengthMs, math.min(_dragSpan ?? normal, fit));
  }

  // Freeze the origin on touch-down. Follow the selection if it moves past
  // the visible edge, then centre it again on release.
  int _origin(int span) {
    final start = widget.startMs;
    final end = start + widget.lengthMs;
    final centre = start + widget.lengthMs ~/ 2;
    return (_dragOrigin ?? (centre - span ~/ 2)).clamp(
      math.max(0, end - span),
      math.min(start, _total - span),
    );
  }

  int get _min => math.min(widget.minMs, _total);
  int get _max => math.min(widget.maxMs, _total);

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

  void _begin(_Grab grab, double width) {
    widget.onDragStart?.call();
    setState(() {
      _dragSpan = _span(width);
      _dragOrigin = _origin(_dragSpan!);
      _grab = grab;
    });
    _fromStart = widget.startMs;
    _fromLength = widget.lengthMs;
    _dx = 0;
  }

  /// Measured from where the drag began, so small moves add up exactly.
  void _drag(double dx, double width) {
    final grab = _grab;
    if (grab == null) return;
    _dx += dx;
    final ms = (_dx / width * _dragSpan!).round();
    final (start, length) = _moved(grab, _fromStart, _fromLength, ms);
    if (start != widget.startMs || length != widget.lengthMs) {
      final limit = grab == _Grab.part
          ? start == 0 || start + length == _total
          : length == _min || length == _max;
      if (limit) HapticFeedback.selectionClick();
      widget.onChanged(start, length);
    }
  }

  void _end() => setState(() {
    _grab = null;
    _dragOrigin = null;
    _dragSpan = null;
  });

  void _jump(int at) {
    final (start, length) = _fit(at - widget.lengthMs ~/ 2, widget.lengthMs);
    widget.onChanged(start, length);
  }

  // Use the same clamping for spoken values, screen reader adjustments and
  // gestures. The overview jumps further than a 100 ms precision nudge.
  Widget _adjustable({
    required _Grab grab,
    required String label,
    required Widget child,
    int step = 100,
  }) {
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

  /// A long soundtrack can be several minutes. Jump across it here while
  /// keeping the main strip precise enough for sub-second edits.
  Widget _overview(double width) {
    void jump(double x) => _jump((x / width * _total).round());
    final left = widget.startMs / _total * width;
    final right = (widget.startMs + widget.lengthMs) / _total * width;
    final indicator = math.max(6.0, right - left);
    return _adjustable(
      label:
          'Jump through the full ${widget.timeline == null ? 'sound' : 'video'}',
      grab: _Grab.part,
      step: 5000,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (e) {
          widget.onDragStart?.call();
          jump(e.localPosition.dx);
        },
        onHorizontalDragStart: (e) {
          widget.onDragStart?.call();
          jump(e.localPosition.dx);
        },
        onHorizontalDragUpdate: (e) => jump(e.localPosition.dx),
        child: SizedBox(
          height: PeelSpace.minTouch,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _track(left, right, widget.timeline),
              Positioned(
                left: ((left + right - indicator) / 2).clamp(
                  0,
                  width - indicator,
                ),
                width: indicator,
                top: 0,
                bottom: 0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: PeelColors.ink, width: 3),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _track(
    double left,
    double right,
    Widget? timeline, {
    int origin = 0,
    int? span,
  }) {
    final ink = PeelColors.ink;
    final dim = PeelColors.paper.withValues(alpha: 0.72);
    return ClipRSuperellipse(
      borderRadius: BorderRadius.circular(14),
      child: ColoredBox(
        color: PeelColors.surface,
        child: timeline == null
            ? CustomPaint(
                painter: _BarsPainter(
                  levels: widget.levels,
                  origin: origin / _total,
                  span: (span ?? _total) / _total,
                  lit: ink,
                  dim: ink.withValues(alpha: 0.22),
                  fromX: left,
                  toX: right,
                ),
              )
            : Stack(
                fit: StackFit.expand,
                children: [
                  timeline,
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: left,
                    child: ColoredBox(color: dim),
                  ),
                  Positioned.fill(
                    left: right,
                    child: ColoredBox(color: dim),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _dragTarget(_Grab grab, String label, double width, Widget child) =>
      _adjustable(
        label: label,
        grab: grab,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragStart: (_) => _begin(grab, width),
          onHorizontalDragUpdate: (e) => _drag(e.delta.dx, width),
          onHorizontalDragEnd: (_) => _end(),
          onHorizontalDragCancel: () {
            if (_grab == grab) _end();
          },
          child: child,
        ),
      );

  Widget _handle(_Grab grab, double width, double target) {
    final left = grab == _Grab.start;
    final sound = widget.timeline == null;
    final label = left
        ? (sound ? 'Start of the sound' : 'Start of clip')
        : (sound ? 'End of the sound' : 'End of clip');
    return SizedBox(
      width: target,
      child: _dragTarget(
        grab,
        label,
        width,
        Align(
          alignment: left ? Alignment.centerLeft : Alignment.centerRight,
          child: Container(
            width: _grip,
            decoration: BoxDecoration(
              color: PeelColors.ink,
              borderRadius: left
                  ? const BorderRadius.horizontal(left: Radius.circular(12))
                  : const BorderRadius.horizontal(right: Radius.circular(12)),
            ),
            child: Center(
              child: AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 110),
                width: 3,
                height: _grab == grab ? 30 : 18,
                decoration: BoxDecoration(
                  color: PeelColors.surface,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _strip(double width) {
    final span = _span(width);
    final origin = _origin(span);
    double x(int ms) => (ms - origin) / span * width;
    final left = x(widget.startMs);
    final right = x(widget.startMs + widget.lengthMs);
    final target = math.min(PeelSpace.minTouch, width / 3);
    final playhead = widget.playheadMs;
    final ink = PeelColors.ink;
    return SizedBox(
      height: _height,
      child: Stack(
        children: [
          Positioned.fill(
            top: 4,
            bottom: 4,
            child: GestureDetector(
              excludeFromSemantics: true,
              behavior: HitTestBehavior.opaque,
              onTapUp: (e) {
                widget.onDragStart?.call();
                _jump(origin + (e.localPosition.dx / width * span).round());
              },
              child: _track(
                left,
                right,
                span == _total ? widget.timeline : null,
                origin: origin,
                span: span,
              ),
            ),
          ),
          Positioned(
            left: left,
            width: right - left,
            top: 0,
            bottom: 0,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: ink, width: 3),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _handle(_Grab.start, width, target),
                  Expanded(
                    child: _dragTarget(
                      _Grab.part,
                      'Chosen part, ${_seconds(widget.lengthMs)} of ${_seconds(_total)}',
                      width,
                      const SizedBox.expand(),
                    ),
                  ),
                  _handle(_Grab.end, width, target),
                ],
              ),
            ),
          ),
          if (playhead != null)
            Positioned(
              left: x(playhead).clamp(1.5, width - 1.5) - 1.5,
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
    final style = PeelType.caption().copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return LayoutBuilder(
      builder: (_, box) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _strip(box.maxWidth),
          if (_span(box.maxWidth) < _total) ...[
            const SizedBox(height: 8),
            _overview(box.maxWidth),
          ],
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
                      style: PeelType.label().copyWith(fontSize: 14),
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

/// "0:03.2": minutes, seconds and tenths, rounded across minute boundaries.
String clock(int ms) {
  final tenths = (ms / 100).round();
  final seconds = (tenths ~/ 10 % 60).toString().padLeft(2, '0');
  return '${tenths ~/ 600}:$seconds.${tenths % 10}';
}

String _seconds(int ms) =>
    ms >= 60000 ? clock(ms) : '${(ms / 1000).toStringAsFixed(1)} s';

/// Bars across the whole sound: loudness for a recording, an even timeline
/// otherwise. Bars in the chosen part are dark, the rest faint.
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
