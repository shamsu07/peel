// Render the real widgets with Peel's bundled fonts and sample stickers.
// flutter test --no-pub tool/render_ui_test.dart --dart-define=OUTPUT=build/ui
// Add --dart-define=MOTION=true to sample the pack round trip at 60 Hz.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/app_state.dart';
import 'package:peel/core/design/theme.dart';
import 'package:peel/core/design/tokens.dart';
import 'package:peel/create/drafts.dart';
import 'package:peel/create/edit_sticker.dart';
import 'package:peel/features/create/peeling_screen.dart';
import 'package:peel/features/create/start.dart';
import 'package:peel/features/export/no_whatsapp_screen.dart';
import 'package:peel/features/export/pack_picker.dart';
import 'package:peel/features/export/ready_screen.dart';
import 'package:peel/features/export/sent_screen.dart';
import 'package:peel/features/home/home_screen.dart';
import 'package:peel/features/library/library_screen.dart';
import 'package:peel/features/library/selection_controls.dart';
import 'package:peel/features/library/sticker_detail_sheet.dart';
import 'package:peel/features/photo/photo_editor_screen.dart';
import 'package:peel/features/settings/settings_screen.dart';
import 'package:peel/features/sound/sound_sheet.dart';
import 'package:peel/features/text/text_editor_screen.dart';
import 'package:peel/features/video/making_screen.dart';
import 'package:peel/features/video/video_editor_screen.dart';
import 'package:peel/library/library_store.dart';
import 'package:peel/library/sticker_record.dart';
import 'package:peel/sticker_engine/composer.dart';
import 'package:peel/sticker_engine/sticker_check.dart';
import 'package:peel/whatsapp/exporter.dart';
import 'package:peel/whatsapp/pack_models.dart';
import 'package:peel/whatsapp/pack_store.dart';
import 'package:peel/whatsapp/whatsapp_bridge.dart';
import 'package:peel_native/peel_native.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

// The editor and its controls are real. Only the video texture is a still.
class _Player extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
  @override
  Future<int> createWithOptions(VideoCreationOptions options) async => 1;
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.value(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 12),
      size: const Size.square(512),
    ),
  );
  @override
  Future<void> dispose(int playerId) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> play(int playerId) async {}
  @override
  Future<void> pause(int playerId) async {}
  Duration _position = Duration.zero;
  @override
  Future<void> seekTo(int playerId, Duration position) async {
    _position = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async => _position;
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => ColoredBox(
    color: PeelPairs.butter.fill,
    child: Image.asset('assets/stickers/dog.webp'),
  );
}

class _Frames extends Fake implements PeelNativeApi {
  // Hold both progress screens at the first processing step.
  @override
  Future<void> prepareSegmenter() async {}
  @override
  Future<SegmentResult> segmentSubject(
    String imagePath,
    String outPath,
    int maxSide,
  ) => Completer<SegmentResult>().future;
  @override
  Future<int> extractFrames(FrameJob job) => Completer<int>().future;
  final _frame = File('assets/stickers/dog.webp').readAsBytesSync();
  @override
  Future<Uint8List> videoThumbnail(
    String path,
    int timeMs,
    int maxSide,
  ) async => _frame;
}

class _Store extends Fake implements LibraryStore {
  @override
  File file(String name) => File('assets/stickers/$name');
  @override
  Future<int> storageBytes() async => 18500000;
  @override
  ({String path, int startMs, int durationMs})? soundSource(StickerRecord r) =>
      null;
}

class _PackStore extends Fake implements PackStore {
  @override
  Future<List<PackEntry>> packsInWhatsApp(
    StickerKind kind, {
    int room = 1,
  }) async => _packs;
  @override
  Future<String> suggestName(StickerKind kind) async => 'My stickers';
  @override
  Future<PackManifest> load() async => PackManifest(packs: _packs);
  @override
  File stickerFile(String identifier, String name) =>
      File('assets/stickers/$name');
}

class _Bridge extends Fake implements WhatsAppBridge {
  @override
  Future<WhatsAppStatus> status({String? identifier}) async =>
      const WhatsAppStatus(consumerInstalled: true, businessInstalled: false);
}

const _art = [
  'cat',
  'dog',
  'flame',
  'heart_ok',
  'star',
  'googly_eyes',
  'lol_same',
  'badge',
  'brb',
  'cloud',
  'on_my_way',
  'nope',
];
final _packs = [
  for (var i = 0; i < 3; i++)
    PackEntry(
      identifier: 'pack$i',
      name: ['Pets', 'Little joys', 'Quick replies'][i],
      publisher: 'Peel',
      kind: StickerKind.still,
      trayImageFile: 'cat.webp',
      imageDataVersion: 1,
      inWhatsApp: true,
      hasLocalChanges: i == 1,
      stickers: [
        for (final name in _art.skip(i * 3).take(3))
          StickerEntry(imageFile: '$name.webp', emojis: const []),
      ],
    ),
];
final _items = [
  for (var i = 0; i < _art.length; i++)
    StickerRecord(
      id: '$i',
      kind: StickerKind.still,
      source: StickerSource.photo,
      createdAt: DateTime.now().subtract(Duration(days: i ~/ 6)),
      webpFile: '${_art[i]}.webp',
      previewFile: '${_art[i]}.webp',
      sentToWhatsApp: i < 9,
      packIdentifier: i < 9 ? 'pack${i ~/ 3}' : null,
      packFile: i < 9 ? '${_art[i]}.webp' : null,
      recipe: i == 0 ? {} : null,
    ),
];

