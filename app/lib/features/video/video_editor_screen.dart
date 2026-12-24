import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel_native/peel_native.dart';
import 'package:video_player/video_player.dart' hide Caption;

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/routing/routes.dart';
import '../../core/widgets/framing_gestures.dart';
import '../../core/widgets/peel_activity.dart';
import '../../core/widgets/peel_segmented.dart';
import '../../core/widgets/pill_buttons.dart';
import '../../create/drafts.dart';
import '../../library/sticker_record.dart';
import '../../sticker_engine/caption.dart';
import '../../sticker_engine/background.dart';
import '../../sticker_engine/compressor.dart';
import '../../sticker_engine/whatsapp_rules.dart';
import '../create/editor_scaffold.dart';
import '../sound/sound_sheet.dart';
import '../sound/sound_trimmer.dart';

/// Video sticker editor (canvas: Video sticker).
class VideoEditorScreen extends ConsumerStatefulWidget {
  const VideoEditorScreen({super.key});

  @override
  ConsumerState<VideoEditorScreen> createState() => _VideoEditorScreenState();
}

class _VideoEditorScreenState extends ConsumerState<VideoEditorScreen> {
  VideoPlayerController? _player;
  late final VideoDraft? _initial;
  late final VideoDraftNotifier _drafts;

  /// Plays "Your sound" in step with the preview.
  final _voice = AudioPlayer();
  (String, int, int)? _voiceClip;
  int _voiceRequest = 0;
  bool _wasPlaying = false;

  /// Silences the preview only; the sticker keeps its sound.
  bool _previewMuted = false;
  final _thumbs = <Uint8List?>[for (var i = 0; i < 10; i++) null];
  (int, bool)? _beforeShorten;
  bool _previewFailed = false;
  bool _saving = false;

  static const _minMs = 500;
  int get _maxMs => WhatsAppStickerRules.maxAnimationDuration.inMilliseconds;

  @override
  void initState() {
    super.initState();
    _drafts = ref.read(videoDraftProvider.notifier);
    final d = _initial = ref.read(videoDraftProvider);
    if (d == null) return;
    if (d.caption != null) {
      Caption.ensureFontsLoaded().then((_) {
        if (mounted) setState(() {});
      });
    }
    final player = VideoPlayerController.file(File(d.path));
    _player = player;
    _initializePlayer(player);
    _loadThumbs(d);
  }

  Future<void> _initializePlayer(VideoPlayerController player) async {
    try {
      await player.initialize();
      if (!mounted) return;
      final draft = ref.read(videoDraftProvider);
      if (draft == null) return;
      _applyPreviewVolume(draft.soundMode);
      await player.seekTo(Duration(milliseconds: draft.startMs));
      if (!mounted) return;
      player.addListener(_onTick);
      if (ModalRoute.isCurrentOf(context) == true &&
          !MediaQuery.disableAnimationsOf(context)) {
        await player.play();
      }
    } catch (_) {
      if (mounted) setState(() => _previewFailed = true);
    }
  }

  Future<void> _loadThumbs(VideoDraft d) async {
    final native = ref.read(nativeProvider);
    for (var i = 0; i < _thumbs.length; i++) {
      final t = (d.info.durationMs * (i + 0.5) / _thumbs.length).round();
      try {
        final bytes = await native.videoThumbnail(d.path, t, 160);
        if (!mounted) return;
        setState(() => _thumbs[i] = bytes);
      } catch (_) {
        if (!mounted) return;
      }
    }
  }

  /// True once "Your sound" has played its whole length.
  bool _voiceFinished(VideoDraft d) {
    final sound = d.newSound;
    if (sound == null) return true;
    return !_voice.playing ||
        _voice.processingState == ProcessingState.completed ||
        _voice.position.inMilliseconds >= d.soundMs - 40;
  }

  void _onTick() {
    final p = _player;
    if (p == null || !p.value.isInitialized) return;
    // Stop "Your sound" where the sticker's sound ends.
    final d = ref.read(videoDraftProvider);
    if (d != null &&
        d.soundMode == VideoSoundMode.replace &&
        d.newSound != null &&
        _voice.playing &&
        _voice.position.inMilliseconds >= d.soundMs) {
      _voice.pause();
    }
    if ((p.value.isPlaying || p.value.isCompleted) && _loop(p)) {
      _wasPlaying = true;
      return;
    }
    final playing = p.value.isPlaying;
    if (playing && !_wasPlaying) {
      _restartVoice();
    } else if (!playing && _wasPlaying) {
      _voice.pause();
    }
    _wasPlaying = playing;
  }

