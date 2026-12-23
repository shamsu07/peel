import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:peel/core/design/typography.dart';
import 'package:peel/create/drafts.dart';
import 'package:peel/create/maker.dart';
import 'package:peel/create/recipe.dart';
import 'package:peel/library/library_store.dart';
import 'package:peel/library/sticker_record.dart';
import 'package:peel/sticker_engine/caption.dart';
import 'package:peel/sticker_engine/composer.dart';
import 'package:peel/sticker_engine/sticker_check.dart';
import 'package:peel/whatsapp/pack_store.dart';
import 'package:peel_native/peel_native.dart';

import '../whatsapp/pack_store_test.dart'
    show FakeBonus, fakeTrayPng, stillSticker;

class _Media extends Fake implements PeelNativeApi {
  final jobs = <HandoffJob>[];
  bool failExport = false;

  @override
  Future<OpusClip?> encodeStickerSound(
    String path,
    int startMs,
    int durationMs,
  ) async {
    expect(await File(path).exists(), isTrue);
    return OpusClip(
      preSkip: 0,
      sampleCount: 960,
      packets: [
        Uint8List.fromList([0x78, 0]),
      ],
    );
  }

  @override
  Future<String> exportHandoffVideo(HandoffJob job) async {
    jobs.add(job);
    await File(job.outPath).writeAsString('clip ${jobs.length}');
    if (failExport) throw StateError('export failed');
    return job.outPath;
  }

  @override
  Future<VideoInfo> videoInfo(String path) async =>
      VideoInfo(width: 720, height: 720, durationMs: 1200, hasAudio: true);

