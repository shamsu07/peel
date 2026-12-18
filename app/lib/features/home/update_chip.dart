import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/updates.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/peel_press.dart';

/// Website builds can offer an APK update beside Settings.
class UpdateChip extends ConsumerWidget {
  const UpdateChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(updateProvider).value;
    if (update == null) return const SizedBox.shrink();
    const pair = PeelPairs.butter;
    Future<void> download() async {
      final opened = await openUpdate(update);
      if (!context.mounted) return;
      showPeelSnack(
        context,
        opened
            ? 'Downloading Peel ${update.version}. Open it to update. Your stickers stay.'
            : 'Couldn’t open the browser. Get it from peelsticker.fun.',
        duration: const Duration(seconds: 6),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact =
              constraints.maxWidth <
              54 + MediaQuery.textScalerOf(context).scale(54);
          final icon = Icon(
            Icons.arrow_circle_down_rounded,
            size: 20,
            color: pair.ink,
          );
          return Semantics(
            button: true,
            label: 'Peel ${update.version} is ready. Update',
            excludeSemantics: true,
            onTap: download,
            child: PeelPress(
              child: Material(
                color: pair.fill,
                shape: const StadiumBorder(),
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: download,
                  child: compact
                      ? Tooltip(
                          message: 'Update Peel',
                          child: SizedBox.square(
                            dimension: PeelSpace.minTouch,
                            child: icon,
                          ),
                        )
                      : Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              minHeight: PeelSpace.minTouch,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                icon,
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    'Update',
                                    style: PeelType.label(color: pair.ink)
                                        .copyWith(fontSize: 15),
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
        },
      ),
    );
  }
}
