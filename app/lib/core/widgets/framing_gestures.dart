import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// Pinch to zoom, drag to move and double-tap to reset, for a photo or video
/// being framed.
///
/// It takes the touch as soon as a finger lands. The editors scroll on small
/// screens, and an ordinary pinch or drag only wins once it has moved further
/// than the page's own scroll needs, so a gesture that wobbled a little
/// scrolled the page instead and the picture didn't move.
class FramingGestures extends StatefulWidget {
  const FramingGestures({
    super.key,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.onDoubleTap,
    required this.child,
  });

  /// The first finger landed: take the current framing as the start.
  final VoidCallback onStart;

  /// The fingers moved the picture by [pan] (local pixels) and changed its
  /// zoom by the factor [zoom] since the last update, around [focal] (the
  /// centre of the fingers, in local pixels).
  final void Function(Offset pan, double zoom, Offset focal) onUpdate;

  /// The last finger lifted.
  final VoidCallback onEnd;

  final VoidCallback onDoubleTap;
  final Widget child;

  @override
  State<FramingGestures> createState() => _FramingGesturesState();
}

class _FramingGesturesState extends State<FramingGestures> {
  static const _tapMax = Duration(milliseconds: 300);

  bool _active = false;
  double _lastScale = 1;

  // Taps are read from the raw pointers, so they don't compete with the
  // pinch for the touch.
  final _down = <int, Offset>{};
  int _mostFingers = 0;
  bool _moved = false;
  bool _tooLong = false;
  Timer? _holdTimer;
  Offset? _lastTap;
  Timer? _lastTapTimer;

  @override
  void dispose() {
    _holdTimer?.cancel();
    _lastTapTimer?.cancel();
    if (_active) widget.onEnd();
    super.dispose();
  }

  void _pointerDown(PointerDownEvent e) {
    if (_down.isEmpty) {
      _mostFingers = 0;
      _moved = false;
      _tooLong = false;
      _holdTimer?.cancel();
      _holdTimer = Timer(_tapMax, () => _tooLong = true);
    }
    _down[e.pointer] = e.localPosition;
    if (_down.length > _mostFingers) _mostFingers = _down.length;
  }

  void _pointerMove(PointerMoveEvent e) {
    final from = _down[e.pointer];
    if (from != null && (e.localPosition - from).distance > kTouchSlop) {
      _moved = true;
    }
  }

  void _pointerUp(PointerEvent e, {bool cancelled = false}) {
    final from = _down.remove(e.pointer);
    if (from == null || _down.isNotEmpty) return;
    _holdTimer?.cancel();
    // The pinch only reports an end if it was moving when the last finger
    // lifted, so the gesture ends here instead.
    if (_active) {
      _active = false;
      widget.onEnd();
    }
    final tap = !cancelled && _mostFingers == 1 && !_moved && !_tooLong;
    final last = _lastTap;
    if (!tap) {
      _forgetTap();
    } else if (last != null && (last - from).distance <= kDoubleTapSlop) {
      _forgetTap();
      widget.onDoubleTap();
    } else {
      _lastTap = from;
      _lastTapTimer?.cancel();
      _lastTapTimer = Timer(kDoubleTapTimeout, _forgetTap);
    }
  }

  void _forgetTap() {
    _lastTap = null;
    _lastTapTimer?.cancel();
  }

  void _scaleStart(ScaleStartDetails _) {
    // A finger added or lifted restarts the scale at 1; the zoom carries on
    // from where it is.
    _lastScale = 1;
    if (_active) return;
    _active = true;
    widget.onStart();
  }

  void _scaleUpdate(ScaleUpdateDetails e) {
    var zoom = 1.0;
    if (e.pointerCount > 1 && _lastScale > 0) {
      zoom = e.scale / _lastScale;
      _lastScale = e.scale;
    }
    if (e.focalPointDelta == Offset.zero && zoom == 1) return;
    widget.onUpdate(e.focalPointDelta, zoom, e.localFocalPoint);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _pointerDown,
      onPointerMove: _pointerMove,
      onPointerUp: _pointerUp,
      onPointerCancel: (e) => _pointerUp(e, cancelled: true),
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: {
          EagerScaleGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<EagerScaleGestureRecognizer>(
                () => EagerScaleGestureRecognizer(debugOwner: this),
                (r) => r
                  ..onStart = _scaleStart
                  ..onUpdate = _scaleUpdate,
              ),
        },
        child: widget.child,
      ),
    );
  }
}

/// A pinch-and-drag that wins the touch the moment a finger lands, before
/// a scrolling page around it can claim the movement.
class EagerScaleGestureRecognizer extends ScaleGestureRecognizer {
  EagerScaleGestureRecognizer({super.debugOwner});

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}
