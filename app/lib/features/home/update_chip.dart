import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/design/tokens.dart';
import '../../core/updates.dart';
import '../../core/widgets/common.dart';

/// "Update" pill beside Settings, shown only when the website's APK finds a
/// newer version. Tapping it downloads the new APK in the browser; opening
/// that updates Peel in place.
class UpdateChip extends ConsumerWidget {
  const UpdateChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(updateProvider).value;
    if (update == null) return const SizedBox.shrink();
    final pair = PeelPairs.butter;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Semantics(
        button: true,
        label: 'Peel ${update.version} is ready. Update',
        excludeSemantics: true,
        child: Material(
          color: pair.fill,
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () async {
              final opened = await openUpdate(update);
              if (!context.mounted) return;
              showPeelSnack(
                context,
                opened
                    ? 'Downloading Peel ${update.version}. Open it to update. Your stickers stay.'
                    : 'Couldn’t open the browser. Get it from peelsticker.fun.',
                duration: const Duration(seconds: 6),
              );
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: PeelSpace.minTouch),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.arrow_circle_down_rounded,
                      size: 20,
                      color: pair.ink,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Update',
                      style: TextStyle(
                        color: pair.ink,
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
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
