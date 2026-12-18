import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/routing/routes.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/peel_press.dart';
import '../../create/drafts.dart';
import '../../sticker_engine/whatsapp_rules.dart';
import 'source_art.dart';

final _picker = ImagePicker();

/// Picks a photo (gallery or camera) and opens the Peeling screen.
Future<void> startPhoto(BuildContext context, ImageSource source) async {
  try {
    final picked = await _picker.pickImage(
      source: source,
      maxWidth: 2048,
      maxHeight: 2048,
      requestFullMetadata: false,
    );
    if (picked == null || !context.mounted) return;
    await context.push(Routes.peeling, extra: picked.path);
  } catch (e) {
    if (context.mounted) {
      showPeelSnack(
        context,
        source == ImageSource.camera
            ? 'Couldn’t open the camera. Check Peel can use it in Settings.'
            : 'Couldn’t open your photos. Check Peel can see them in Settings.',
      );
    }
  }
}

/// Picks a video and opens the video editor.
Future<void> startVideo(BuildContext context, WidgetRef ref) async {
  try {
    final picked = await _picker.pickVideo(source: ImageSource.gallery);
    if (picked == null || !context.mounted) return;
    final info = await ref.read(nativeProvider).videoInfo(picked.path);
    if (!context.mounted) return;
    if (info.durationMs <= 0 || info.width <= 0 || info.height <= 0) {
      if (context.mounted) {
        showPeelSnack(context, 'That video can’t be read. Try another one.');
      }
      return;
    }
    final max = WhatsAppStickerRules.maxAnimationDuration.inMilliseconds;
    ref
        .read(videoDraftProvider.notifier)
        .start(
          VideoDraft(
            path: picked.path,
            info: info,
            startMs: 0,
            lengthMs: math.min(info.durationMs, max),
            crop: centeredCrop(info),
          ),
        );
    if (context.mounted) await context.push(Routes.video);
  } catch (e) {
    if (context.mounted) {
      showPeelSnack(context, 'Couldn’t open that video. Try another one.');
    }
  }
}

/// Return the choice first so repeated taps cannot launch two pickers or
/// pop the underlying screen during the closing animation.
Future<void> showCreateSheet(
  BuildContext context,
  WidgetRef ref, {
  bool forSound = false,
}) async {
  final source = await showPeelSheet<StickerSourceArt>(
    context,
    (sheet) => PeelSheet(
      title: forSound ? 'Stickers with sound.' : 'New sticker.',
      subtitle: forSound
          ? 'Pick a photo or video, then tap Add sound in the editor.'
          : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final item in StickerSourceArt.values)
            _SourceRow(
              source: item,
              onTap: () {
                if (ModalRoute.of(sheet)?.isCurrent == true) {
                  Navigator.of(sheet).pop(item);
                }
              },
            ),
        ],
      ),
    ),
  );
  if (!context.mounted || source == null) return;
  switch (source) {
    case StickerSourceArt.photo:
      await startPhoto(context, ImageSource.gallery);
    case StickerSourceArt.video:
      await startVideo(context, ref);
    case StickerSourceArt.camera:
      await startPhoto(context, ImageSource.camera);
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({required this.source, required this.onTap});
  final StickerSourceArt source;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (title, hint) = switch (source) {
      StickerSourceArt.photo => ('Choose a photo', 'Remove the background'),
      StickerSourceArt.video => ('Choose a video', 'Clips up to 10 seconds'),
      StickerSourceArt.camera => ('Camera', 'Take a new photo'),
    };
    return Semantics(
      button: true,
      label: '$title. $hint',
      onTap: onTap,
      excludeSemantics: true,
      child: PeelPress(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Row(
            children: [
              SourceArt(source),
              const SizedBox(width: 14),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: source == StickerSourceArt.camera
                        ? null
                        : Border(
                            bottom: BorderSide(
                              color: PeelColors.hairline,
                              width: 0,
                            ),
                          ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                style: PeelType.label().copyWith(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                hint,
                                style: PeelType.caption().copyWith(
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: PeelColors.muted,
                          size: 22,
                        ),
                      ],
                    ),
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

/// Opens the New sticker sheet over [child] once it's on screen, e.g. Home
/// after "Make another".
class OpensNewSticker extends ConsumerStatefulWidget {
  const OpensNewSticker({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<OpensNewSticker> createState() => _OpensNewStickerState();
}

class _OpensNewStickerState extends ConsumerState<OpensNewSticker> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) showCreateSheet(context, ref);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
