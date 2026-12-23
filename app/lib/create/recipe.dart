import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:peel_native/peel_native.dart';

import '../library/sticker_record.dart';
import '../sticker_engine/caption.dart';
import '../sticker_engine/composer.dart';
import '../sticker_engine/render.dart';
import 'drafts.dart';

/// Versioned, JSON-safe editor settings. File paths are deliberately separate:
/// the app's support directory can move on iPhone after an update.
Map<String, Object?> photoSettings(PhotoDraft draft) {
  final photo = draft.composition;
  return {
    'version': 1,
    'mode': photo.usesCutout ? CutMode.cutout.name : CutMode.whole.name,
    'segment': draft.segmentStatus,
    'edge': photo.whiteEdge,
    'zoom': photo.zoom,
    'dx': photo.pan.dx,
    'dy': photo.pan.dy,
    if (photo.caption case final c?) 'caption': _captionSettings(c),
  };
}

/// An initial save bakes the selected square and time range into the kept
/// clip. Further edits are relative to that same clip, so they stay undoable
/// without encoding and cropping the source again.
Map<String, Object?> videoSettings(VideoDraft draft, {bool trimmed = false}) =>
    {
      'version': 1,
      'start': trimmed ? 0 : draft.startMs,
      'length': draft.lengthMs,
      'left': trimmed ? 0.0 : draft.crop.left,
      'top': trimmed ? 0.0 : draft.crop.top,
      'size': trimmed ? 1.0 : draft.crop.size,
      'hasAudio': draft.info.hasAudio,
      'mode': draft.soundMode.name,
      'fit': draft.fitToSound,
      if (draft.newSound case final s?) 'soundLength': s.durationMs,
      if (draft.caption case final c?) 'caption': _captionSettings(c),
    };

Map<String, Object?> _captionSettings(Caption c) => {
  'text': c.text,
  'font': c.font.name,
  'color': c.color.toARGB32(),
  'look': c.look.name,
  'size': c.size.name,
  'y': c.centerY,
};

Caption? _caption(Object? value) {
  if (value == null) return null;
  final c = value as Map;
  return Caption(
    text: c['text'] as String,
    font: CaptionFont.values.byName(c['font'] as String),
    color: Color(c['color'] as int),
    look: CaptionLook.values.byName(c['look'] as String),
    size: CaptionSize.values.byName(c['size'] as String),
    centerY: (c['y'] as num).toDouble().clamp(0.12, 0.9),
  );
}

Future<PhotoDraft> restorePhoto({
  required Map<String, Object?> settings,
  required File original,
  File? cutout,
  StickerRecord? editing,
  StickerSound? sound,
}) async {
  if (settings['version'] != 1) throw const FormatException('Photo recipe');
  final mode = CutMode.values.byName(settings['mode'] as String);
  if (mode == CutMode.cutout && cutout == null) {
    throw const FormatException('Missing cut-out');
  }
  Future<Image> read(File file) async =>
      decodeImage(await file.readAsBytes(), maxSide: 1280);
  final source = await read(original);
  Image? subject;
  (Image, double)? edged;
  try {
    if (cutout != null) {
      subject = await read(cutout);
      edged = await PhotoComposition.buildEdged(subject);
    }
    final photo = PhotoComposition(
      original: source,
      cutout: subject,
      edgedCutout: edged?.$1,
      edgePad: edged?.$2 ?? 0,
      mode: mode,
      whiteEdge: settings['edge'] as bool,
      caption: _caption(settings['caption']),
    );
    return PhotoDraft(
      sourcePath: original.path,
      segmentStatus: settings['segment'] as String,
      composition: photo.copyWith(
        zoom: (settings['zoom'] as num).toDouble(),
        pan: Offset(
          (settings['dx'] as num).toDouble(),
          (settings['dy'] as num).toDouble(),
        ),
      ),
      sound: sound,
      editing: editing,
    );
  } catch (_) {
    source.dispose();
    subject?.dispose();
    edged?.$1.dispose();
    rethrow;
  }
}

VideoDraft restoreVideo({
  required Map<String, Object?> settings,
  required String path,
  required VideoInfo info,
  StickerRecord? editing,
  StickerSound? sound,
}) {
  if (settings['version'] != 1 ||
      info.durationMs <= 0 ||
      info.width <= 0 ||
      info.height <= 0) {
    throw const FormatException('Video recipe');
  }
  // Android adds a silent audio track to a video exported without sound.
  // Don't offer this as an original sound.
  final source = VideoInfo(
    durationMs: info.durationMs,
    width: info.width,
    height: info.height,
    hasAudio: info.hasAudio && settings['hasAudio'] == true,
  );
  final mode = VideoSoundMode.values.byName(settings['mode'] as String);
  if (mode == VideoSoundMode.replace && sound == null) {
    throw const FormatException('Missing sound');
  }
  final length = (settings['length'] as int)
      .clamp(
        math.min(VideoDraft.minClipMs, info.durationMs),
        math.min(VideoDraft.maxClipMs, info.durationMs),
      )
      .toInt();
  final crop = SquareCrop(
    left: (settings['left'] as num).toDouble(),
    top: (settings['top'] as num).toDouble(),
    size: (settings['size'] as num).toDouble().clamp(0.4, 1.0),
  );
  return VideoDraft(
    path: path,
    info: source,
    startMs: (settings['start'] as int)
        .clamp(0, info.durationMs - length)
        .toInt(),
    lengthMs: length,
    crop: framedCrop(crop, source, pan: Offset.zero, previewSide: 1),
    caption: _caption(settings['caption']),
    soundMode: mode,
    fitToSound: settings['fit'] as bool,
    newSound: sound,
    editing: editing,
  );
}