  bool _jumping = false;

  /// Plays only the trimmed part, over and over, with "Your sound" starting
  /// again from the top each time. True when it jumped back.
  bool _loop(VideoPlayerController p) {
    final d = ref.read(videoDraftProvider);
    if (d == null || _jumping) return _jumping;
    final end = Duration(milliseconds: d.startMs + d.lengthMs);
    final atClipEnd =
        p.value.duration > Duration.zero &&
        p.value.position >= p.value.duration - const Duration(milliseconds: 60);
    if (p.value.position >= end ||
        atClipEnd ||
        p.value.position < Duration(milliseconds: d.startMs - 200)) {
      _jumping = true;
      () async {
        try {
          await p.seekTo(Duration(milliseconds: d.startMs));
          if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
          // A trim that runs to the very end of the video stops the player.
          if (atClipEnd) await p.play();
        } finally {
          _jumping = false;
        }
        if (!mounted) return;
        // A sound longer than the clip plays on while the clip loops (as
        // WhatsApp does); it starts again only once it has finished.
        if (!d.clipLoopsUnderSound || _voiceFinished(d)) {
          await _restartVoice(fromStart: true);
        }
      }();
      return true;
    }
    return false;
  }

  /// Starts "Your sound" at the point that matches the preview (or stops it
  /// when another sound option is chosen).
  Future<void> _restartVoice({bool fromStart = false}) async {
    final request = ++_voiceRequest;
    final d = ref.read(videoDraftProvider);
    final p = _player;
    final sound = d?.soundMode == VideoSoundMode.replace ? d?.newSound : null;
    final path = sound?.path;
    if (d == null || p == null || sound == null || path == null) {
      await _voice.pause();
      return;
    }
    try {
      // Bound playback in the audio player. Polling the video clock alone
      // can play past a short selection, especially during a seek.
      await _voice.pause();
      if (!mounted || request != _voiceRequest) return;
      final clip = (path, sound.startMs, d.soundMs);
      if (_voiceClip != clip) {
        _voiceClip = null;
        await _voice.setFilePath(path);
        if (!mounted || request != _voiceRequest) return;
        await _voice.setClip(
          start: Duration(milliseconds: sound.startMs),
          end: Duration(milliseconds: sound.startMs + d.soundMs),
        );
        if (!mounted || request != _voiceRequest) return;
        _voiceClip = clip;
      }
      var offset = fromStart
          ? 0
          : math.max(0, p.value.position.inMilliseconds - d.startMs);
      if (offset >= d.lengthMs) offset = 0;
      if (offset >= d.soundMs) return;
      await _voice.seek(Duration(milliseconds: offset));
      if (mounted && request == _voiceRequest && p.value.isPlaying) {
        _voice.play();
      }
    } catch (_) {
      if (request == _voiceRequest) _voiceClip = null;
    }
  }

  /// The clip's own sound plays only in Original; Your sound plays on its
  /// own player. Muting the preview silences both.
  void _applyPreviewVolume(VideoSoundMode mode) {
    final on = !_previewMuted;
    _player?.setVolume(on && mode == VideoSoundMode.original ? 1 : 0);
    _voice.setVolume(on ? 1 : 0);
  }

  static final _noPlayer = ValueNotifier(VideoPlayerValue.uninitialized());

  @override
  void dispose() {
    _voiceSettle?.cancel();
    _player?.removeListener(_onTick);
    _player?.dispose();
    _voice.dispose();
    Future.microtask(_drafts.clear);
    super.dispose();
  }

  // Trim drags fire many times a second: seek at most one at a time (the
  // latest position wins) and restart the sound once the drag settles.
  bool _seeking = false;
  int? _pendingSeekMs;
  Timer? _voiceSettle;

  void _update(VideoDraft Function(VideoDraft) change, {bool seek = false}) {
    ref.read(videoDraftProvider.notifier).update(change);
    if (!seek) return;
    _pendingSeekMs = ref.read(videoDraftProvider)!.startMs;
    if (!_seeking) _seekLatest();
    _voiceSettle?.cancel();
    _voiceSettle = Timer(const Duration(milliseconds: 250), _restartVoice);
  }

