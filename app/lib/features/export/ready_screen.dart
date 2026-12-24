import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/typography.dart';
import '../../core/routing/routes.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/pill_buttons.dart';
import '../../sticker_engine/sticker_check.dart';
import 'export_layout.dart';
import 'sound_note.dart';
import 'sticker_actions.dart';
import 'copy_sticker_button.dart';
import 'sticker_preview.dart';

/// A newly saved sticker, ready to preview or share.
class ReadyScreen extends ConsumerStatefulWidget {
  const ReadyScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<ReadyScreen> createState() => _ReadyScreenState();
}

class _ReadyScreenState extends ConsumerState<ReadyScreen> {
  bool _sending = false;

  @override
  Widget build(BuildContext context) {
    final records = ref.watch(libraryProvider).value ?? const [];
    final record = records.where((r) => r.id == widget.id).firstOrNull;
    if (record == null) return const Scaffold(body: SizedBox());

    final packId = record.packIdentifier;
    final pack = packId == null
        ? null
        : ref.watch(stickerPackProvider(packId)).value;
    final update = pack?.everSent == true;
    return ExportLayout(
      heading: PeelHeader(
        close: true,
        onBack: () => context.go(Routes.home),
        trailing: CopyStickerButton(record: record),
      ),
      content: ExportResult(
        sticker: (size) => StickerPreview(record, size: size),
        animate: true,
        title: 'Saved in Peel',
        detail: Column(
          children: [
            ReadyPill(
              checks: [
                '512 × 512 square',
                record.kind == StickerKind.still
                    ? 'Under 100 KB'
                    : 'Under 500 KB',
                if (record.kind == StickerKind.moving) '10 seconds or shorter',
                'Tagged for search',
              ],
            ),
            if (record.hasSound) StickerSoundNote(record: record),
          ],
        ),
      ),
      actions: Column(
        children: [
          SaveAndShare(record),
          if (update)
            Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 4),
              child: Text(
                Theme.of(context).platform == TargetPlatform.iOS
                    ? 'WhatsApp will add a new copy of “${pack!.name}”.'
                    : 'If WhatsApp still shows the old sticker, add “${pack!.name}” again.',
                style: PeelType.body().copyWith(fontSize: 16),
                textAlign: TextAlign.center,
              ),
            ),
        ],
      ),
      primary: PrimaryPillButton.whatsApp(
        label: _sending
            ? 'Preparing…'
            : update
            ? 'Send updated pack'
            : 'Add to WhatsApp',
        leading: Icon(
          _sending ? Icons.hourglass_top_rounded : Icons.add_rounded,
          size: 20,
        ),
        onPressed: _sending
            ? null
            : () async {
                setState(() => _sending = true);
                try {
                  await sendToWhatsApp(context, ref, record, again: update);
                } finally {
                  if (mounted) setState(() => _sending = false);
                }
              },
      ),
    );
  }
}
