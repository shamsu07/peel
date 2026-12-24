import 'package:material_ui/material_ui.dart';

/// Compact progress cue. Reduced motion gets a still ellipsis.
class PeelActivity extends StatelessWidget {
  const PeelActivity({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => MediaQuery.disableAnimationsOf(context)
      ? Icon(Icons.more_horiz_rounded, size: 20, color: color)
      : SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(
            color: color,
            strokeWidth: 2,
            strokeCap: StrokeCap.round,
          ),
        );
}

/// Keep the resting content in the layout, even for wrapped button labels.
/// A quick operation completes during the hold without flashing an indicator.
class PeelBusy extends StatelessWidget {
  const PeelBusy({
    super.key,
    required this.progress,
    required this.color,
    required this.child,
  });

  final String? progress;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final busy = progress != null;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      liveRegion: busy,
      label: progress,
      excludeSemantics: busy,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: busy ? 1 : 0),
        duration: Duration(milliseconds: busy ? 280 : 180),
        child: child,
        builder: (context, t, content) {
          final opacity = reduced
              ? (t > .55 ? 1.0 : 0.0)
              : const Interval(.55, 1, curve: Curves.easeInOut).transform(t);
          return Stack(
            alignment: Alignment.center,
            children: [
              Opacity(opacity: 1 - opacity, child: content),
              if (opacity > 0)
                Positioned.fill(
                  child: Center(
                    child: Opacity(
                      opacity: opacity,
                      child: PeelActivity(color: color),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
