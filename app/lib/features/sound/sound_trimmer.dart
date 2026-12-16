import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;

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

  /// Where playback is, from the start of the whole sound; null when quiet.
  final int? playheadMs;

  @override
  State<SoundTrimmer> createState() => _SoundTrimmerState();
}

enum _Grab { start, end, part }

class _SoundTrimmerState extends State<SoundTrimmer> {
  static const _handle = 22.0;
  static const _height = 64.0;

  _Grab? _grab;
  int _fromStart = 0;
  int _fromLength = 0;
  double _dx = 0;

  int get _total => math.max(1, widget.totalMs);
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

  void _begin(_Grab grab) {
    widget.onDragStart?.call();
    _grab = grab;
    _fromStart = widget.startMs;
    _fromLength = widget.lengthMs;
    _dx = 0;
  }

  /// Measured from where the drag began, so small moves add up exactly.
  void _drag(double dx, double width) {
    final grab = _grab;
    if (grab == null) return;
    _dx += dx;
    final ms = (_dx / width * _total).round();
    final (start, length) = _moved(grab, _fromStart, _fromLength, ms);
    if (start != widget.startMs || length != widget.lengthMs) {
      widget.onChanged(start, length);
    }
  }

  void _end() => _grab = null;

  /// A tap outside the part moves the part so it's centred there.
  void _tapAt(double x, double width) {
    widget.onDragStart?.call();
    final at = (x / width * _total).round();
    final (start, length) = _fit(at - widget.lengthMs ~/ 2, widget.lengthMs);
    widget.onChanged(start, length);
  }

  /// Nudges for screen readers: 0.1 s a step.
  void _nudge(_Grab grab, int ms) {
    final (start, length) = _moved(grab, widget.startMs, widget.lengthMs, ms);
    widget.onChanged(start, length);
  }

