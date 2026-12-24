import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';
import '../design/typography.dart';

class SegmentOption<T> {
  const SegmentOption(this.value, this.label);

  final T value;
  final String label;
}

/// The thumb follows the selection. Large type can turn the row into a list
/// so even the longest option stays legible.
class PeelSegmented<T> extends StatelessWidget {
  const PeelSegmented({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    required this.semanticLabel,
  }) : assert(options.length > 1);

  final List<SegmentOption<T>> options;
  final T selected;
  final ValueChanged<T> onChanged;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final selectedIndex = options.indexWhere((o) => o.value == selected);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 210);
    final size = MediaQuery.textScalerOf(context).scale(16);
    return Semantics(
      label: semanticLabel,
      container: true,
      explicitChildNodes: true,
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: ShapeDecoration(
          color: PeelColors.track,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(PeelRadii.control),
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final stack = constraints.maxWidth / options.length < size * 4.9;
            final thumb = DecoratedBox(
              decoration: ShapeDecoration(
                color: PeelColors.dark
                    ? const Color(0xFF51515D)
                    : PeelColors.surface,
                shadows: const [
                  BoxShadow(
                    color: Color(0x15111113),
                    blurRadius: 5,
                    offset: Offset(0, 2),
                  ),
                ],
                shape: RoundedSuperellipseBorder(
                  side: BorderSide(
                    color: PeelColors.ink.withValues(alpha: 0.04),
                  ),
                  borderRadius: BorderRadius.circular(PeelRadii.segment),
                ),
              ),
            );
            if (stack) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final option in options)
                    Stack(
                      children: [
                        if (option.value == selected)
                          Positioned.fill(child: thumb),
                        _segment(option),
                      ],
                    ),
                ],
              );
            }
            return Stack(
              children: [
                if (selectedIndex >= 0)
                  Positioned.fill(
                    child: AnimatedAlign(
                      alignment: AlignmentDirectional(
                        2 * selectedIndex / (options.length - 1) - 1,
                        0,
                      ),
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      child: FractionallySizedBox(
                        widthFactor: 1 / options.length,
                        heightFactor: 1,
                        child: thumb,
                      ),
                    ),
                  ),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final option in options)
                        Expanded(child: _segment(option)),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _segment(SegmentOption<T> option) {
    final active = option.value == selected;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      selected: active,
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(PeelRadii.segment),
          onTap: active
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  onChanged(option.value);
                },
          child: Container(
            constraints: const BoxConstraints(minHeight: PeelSpace.minTouch),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Text(
              option.label,
              textAlign: TextAlign.center,
              style:
                  PeelType.button(
                    color: active ? PeelColors.ink : PeelColors.mutedStrong,
                  ).copyWith(
                    fontSize: 16,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                  ),
            ),
          ),
        ),
      ),
    );
  }
}
