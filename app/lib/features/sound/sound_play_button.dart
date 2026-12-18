import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/design/tokens.dart';
import '../../core/widgets/common.dart';
import 'preview_player.dart';

/// WhatsApp's sound-sticker control: a small dark round badge with a muted
/// speaker. Tap it to hear the sound; it shows a speaker with waves while
/// the sound plays and goes back to muted when it stops.
class SoundBadge extends StatelessWidget {
  const SoundBadge({
    super.key,
    required this.on,
    required this.onTap,
    this.size = 40,
  });

  /// True while the sound is playing.
  final bool on;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      toggled: on,
      label: on ? 'Mute sound' : 'Play sound',
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkResponse(
          onTap: onTap,
          containedInkWell: true,
          customBorder: const CircleBorder(),
          child: SizedBox.square(
            dimension: math.max(size, PeelSpace.minTouch),
            child: Center(
              child: AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 150),
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: on ? PeelPairs.butter.fill : const Color(0xD9111113),
                  border: Border.all(color: const Color(0x66FFFFFF)),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  on ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                  size: size * 0.52,
                  color: on ? PeelPairs.butter.ink : PeelColors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A [SoundBadge] that plays an audio file (or a video's sound track).
class SoundPlayButton extends StatefulWidget {
  const SoundPlayButton({
    super.key,
    required this.path,
    this.startMs = 0,
    required this.durationMs,
    this.size = 40,
    this.autoplay = false,
  });

  /// An audio file, or a video whose soundtrack is played.
  final String path;
  final int startMs;
  final int durationMs;
  final double size;
  final bool autoplay;

  @override
  State<SoundPlayButton> createState() => _SoundPlayButtonState();
}

class _SoundPlayButtonState extends State<SoundPlayButton> {
  final _player = PreviewPlayer();

  @override
  void initState() {
    super.initState();
    if (widget.autoplay) _toggle();
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    try {
      await _player.toggle(widget.path, widget.startMs, widget.durationMs);
    } catch (_) {
      if (mounted) {
        showPeelSnack(context, 'Couldn’t play that sound. Try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _player,
    builder: (_, playing, _) =>
        SoundBadge(on: playing, onTap: _toggle, size: widget.size),
  );
}