  @override
  Widget build(BuildContext context) {
    final ink = PeelColors.ink;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: _height,
          child: LayoutBuilder(
            builder: (context, box) {
              final w = box.maxWidth;
              double x(int ms) => ms / _total * w;
              // Never narrower than its two handles plus a gap, so it can
              // always be grabbed; still placed where the part really is.
              var left = x(widget.startMs);
              var right = x(widget.startMs + widget.lengthMs);
              const minWidth = _handle * 2 + 12;
              if (right - left < minWidth) {
                final mid = (left + right) / 2;
                left = (mid - minWidth / 2).clamp(0, math.max(0, w - minWidth));
                right = left + minWidth;
              }
              final playhead = widget.playheadMs;
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  // The whole sound. Tapping it moves the part there.
                  Positioned.fill(
                    top: 4,
                    bottom: 4,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (e) => _tapAt(e.localPosition.dx, w),
                      child: ClipRSuperellipse(
                        borderRadius: BorderRadius.circular(14),
                        child: ColoredBox(
                          color: PeelColors.surface,
                          child: CustomPaint(
                            painter: _BarsPainter(
                              levels: widget.levels,
                              lit: ink,
                              dim: ink.withValues(alpha: 0.2),
                              fromX: x(widget.startMs),
                              toX: x(widget.startMs + widget.lengthMs),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // The part: drag the middle to move it, the ends to trim.
                  Positioned(
                    left: left,
                    width: right - left,
                    top: 0,
                    bottom: 0,
                    child: Semantics(
                      label:
                          'Chosen part, ${_seconds(widget.lengthMs)} of ${_seconds(_total)}',
                      onIncrease: () => _nudge(_Grab.part, 100),
                      onDecrease: () => _nudge(_Grab.part, -100),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        // Counts from the touch, so the part keeps up with
                        // the finger from the first pixel.
                        dragStartBehavior: DragStartBehavior.down,
                        onHorizontalDragStart: (_) => _begin(_Grab.part),
                        onHorizontalDragUpdate: (e) => _drag(e.delta.dx, w),
                        onHorizontalDragEnd: (_) => _end(),
                        child: DecoratedBox(
                          decoration: ShapeDecoration(
                            shape: RoundedSuperellipseBorder(
                              borderRadius: BorderRadius.circular(16),
                              side: BorderSide(color: ink, width: 3),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              _Handle(
                                left: true,
                                label: 'Start of the sound',
                                onStart: () => _begin(_Grab.start),
                                onDrag: (dx) => _drag(dx, w),
                                onEnd: _end,
                                onIncrease: () => _nudge(_Grab.start, 100),
                                onDecrease: () => _nudge(_Grab.start, -100),
                              ),
                              _Handle(
                                left: false,
                                label: 'End of the sound',
                                onStart: () => _begin(_Grab.end),
                                onDrag: (dx) => _drag(dx, w),
                                onEnd: _end,
                                onIncrease: () => _nudge(_Grab.end, 100),
                                onDecrease: () => _nudge(_Grab.end, -100),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (playhead != null)
                    Positioned(
                      left: x(playhead.clamp(0, _total)) - 1.5,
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
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        // The part's times can give way on a narrow screen; its length
        // always shows.
        Row(
          children: [
            Expanded(
              child: Text(
                '${clock(widget.startMs)} – ${clock(widget.startMs + widget.lengthMs)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PeelType.caption(),
              ),
            ),
            const SizedBox(width: 8),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: _seconds(widget.lengthMs),
                    style: PeelType.caption(color: ink)
                        .copyWith(fontWeight: FontWeight.w800),
                  ),
                  TextSpan(text: ' of ${_seconds(_total)}'),
                ],
              ),
              maxLines: 1,
              style: PeelType.caption(),
            ),
          ],
        ),
      ],
    );
  }
}

/// "0:03.2": minutes, seconds and tenths.
String clock(int ms) {
  final m = ms ~/ 60000;
  final s = (ms % 60000) / 1000;
  return '$m:${s.toStringAsFixed(1).padLeft(4, '0')}';
}

String _seconds(int ms) => '${(ms / 1000).toStringAsFixed(1)} s';

class _Handle extends StatelessWidget {
  const _Handle({
    required this.left,
    required this.label,
    required this.onStart,
    required this.onDrag,
    required this.onEnd,
    required this.onIncrease,
    required this.onDecrease,
  });

  final bool left;
  final String label;
  final VoidCallback onStart;
  final ValueChanged<double> onDrag;
  final VoidCallback onEnd;
  final VoidCallback onIncrease;
  final VoidCallback onDecrease;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      slider: true,
      onIncrease: onIncrease,
      onDecrease: onDecrease,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: (_) => onStart(),
        onHorizontalDragUpdate: (e) => onDrag(e.delta.dx),
        onHorizontalDragEnd: (_) => onEnd(),
        child: Container(
          width: _SoundTrimmerState._handle,
          decoration: ShapeDecoration(
            color: PeelColors.ink,
            shape: RoundedSuperellipseBorder(
              borderRadius: left
                  ? const BorderRadius.horizontal(left: Radius.circular(12))
                  : const BorderRadius.horizontal(right: Radius.circular(12)),
            ),
          ),
          child: Center(
            child: Container(
              width: 3,
              height: 18,
              decoration: ShapeDecoration(
                color: PeelColors.surface,
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bars across the whole sound: loudness for a recording, an even timeline
/// otherwise. Bars in the chosen part are dark, the rest faint.
class _BarsPainter extends CustomPainter {
  _BarsPainter({
    required this.levels,
    required this.lit,
    required this.dim,
    required this.fromX,
    required this.toX,
  });

  final List<double> levels;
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
          : levels[(cx / size.width * levels.length).floor().clamp(
              0,
              levels.length - 1,
            )];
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
      old.fromX != fromX ||
      old.toX != toX ||
      old.lit != lit ||
      old.dim != dim;
}
