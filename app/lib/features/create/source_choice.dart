import 'package:material_ui/material_ui.dart';

import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/widgets/peel_activity.dart';
import '../../core/widgets/peel_press.dart';

/// A source in either picker. Only the title is visible, while VoiceOver
/// can still describe the result of choosing this option.
class SourceChoice extends StatelessWidget {
  const SourceChoice({
    super.key,
    required this.title,
    required this.hint,
    required this.leading,
    required this.onTap,
    this.last = false,
    this.progress,
  });

  final String title;
  final String hint;
  final Widget leading;
  final VoidCallback? onTap;
  final bool last;
  final String? progress;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: title,
      hint: progress ?? hint,
      liveRegion: progress != null,
      button: true,
      enabled: onTap != null,
      excludeSemantics: true,
      onTap: onTap,
      child: PeelPress(
        enabled: onTap != null,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(PeelRadii.control),
          child: Row(
            children: [
              SizedBox.square(dimension: 56, child: Center(child: leading)),
              const SizedBox(width: 14),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  decoration: BoxDecoration(
                    border: last
                        ? null
                        : Border(
                            bottom: BorderSide(
                              color: PeelColors.hairline,
                              width: 0,
                            ),
                          ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: PeelType.label().copyWith(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      PeelBusy(
                        progress: progress,
                        color: PeelColors.ink,
                        child: Icon(
                          Icons.chevron_right_rounded,
                          color: PeelColors.muted,
                          size: 22,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
