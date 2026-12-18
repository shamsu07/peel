import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';

/// One date heading and how tall its part of the list is.
typedef DateSection = ({String label, double height});

/// Heights of the date sections in a grid of [columns] square tiles, given
/// how many stickers each has. Each is its heading ([labelHeight]), the
/// rows with [spacing] between them, and [after] below.
List<double> dateSectionHeights({
  required double width,
  required List<int> counts,
  int columns = 3,
  double gutter = 20,
  double spacing = 14,
  double labelHeight = 48,
  double after = 8,
}) {
  final inner = width - gutter * 2;
  final tile = (inner - spacing * (columns - 1)) / columns;
  return [
    for (final n in counts)
      () {
        final rows = (n / columns).ceil();
        return labelHeight +
            rows * tile +
            math.max(0, rows - 1) * spacing +
            after;
      }(),
  ];
}

/// A rail of ticks down the right edge for jumping through the stickers by
/// date, floating over them on a frosted strip. It shows when the list is
/// flung fast (looking for something old; a slow scroll is browsing the
/// recent ones, so it stays away) past everything above the first date,
/// stays while the list moves or it's touched, then fades soon after; only when the dated stickers run past
/// two screens. At rest a small bump marks where you are; under a finger
/// the ticks swell into a wave that follows it, and a label says which
/// date you're on. Each tick clicks as you pass it, more firmly at a new
/// date.
class DateScrubber extends StatefulWidget {
  const DateScrubber({
    super.key,
    required this.controller,
    required this.sections,
    required this.bottomPadding,
  });

  final ScrollController controller;

  /// The date sections, in order, at the end of the list.
  final List<DateSection> sections;

  /// Space after the last section (under the floating button).
  final double bottomPadding;

  @override
  State<DateScrubber> createState() => _DateScrubberState();
}

