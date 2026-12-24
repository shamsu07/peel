import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../app_state.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/peel_activity.dart';
import '../../library/sticker_record.dart';
import '../../sticker_engine/composer.dart';
import '../../sticker_engine/sticker_check.dart';
import '../../sticker_engine/whatsapp_rules.dart';
import '../sound/sound_play_button.dart';
import 'sticker_actions.dart';
import 'sticker_image.dart';

/// A finished sticker as WhatsApp shows a sound sticker: it plays silently,
/// with a muted-speaker badge; tap the badge to hear it.
///
/// Moving stickers with sound play their square video, so the picture and
/// the sound stay in step. Everything else shows the sticker itself.
class StickerPreview extends ConsumerWidget {
  const StickerPreview(this.record, {super.key, required this.size});

  final StickerRecord record;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(libraryStoreProvider).value;
    final video = record.handoffVideo;
    final src = soundSource(library, record);
    if (!MediaQuery.disableAnimationsOf(context) &&
        library != null &&
        record.kind == StickerKind.moving &&
        record.hasSound &&
        video != null) {
      return _SyncedVideoSticker(
        path: library.file(video).path,
        size: size,
        record: record,
        fallback: src == null
            ? null
            : SoundPlayButton(
                path: src.path,
                startMs: src.startMs,
                durationMs: src.durationMs,
              ),
      );
    }
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: StickerImage(record, size: size, animate: true),
          ),
          if (src != null)
            Positioned(
              left: 0,
              bottom: 0,
              child: SoundPlayButton(
                path: src.path,
                startMs: src.startMs,
                durationMs: src.durationMs,
              ),
            ),
        ],
      ),
    );
  }
}

class _SyncedVideoSticker extends StatefulWidget {
  const _SyncedVideoSticker({
    required this.path,
    required this.size,
    required this.record,
    required this.fallback,
  });

  final StickerRecord record;
  final Widget? fallback;
  final String path;
  final double size;

  @override
  State<_SyncedVideoSticker> createState() => _SyncedVideoStickerState();
}

class _SyncedVideoStickerState extends State<_SyncedVideoSticker> {
  late final VideoPlayerController _player = VideoPlayerController.file(
    File(widget.path),
    videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
  );
  bool _soundOn = false;
  bool _ready = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      await _player.initialize();
      if (!mounted) return;
      await _player.setLooping(true);
      if (!mounted) return;
      await _player.setVolume(0);
      if (!mounted) return;
      await _player.play();
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (!_ready) return;
    final on = !_soundOn;
    setState(() => _soundOn = on);
    try {
      if (on) {
        // Start from the top so the sound lines up with the moment it was
        // made for.
        await _player.seekTo(Duration.zero);
        if (!mounted || !_soundOn) return;
        await _player.setVolume(1);
        if (mounted) await _player.play();
      } else {
        await _player.setVolume(0);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _soundOn = false);
      showPeelSnack(context, 'Couldn’t play that sound. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    // The sticker's rounded corners, scaled to this size.
    final radius =
        size * VideoFrameStyle.radius / WhatsAppStickerRules.canvasPx;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: _ready
                  ? VideoPlayer(_player)
                  : StickerImage(widget.record, size: size, animate: _failed),
            ),
          ),
          Positioned(
            left: 0,
            bottom: 0,
            child: _failed
                ? widget.fallback ?? const SizedBox.shrink()
                : _ready
                ? SoundBadge(on: _soundOn, onTap: _toggle)
                : PeelBusy(
                    progress: 'Loading preview',
                    color: Theme.of(context).colorScheme.onSurface,
                    child: const SizedBox.square(dimension: 48),
                  ),
          ),
        ],
      ),
    );
  }
}
