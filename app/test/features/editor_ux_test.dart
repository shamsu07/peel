import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/app_state.dart';
import 'package:peel/core/design/theme.dart';
import 'package:peel/core/design/tokens.dart';
import 'package:peel/core/design/typography.dart';
import 'package:peel/core/widgets/common.dart';
import 'package:peel/create/drafts.dart';
import 'package:peel/features/photo/photo_editor_screen.dart';
import 'package:peel/features/sound/sound_play_button.dart';
import 'package:peel/features/text/text_editor_screen.dart';
import 'package:peel/features/video/video_frame_preview.dart';
import 'package:peel/library/sticker_record.dart';
import 'package:peel/sticker_engine/caption.dart';
import 'package:peel/sticker_engine/composer.dart';
import 'package:peel_native/peel_native.dart';

class _VideoFrames extends Fake implements PeelNativeApi {
  late Uint8List frame;

  @override
  Future<Uint8List> videoThumbnail(
    String path,
    int timeMs,
    int maxSide,
  ) async => frame;
}

void main() {
  setUpAll(() => PeelType.useBrandFonts = false);

  Future<ProviderContainer> openEditor(
    WidgetTester tester,
    Widget screen, {
    bool compact = false,
    bool cutout = false,
    int photoSize = 512,
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = compact ? const Size(320, 568) : const Size(393, 852);
    addTearDown(tester.view.reset);
    PeelColors.dark = compact;
    addTearDown(() => PeelColors.dark = false);
    final frames = _VideoFrames();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [nativeProvider.overrideWith((_) => frames)],
        child: MaterialApp(
          theme: buildPeelTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(compact ? 2 : 1),
              disableAnimations: compact,
            ),
            child: child!,
          ),
          home: const Scaffold(body: Text('Library')),
        ),
      ),
    );
    final context = tester.element(find.text('Library'));
    final container = ProviderScope.containerOf(context, listen: false);
    final original = (await tester.runAsync(
      () => createTestImage(width: photoSize, height: photoSize),
    ))!;
    if (screen is TextEditorScreen && screen.forVideo) {
      final data = await tester.runAsync(
        () => original.toByteData(format: ui.ImageByteFormat.png),
      );
      frames.frame = data!.buffer.asUint8List();
      final info = VideoInfo(
        durationMs: 4000,
        width: 512,
        height: 512,
        hasAudio: false,
      );
      container
          .read(videoDraftProvider.notifier)
          .start(
            VideoDraft(
              path: 'test.mp4',
              info: info,
              startMs: 0,
              lengthMs: info.durationMs,
              crop: centeredCrop(info),
            ),
          );
    }
    container
        .read(photoDraftProvider.notifier)
        .start(
          PhotoDraft(
            sourcePath: 'test.jpg',
            segmentStatus: cutout ? 'ok' : 'noSubject',
            composition: PhotoComposition(
              original: original,
              cutout: cutout ? original.clone() : null,
              mode: cutout ? CutMode.cutout : CutMode.whole,
            ),
          ),
        );
    if (context.mounted) {
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => screen));
    }
    await tester.pumpAndSettle();
    return container;
  }

  for (final video in [false, true]) {
    testWidgets(
      '${video ? 'video' : 'photo'} caption tools return without a preview jump',
      (tester) async {
        await openEditor(tester, TextEditorScreen(forVideo: video));
        if (video) expect(find.byType(VideoFramePreview), findsOneWidget);
        // The home indicator consumes the first 34 points of the keyboard.
        tester.view.viewPadding = const FakeViewPadding(top: 59, bottom: 34);
        Future<void> keyboard(double inset) async {
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          tester.view.padding = FakeViewPadding(
            top: 59,
            bottom: inset < 34 ? 34 - inset : 0,
          );
          await tester.pump(const Duration(milliseconds: 16));
        }

        await keyboard(0);
        final preview = find.byType(Checkerboard);
        final field = find.byType(TextField);
        final resting = tester.getRect(preview);
        final done = tester.getCenter(find.text('Done'));
        await tester.enterText(field, 'brb');
        const insets = [
          0.0,
          1.0,
          18.0,
          34.0,
          80.0,
          150.0,
          240.0,
          300.0,
          322.0,
          336.0,
        ];
        var previous = resting.height;
        for (final inset in insets) {
          await keyboard(inset);
          final height = tester.getSize(preview).height;
          expect(height, lessThanOrEqualTo(previous));
          previous = height;
        }
        await tester.pumpAndSettle();
        expect(find.text('Bubble'), findsNothing);
        await tester.tap(find.byTooltip('Hide keyboard'));
        for (final inset in insets.reversed) {
          await keyboard(inset);
          final rect = tester.getRect(preview);
          expect(rect.height, inInclusiveRange(previous, resting.height));
          expect(rect.top, closeTo(resting.top, 0.1));
          expect(field.hitTestable(), findsOneWidget);
          if (inset <= 150) {
            for (final font in CaptionFont.values) {
              final name = font.uppercase
                  ? font.label.toUpperCase()
                  : font.label;
              expect(find.text(name).hitTestable(), findsOneWidget);
            }
          }
          if (inset <= 34) expect(tester.getCenter(find.text('Done')), done);
          previous = rect.height;
        }
        await tester.pumpAndSettle();
        expect(tester.getRect(preview), resting);
        expect(tester.widget<TextField>(field).controller!.text, 'brb');
        expect(find.byTooltip('Hide keyboard'), findsNothing);
      },
    );
  }

  testWidgets('large text and keyboard keep navigation and Done in reach', (
    tester,
  ) async {
    final container = await openEditor(
      tester,
      const TextEditorScreen(forVideo: false),
      compact: true,
    );
    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(find.byTooltip('Remove text'), findsNothing);
    await tester.ensureVisible(field);
    await tester.enterText(field, '0123456789012345678901234567890123456789');
    tester.view.viewInsets = const FakeViewPadding(bottom: 268);
    await tester.pumpAndSettle();
    expect(find.text('40/40'), findsOneWidget);
    expect(find.byTooltip('Hide keyboard'), findsOneWidget);
    expect(find.text('Bubble'), findsNothing);
    expect(find.byTooltip('Back').hitTestable(), findsOneWidget);
    expect(find.text('Done').hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(find.text('Done')).dy, lessThan(300));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
    expect(
      container.read(photoDraftProvider)!.composition.caption!.text.length,
      40,
    );
  });

  testWidgets('caption position and font stay adjustable with VoiceOver', (
    tester,
  ) async {
    final container = await openEditor(
      tester,
      const TextEditorScreen(forVideo: false),
    );
    await tester.enterText(find.byType(TextField), 'Hi');
    await tester.pumpAndSettle();
    final position = find.bySemanticsLabel('Text position');
    final node = tester.getSemantics(position);
    expect(node.value, '84% from top');
    node.owner!.performAction(node.id, ui.SemanticsAction.decrease);
    await tester.pumpAndSettle();
    expect(tester.getSemantics(position).value, '79% from top');
    await tester.tap(find.bySemanticsLabel('Comic font'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    final caption = container.read(photoDraftProvider)!.composition.caption!;
    expect(caption.centerY, closeTo(0.79, 0.001));
    expect(caption.font, CaptionFont.comic);
  });

  testWidgets('a tiny photo warns before saving', (tester) async {
    await openEditor(tester, const PhotoEditorScreen(), photoSize: 24);
    expect(find.textContaining('may look blurry'), findsOneWidget);
    expect(find.text('Save sticker').hitTestable(), findsOneWidget);
  });

  testWidgets('an existing audio file stays quiet and is not a recording', (
    tester,
  ) async {
    final container = await openEditor(tester, const PhotoEditorScreen());
    container
        .read(photoDraftProvider.notifier)
        .update(
          (d) => d.copyWith(
            sound: const StickerSound(
              origin: SoundOrigin.file,
              path: 'sound.m4a',
              startMs: 0,
              durationMs: 1900,
            ),
          ),
        );
    await tester.pumpAndSettle();
    final button = tester.widget<SoundPlayButton>(find.byType(SoundPlayButton));
    expect(button.autoplay, isFalse);
    await tester.tap(find.text('Edit sound'));
    await tester.pumpAndSettle();
    expect(find.text('Record'), findsOneWidget);
    expect(find.text('Record again'), findsNothing);
  });

  testWidgets(
    'back protects changed photos and leaves untouched photos alone',
    (tester) async {
      final container = await openEditor(
        tester,
        const PhotoEditorScreen(),
        compact: true,
      );
      expect(find.text('Cut-out'), findsNothing);
      expect(find.text('Save sticker').hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text('White edge'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('White edge'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Discard this sticker?'), findsOneWidget);
      await tester.ensureVisible(find.text('Keep editing'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(
        container.read(photoDraftProvider)!.composition.whiteEdge,
        isFalse,
      );
      await tester.tap(find.text('White edge'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Library'), findsOneWidget);
      expect(container.read(photoDraftProvider), isNull);
    },
  );

  testWidgets('framing follows slanted drags and pinches on a scrolling page', (
    tester,
  ) async {
    final container = await openEditor(
      tester,
      const PhotoEditorScreen(),
      compact: true,
      cutout: true,
    );
    PhotoComposition c() => container.read(photoDraftProvider)!.composition;
    final page = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    // Small phone, large text: the page scrolls, so it competes for drags.
    expect(page.position.maxScrollExtent, greaterThan(0));
    final centre = tester.getCenter(find.byType(Checkerboard));

    final finger = await tester.startGesture(centre);
    await finger.moveBy(const Offset(2, 30));
    await finger.moveBy(const Offset(40, 0));
    await finger.up();
    await tester.pumpAndSettle();
    expect(c().pan.dx, greaterThan(0));
    expect(c().pan.dy, greaterThan(0));
    expect(page.position.pixels, 0);

    final a = await tester.startGesture(centre - const Offset(20, 0));
    await a.moveBy(const Offset(0, 20));
    final b = await tester.startGesture(centre + const Offset(20, 20));
    for (var i = 0; i < 5; i++) {
      await a.moveBy(const Offset(-6, 0));
      await b.moveBy(const Offset(6, 0));
    }
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    // 40 apart to 100 apart.
    expect(c().zoom, closeTo(2.5, 0.05));
    expect(page.position.pixels, 0);
  });

  testWidgets('switching cut-out modes preserves framing until discard', (
    tester,
  ) async {
    final container = await openEditor(
      tester,
      const PhotoEditorScreen(),
      cutout: true,
    );
    await tester.drag(find.byType(Checkerboard), const Offset(60, 0));
    await tester.pumpAndSettle();
    Offset pan() => container.read(photoDraftProvider)!.composition.pan;
    final moved = pan();
    expect(moved.dx, greaterThan(0));
    await tester.tap(find.text('Whole photo'));
    await tester.pumpAndSettle();
    expect(pan(), Offset.zero);
    await tester.tap(find.text('Cut-out'));
    await tester.pumpAndSettle();
    expect(pan(), moved);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
    expect(container.read(photoDraftProvider), isNull);
  });
}
