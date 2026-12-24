import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/routing/routes.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/pill_buttons.dart';
import 'export_layout.dart';
import 'sticker_actions.dart';
import 'sticker_image.dart';

/// Shown when WhatsApp isn't installed (canvas: Ready · WhatsApp not
/// installed). The sticker is safe; offer the other ways out.
class NoWhatsAppScreen extends ConsumerWidget {
  const NoWhatsAppScreen({super.key, this.id});

  final String? id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final record = id == null
        ? null
        : (ref.watch(libraryProvider).value ?? const [])
              .where((r) => r.id == id)
              .firstOrNull;

    return ExportLayout(
      heading: const PeelHeader(),
      content: ExportResult(
        sticker: record == null
            ? null
            : (size) => StickerImage(record, size: size, animate: true),
        title: 'WhatsApp isn’t installed',
        detail: Text(
          '${record == null ? 'Your stickers are' : 'Your sticker is'} safe in Peel. '
          'Install WhatsApp, then come back to add ${record == null ? 'them' : 'it'}.',
          textAlign: TextAlign.center,
          style: PeelType.body(),
        ),
      ),
      actions: Column(
        children: [
          TextButton(
            onPressed: () => context.go(Routes.home),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, PeelSpace.minTouch),
              foregroundColor: PeelColors.ink,
              textStyle: PeelType.label().copyWith(fontWeight: FontWeight.w600),
            ),
            child: const Text(
              'Back to my stickers',
              textAlign: TextAlign.center,
            ),
          ),
          if (record != null) ...[
            const SizedBox(height: 10),
            SaveAndShare(record),
          ],
        ],
      ),
      primary: PrimaryPillButton.whatsApp(
        label: 'Get WhatsApp',
        leading: const Icon(Icons.open_in_new_rounded, size: 20),
        onPressed: () => openWhatsApp(context, ref, store: true),
      ),
    );
  }
}
