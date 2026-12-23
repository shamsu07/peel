import 'dart:io';
import 'dart:math' as math;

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

/// "It’s ready." (canvas: Ready).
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
    final compact = MediaQuery.sizeOf(context).height < 700;
    final size = compact ? 146.0 : 204.0;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return ExportLayout(
      heading: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PeelHeader(close: true, onBack: () => context.go(Routes.home)),
          const SizedBox(height: 8),
          Semantics(
            header: true,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'It’s ready.',
                style: PeelType.title(size: compact ? 42 : 54),
              ),
            ),
          ),
        ],
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: reduceMotion ? 1 : 0, end: 1),
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 380),
              curve: Curves.easeOutBack,
              builder: (context, t, child) => Transform.rotate(
                angle: (-11 + 7 * t) * math.pi / 180,
                child: Transform.scale(scale: 0.86 + 0.14 * t, child: child),
              ),
              child: SizedBox.square(
                dimension: size,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    StickerPreview(record, size: size),
                    // Copy sits on the sticker it copies;
                    // paste it into a chat to send just this.
                    Positioned(
                      top: 0,
                      right: 0,
                      child: CopyStickerButton(record: record),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          ReadyPill(
            checks: [
              'Square, 512 × 512',
              record.kind == StickerKind.still
                  ? 'Small enough: under 100 KB'
                  : 'Small enough: under 500 KB',
              if (record.kind == StickerKind.moving) '10 seconds or shorter',
              'Tagged so it shows up in search',
            ],
          ),
          if (record.hasSound) StickerSoundNote(record: record),
          if (update)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                Platform.isIOS
                    ? 'Saved in ${pack!.name}. Sending it to WhatsApp adds a new copy of the pack.'
                    : 'Saved in ${pack!.name}. If WhatsApp still shows the old sticker, add the pack again.',
                style: PeelType.caption(),
                textAlign: TextAlign.center,
              ),
            ),
        ],
      ),
      actions: SaveAndShare(record),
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