class _Library extends LibraryNotifier {
  _Library(this.empty);
  final bool empty;
  @override
  Future<List<StickerRecord>> build() async => empty ? [] : _items;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const output = String.fromEnvironment('OUTPUT', defaultValue: 'build/ui');
  const dark = bool.fromEnvironment('DARK');
  const compact = bool.fromEnvironment('COMPACT');
  const scale = String.fromEnvironment('SCALE', defaultValue: '1');
  setUpAll(() async {
    VideoPlayerPlatform.instance = _Player();
    for (final family in jsonDecode(
      await rootBundle.loadString('FontManifest.json'),
    ) as List) {
      final loader = FontLoader(family['family'] as String);
      for (final f in family['fonts'] as List) {
        loader.addFont(rootBundle.load(f['asset'] as String));
      }
      await loader.load();
    }
    Directory(output).createSync(recursive: true);
  });
  for (final page in [
    'home',
    'peeling',
    'making',
    'legacy-edit',
    'move',
    'changed',
    'updated',
    'sound-source',
    'library',
    'new',
    'sticker',
    'old',
    'packs',
    'pack',
    'selection',
    'pending',
    'delete',
    'rename',
    'ready',
    'sent',
    'missing',
    'settings',
    'photo',
    'edit',
    'video',
    'filter',
    'privacy',
    'sound-help',
    'rules',
    'text',
    'sound',
  ]) {
    testWidgets('render $page', (tester) async {
      PeelColors.dark = dark;
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        paths,
        (_) async => Directory(output).absolute.path,
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = compact
          ? const Size(320, 568)
          : const Size(393, 852);
      tester.view.padding = compact
          ? const FakeViewPadding(top: 20)
          : const FakeViewPadding(top: 59, bottom: 34);
      tester.view.viewPadding = tester.view.padding;
      addTearDown(tester.view.reset);
      final boundary = GlobalKey();
      late BuildContext host;
      late WidgetRef ref;
      final screen = switch (page) {
        'settings' => const SettingsScreen(),
        'privacy' => InfoPage.privacy(),
        'rules' => InfoPage.rulesHelp(),
        'sound-help' => InfoPage.soundHelp(),
        'ready' => const ReadyScreen(id: '9'),
        'updated' => const ReadyScreen(id: '3'),
        'peeling' => const PeelingScreen(imagePath: 'assets/stickers/cat.webp'),
        'sent' => const SentScreen(id: '0'),
        'missing' => const NoWhatsAppScreen(id: '9'),
        _ => const HomeScreen(),
      };
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryProvider.overrideWith(() => _Library(page == 'home')),
            libraryStoreProvider.overrideWith((_) async => _Store()),
            packStoreProvider.overrideWith((_) async => _PackStore()),
            bridgeProvider.overrideWith((_) => _Bridge()),
            nativeProvider.overrideWith((_) => _Frames()),
            exporterProvider.overrideWith(
              (_) async => WhatsAppExporter(
                library: _Store(),
                packs: _PackStore(),
                bridge: _Bridge(),
                isIOS: true,
              ),
            ),
          ],
          child: RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildPeelTheme().copyWith(platform: TargetPlatform.iOS),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(double.parse(scale)),
                  disableAnimations: compact,
                ),
                child: child!,
              ),
              home: Consumer(
                builder: (context, r, _) {
                  host = context;
                  ref = r;
                  return screen;
                },
              ),
            ),
          ),
        ),
      );
      Future<void> draw() async {
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 200));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 32)),
          );
        }
        await tester.pump();
      }

      await draw();
      if (page == 'move') {
        for (final pack in _packs.skip(1)) {
          final file = _PackStore().stickerFile(
            pack.identifier,
            pack.userStickers.first.imageFile,
          );
          await tester.runAsync(() async {
            if (!host.mounted) return;
            await precacheImage(ResizeImage(FileImage(file), width: 128), host);
          });
        }
      }
      if (const [
        'sticker',
        'old',
        'legacy-edit',
        'changed',
        'pack',
      ].contains(page)) {
        final art = switch (page) {
          'sticker' || 'pack' => 'cat',
          'changed' => 'heart_ok',
          _ => 'dog',
        };
        await tester.runAsync(() async {
          if (!host.mounted) return;
          await precacheImage(
            ResizeImage(
              FileImage(File('assets/stickers/$art.webp')),
              width: 256,
              height: 256,
            ),
            host,
          );
        });
        await tester.pump();
      }
      if (!host.mounted) throw StateError('Lost preview host');
      switch (page) {
        case 'new':
        case 'sound-source':
          showCreateSheet(host, ref, forSound: page == 'sound-source');
        case 'legacy-edit':
          editSticker(host, ref, _items[1]);
        case 'move':
          choosePack(
            host,
            ref,
            kind: StickerKind.still,
            excludeIdentifier: _packs.first.identifier,
          );
        case 'changed':
          showStickerDetail(host, _items[3]);
        case 'sound':
          showSoundSheet(host);
        case 'sticker':
        case 'old':
          showStickerDetail(host, _items[page == 'old' ? 1 : 0]);
        case 'delete':
          confirmDeletion(host, 3, pack: _packs.first);
        case 'rename':
          choosePackName(host, current: _packs.first.name);
        case 'packs':
        case 'pack':
          await tester.tap(find.text('Packs'));
          await draw();
          if (page == 'pack') {
            final name = find.text(compact ? 'Quick replies' : 'Pets').first;
            await tester.ensureVisible(name);
            await tester.tap(name);
          }
        case 'pending':
          await tester.tap(
            find.textContaining(RegExp(r'^Add (?:3 )?to WhatsApp$')).first,
          );
        case 'selection':
          await tester.longPress(find.byType(StickerTile).first);
        case 'filter':
          await tester.tap(find.byTooltip('Filter stickers'));
        case 'making':
        case 'video':
          final info = VideoInfo(
            durationMs: 12000,
            width: 512,
            height: 512,
            hasAudio: true,
          );
          ref
              .read(videoDraftProvider.notifier)
              .start(
                VideoDraft(
                  path: 'sample.mp4',
                  info: info,
                  startMs: 1200,
                  lengthMs: 5200,
                  crop: centeredCrop(info),
                ),
              );
          Navigator.of(host).push(
            MaterialPageRoute<void>(
              builder: (_) => page == 'making'
                  ? const MakingScreen()
                  : const VideoEditorScreen(),
            ),
          );
        case 'photo':
        case 'edit':
        case 'text':
          final image = (await tester.runAsync(() async {
            final codec = await ui.instantiateImageCodec(
              File('assets/stickers/cat.webp').readAsBytesSync(),
              targetWidth: 512,
            );
            final frame = await codec.getNextFrame();
            codec.dispose();
            return frame.image;
          }))!;
          ref
              .read(photoDraftProvider.notifier)
              .start(
                PhotoDraft(
                  sourcePath: 'assets/stickers/cat.webp',
                  editing: page == 'edit' ? _items.first : null,
                  segmentStatus: 'ok',
                  composition: PhotoComposition(
                    original: image,
                    cutout: image.clone(),
                    mode: CutMode.cutout,
                  ),
                ),
              );
          if (host.mounted) {
            Navigator.of(host).push(
              MaterialPageRoute<void>(
                builder: (_) => page != 'text'
                    ? const PhotoEditorScreen()
                    : const TextEditorScreen(forVideo: false),
              ),
            );
          }
      }
      await draw();
      if (page == 'text') {
        await tester.enterText(find.byType(TextField), 'Hi there');
        await draw();
      }
      final layer =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      Future<void> capture(String name) async {
        await tester.runAsync(() async {
          final image = await layer.toImage();
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          File('$output/$name.png')
              .writeAsBytesSync(data!.buffer.asUint8List());
          image.dispose();
        });
      }

      await capture(page);
      if (page == 'pack' && !compact && const bool.fromEnvironment('MOTION')) {
        await tester.runAsync(() async {
          Directory('$output/motion').createSync();
        });
        final tile = find.byType(StickerTile).first;
        final start = tester.getCenter(tile);
        var frame = 0;
        Future<void> sample(int frames) async {
          for (var i = 0; i < frames; i++) {
            await tester.pump(const Duration(microseconds: 16667));
            await capture('motion/${frame++}');
          }
        }

        final press = await tester.startGesture(start);
        await tester.pump();
        await sample(5);
        await press.up();
        await tester.pump();
        expect(find.text('Sent in Pets'), findsOneWidget);
        expect(find.text('Move to another pack'), findsOneWidget);
        await sample(19);
        final close = await tester.startGesture(
          tester.getCenter(find.byTooltip('Close').hitTestable()),
        );
        await tester.pump();
        await sample(5);
        await close.up();
        await tester.pump();
        await sample(16);
        expect(find.byType(BottomSheet), findsOneWidget);
        expect(tester.getCenter(tile), start);
      }
      // Editors release their draft a microtask after leaving the route.
      // Let them do so while the application scope is still mounted.
      if (host.mounted && Navigator.of(host).canPop()) {
        Navigator.of(host).pop();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }
}
