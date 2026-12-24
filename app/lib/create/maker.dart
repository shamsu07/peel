import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:peel_native/peel_native.dart';

import '../core/error_log.dart';
import '../library/library_store.dart';
import '../library/sticker_record.dart';
import '../sticker_engine/background.dart';
import '../sticker_engine/caption.dart';
import '../sticker_engine/compressor.dart';
import '../sticker_engine/composer.dart';
import '../sticker_engine/render.dart';
import '../sticker_engine/sticker_check.dart';
import '../sticker_engine/webp_encoder.dart';
import '../sticker_engine/whatsapp_rules.dart';
import 'drafts.dart';
import 'recipe.dart';
import 'sticker_sound_maker.dart';

/// A save owns its files until publish succeeds. Never overwrite a source
/// used by the open editor, another sticker, or a pack during encoding.
class _Save {
  _Save(this.library);

  final LibraryStore library;
  final _files = <File>[];
  StickerRecord? staged;

  File asset(String extension) {
    final file = File(library.newPath(extension));
    _files.add(file);
    return file;
  }

  Future<StickerRecord> stage({
    required Uint8List webp,
    required Uint8List preview,
    required StickerSource source,
    required StickerSound? sound,
    Map<String, Object?>? recipe,
    List<File> files = const [],
    String? accessibilityText,
  }) async {
    final kept = await keepSound(sound, library);
    if (kept?.path != null) _files.add(File(kept!.path!));
    final photo = source == StickerSource.photo;
    return staged = await library.add(
      webp: webp,
      previewPng: preview,
      kind: photo ? StickerKind.still : StickerKind.moving,
      source: source,
      sound: kept,
      accessibilityText:
          accessibilityText ?? (photo ? 'Photo sticker' : 'Video sticker'),
      recipe: recipe,
      recipeFiles: [for (final file in files) file.uri.pathSegments.last],
      staged: true,
    );
  }

  Future<void> discard() async {
    if (staged case final record?) await library.discard(record);
    for (final file in _files) {
      await _deletePartial(file.path);
    }
  }

  Future<StickerRecord> publish(StickerRecord record, StickerRecord? replace) {
    // From here the library alone controls cleanup. A failed index write
    // can still leave a committed journal that references these files.
    _files.clear();
    return library.publish(record, replace: replace);
  }
}

enum PhotoStage { rendering, images, sound, saving }

/// Encode the artwork and the sound needed by WhatsApp. The optional MP4
/// is only needed when sharing or saving to Photos.
Future<StickerRecord> savePhotoSticker({
  required PhotoDraft draft,
  required LibraryStore library,
  required PeelNativeApi native,
  bool asCopy = false,
  void Function(PhotoStage stage)? onUpdate,
}) async {
  const size = WhatsAppStickerRules.canvasPx;
  onUpdate?.call(PhotoStage.rendering);
  final photo = draft.composition;
  if (photo.caption != null) await Caption.ensureFontsLoaded();
  final rgba = await photo.renderRgba();
  final encoded = await encodeStillInBackground(rgba);
  final preview = await pngFromRgba(rgba, size, size);
  onUpdate?.call(PhotoStage.images);
  final save = _Save(library);
  try {
    await library.root.create(recursive: true);
    final original = save.asset('webp');
    final cutout = photo.cutout == null ? null : save.asset('png');
    final existing = draft.editing?.recipeFiles;
    if (existing != null && existing.isNotEmpty) {
      // An edit changes settings only. Copy the original to avoid generation
      // loss and keep "Save as a copy" independent of the first sticker.
      await library.file(existing.first).copy(original.path);
      if (cutout != null) await library.file(existing[1]).copy(cutout.path);
    } else {
      final pixels = await photo.original.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      final bytes = await _encodeSource(
        pixels!.buffer.asUint8List(),
        photo.original.width,
        photo.original.height,
      );
      await original.writeAsBytes(bytes, flush: true);
      if (cutout != null) {
        final png = await photo.cutout!.toByteData(
          format: ui.ImageByteFormat.png,
        );
        await cutout.writeAsBytes(png!.buffer.asUint8List(), flush: true);
      }
    }

    if (draft.sound != null) onUpdate?.call(PhotoStage.sound);
    final record = await save.stage(
      webp: encoded.bytes,
      preview: preview,
      source: StickerSource.photo,
      sound: draft.sound,
      recipe: photoSettings(draft),
      files: [original, ?cutout],
    );
    final ready = save.staged = await ensureStickerSound(
      record,
      library: library,
      native: native,
    );
    onUpdate?.call(PhotoStage.saving);
    return await save.publish(ready, asCopy ? null : draft.editing);
  } catch (_) {
    await save.discard();
    rethrow;
  }
}

