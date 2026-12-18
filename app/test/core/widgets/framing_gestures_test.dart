import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/core/widgets/framing_gestures.dart';
import 'package:peel/create/drafts.dart';
import 'package:peel/sticker_engine/composer.dart';
import 'package:peel_native/peel_native.dart';

void main() {
  group('FramingGestures', () {
    late Offset pan;
    late double zoom;
    late int starts, ends, doubleTaps;
    late ScrollController scroll;

    /// The framing area inside a page that scrolls, as on a small phone.
    Future<void> pump(WidgetTester tester) async {
      pan = Offset.zero;
      zoom = 1;
      starts = ends = doubleTaps = 0;
      scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: Column(
                children: [
                  SizedBox.square(
                    dimension: 300,
                    child: FramingGestures(
                      onStart: () => starts++,
                      onUpdate: (p, z, _) {
                        pan += p;
                        zoom *= z;
                      },
                      onEnd: () => ends++,
                      onDoubleTap: () => doubleTaps++,
                      child: const ColoredBox(color: Color(0xFF888888)),
                    ),
                  ),
                  const SizedBox(height: 2000),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Offset at(WidgetTester tester, Offset d) =>
        tester.getTopLeft(find.byType(FramingGestures)) + d;

    testWidgets(
      'a drag that starts downwards moves the picture, not the page',
      (tester) async {
        await pump(tester);
        final finger = await tester.startGesture(
          at(tester, const Offset(150, 100)),
        );
        // Mostly down at first: enough to start a page scroll on its own.
        await finger.moveBy(const Offset(2, 30));
        await finger.moveBy(const Offset(40, 10));
        await finger.up();
        await tester.pumpAndSettle();
        expect(scroll.offset, 0);
        expect(pan, const Offset(42, 40));
        expect((starts, ends), (1, 1));
      },
    );

    testWidgets('a pinch that wobbles first still zooms', (tester) async {
      await pump(tester);
      final a = await tester.startGesture(
        at(tester, const Offset(130, 150)),
        pointer: 1,
      );
      // The first finger drifts down before the second lands.
      await a.moveBy(const Offset(0, 24));
      final b = await tester.startGesture(
        at(tester, const Offset(170, 174)),
        pointer: 2,
      );
      for (var i = 0; i < 10; i++) {
        await a.moveBy(const Offset(-6, 0));
        await b.moveBy(const Offset(6, 0));
      }
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
      expect(scroll.offset, 0);
      // 40 px apart to 160 px apart.
      expect(zoom, closeTo(4, 0.05));
      expect((starts, ends), (1, 1));
    });

    testWidgets('zoom carries on when a finger lifts and lands again', (
      tester,
    ) async {
      await pump(tester);
      final a = await tester.startGesture(
        at(tester, const Offset(100, 150)),
        pointer: 1,
      );
      final b = await tester.startGesture(
        at(tester, const Offset(200, 150)),
        pointer: 2,
      );
      await b.moveBy(const Offset(100, 0)); // 100 → 200 apart: x2
      await b.up();
      await a.moveBy(const Offset(10, 0)); // one finger: a drag
      final c = await tester.startGesture(
        at(tester, const Offset(160, 150)),
        pointer: 3,
      );
      await c.moveBy(const Offset(50, 0)); // 50 → 100 apart: x2 more
      await a.up();
      await c.up();
      await tester.pumpAndSettle();
      expect(zoom, closeTo(4, 0.05));
      expect((starts, ends), (1, 1));
    });

    testWidgets('double-tap resets, slow taps and drags don’t', (tester) async {
      await pump(tester);
      final p = at(tester, const Offset(150, 150));
      await tester.tapAt(p);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(p);
      expect(doubleTaps, 1);

      await tester.pump(const Duration(seconds: 1));
      await tester.tapAt(p);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tapAt(p);
      expect(doubleTaps, 1);

      await tester.pump(const Duration(seconds: 1));
      await tester.dragFrom(p, const Offset(40, 0));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(p);
      expect(doubleTaps, 1);
      await tester.pumpAndSettle();
    });
  });

  group('zoom follows the fingers', () {
    test('whole photo: the point under the fingers stays put', () async {
      final image = await createTestImage(width: 400, height: 300);
      final c = PhotoComposition(original: image, mode: CutMode.whole);
      const focal = Offset(150, 140); // 50, 40 from the centre of 200
      final z = c.zoomAround(2, focal, 200);
      // The photo pixel under the focal point, from the photo's centre.
      Offset under(PhotoComposition p) {
        final side = 300 / p.zoom;
        return Offset(p.pan.dx * 400, p.pan.dy * 300) +
            const Offset(50, 40) * (side / 200);
      }

      expect(z.zoom, 2);
      expect(under(z).dx, closeTo(under(c).dx, 0.001));
      expect(under(z).dy, closeTo(under(c).dy, 0.001));
    });

    test('cut-out: the subject point under the fingers stays put', () async {
      final image = await createTestImage(width: 200, height: 200);
      final c = PhotoComposition(original: image, cutout: image);
      final z = c.zoomAround(2, const Offset(140, 80), 200);
      expect(z.zoom, 2);
      expect(z.pan.dx, closeTo(-0.2, 0.001));
      expect(z.pan.dy, closeTo(0.1, 0.001));
    });

    test('zoom stays between fit and 4x', () async {
      final image = await createTestImage(width: 200, height: 200);
      final c = PhotoComposition(original: image, cutout: image);
      expect(c.zoomAround(0.5, const Offset(100, 100), 200).zoom, 1);
      expect(c.zoomAround(9, const Offset(100, 100), 200).zoom, 4);
    });

    final hd = VideoInfo(
      durationMs: 5000,
      width: 1920,
      height: 1080,
      hasAudio: true,
    );

    test('video: a drag moves the square with the finger', () {
      final crop = framedCrop(
        centeredCrop(hd),
        hd,
        pan: const ui.Offset(30, 0),
        previewSide: 300,
      );
      // 30 preview px of 300 is 108 of 1080 video px, to the left.
      expect(crop.left * 1920, closeTo(420 - 108, 0.001));
      expect(crop.size, 1);
    });

    test('video: a pinch keeps the point under the fingers', () {
      final from = SquareCrop(left: 312 / 1920, top: 0, size: 1);
      final crop = framedCrop(
        from,
        hd,
        pan: ui.Offset.zero,
        zoom: 2,
        focal: const ui.Offset(150, 150),
        previewSide: 300,
      );
      expect(crop.size, 0.5);
      // The centre stays at 852, 540 in video pixels.
      expect(crop.left * 1920 + 270, closeTo(852, 0.001));
      expect(crop.top * 1080 + 270, closeTo(540, 0.001));
    });

    test('video: the square stays inside the frame and zoom limits', () {
      final crop = framedCrop(
        centeredCrop(hd),
        hd,
        pan: const ui.Offset(-5000, 900),
        zoom: 10,
        focal: const ui.Offset(300, 300),
        previewSide: 300,
      );
      expect(crop.size, 0.4);
      expect(crop.left, closeTo(1 - 0.4 * 1080 / 1920, 0.0001));
      expect(crop.top, 0);
      final out = framedCrop(
        crop,
        hd,
        pan: ui.Offset.zero,
        zoom: 0.1,
        previewSide: 300,
      );
      expect(out.size, 1);
      expect(out.top, 0);
      expect(out.left, inInclusiveRange(0, 1 - 1080 / 1920));
    });
  });
}
