import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/routing/routes.dart';
import '../../core/widgets/common.dart';
import '../../create/drafts.dart';
import '../../sticker_engine/whatsapp_rules.dart';
import 'source_art.dart';
import 'source_choice.dart';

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

enum _CreateSource {
  photo(StickerSourceArt.photo, 'Choose a photo', 'Remove the background'),
  video(StickerSourceArt.video, 'Choose a video', 'Trim to 10 seconds'),
  camera(StickerSourceArt.camera, 'Camera', 'Take a new photo');

  const _CreateSource(this.art, this.title, this.hint);
  final StickerSourceArt art;
  final String title;
  final String hint;
}

/// Return the choice first so repeated taps cannot launch two pickers or
/// pop the underlying screen during the closing animation.
Future<void> showCreateSheet(
  BuildContext context,
  WidgetRef ref, {
  bool forSound = false,
}) async {
  final source = await showPeelSheet<_CreateSource>(
    context,
    (sheet) => PeelSheet(
      title: forSound ? 'Sound sticker' : 'New sticker',
      subtitle: forSound ? 'Tap Add sound in the editor.' : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final item in _CreateSource.values)
            SourceChoice(
              title: item.title,
              hint: item.hint,
              leading: SourceArt(item.art),
              last: item == _CreateSource.values.last,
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
    case _CreateSource.photo:
      await startPhoto(context, ImageSource.gallery);
    case _CreateSource.video:
      await startVideo(context, ref);
    case _CreateSource.camera:
      await startPhoto(context, ImageSource.camera);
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