  Future<void> _seekLatest() async {
    _seeking = true;
    while (_pendingSeekMs != null && mounted) {
      final ms = _pendingSeekMs!;
      _pendingSeekMs = null;
      await _player?.seekTo(Duration(milliseconds: ms));
    }
    _seeking = false;
  }

  /// Asks for a new sound, or with [edit] opens the current one in the
  /// trimmer again.
  Future<void> _newSound(
    VideoDraft d, {
    SoundStart start = SoundStart.choose,
    bool edit = false,
  }) async {
    // Silence the preview while the sound sheet is open, so a recording
    // doesn't pick up the clip's own sound.
    final wasPlaying = _player?.value.isPlaying ?? false;
    await _player?.pause();
    await _voice.pause();
    if (!mounted) return;
    final sound = await showSoundSheet(
      context,
      current: edit ? d.newSound : null,
      clipLengthMs: d.lengthMs,
      start: start,
    );
    if (!mounted) return;
    if (sound == null) {
      if (wasPlaying) await _player?.play();
      return;
    }
    _beforeShorten = null;
    // The clip follows the new sound's length unless the user turned that
    // off.
    _update((d) {
      final next = d.copyWith(
        soundMode: VideoSoundMode.replace,
        newSound: sound,
      );
      return next.fitToSound ? next.fittedToSound() : next;
    });
    _player?.setVolume(0);
    // Play the new sound from the top of the clip.
    final now = ref.read(videoDraftProvider)!;
    await _player?.seekTo(Duration(milliseconds: now.startMs));
    if (mounted) await _player?.play();
  }

  Future<void> _save({bool asCopy = false}) async {
    if (_saving) return;
    _saving = true;
    try {
      await _player?.pause();
      await _voice.pause();
      if (mounted) await context.push(Routes.making, extra: asCopy);
    } finally {
      _saving = false;
    }
  }

  Future<void> _text() async {
    final wasPlaying = _player?.value.isPlaying ?? false;
    await _player?.pause();
    if (!mounted) return;
    await context.push(Routes.videoText);
    if (wasPlaying && mounted) await _player?.play();
  }

  void _resetCrop(VideoDraft d) {
    final center = centeredCrop(d.info);
    if (d.crop == center) return;
    HapticFeedback.selectionClick();
    _update((d) => d.copyWith(crop: center));
  }

