import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';
import '../design/typography.dart';
import 'peel_press.dart';

/// A single, labelled editor tool. The icon and outline carry the state.
class ToolTile extends StatelessWidget {
  const ToolTile({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    this.selected = false,
    this.isToggle = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  /// Draws the ink outline: the tool is on or has something added.
  final bool selected;
  final bool isToggle;

  @override
  Widget build(BuildContext context) {
    void activate() {
      if (isToggle) HapticFeedback.selectionClick();
      onTap();
    }

    return Semantics(
      button: true,
      toggled: isToggle ? selected : null,
      label: label,
      onTap: activate,
      excludeSemantics: true,
      child: PeelPress(
        child: Material(
          animationDuration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 160),
          color: PeelColors.surface,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
              color: selected ? PeelColors.ink : PeelColors.surface,
              width: 1.5,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: activate,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 80),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 12, 4, 9),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 25, color: PeelColors.ink),
                    const SizedBox(height: 6),
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      style: PeelType.caption(color: PeelColors.ink).copyWith(
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
