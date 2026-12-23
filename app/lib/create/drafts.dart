import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:peel_native/peel_native.dart';

import '../library/sticker_record.dart';
import '../sticker_engine/caption.dart';
import '../sticker_engine/composer.dart';
import '../sticker_engine/whatsapp_rules.dart';

/// The photo sticker being made, shared by Peeling, the editor, Text and
/// Add sound.
class PhotoDraft {
  const PhotoDraft({
    required this.sourcePath,
    required this.composition,
    this.segmentStatus = 'ok',
    this.sound,
    this.editing,
    this.recovered = false,
  });

  final String sourcePath;
  final PhotoComposition composition;
  final StickerRecord? editing;
  final bool recovered;

  /// From the native cut-out: ok, noSubject, modelDownloading, error.
  final String segmentStatus;
  final StickerSound? sound;

  bool get hasCutout => composition.cutout != null;

  PhotoDraft copyWith({
    bool? recovered,
    PhotoComposition? composition,
    StickerSound? sound,
    bool clearSound = false,
  }) => PhotoDraft(
    sourcePath: sourcePath,
    composition: composition ?? this.composition,
    segmentStatus: segmentStatus,
    sound: clearSound ? null : (sound ?? this.sound),
    editing: editing,
    recovered: recovered ?? this.recovered,
  );
}

/// Owns the draft's images: they're freed when the draft is replaced or
/// cleared, so an abandoned photo doesn't hold ~10 MB of textures.
class PhotoDraftNotifier extends Notifier<PhotoDraft?> {
  // The images stay the same through framing, text and sound edits.
  // Riverpod disallows reading state during disposal.
  PhotoDraft? _owned;

  @override
  PhotoDraft? build() {
    ref.onDispose(() {
      disposeDraftImages(_owned);
      _owned = null;
    });
    return null;
  }

  void start(PhotoDraft draft) {
    final old = _owned;
    _owned = draft;
    state = draft;
    if (!identical(old?.composition.original, draft.composition.original)) {
      disposeDraftImages(old);
    }
  }

  void update(PhotoDraft Function(PhotoDraft d) change) {
    final d = state;
    if (d != null) state = change(d);
  }

  void clear() {
    final old = _owned;
    if (old == null) return;
    _owned = null;
    state = null;
    disposeDraftImages(old);
  }
}

final photoDraftProvider = NotifierProvider<PhotoDraftNotifier, PhotoDraft?>(
  PhotoDraftNotifier.new,
);

enum VideoSoundMode { original, replace, mute }

/// The video sticker being made.
class VideoDraft {
  const VideoDraft({
    required this.path,
    required this.info,
    required this.startMs,
    required this.lengthMs,
    required this.crop,
    this.soundMode = VideoSoundMode.original,
    this.newSound,
    this.fitToSound = true,
    this.caption,
    this.editing,
    this.recovered = false,
  });

  /// Shortest and longest clip a moving sticker can be.
  static const minClipMs = 500;
  static final maxClipMs =
      WhatsAppStickerRules.maxAnimationDuration.inMilliseconds;

  final String path;
  final StickerRecord? editing;
  final bool recovered;
  final VideoInfo info;
  final int startMs;
  final int lengthMs;
  final SquareCrop crop;
  final VideoSoundMode soundMode;

  /// The replacement sound when [soundMode] is replace.
  final StickerSound? newSound;

  /// With a new sound: the clip's length follows the sound's (on), or the
  /// sound is cut to the clip and silence fills any gap (off).
  final bool fitToSound;
  final Caption? caption;

  /// How long the sticker's sound plays. With [fitToSound] the whole sound
  /// plays even when the video is too short to match it: WhatsApp loops
  /// the animation while the sound plays.
  int get soundMs {
    final s = newSound;
    if (soundMode != VideoSoundMode.replace || s == null) {
      return lengthMs;
    }
    // A short selection from a longer recording must end where the user
    // trimmed it. The rest of the video plays in silence.
    return math.min(s.durationMs, fitToSound ? maxClipMs : lengthMs);
  }

  /// True when the clip is shorter than the sound and loops under it.
  bool get clipLoopsUnderSound => soundMs > lengthMs;

