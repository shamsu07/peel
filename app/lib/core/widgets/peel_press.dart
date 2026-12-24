import 'package:flutter/widgets.dart';

/// A small, reversible press without overshoot. The inner control owns
/// the tap, focus and semantics. Scrolling cancels the effect straight away.
class PeelPress extends StatefulWidget {
  const PeelPress({super.key, required this.child, this.enabled = true});

  final Widget child;
  final bool enabled;

  @override
  State<PeelPress> createState() => _PeelPressState();
}

class _PeelPressState extends State<PeelPress> {
  PointerDownEvent? _down;

  @override
  void didUpdateWidget(PeelPress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _down = null;
  }

  void _release(PointerEvent event) {
    if (_down?.pointer == event.pointer) setState(() => _down = null);
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final enabled = widget.enabled && !reduced;
    final pressed = enabled && _down != null;
    return Listener(
      onPointerDown: (event) {
        if (enabled && _down == null) setState(() => _down = event);
      },
      onPointerMove: (event) {
        if (_down case final down?) {
          if ((event.position - down.position).distance > 12) _release(event);
        }
      },
      onPointerCancel: _release,
      onPointerUp: _release,
      child: AnimatedScale(
        scale: pressed ? 0.982 : 1,
        duration: reduced
            ? Duration.zero
            : Duration(milliseconds: pressed ? 80 : 150),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}
