import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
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

    final compact = MediaQuery.sizeOf(context).height < 700;
    return ExportLayout(
      heading: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const PeelHeader(),
          const SizedBox(height: 12),
          Semantics(
            header: true,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'WhatsApp isn’t\ninstalled.',
                style: PeelType.title(size: compact ? 40 : 46),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '${record == null ? 'Your stickers are' : 'Your sticker is'} safe in Peel. '
            'Install WhatsApp, then come back and tap Add to WhatsApp.',
            style: PeelType.body(),
          ),
        ],
      ),
      content: record == null
          ? const SizedBox.shrink()
          : Center(
              child: StickerImage(
                record,
                size: compact ? 80 : 178,
                animate: true,
              ),
            ),
      actions: Column(
        children: [
          if (record != null) ...[
            SaveAndShare(record),
            const SizedBox(height: 10),
          ],
          SecondaryPillButton(
            label: 'Back to my stickers',
            onPressed: () => context.go(Routes.home),
          ),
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