  /// The clip resized to the new sound: as long as the sound (within a
  /// moving sticker's limits and the video's length), starting earlier if
  /// the video ends too soon.
  VideoDraft fittedToSound() {
    final s = newSound;
    if (s == null) return this;
    final length = math.min(
      s.durationMs.clamp(minClipMs, maxClipMs),
      info.durationMs,
    );
    final start = math.min(startMs, math.max(0, info.durationMs - length));
    return copyWith(startMs: start, lengthMs: length, fitToSound: true);
  }

  /// The sound this sticker ends up with, if any.
  StickerSound? get sound => switch (soundMode) {
    VideoSoundMode.mute => null,
    VideoSoundMode.replace =>
      newSound == null
          ? null
          : StickerSound(
              origin: newSound!.origin,
              path: newSound!.path,
              startMs: newSound!.startMs,
              durationMs: soundMs,
              label: newSound!.label,
            ),
    VideoSoundMode.original =>
      info.hasAudio
          ? StickerSound(
              origin: SoundOrigin.original,
              startMs: startMs,
              durationMs: lengthMs,
              label: 'Original sound',
            )
          : null,
  };

  VideoDraft copyWith({
    bool? recovered,
    int? startMs,
    int? lengthMs,
    SquareCrop? crop,
    VideoSoundMode? soundMode,
    StickerSound? newSound,
    bool? fitToSound,
    Caption? caption,
    bool clearCaption = false,
  }) => VideoDraft(
    path: path,
    info: info,
    startMs: startMs ?? this.startMs,
    lengthMs: lengthMs ?? this.lengthMs,
    crop: crop ?? this.crop,
    soundMode: soundMode ?? this.soundMode,
    newSound: newSound ?? this.newSound,
    fitToSound: fitToSound ?? this.fitToSound,
    caption: clearCaption ? null : (caption ?? this.caption),
    editing: editing,
    recovered: recovered ?? this.recovered,
  );
}

class VideoDraftNotifier extends Notifier<VideoDraft?> {
  @override
  VideoDraft? build() => null;

  void start(VideoDraft draft) => state = draft;

  void update(VideoDraft Function(VideoDraft d) change) {
    final d = state;
    if (d != null) state = change(d);
  }

  void clear() => state = null;
}

final videoDraftProvider = NotifierProvider<VideoDraftNotifier, VideoDraft?>(
  VideoDraftNotifier.new,
);

/// The centred square crop of a frame, covering its short side.
SquareCrop centeredCrop(VideoInfo info) {
  final w = info.width.toDouble();
  final h = info.height.toDouble();
  final side = w < h ? w : h;
  return SquareCrop(left: (w - side) / 2 / w, top: (h - side) / 2 / h, size: 1);
}

/// [crop] after the fingers move it by [pan] and zoom it by [zoom] around
/// [focal], on a preview [previewSide] wide (both in preview pixels). The
/// video follows the fingers, and what's under them stays under them. The
/// square stays inside the frame, between [minSize] of the short side and
/// all of it.
SquareCrop framedCrop(
  SquareCrop crop,
  VideoInfo info, {
  required ui.Offset pan,
  double zoom = 1,
  ui.Offset focal = ui.Offset.zero,
  required double previewSide,
  double minSize = 0.4,
}) {
  final w = info.width.toDouble();
  final h = info.height.toDouble();
  final short = math.min(w, h);
  if (short <= 0 || previewSide <= 0) return crop;
  // In video pixels.
  final from = crop.size * short;
  var left = crop.left * w - pan.dx * from / previewSide;
  var top = crop.top * h - pan.dy * from / previewSide;
  final size = zoom == 1
      ? crop.size
      : (crop.size / zoom).clamp(minSize, 1.0).toDouble();
  final to = size * short;
  left += focal.dx * (from - to) / previewSide;
  top += focal.dy * (from - to) / previewSide;
  return SquareCrop(
    left: (left / w).clamp(0.0, math.max(0.0, 1 - to / w)).toDouble(),
    top: (top / h).clamp(0.0, math.max(0.0, 1 - to / h)).toDouble(),
    size: size,
  );
}

/// Keeps the original photo image alive while a draft uses it.
void disposeDraftImages(PhotoDraft? draft) {
  draft?.composition.original.dispose();
  draft?.composition.cutout?.dispose();
  draft?.composition.edgedCutout?.dispose();
}
