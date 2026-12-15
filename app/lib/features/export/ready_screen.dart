import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/routing/routes.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/pill_buttons.dart';
import '../../sticker_engine/sticker_check.dart';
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

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              // The sticker sits in the optical centre of the space between
              // the title and the buttons (a touch above true centre); on
              // small screens the page scrolls instead.
              child: CustomScrollView(
                slivers: [
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        PeelSpace.gutter,
                        8,
                        PeelSpace.gutter,
                        12,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          PeelHeader(
                            close: true,
                            onBack: () => context.go(Routes.home),
                          ),
                          const SizedBox(height: 10),
                          Text('It’s ready.', style: PeelType.title(size: 54)),
                          const SizedBox(height: 12),
                          const Spacer(flex: 4),
                          Center(
                            child: Transform.rotate(
                              angle: -4 * math.pi / 180,
                              child: SizedBox.square(
                                dimension: 196,
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    StickerPreview(record, size: 196),
                                    // Copy sits on the sticker it copies;
                                    // paste it into a chat to send just this.
                                    Positioned(
                                      top: -6,
                                      right: -6,
                                      child: CopyStickerButton(record: record),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const Spacer(flex: 5),
                          const SizedBox(height: 14),
                          ReadyPill(
                            checks: [
                              'Square, 512 × 512',
                              record.kind == StickerKind.still
                                  ? 'Small enough: under 100 KB'
                                  : 'Small enough: under 500 KB',
                              if (record.kind == StickerKind.moving)
                                '10 seconds or shorter',
                              'Tagged so it shows up in search',
                            ],
                          ),
                          if (record.hasSound) ...[
                            const SizedBox(height: 14),
                            PeelNote(
                              pair: PeelPairs.butter,
                              icon: Icons.volume_up_rounded,
                              text: record.soundFile != null
                                  ? 'The sound goes in too. Tap the sticker in WhatsApp to hear it.'
                                  : 'The sound comes next. WhatsApp needs one extra step for it. We’ll walk you through.',
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                PeelSpace.gutter,
                0,
                PeelSpace.gutter,
                20,
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SecondaryPillButton(
                          label: 'Save to Photos',
                          leading: const Icon(Icons.download_rounded, size: 18),
                          onPressed: () => saveToPhotos(context, ref, record),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SecondaryPillButton(
                          label: 'Share',
                          leading: const Icon(
                            Icons.ios_share_rounded,
                            size: 18,
                          ),
                          onPressed: () => shareSticker(ref, record),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  PrimaryPillButton.whatsApp(
                    label: _sending ? 'Opening WhatsApp…' : 'Add to WhatsApp',
                    leading: const Icon(Icons.send_rounded, size: 20),
                    onPressed: _sending
                        ? null
                        : () async {
                            setState(() => _sending = true);
                            await sendToWhatsApp(context, ref, record);
                            if (mounted) setState(() => _sending = false);
                          },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