class _DateScrubberState extends State<DateScrubber>
    with TickerProviderStateMixin {
  static const _tickGap = 10.0;

  /// 0 at rest, 1 under a finger: how far the wave has swelled.
  late final AnimationController _lift = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    reverseDuration: const Duration(milliseconds: 420),
  );

  /// Where the wave's crest is on the rail (0 top, 1 bottom). It glides
  /// toward [_target] rather than snapping, which makes the wave flow.
  final _crest = ValueNotifier<double>(0);
  double _target = 0;
  late final Ticker _glide = createTicker(_step);
  Duration _last = Duration.zero;

  bool _dragging = false;
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) _aim(_target, snap: true);
  }

  /// Scrolled fast or touched just now; it fades once this lapses.
  bool _awake = false;
  Timer? _sleep;

  /// How fast the list is moving, in px/s, smoothed over a few frames.
  double _speed = 0;
  Duration? _sampledAt;
  double _sampledPx = 0;

  /// Faster than this is a hunt for something old: show the rail.
  static const _fastScroll = 2200.0;
  int? _tick;
  String? _section;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_scrolled);
  }

  @override
  void didUpdateWidget(DateScrubber old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_scrolled);
      widget.controller.addListener(_scrolled);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_scrolled);
    _sleep?.cancel();
    _glide.dispose();
    _lift.dispose();
    _crest.dispose();
    super.dispose();
  }

  void _scrolled() {
    if (!mounted) return;
    if (!_dragging) {
      _measureSpeed();
      final f = _scrollFraction();
      // Hidden: no need to glide, just be in place for when it shows.
      if (f != null) _aim(f, snap: !(_awake && _shown()));
      // Once up, any movement keeps it; only a fast one brings it up.
      if (_awake || _speed > _fastScroll) {
        _wake(const Duration(milliseconds: 1400));
      }
    }
    setState(() {});
  }

  /// Speed from how far the list moved since the last frame.
  void _measureSpeed() {
    final now = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    final px = widget.controller.position.pixels;
    final at = _sampledAt;
    if (at == null || now - at > const Duration(milliseconds: 200)) {
      // A fresh start after a pause.
      _speed = 0;
    } else if (now > at) {
      final v = (px - _sampledPx).abs() / ((now - at).inMicroseconds / 1e6);
      _speed = _speed * 0.4 + v * 0.6;
    } else {
      return; // Same frame: let the movement add up.
    }
    _sampledAt = now;
    _sampledPx = px;
  }

  /// Stay on screen for [linger], then fade.
  void _wake(Duration linger) {
    _awake = true;
    _sleep?.cancel();
    _sleep = Timer(linger, () {
      if (!mounted || _dragging) return;
      setState(() => _awake = false);
    });
  }

  /// Move the crest toward [to]; [snap] puts it there at once.
  void _aim(double to, {required bool snap}) {
    _target = to;
    if (snap || _reduceMotion) {
      _glide.stop();
      _crest.value = to;
      return;
    }
    if (!_glide.isActive) {
      _last = Duration.zero;
      _glide.start();
    }
  }

  void _step(Duration now) {
    final dt = _last == Duration.zero
        ? 1 / 60
        : (now - _last).inMicroseconds / 1e6;
    _last = now;
    // Eases most of the way in ~80 ms, whatever the frame rate.
    final k = 1 - math.exp(-dt * 28);
    final next = _crest.value + (_target - _crest.value) * k;
    if ((next - _target).abs() < 0.0005) {
      _crest.value = _target;
      _glide.stop();
    } else {
      _crest.value = next;
    }
  }

  double get _total => widget.sections.fold(0.0, (a, s) => a + s.height);

  /// Where the first date heading starts, and the furthest the list goes.
  (double, double)? _range() {
    final c = widget.controller;
    if (!c.hasClients || !c.position.hasContentDimensions) return null;
    final p = c.position;
    final start =
        p.maxScrollExtent + p.viewportDimension - widget.bottomPadding - _total;
    return (math.max(0, start), p.maxScrollExtent);
  }

  double? _scrollFraction() {
    final range = _range();
    if (range == null) return null;
    final (start, end) = range;
    if (end <= start) return 0;
    return ((widget.controller.position.pixels - start) / (end - start)).clamp(
      0.0,
      1.0,
    );
  }

  bool _shown() {
    final range = _range();
    if (range == null || widget.sections.isEmpty) return false;
    final (start, end) = range;
    final p = widget.controller.position;
    // Only when the dated stickers run past two screens, and only once the
    // packs and header have scrolled away.
    return _total > p.viewportDimension * 2 &&
        end > start &&
        p.pixels >= start - 1;
  }

  /// Read about a third of the way into the visible stickers. This stops
  /// a sliver of the previous section from taking over the date label.
  double get _readingInset =>
      math.max(
        0,
        widget.controller.position.viewportDimension - widget.bottomPadding,
      ) /
      3;

  String _sectionAt(double offset, double start) {
    if (widget.sections.isEmpty) return '';
    if (offset <= start + 1) return widget.sections.first.label;
    if (offset >= widget.controller.position.maxScrollExtent - 1) {
      return widget.sections.last.label;
    }
    var top = start;
    for (final s in widget.sections) {
      if (offset + _readingInset < top + s.height - 1) return s.label;
      top += s.height;
    }
    return widget.sections.last.label;
  }

  void _jumpToSection(int index) {
    final range = _range();
    if (range == null) return;
    final offset = widget.sections
        .take(index)
        .fold(range.$1, (total, section) => total + section.height);
    widget.controller.jumpTo(math.min(offset, range.$2));
    HapticFeedback.selectionClick();
  }

  void _follow(double dy, double railHeight, int ticks) {
    final range = _range();
    if (range == null) return;
    final (start, end) = range;
    final f = (dy / railHeight).clamp(0.0, 1.0);
    // The list moves in steps of a tick, so each click is a real move.
    final tick = (f * (ticks - 1)).round();
    final offset = start + tick / (ticks - 1) * (end - start);
    final section = _sectionAt(offset, start);
    if (tick != _tick) {
      if (_section != null && section != _section) {
        HapticFeedback.lightImpact();
      } else {
        HapticFeedback.selectionClick();
      }
    }
    _tick = tick;
    _section = section;
    // The wave follows the finger itself, not the tick, so it glides.
    _aim(f, snap: false);
    widget.controller.jumpTo(offset);
  }

  void _down(double dy, double railHeight, int ticks) {
    _dragging = true;
    _sleep?.cancel();
    _awake = true;
    _tick = null;
    _section = null;
    if (_reduceMotion) {
      _lift.value = 1;
    } else {
      _lift.forward();
    }
    _follow(dy, railHeight, ticks);
    setState(() {});
  }

  void _up() {
    if (!_dragging) return;
    _dragging = false;
    _tick = null;
    _section = null;
    if (_reduceMotion) {
      _lift.value = 0;
    } else {
      _lift.reverse();
    }
    _wake(const Duration(milliseconds: 1000));
    // Settle the bump on where the list now is.
    final f = _scrollFraction();
    if (f != null) _aim(f, snap: false);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final shown = _dragging || (_awake && _shown());
    final range = _range();
    final label = range == null
        ? null
        : _sectionAt(widget.controller.position.pixels, range.$1);
    final index = widget.sections.indexWhere((s) => s.label == label);
    final hasNext = index >= 0 && index < widget.sections.length - 1;
    return IgnorePointer(
      ignoring: !shown,
      child: AnimatedOpacity(
        opacity: shown ? 1 : 0,
        duration: _reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 200),
        child: LayoutBuilder(
          builder: (context, box) {
            final railHeight = math.min(box.maxHeight, 380.0);
            if (railHeight < 48) return const SizedBox.shrink();
            final ticks = math.max(2, (railHeight / _tickGap).floor() + 1);
            // Ticks where a new date begins, drawn a little brighter.
            final starts = <int>{};
            if (range != null) {
              final (start, end) = range;
              var top = start;
              for (final s in widget.sections) {
                final f = end > start
                    ? ((top - start - _readingInset) / (end - start)).clamp(
                        0.0,
                        1.0,
                      )
                    : 0.0;
                starts.add((f * (ticks - 1)).round());
                top += s.height;
              }
            }
            return Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                width: math.min(300, MediaQuery.sizeOf(context).width - 8),
                height: railHeight,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // A frosted strip under the ticks, so they read on top
                    // of the stickers; it widens with the wave.
                    AnimatedBuilder(
                      animation: _lift,
                      builder: (context, _) {
                        final lift = Curves.easeOutCubic.transform(_lift.value);
                        return Positioned(
                          right: 0,
                          top: -14,
                          bottom: -14,
                          width: 22 + (_TicksPainter.peak - 10) * lift,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(17),
                            child: BackdropFilter(
                              filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                              child: ColoredBox(
                                color: PeelColors.paper.withValues(alpha: 0.55),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    // The date, riding just left of the wave's crest.
                    AnimatedBuilder(
                      animation: Listenable.merge([_crest, _lift]),
                      builder: (context, _) {
                        final lift = Curves.easeOutCubic.transform(_lift.value);
                        if (lift == 0 || label == null) {
                          return const SizedBox.shrink();
                        }
                        final y = _crest.value * railHeight;
                        return Positioned(
                          right: _TicksPainter.edge + _TicksPainter.peak + 12,
                          top: (y - 24).clamp(0.0, railHeight - 48),
                          left: 0,
                          child: Opacity(
                            opacity: lift,
                            child: Transform.translate(
                              offset: Offset(12 * (1 - lift), 0),
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: _Bubble(label: label),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    // The ticks draw past the touch area while swelled.
                    Positioned.fill(
                      child: IgnorePointer(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: _TicksPainter(
                              ticks: ticks,
                              crest: _crest,
                              lift: _lift,
                              starts: starts,
                              ink: PeelColors.ink,
                              faint: PeelColors.muted,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 0,
                      top: 0,
                      bottom: 0,
                      width: PeelSpace.minTouch,
                      child: Semantics(
                        label: 'Jump to a date',
                        value: label,
                        increasedValue: hasNext
                            ? widget.sections[index + 1].label
                            : null,
                        decreasedValue: index > 0
                            ? widget.sections[index - 1].label
                            : null,
                        onIncrease: hasNext
                            ? () => _jumpToSection(index + 1)
                            : null,
                        onDecrease: index > 0
                            ? () => _jumpToSection(index - 1)
                            : null,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            // Allow taps on the sticker beside the rail.
                            // A drag in this wider area still scrubs.
                            GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              excludeFromSemantics: true,
                              onVerticalDragStart: (e) =>
                                  _down(e.localPosition.dy, railHeight, ticks),
                              onVerticalDragUpdate: (e) => _follow(
                                e.localPosition.dy,
                                railHeight,
                                ticks,
                              ),
                              onVerticalDragEnd: (_) => _up(),
                              onVerticalDragCancel: _up,
                            ),
                            // Direct touches on the rail jump immediately.
                            Positioned(
                              right: 0,
                              top: 0,
                              bottom: 0,
                              width: 24,
                              child: Listener(
                                behavior: HitTestBehavior.opaque,
                                onPointerDown: (e) => _down(
                                  e.localPosition.dy,
                                  railHeight,
                                  ticks,
                                ),
                                onPointerMove: (e) => _follow(
                                  e.localPosition.dy,
                                  railHeight,
                                  ticks,
                                ),
                                onPointerUp: (_) => _up(),
                                onPointerCancel: (_) => _up(),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The date under the finger, beside the rail.
class _Bubble extends StatelessWidget {
  const _Bubble({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 36, maxHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: PeelColors.surface,
        shadows: PeelShadows.floating,
        shape: const StadiumBorder(),
      ),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 2,
        child: Text(label, style: PeelType.label().copyWith(fontSize: 14)),
      ),
    );
  }
}

/// Short ticks down the rail, right-aligned, that swell into a smooth wave
/// around the crest: longest and darkest at it, falling off on both sides.
/// At rest the wave is a small bump marking where you are.
class _TicksPainter extends CustomPainter {
  _TicksPainter({
    required this.ticks,
    required this.crest,
    required this.lift,
    required this.starts,
    required this.ink,
    required this.faint,
  }) : super(repaint: Listenable.merge([crest, lift]));

  /// Gap between the ticks and the screen edge.
  static const edge = 5.0;

  /// Longest a tick gets, at the crest under a finger.
  static const peak = 34.0;

  final int ticks;
  final ValueListenable<double> crest;
  final Animation<double> lift;
  final Set<int> starts;
  final Color ink;
  final Color faint;

  @override
  void paint(Canvas canvas, Size size) {
    final t = Curves.easeOutCubic.transform(lift.value);
    final wave = 14 + (peak - 14) * t;
    final sigma = 14 + 22 * t;
    final cy = crest.value * size.height;
    final right = size.width - edge;
    final step = size.height / (ticks - 1);
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (var i = 0; i < ticks; i++) {
      final y = i * step;
      final d = (y - cy) / sigma;
      final w = math.exp(-d * d); // 1 at the crest, 0 far away
      final isStart = starts.contains(i);
      final base = isStart ? 11.0 : 5.0;
      final length = base + (wave - base) * w;
      paint
        ..strokeWidth = 2 + 1.2 * w
        ..color = Color.lerp(
          isStart ? ink : faint.withValues(alpha: 0.78),
          ink,
          w,
        )!;
      canvas.drawLine(Offset(right - length, y), Offset(right, y), paint);
    }
  }

  @override
  bool shouldRepaint(_TicksPainter old) =>
      old.ticks != ticks ||
      old.ink != ink ||
      old.faint != faint ||
      old.crest != crest ||
      old.lift != lift ||
      old.starts.length != starts.length ||
      !old.starts.containsAll(starts);
}