// Pass bytes and dimensions only; a ui.Image can't cross an isolate.
Future<Uint8List> _encodeSource(Uint8List rgba, int width, int height) =>
    Isolate.run(
      () => const WebpEncoder().encodeStatic(
        rgba,
        width,
        height,
        const EncodeSettings(quality: 94, method: 3),
      ),
    );

/// Share and Save to Photos need an MP4 for a sound sticker. Create photo
/// videos on demand and retry failed or missing video exports from the
/// retained clip. Never share the clean clip itself. It can contain audio
/// the user muted or replaced, and does not yet have the sticker's text.
Future<String?> handoffForExport(
  StickerRecord record, {
  required LibraryStore library,
  required PeelNativeApi native,
}) async {
  final existing = record.handoffVideo;
  if (existing != null) {
    final file = library.file(existing);
    if (await file.exists() && await file.length() > 0) return file.path;
  }
  final video =
      record.kind == StickerKind.moving &&
      record.recipe != null &&
      record.recipeFiles.isNotEmpty;
  if (!record.hasSound && !video) return null;
  final dir = await getTemporaryDirectory();
  final out =
      '${dir.path}/peel_still_${DateTime.now().microsecondsSinceEpoch}.mp4';
  try {
    final sound = record.sound;
    final source = library.soundSource(record);
    if (video) {
      final path = library.file(record.recipeFiles.single).path;
      final draft = restoreVideo(
        settings: record.recipe!,
        path: path,
        info: await native.videoInfo(path),
        sound:
            sound == null ||
                sound.origin == SoundOrigin.original ||
                source == null
            ? null
            : StickerSound(
                origin: sound.origin,
                path: source.path,
                startMs: source.startMs,
                durationMs: source.durationMs,
              ),
      );
      if (record.hasSound && draft.sound == null) {
        throw StateError('Sticker sound unavailable');
      }
      await _exportVideo(native, draft, draft.sound, out);
    } else {
      if (source == null || record.kind != StickerKind.still) {
        throw StateError('Sticker video or sound unavailable');
      }
      await native.exportHandoffVideo(
        HandoffJob(
          outPath: out,
          durationMs: source.durationMs,
          audioMode: 'replace',
          imagePath: library.file(record.previewFile).path,
          videoStartMs: 0,
          audioPath: source.path,
          audioStartMs: source.startMs,
          audioDurationMs: source.durationMs,
        ),
      );
      if (await File(out).length() == 0) throw StateError('Empty export');
    }
    return out;
  } catch (_) {
    await _deletePartial(out);
    rethrow;
  }
}

/// Draw the same edge, rounded corners, and caption for the initial
/// handoff and for a retry after the native exporter failed.
Future<void> _exportVideo(
  PeelNativeApi native,
  VideoDraft draft,
  StickerSound? sound,
  String out,
) async {
  const size = WhatsAppStickerRules.canvasPx;
  if (draft.caption != null) await Caption.ensureFontsLoaded();
  final style = VideoFrameStyle(caption: draft.caption);
  final overlay = File('$out.png');
  try {
    await overlay.writeAsBytes(
      await pngFromRgba(await renderRgba(style.paintVideoOverlay), size, size),
      flush: true,
    );
    if (draft.soundMode == VideoSoundMode.replace &&
        (sound?.path == null || !await File(sound!.path!).exists())) {
      throw StateError('Missing replacement sound');
    }
    await native.exportHandoffVideo(
      HandoffJob(
        outPath: out,
        durationMs: draft.lengthMs,
        audioMode: switch (draft.soundMode) {
          _ when sound == null => 'mute',
          VideoSoundMode.original => 'original',
          VideoSoundMode.replace => 'replace',
          VideoSoundMode.mute => 'mute',
        },
        videoPath: draft.path,
        videoStartMs: draft.startMs,
        crop: draft.crop,
        audioPath: sound?.path,
        audioStartMs: sound?.startMs ?? 0,
        audioDurationMs: sound?.durationMs ?? 0,
        overlayPath: overlay.path,
      ),
    );
    if (await File(out).length() == 0) throw StateError('Empty video export');
  } finally {
    await _deletePartial(overlay.path);
  }
}

/// Copies a recording, picked audio file or a video's sound (already taken
/// out as a small audio file) into the library so it outlives the
/// temporary folder.
@visibleForTesting
Future<StickerSound?> keepSound(
  StickerSound? sound,
  LibraryStore library,
) async {
  final path = sound?.path;
  if (sound == null || path == null) return sound;
  // The app's own directory (app.peel.peel) contains dots on Android.
  final name = path.split('/').last;
  final dot = name.lastIndexOf('.');
  final ext = dot > 0 && dot < name.length - 1
      ? name.substring(dot + 1)
      : 'm4a';
  final kept = library.newPath(ext);
  // The first sticker on a phone can arrive here before the library
  // folder exists.
  await library.root.create(recursive: true);
  try {
    await File(path).copy(kept);
  } catch (_) {
    await _deletePartial(kept);
    rethrow;
  }
  return StickerSound(
    origin: sound.origin,
    path: kept,
    startMs: sound.startMs,
    durationMs: sound.durationMs,
    label: sound.label,
  );
}

