import 'package:flutter/widgets.dart';

/// Gives the surface under a finger a little spring. The inner control owns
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

  void _release(PointerEvent event) {
    if (_down?.pointer == event.pointer) setState(() => _down = null);
  }

  @override
  Widget build(BuildContext context) {
    final animate = widget.enabled && !MediaQuery.disableAnimationsOf(context);
    final pressed = animate && _down != null;
    return Listener(
      onPointerDown: (event) {
        if (animate && _down == null) setState(() => _down = event);
      },
      onPointerMove: (event) {
        if (_down case final down?) {
          if ((event.position - down.position).distance > 12) _release(event);
        }
      },
      onPointerCancel: _release,
      onPointerUp: _release,
      child: AnimatedScale(
        scale: pressed ? 0.97 : 1,
        duration: !animate
            ? Duration.zero
            : Duration(milliseconds: pressed ? 85 : 185),
        curve: pressed ? Curves.easeOutCubic : Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}