  @override
  Widget build(BuildContext context) {
    final d = ref.watch(videoDraftProvider);
    if (d == null) return const Scaffold(body: SizedBox());
    final quality = expectedQuality(Duration(milliseconds: d.lengthMs));
    final player = _player;
    final original = d.info.hasAudio;
    final mode = !original && d.soundMode == VideoSoundMode.original
        ? VideoSoundMode.mute
        : d.soundMode;
    final centred = d.crop == centeredCrop(d.info);
    final editing = d.editing != null;
    return EditorScaffold(
      title: editing ? 'Edit sticker' : 'Video sticker',
      trailing: centred
          ? null
          : RoundIconButton(
              tooltip: 'Reset framing',
              icon: Icons.center_focus_strong_rounded,
              onPressed: () => _resetCrop(d),
            ),
      action: editing ? 'Save changes' : 'Save sticker',
      onCommit: _save,
      onSaveCopy: editing ? () => _save(asCopy: true) : null,
      discardTitle: editing ? 'Discard changes?' : 'Discard this sticker?',
      dirty:
          d.recovered ||
          (editing
              ? d.crop != _initial?.crop ||
                    d.caption != _initial?.caption ||
                    d.newSound != _initial?.newSound ||
                    d.startMs != _initial?.startMs ||
                    d.lengthMs != _initial?.lengthMs ||
                    d.soundMode != _initial?.soundMode ||
                    d.fitToSound != _initial?.fitToSound
              : !centred ||
                    d.caption != null ||
                    d.newSound != null ||
                    d.startMs != 0 ||
                    d.lengthMs != math.min(d.info.durationMs, _maxMs) ||
                    (original && mode != VideoSoundMode.original)),
      body: (context, box) {
        final side = math.min(
          box.maxWidth,
          (box.maxHeight - 306).clamp(192.0, 420.0),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Semantics(
                image: true,
                label: editing ? 'Saved video clip' : 'Video preview',
                hint: 'Pinch to zoom, drag to move, double-tap to reset.',
                child: _CropPreview(
                  side: side,
                  draft: d,
                  player: player,
                  failed: _previewFailed,
                  onPan: (crop) => _update((d) => d.copyWith(crop: crop)),
                  onReset: () => _resetCrop(d),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                if (box.maxWidth - (d.sound == null ? 56 : 112) <
                    MediaQuery.textScalerOf(context).scale(15) * 4.5 + 54)
                  RoundIconButton(
                    tooltip: d.caption == null ? 'Add text' : 'Edit text',
                    icon: Icons.text_fields_rounded,
                    onPressed: _text,
                  )
                else
                  Expanded(
                    child: SecondaryPillButton(
                      label: d.caption == null ? 'Add text' : 'Edit text',
                      leading: const Icon(Icons.text_fields_rounded, size: 20),
                      onPressed: _text,
                    ),
                  ),
                if (d.sound != null) ...[
                  const SizedBox(width: 8),
                  RoundIconButton(
                    tooltip: _previewMuted ? 'Unmute preview' : 'Mute preview',
                    icon: _previewMuted
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded,
                    onPressed: () {
                      setState(() => _previewMuted = !_previewMuted);
                      _applyPreviewVolume(d.soundMode);
                    },
                  ),
                ],
                const SizedBox(width: 8),
                ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: player ?? _noPlayer,
                  builder: (context, value, _) => RoundIconButton(
                    tooltip: value.isPlaying ? 'Pause preview' : 'Play preview',
                    icon: value.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    onPressed: !value.isInitialized
                        ? null
                        : value.isPlaying
                        ? player?.pause
                        : player?.play,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: player ?? _noPlayer,
              builder: (context, value, _) => SoundTrimmer(
                totalMs: d.info.durationMs,
                startMs: d.startMs,
                lengthMs: d.lengthMs,
                minMs: _minMs,
                maxMs: _maxMs,
                frames: _thumbs,
                playheadMs: value.isInitialized
                    ? value.position.inMilliseconds
                    : null,
                onChanged: (start, length) {
                  _beforeShorten = null;
                  _update(
                    (d) => d.copyWith(
                      startMs: start,
                      lengthMs: length,
                      fitToSound: length == d.lengthMs ? null : false,
                    ),
                    seek: true,
                  );
                },
              ),
            ),
            const SizedBox(height: 6),
            _QualityRow(
              quality: quality,
              shortened: _beforeShorten != null,
              onToggle: () {
                final old = _beforeShorten;
                _beforeShorten = old == null
                    ? (d.lengthMs, d.fitToSound)
                    : null;
                _update(
                  (d) => d.copyWith(
                    lengthMs: old?.$1 ?? 4000,
                    fitToSound: old?.$2 ?? false,
                  ),
                  seek: true,
                );
              },
            ),
            const SizedBox(height: 14),
            PeelSegmented<VideoSoundMode>(
              semanticLabel: 'Sticker sound',
              options: [
                if (original)
                  const SegmentOption(VideoSoundMode.original, 'Original'),
                SegmentOption(
                  VideoSoundMode.replace,
                  d.newSound == null ? 'Add sound' : 'Your sound',
                ),
                const SegmentOption(VideoSoundMode.mute, 'No sound'),
              ],
              selected: mode,
              onChanged: (m) {
                if (m == VideoSoundMode.replace && d.newSound == null) {
                  _newSound(d);
                  return;
                }
                _update((d) => d.copyWith(soundMode: m));
                _applyPreviewVolume(m);
                _restartVoice();
              },
            ),
            if (mode == VideoSoundMode.replace) ...[
              const SizedBox(height: 12),
              _SoundPanel(
                draft: d,
                onRecordAgain: () => _newSound(d, start: SoundStart.record),
                onTrim: () => _newSound(d, edit: true),
                onPickFile: () => _newSound(
                  d,
                  start: switch (d.newSound?.origin) {
                    SoundOrigin.file => SoundStart.file,
                    SoundOrigin.video => SoundStart.video,
                    _ => SoundStart.choose,
                  },
                ),
                onFitChanged: (fit) {
                  _beforeShorten = null;
                  _update(
                    (d) =>
                        fit ? d.fittedToSound() : d.copyWith(fitToSound: false),
                    seek: true,
                  );
                },
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Keep text visible, including captions near the bottom of the sticker.
/// Playback and audio controls sit below this frame.
class _CropPreview extends StatefulWidget {
  const _CropPreview({
    required this.side,
    required this.draft,
    required this.player,
    required this.failed,
    required this.onPan,
    required this.onReset,
  });

  final double side;
  final VideoDraft draft;
  final VideoPlayerController? player;
  final bool failed;
  final ValueChanged<SquareCrop> onPan;
  final VoidCallback onReset;

  /// Smallest crop: zoomed in to 40% of the short side.
  static const minSize = 0.4;

  @override
  State<_CropPreview> createState() => _CropPreviewState();
}

class _CropPreviewState extends State<_CropPreview> {
  double get inner => widget.side - 12;

  /// The crop as the fingers last left it. The screen only rebuilds once a
  /// frame, so several moves can arrive before [draft] catches up.
  SquareCrop? _live;

  VideoDraft get draft => widget.draft;
  VideoPlayerController? get player => widget.player;

  @override
  void didUpdateWidget(_CropPreview old) {
    super.didUpdateWidget(old);
    // Something else moved the crop mid-gesture: carry on from there.
    if (_live != null && !identical(draft.crop, _live)) _live = draft.crop;
  }

  /// Moves the square with the fingers and zooms it around them, keeping it
  /// inside the frame.
  void _apply(Offset pan, double zoom, Offset focal) {
    final next = framedCrop(
      _live ?? draft.crop,
      draft.info,
      pan: pan,
      zoom: zoom,
      focal: focal,
      previewSide: inner,
      minSize: _CropPreview.minSize,
    );
    _live = next;
    widget.onPan(next);
  }

  @override
  Widget build(BuildContext context) {
    final side = widget.side;
    final w = draft.info.width.toDouble();
    final h = draft.info.height.toDouble();
    final crop = draft.crop;
    final scale = inner / (math.min(w, h) * crop.size);
    final vw = w * scale;
    final vh = h * scale;

    return Container(
      width: side,
      height: side,
      decoration: ShapeDecoration(
        color: PeelPairs.lilac.fill,
        shadows: PeelShadows.card,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(32),
          side: BorderSide(color: PeelColors.white, width: 6),
        ),
      ),
      child: ClipRSuperellipse(
        borderRadius: BorderRadius.circular(26),
        child: FramingGestures(
          onStart: () => _live = draft.crop,
          onUpdate: _apply,
          onEnd: () => _live = null,
          onDoubleTap: widget.onReset,
          child: Stack(
            children: [
              Positioned.fill(
                child: ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: player!,
                  child: Positioned(
                    left: -crop.left * vw,
                    top: -crop.top * vh,
                    width: vw,
                    height: vh,
                    child: VideoPlayer(player!),
                  ),
                  builder: (context, value, video) {
                    if (widget.failed || value.hasError) {
                      return Center(
                        child: Text(
                          'Preview unavailable',
                          textAlign: TextAlign.center,
                          style: PeelType.label(color: PeelPairs.lilac.ink),
                        ),
                      );
                    }
                    if (!value.isInitialized) {
                      return Center(
                        child: PeelBusy(
                          progress: 'Loading preview',
                          color: PeelPairs.lilac.ink,
                          child: const SizedBox.square(dimension: 24),
                        ),
                      );
                    }
                    return Stack(children: [video!]);
                  },
                ),
              ),
              // Text sits on top exactly as it will on the sticker.
              if (draft.caption case final caption?)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(painter: CaptionPainter(caption)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QualityRow extends StatelessWidget {
  const _QualityRow({
    required this.quality,
    required this.shortened,
    required this.onToggle,
  });

  final StickerQuality quality;
  final bool shortened;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final long = quality == StickerQuality.squeezed;
    final info = switch (quality) {
      StickerQuality.sharp => 'Sharp quality',
      StickerQuality.good => 'Good quality',
      StickerQuality.squeezed => 'Shorter clips look sharper',
    };
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        Text(
          info,
          style: PeelType.body(color: PeelColors.mutedStrong)
              .copyWith(fontSize: 16, fontWeight: FontWeight.w500),
        ),
        if (long || shortened)
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: PeelColors.ink,
              backgroundColor: PeelColors.surface,
              textStyle: PeelType.button(),
              minimumSize: const Size(0, PeelSpace.minTouch),
            ),
            onPressed: onToggle,
            child: Text(shortened ? 'Undo' : 'Trim to 4 s'),
          ),
      ],
    );
  }
}

/// Review the chosen track and adjust how it fits the video.
class _SoundPanel extends StatelessWidget {
  const _SoundPanel({
    required this.draft,
    required this.onRecordAgain,
    required this.onTrim,
    required this.onPickFile,
    required this.onFitChanged,
  });

  final VideoDraft draft;
  final VoidCallback onRecordAgain;

  /// Opens your sound in the trimmer again.
  final VoidCallback onTrim;
  final VoidCallback onPickFile;
  final ValueChanged<bool> onFitChanged;

  @override
  Widget build(BuildContext context) {
    final sound = draft.newSound!;
    const pair = PeelPairs.butter;
    final compact =
        MediaQuery.textScalerOf(context).scale(15) > 16 ||
        MediaQuery.sizeOf(context).width < 390;
    final record = SecondaryPillButton(
      label: sound.origin == SoundOrigin.recording ? 'Record again' : 'Record',
      background: PeelColors.paper,
      foreground: PeelColors.ink,
      leading: const Icon(Icons.mic_rounded, size: 18),
      onPressed: onRecordAgain,
    );
    final pick = SecondaryPillButton(
      label: switch (sound.origin) {
        SoundOrigin.file || SoundOrigin.video => 'Pick another',
        _ => 'Pick a sound',
      },
      background: PeelColors.paper,
      foreground: PeelColors.ink,
      leading: Icon(
        sound.origin == SoundOrigin.video
            ? Icons.movie_rounded
            : Icons.music_note_rounded,
        size: 18,
      ),
      onPressed: onPickFile,
    );
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: ShapeDecoration(
        color: PeelColors.surface,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  sound.label ?? 'Your sound',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: PeelType.label(),
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                onPressed: onTrim,
                style: TextButton.styleFrom(
                  foregroundColor: pair.ink,
                  backgroundColor: pair.fill,
                  minimumSize: const Size(0, PeelSpace.minTouch),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                icon: const Icon(Icons.content_cut_rounded, size: 16),
                label: const Text('Trim'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _FitRow(draft: draft, onChanged: onFitChanged),
          const SizedBox(height: 12),
          if (compact) ...[
            record,
            const SizedBox(height: 8),
            pick,
          ] else
            Row(
              children: [
                Expanded(child: record),
                const SizedBox(width: 8),
                Expanded(child: pick),
              ],
            ),
        ],
      ),
    );
  }
}

String _s(int ms) => '${(ms / 1000).toStringAsFixed(1)} s';

/// "Clip matches the sound": on, the clip is as long as the sound (or loops
/// under a sound longer than the video); off, the sound is cut to the clip
/// and silence fills the rest. The line under it says which, in numbers.
class _FitRow extends StatelessWidget {
  const _FitRow({required this.draft, required this.onChanged});

  final VideoDraft draft;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final sound = math.min(draft.newSound!.durationMs, VideoDraft.maxClipMs);
    final clip = draft.lengthMs;
    final detail = switch (draft.fitToSound) {
      true when draft.clipLoopsUnderSound =>
        '${_s(clip)} clip loops for ${_s(sound)}',
      _ when (sound - clip).abs() < 50 => null,
      true => null,
      false when sound < clip => 'Silent after ${_s(sound)}',
      false => 'Sound trimmed to ${_s(clip)}',
    };
    return MergeSemantics(
      child: InkWell(
        onTap: () => onChanged(!draft.fitToSound),
        borderRadius: BorderRadius.circular(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: PeelSpace.minTouch),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Match clip to sound',
                      style: PeelType.button(color: PeelColors.ink),
                    ),
                    if (detail != null)
                      Text(
                        detail,
                        style: PeelType.body().copyWith(fontSize: 16),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch.adaptive(
                value: draft.fitToSound,
                activeTrackColor: PeelColors.dark
                    ? PeelColors.electric
                    : PeelColors.ink,
                onChanged: onChanged,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
