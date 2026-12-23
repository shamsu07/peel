import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/app_state.dart';
import 'package:peel/core/design/typography.dart';
import 'package:peel/core/routing/routes.dart';
import 'package:peel/create/draft_recovery.dart';
import 'package:peel/create/drafts.dart';
import 'package:peel/library/sticker_record.dart';
import 'package:peel/sticker_engine/caption.dart';
import 'package:peel/sticker_engine/composer.dart';
import 'package:peel/sticker_engine/sticker_check.dart';
import 'package:peel_native/peel_native.dart';

class _EmptyLibrary extends LibraryNotifier {
  @override
  Future<List<StickerRecord>> build() async => [];
}

class _SavedDraft extends Fake implements DraftArchive {
  _SavedDraft(this.draft);
  final VideoDraft draft;
  bool discarded = false;
  int flushCount = 0;
  @override
  VoidCallback? onSaveFailed;

  @override
  Future<void> flush() async => flushCount++;

  @override
  Future<bool> shouldOffer() async => true;

  @override
  Future<void> discard() async => discarded = true;

  @override
  Future<Object> restore(List<StickerRecord> library) async => draft;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => PeelType.useBrandFonts = false);
  late Directory temp, root;
  late File source;
  late ProviderContainer container;
  late DraftArchive archive;

  ProviderContainer open() => ProviderContainer(
    overrides: [draftDirectoryProvider.overrideWithValue(() async => root)],
  );

  setUp(() async {
    temp = await (await Directory('build').create()).createTemp('draft_');
    root = Directory('${temp.path}/draft');
    source = await File('${temp.path}/picked.mov').writeAsBytes([1, 3, 5]);
    container = open();
    archive = container.read(draftArchiveProvider);
  });

  tearDown(() async {
    container.dispose();
    await temp.delete(recursive: true);
  });

  void restart() {
    container.dispose();
    container = open();
    archive = container.read(draftArchiveProvider);
  }

  VideoDraft video({StickerRecord? editing}) => VideoDraft(
    path: source.path,
    info: VideoInfo(
      durationMs: 17500,
      width: 1600,
      height: 900,
      hasAudio: true,
    ),
    startMs: 1800,
    lengthMs: 5000,
    crop: SquareCrop(left: .3, top: .1, size: .6),
    caption: const Caption(text: 'BRB'),
    editing: editing,
  );

  for (final resume in [true, false]) {
    testWidgets(
      'recovery sheet can ${resume ? "resume" : "discard"} at 2x text',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 568);
        addTearDown(tester.view.reset);
        final saved = _SavedDraft(video());
        final router = GoRouter(
          routes: [
            GoRoute(
              path: Routes.home,
              builder: (_, _) =>
                  const DraftRecovery(child: Scaffold(body: Text('Home'))),
            ),
            GoRoute(
              path: Routes.video,
              builder: (_, _) => Scaffold(
                body: Consumer(
                  builder: (_, ref, _) =>
                      Text(ref.watch(videoDraftProvider)!.caption!.text),
                ),
              ),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              draftArchiveProvider.overrideWithValue(saved),
              libraryProvider.overrideWith(_EmptyLibrary.new),
            ],
            child: MaterialApp.router(
              routerConfig: router,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(2),
                  disableAnimations: true,
                ),
                child: child!,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final choice = find.text(resume ? 'Resume editing' : 'Discard draft');
        await tester.ensureVisible(choice);
        await tester.tap(choice);
        await tester.pumpAndSettle();
        expect(find.text(resume ? 'BRB' : 'Home'), findsOneWidget);
        expect(saved.discarded, !resume);
        expect(find.byType(BottomSheet), findsNothing);
        // Home stays mounted below the editor. Its observer must flush the
        // archive when leaving the app, including while the editor is open.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        expect(saved.flushCount, 1);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        expect(saved.flushCount, 1);
      },
    );
  }

  test(
    'after restart the draft uses its private video and audio files',
    () async {
      final audio = await File('${temp.path}/audio').writeAsBytes([9, 2]);
      final controller = container.read(videoDraftProvider.notifier);
      controller.start(
        video().copyWith(
          soundMode: VideoSoundMode.replace,
          fitToSound: false,
          newSound: StickerSound(
            origin: SoundOrigin.recording,
            startMs: 360,
            durationMs: 2400,
            path: audio.path,
          ),
        ),
      );
      await archive.flush();
      await source.delete();
      await audio.delete();
      // Rapid edits update the index without recopying vanished media.
      for (var i = 1; i <= 15; i++) {
        controller.update((draft) => draft.copyWith(startMs: 1800 + i));
      }
      await archive.flush();
      restart();
      expect(await archive.shouldOffer(), isTrue);
      expect(await archive.shouldOffer(), isFalse);
      final draft = await archive.restore([]) as VideoDraft;
      expect(draft.recovered, isTrue);
      final partial = await File('${root.path}/video_1_1.mp4')
          .writeAsBytes([1]);
      expect(draft.startMs, 1815);
      expect(draft.lengthMs, 5000);
      expect(draft.info.durationMs, 17500);
      expect(draft.info.hasAudio, isTrue);
      expect(draft.crop.left, closeTo(.3, .0001));
      expect(draft.caption!.text, 'BRB');
      expect(draft.soundMode, VideoSoundMode.replace);
      expect(draft.fitToSound, isFalse);
      expect(draft.newSound!.startMs, 360);
      expect(draft.newSound!.path, endsWith('.m4a'));
      expect(draft.path, endsWith('.mov'));
      final resumed = container.read(videoDraftProvider.notifier);
      resumed.start(draft);
      resumed.update((d) => d.copyWith(lengthMs: 900));
      await archive.flush();
      expect(await File(draft.path).readAsBytes(), [1, 3, 5]);
      expect(await File(draft.newSound!.path!).readAsBytes(), [9, 2]);
      expect(await partial.exists(), isFalse);
      expect(root.listSync(), hasLength(3));
      resumed.clear();
      await archive.flush();
      expect(await root.exists(), isFalse);
    },
  );

  test(
    'typing survives process death, discarding restores the previous caption',
    () async {
      container.read(videoDraftProvider.notifier).start(video());
      archive.previewCaption(const Caption(text: 'typing…'));
      await archive.flush();
      expect(container.read(videoDraftProvider)!.caption!.text, 'BRB');
      final reader = DraftArchive(() async => root);
      expect((await reader.restore([]) as VideoDraft).caption!.text, 'typing…');
      archive.previewCaption(container.read(videoDraftProvider)!.caption);
      await archive.flush();
      expect((await reader.restore([]) as VideoDraft).caption!.text, 'BRB');
      reader.dispose();
    },
  );

  test('restores cut-out and framing without the picked photo', () async {
    final image = await createTestImage(width: 20, height: 40);
    container
        .read(photoDraftProvider.notifier)
        .start(
          PhotoDraft(
            sourcePath: 'unavailable.jpg',
            composition: PhotoComposition(
              original: image,
              cutout: image.clone(),
              zoom: 1.5,
              pan: const Offset(0.15, -0.12),
              whiteEdge: false,
              caption: const Caption(text: 'Water', font: CaptionFont.classy),
            ),
          ),
        );
    await archive.flush();
    restart();
    final restored = await archive.restore([]) as PhotoDraft;
    addTearDown(() => disposeDraftImages(restored));
    expect(restored.recovered, isTrue);
    expect(restored.hasCutout, isTrue);
    expect(restored.composition.edgedCutout, isNotNull);
    expect(restored.composition.original.width, 20);
    expect(restored.composition.zoom, 1.5);
    expect(restored.composition.pan, const Offset(0.15, -0.12));
    expect(restored.composition.caption!.font, CaptionFont.classy);
    expect(restored.composition.whiteEdge, isFalse);
    await archive.discard();
    expect(await root.exists(), isFalse);
  });

  test(
    'an interrupted save never targets a replaced or deleted sticker',
    () async {
      StickerRecord sticker(String webp) => StickerRecord(
        id: 'old',
        kind: StickerKind.moving,
        source: StickerSource.video,
        createdAt: DateTime(2026),
        webpFile: webp,
        previewFile: 'old.png',
      );
      final original = sticker('one.webp');
      container
          .read(videoDraftProvider.notifier)
          .start(video(editing: original));
      await archive.flush();
      restart();
      final fresh = original.copyWith(packIdentifier: 'new');
      expect(
        (await archive.restore([fresh]) as VideoDraft).editing,
        same(fresh),
      );
      expect(
        (await archive.restore([sticker('two.webp')]) as VideoDraft).editing,
        isNull,
      );
      expect((await archive.restore([]) as VideoDraft).editing, isNull);
    },
  );

  test(
    'discard wins over a queued write, and never deletes picker media',
    () async {
      final controller = container.read(videoDraftProvider.notifier);
      controller.start(video());
      controller.clear();
      await archive.flush();
      expect(await root.exists(), isFalse);
      expect(await source.exists(), isTrue);
      await root.create();
      await File('${root.path}/video_partial.mov').writeAsBytes([1, 2]);
      restart();
      expect(await archive.shouldOffer(), isFalse);
      expect(await root.exists(), isFalse);
    },
  );

  test(
    'an incomplete sound keeps the last good snapshot until retry',
    () async {
      final controller = container.read(videoDraftProvider.notifier);
      controller.start(video());
      await archive.flush();
      final sound = await File('${temp.path}/voice.m4a').create();
      var warnings = 0;
      archive.onSaveFailed = () => warnings++;
      controller.update(
        (d) => d.copyWith(
          soundMode: VideoSoundMode.replace,
          newSound: StickerSound(
            origin: SoundOrigin.recording,
            path: sound.path,
            startMs: 0,
            durationMs: 600,
          ),
        ),
      );
      await archive.flush();
      await archive.flush();
      expect(warnings, 1);
      expect(root.listSync(), hasLength(2));
      final reader = DraftArchive(() async => root);
      addTearDown(reader.dispose);
      expect(
        (await reader.restore([]) as VideoDraft).soundMode,
        VideoSoundMode.original,
      );
      await sound.writeAsBytes([2, 3, 4]);
      await archive.flush();
      final restored = await reader.restore([]) as VideoDraft;
      expect(restored.soundMode, VideoSoundMode.replace);
      expect(await File(restored.newSound!.path!).readAsBytes(), [2, 3, 4]);
    },
  );

  test(
    'a malformed manifest cannot point outside the draft directory',
    () async {
      container.read(videoDraftProvider.notifier).start(video());
      await archive.flush();
      restart();
      final manifest = File('${root.path}/draft.json');
      final json = jsonDecode(await manifest.readAsString()) as Map;
      json['assets']['video'] = '../picked.mov';
      await manifest.writeAsString(jsonEncode(json));
      await expectLater(archive.restore([]), throwsFormatException);
      await archive.discard();
      expect(await source.exists(), isTrue);
    },
  );
}