/// Older stickers have finished artwork only. Copy its bytes verbatim,
/// including animated frames. Never re-render a video from its first frame.
Future<StickerRecord> saveLegacySticker({
  required StickerRecord original,
  required LibraryStore library,
  required PeelNativeApi native,
  required StickerSound? sound,
  required bool soundChanged,
  required bool asCopy,
}) async {
  final save = _Save(library);
  try {
    var record = await save.stage(
      webp: await library.file(original.webpFile).readAsBytes(),
      preview: await library.file(original.previewFile).readAsBytes(),
      source: original.source,
      sound: sound,
      accessibilityText: original.accessibilityText,
    );
    final video = original.handoffVideo;
    if (video != null &&
        await library.file(video).exists() &&
        (!soundChanged || record.kind == StickerKind.moving)) {
      final from = library.file(video);
      final out = save.asset('mp4');
      if (soundChanged) {
        // The old MP4 contains the old sound. A removal must also remove
        // it from Save to Photos and a replacement must use the new trim.
        final info = await native.videoInfo(from.path);
        if (info.durationMs <= 0) throw StateError('Unreadable video');
        await native.exportHandoffVideo(
          HandoffJob(
            outPath: out.path,
            videoPath: from.path,
            videoStartMs: 0,
            durationMs: info.durationMs,
            audioMode: sound == null ? 'mute' : 'replace',
            audioPath: record.sound?.path,
            audioStartMs: sound?.startMs ?? 0,
            audioDurationMs: sound?.durationMs ?? 0,
          ),
        );
        if (await out.length() == 0) throw StateError('Empty video export');
      } else {
        await from.copy(out.path);
      }
      record = save.staged = await library.update(
        record.copyWith(handoffVideo: out.uri.pathSegments.last),
      );
    }
    final encoded = original.soundFile;
    if (!soundChanged &&
        encoded != null &&
        await library.file(encoded).exists()) {
      final copy = save.asset('opus');
      await library.file(encoded).copy(copy.path);
      record = save.staged = await library.update(
        record.copyWith(soundFile: copy.uri.pathSegments.last),
      );
    } else {
      record = save.staged = await ensureStickerSound(
        record,
        library: library,
        native: native,
      );
    }
    return await save.publish(record, asCopy ? null : original);
  } catch (_) {
    await save.discard();
    rethrow;
  }
}

/// Stages of making a video sticker, for the "Making it" screen.
enum MakingStage { framing, squeezing, source, sound, checking, publishing }

class MakingUpdate {
  const MakingUpdate(this.stage, this.fraction, {this.attempt = 1});

  /// Reserve 20–80% for encoding. Retries start at the previous pass's
  /// endpoint and use a progressively smaller share of the remaining range.
  factory MakingUpdate.encoding(int attempt, double fraction) {
    assert(attempt >= 1);
    double boundary(int pass) => .8 - .6 / pass;
    return MakingUpdate(
      MakingStage.squeezing,
      ui.lerpDouble(
        boundary(attempt),
        boundary(attempt + 1),
        fraction.clamp(0, 1),
      )!,
      attempt: attempt,
    );
  }

  final MakingStage stage;

  /// Overall progress, 0–1.
  final double fraction;
  final int attempt;
}

/// A video sticker being made. Cancel until the final publish begins.
class VideoMaking {
  VideoMaking._();