  @override
  Future<int> extractFrames(FrameJob job) async {
    final dir = Directory(job.outDir);
    await dir.create();
    for (var i = 0; i < 2; i++) {
      final rgba = Uint8List(job.outSize * job.outSize * 4);
      for (var p = 0; p < rgba.length; p += 4) {
        rgba[p] = i * 160;
        rgba[p + 3] = 255;
      }
      await File('${job.outDir}/frame_0000$i.rgba').writeAsBytes(rgba);
    }
    return 2;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => PeelType.useBrandFonts = false);
  late Directory tmp;
  late LibraryStore library;
  late _Media native;
  late Uint8List still;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('peel_edit_');
    still = stillSticker(19);
    native = _Media();
    library = LibraryStore(
      Directory('${tmp.path}/library'),
      PackStore(Directory('${tmp.path}/packs'), bonus: FakeBonus(still, still)),
    );
    messenger.setMockMethodCallHandler(paths, (_) async => tmp.path);
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(paths, null);
    await tmp.delete(recursive: true);
  });

  StickerSound picked() {
    final path = '${tmp.path}/laugh.m4a';
    File(path).writeAsBytesSync([7, 8, 9]);
    return StickerSound(
      origin: SoundOrigin.file,
      label: 'Laugh',
      path: path,
      startMs: 150,
      durationMs: 1000,
    );
  }

  const caption = Caption(
    text: 'Oops',
    font: CaptionFont.round,
    look: CaptionLook.block,
    color: Color(0xFFEE1122),
    size: CaptionSize.big,
    centerY: 0.25,
  );

  testWidgets(
    'photo survives picker cleanup, edit, pack replacement and copy',
    (tester) async {
      await tester.runAsync(() async {
        final draft = PhotoDraft(
          sourcePath: 'already-gone.jpg',
          composition: PhotoComposition(
            original: await createTestImage(width: 128, height: 96),
            cutout: await createTestImage(width: 56, height: 48),
            zoom: 1.5,
            pan: const Offset(-0.1, 0.14),
            whiteEdge: false,
            caption: caption,
          ),
          sound: picked(),
        );
        final stages = <PhotoStage>[];
        final saved = await savePhotoSticker(
          draft: draft,
          library: library,
          native: native,
          onUpdate: stages.add,
        );
        disposeDraftImages(draft);
        await File(draft.sound!.path!).delete();
        expect(saved.soundFile, isNotNull);
        expect(stages, PhotoStage.values);
        expect(native.jobs, isEmpty, reason: 'no MP4 needed for WhatsApp');
        final exported = await handoffForExport(
          saved,
          library: library,
          native: native,
        );
        expect(await File(exported!).exists(), isTrue);
        expect(native.jobs.single.audioStartMs, 150);
        expect(native.jobs.single.audioDurationMs, saved.sound!.durationMs);
        expect(native.jobs.single.audioPath, saved.sound!.path);

        final pack = await library.packs.createPack(StickerKind.still);
        await library.assignToPack(saved, pack.identifier, fakeTrayPng());
        await library.markSent([saved.id]);
        final packed = (await library.load()).single;
        final restored = await restorePhoto(
          settings: packed.recipe!,
          original: library.file(packed.recipeFiles.first),
          cutout: library.file(packed.recipeFiles.last),
          sound: packed.sound,
          editing: packed,
        );
        expect(photoSettings(restored), photoSettings(draft));
        expect(restored.composition.original.width, 128);
        expect(restored.composition.cutout!.width, 56);
        expect(restored.composition.edgedCutout, isNotNull);
        final copy = await savePhotoSticker(
          draft: restored,
          library: library,
          native: native,
          asCopy: true,
        );
        expect(copy.id, isNot(saved.id));
        expect(copy.packIdentifier, isNull);
        expect(copy.sentToWhatsApp, isFalse);
        expect(copy.sound!.path, isNot(saved.sound!.path));
        expect(
          copy.recipeFiles.toSet().intersection(saved.recipeFiles.toSet()),
          isEmpty,
        );
        expect(
          await library.file(copy.recipeFiles.first).readAsBytes(),
          await library.file(saved.recipeFiles.first).readAsBytes(),
        );

        final edited = await savePhotoSticker(
          draft: restored.copyWith(
            clearSound: true,
            composition: restored.composition.copyWith(
              clearCaption: true,
              whiteEdge: true,
            ),
          ),
          library: library,
          native: native,
        );
        disposeDraftImages(restored);
        expect(edited.id, packed.id);
        expect(edited.createdAt, packed.createdAt);
        expect(edited.sound, isNull);
        expect(edited.soundFile, isNull);
        expect(edited.recipe!['caption'], isNull);
        expect(edited.packIdentifier, packed.packIdentifier);
        expect(edited.sentToWhatsApp, isTrue);
        expect(edited.packFile, isNot(packed.packFile));
        final updated =
            (await library.packs.load()).packs.single.userStickers.single;
        expect(updated.imageFile, edited.packFile);
        expect(updated.soundFile, isNull);
        expect(await library.file(packed.webpFile).exists(), isFalse);
        expect(await File(packed.sound!.path!).exists(), isFalse);
        await library.delete(edited);
        for (final file in edited.recipeFiles) {
          expect(await library.file(file).exists(), isFalse);
        }
        for (final file in copy.recipeFiles) {
          expect(await library.file(file).exists(), isTrue);
        }
        expect(await File(copy.sound!.path!).exists(), isTrue);
      });
    },
  );

  Future<StickerRecord> make(VideoDraft draft) {
    final done = Completer<StickerRecord>();
    VideoMaking.start(
      draft: draft,
      library: library,
      native: native,
      onUpdate: (_) {},
      onDone: done.complete,
      onError: done.completeError,
    );
    return done.future;
  }

  testWidgets(
    'video stores one clean, trimmed source across subsequent edits',
    (tester) async {
      await tester.runAsync(() async {
        final draft = VideoDraft(
          path: 'original.mp4',
          startMs: 5500,
          lengthMs: 1200,
          crop: SquareCrop(left: 0.2, top: 0.1, size: 0.65),
          info: VideoInfo(
            durationMs: 60000,
            width: 1920,
            height: 1080,
            hasAudio: true,
          ),
          soundMode: VideoSoundMode.mute,
          caption: caption,
        );
        final first = await make(draft);
        final clean = native.jobs.first;
        expect(clean.overlayPath, isNull);
        expect(clean.audioMode, 'original');
        expect(clean.videoStartMs, draft.startMs);
        expect(clean.durationMs, draft.lengthMs);
        expect(clean.crop, draft.crop);
        expect(native.jobs.last.overlayPath, isNotNull);
        expect(native.jobs.last.audioMode, 'mute');
        final record = (await library.load()).single;
        final path = library.file(record.recipeFiles.single).path;
        final restored = restoreVideo(
          settings: record.recipe!,
          path: path,
          info: await native.videoInfo(path),
          editing: record,
        );
        expect(restored.caption!.text, caption.text);
        expect(restored.startMs, 0);
        expect(restored.crop, centeredCrop(restored.info));
        expect(restored.soundMode, VideoSoundMode.mute);
        native.failExport = true;
        final edited = await make(
          restored.copyWith(
            startMs: 300,
            lengthMs: 800,
            crop: SquareCrop(left: 0.1, top: 0, size: 0.7),
            clearCaption: true,
            soundMode: VideoSoundMode.original,
          ),
        );
        expect(
          native.jobs,
          hasLength(3),
          reason: 'clean clip is copied, never re-encoded',
        );
        expect(edited.id, first.id);
        expect(edited.recipe!['start'], 300);
        expect(edited.recipe!['length'], 800);
        expect(edited.recipe!['size'], 0.7);
        expect(edited.recipe!['caption'], isNull);
        expect(edited.sound!.origin, SoundOrigin.original);
        expect(edited.handoffVideo, isNull);
        expect(edited.soundFile, isNotNull);
        expect(library.soundSource(edited)?.startMs, 300);
        expect(await File(native.jobs.last.outPath).exists(), isFalse);
        native.failExport = false;
        final video = await handoffForExport(
          edited,
          library: library,
          native: native,
        );
        final retry = native.jobs.last;
        expect(video, retry.outPath);
        expect(await File(video!).exists(), isTrue);
        expect(retry.overlayPath, isNotNull);
        expect(await File(retry.overlayPath!).exists(), isFalse);
        expect(retry.audioMode, 'original');
        expect(retry.videoStartMs, 300);
        expect(retry.durationMs, 800);
        expect(retry.crop?.size, 0.7);
        expect(retry.videoPath, library.file(edited.recipeFiles.single).path);
        expect(await File(path).exists(), isFalse);
        expect(
          await library.file(edited.recipeFiles.single).readAsString(),
          'clip 1',
        );
      });
    },
  );

  test(
    'older stickers keep exact artwork and get independent sounds',
    () async {
      final original = await library.add(
        webp: still,
        previewPng: Uint8List.fromList([42]),
        kind: StickerKind.still,
        source: StickerSource.photo,
      );
      final changed = await saveLegacySticker(
        original: original,
        library: library,
        native: native,
        sound: picked(),
        soundChanged: true,
        asCopy: false,
      );
      expect(changed.id, original.id);
      expect(await library.file(changed.webpFile).readAsBytes(), still);
      expect(changed.recipe, isNull);
      final copy = await saveLegacySticker(
        original: changed,
        library: library,
        native: native,
        sound: changed.sound,
        soundChanged: false,
        asCopy: true,
      );
      final muted = await saveLegacySticker(
        original: changed,
        library: library,
        native: native,
        sound: null,
        soundChanged: true,
        asCopy: false,
      );
      expect(muted.soundFile, isNull);
      expect(copy.soundFile, isNot(changed.soundFile));
      expect(await library.file(copy.soundFile!).exists(), isTrue);
      expect(await File(copy.sound!.path!).exists(), isTrue);
      expect(await File(changed.sound!.path!).exists(), isFalse);
    },
  );

  test(
    'legacy video audio export failure leaves original and no partial files',
    () async {
      final saved = await library.add(
        webp: still,
        previewPng: Uint8List.fromList([1]),
        kind: StickerKind.moving,
        source: StickerSource.video,
        sound: const StickerSound(
          origin: SoundOrigin.original,
          startMs: 0,
          durationMs: 1200,
        ),
      );
      await library.file('old.mp4').writeAsString('original');
      final original = await library.update(
        saved.copyWith(handoffVideo: 'old.mp4'),
      );
      final before = library.root.listSync().map((f) => f.path).toSet();
      native.failExport = true;
      await expectLater(
        saveLegacySticker(
          original: original,
          library: library,
          native: native,
          sound: picked(),
          soundChanged: true,
          asCopy: false,
        ),
        throwsStateError,
      );
      expect((await library.load()).single.toJson(), original.toJson());
      expect(native.jobs.single.audioDurationMs, 1000);
      expect(await library.file('old.mp4').readAsString(), 'original');
      expect(library.root.listSync().map((f) => f.path).toSet(), before);
      native.failExport = false;
      final muted = await saveLegacySticker(
        original: original,
        library: library,
        native: native,
        sound: null,
        soundChanged: true,
        asCopy: false,
      );
      expect(native.jobs.last.audioMode, 'mute');
      expect(muted.sound, isNull);
      expect(await library.file(muted.handoffVideo!).readAsString(), 'clip 2');
    },
  );
}