  VideoEncodeJob? _job;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _job?.cancel();
  }

  static VideoMaking start({
    required VideoDraft draft,
    required LibraryStore library,
    required PeelNativeApi native,
    bool asCopy = false,
    required void Function(MakingUpdate) onUpdate,
    required void Function(StickerRecord) onDone,
    required void Function(Object error) onError,
  }) {
    final making = VideoMaking._();
    making
        ._run(draft, library, native, onUpdate, asCopy)
        .then(
          (r) {
            if (r != null) onDone(r);
          },
          onError: (Object e) {
            if (!making._cancelled) onError(e);
          },
        );
    return making;
  }

  static const _extractFps = 15;

  Future<StickerRecord?> _run(
    VideoDraft draft,
    LibraryStore library,
    PeelNativeApi native,
    void Function(MakingUpdate) onUpdate,
    bool asCopy,
  ) async {
    const size = WhatsAppStickerRules.canvasPx;
    final tmp = await getTemporaryDirectory();
    final framesDir = Directory(
      '${tmp.path}/frames_${DateTime.now().microsecondsSinceEpoch}',
    );
    final save = _Save(library);
    var published = false;
    try {
      onUpdate(const MakingUpdate(MakingStage.framing, 0.02));
      final count = await native.extractFrames(
        FrameJob(
          videoPath: draft.path,
          startMs: draft.startMs,
          durationMs: draft.lengthMs,
          fps: _extractFps,
          crop: draft.crop,
          outSize: size,
          outDir: framesDir.path,
        ),
      );
      if (_cancelled) return null;
      if (count == 0) {
        throw StateError('No frames could be read from the video');
      }
      onUpdate(const MakingUpdate(MakingStage.squeezing, 0.2));

      if (draft.caption != null) await Caption.ensureFontsLoaded();
      final layers = await VideoFrameStyle(caption: draft.caption)
          .renderLayers();
      final job = await startVideoEncode(
        VideoEncodeRequest(
          framesDir: framesDir.path,
          frameCount: count,
          fps: _extractFps,
          duration: Duration(milliseconds: draft.lengthMs),
          layers: layers,
        ),
      );
      _job = job;
      if (_cancelled) {
        // Cancelled while the encoder was starting.
        job.cancel();
        return null;
      }
      final sub = job.progress.listen((p) {
        onUpdate(MakingUpdate.encoding(p.attempt, p.fraction));
      });
      final AnimatedResult result;
      try {
        result = await job.result;
      } finally {
        await sub.cancel();
      }
      if (_cancelled) return null;

      // Preview from the first finished frame.
      final first = await FramesDirSource(
        dir: framesDir.path,
        frameCount: count,
        fps: _extractFps,
        duration: Duration(milliseconds: draft.lengthMs),
        layers: layers,
      ).frameAt(Duration.zero);
      final preview = await pngFromRgba(first, size, size);

      onUpdate(const MakingUpdate(MakingStage.checking, 0.85));
      final check = checkSticker(result.bytes, kind: StickerKind.moving);
      if (!check.passes) {
        throw StateError('Sticker failed WhatsApp checks: ${check.problems}');
      }

      if (_cancelled) return null;
      onUpdate(const MakingUpdate(MakingStage.source, 0.86));
      await library.root.create(recursive: true);
      final clip = save.asset('mp4');
      if (draft.editing != null) {
        await File(draft.path).copy(clip.path);
      } else {
        // Keep only the chosen square and time range, before the text and
        // border are drawn. The source can be hundreds of MB.
        await native.exportHandoffVideo(
          HandoffJob(
            outPath: clip.path,
            durationMs: draft.lengthMs,
            audioMode: draft.info.hasAudio ? 'original' : 'mute',
            videoPath: draft.path,
            videoStartMs: draft.startMs,
            crop: draft.crop,
            audioStartMs: 0,
            audioDurationMs: draft.info.hasAudio ? draft.lengthMs : 0,
          ),
        );
        if (await clip.length() == 0) throw StateError('Empty edit clip');
      }
      if (_cancelled) return null;

      var record = await save.stage(
        webp: result.bytes,
        preview: preview,
        source: StickerSource.video,
        sound: draft.sound,
        recipe: videoSettings(draft, trimmed: draft.editing == null),
        files: [clip],
      );
      final sound = record.sound;

      // This MP4 is optional. We can retry from the saved clip later.
      onUpdate(const MakingUpdate(MakingStage.sound, 0.92));
      final out = save.asset('mp4').path;
      try {
        await _exportVideo(native, draft, sound, out);
        record = save.staged = await library.update(
          record.copyWith(handoffVideo: out.split('/').last),
        );
      } catch (e, s) {
        await ErrorLog.record('video sticker MP4', e, s);
        await _deletePartial(out);
      }
      // The sound for WhatsApp's pack (made from the MP4 for a video's own
      // sound), so it plays when the sticker is tapped.
      if (_cancelled) return null;
      record = save.staged = await ensureStickerSound(
        record,
        library: library,
        native: native,
      );
      if (_cancelled) return null;
      onUpdate(const MakingUpdate(MakingStage.publishing, 0.98));
      final ready = await save.publish(record, asCopy ? null : draft.editing);
      published = true;
      return ready;
    } finally {
      if (!published) await save.discard();
      try {
        if (await framesDir.exists()) await framesDir.delete(recursive: true);
      } on FileSystemException catch (e) {
        await ErrorLog.record('sticker frames cleanup', e);
      }
    }
  }
}

/// Removes a half-written export so failed attempts don't pile up.
Future<void> _deletePartial(String path) async {
  try {
    final f = File(path);
    if (await f.exists()) await f.delete();
  } catch (_) {}
}
