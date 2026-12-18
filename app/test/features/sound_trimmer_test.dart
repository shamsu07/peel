import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/core/design/typography.dart';
import 'package:peel/features/sound/sound_sheet.dart';
import 'package:peel/features/sound/sound_trimmer.dart';

void main() {
  setUpAll(() => PeelType.useBrandFonts = false);

  test('clock rounds into the next minute', () {
    expect(clock(59999), '1:00.0');
    expect(clock(163250), '2:43.3');
  });

  group('fitPart', () {
    test('keeps the part inside the sound', () {
      expect(fitPart(totalMs: 8000, startMs: 7000, lengthMs: 3000), (
        5000,
        3000,
      ));
      expect(fitPart(totalMs: 8000, startMs: -200, lengthMs: 3000), (0, 3000));
    });

    test('never longer than 10 s or the sound', () {
      expect(fitPart(totalMs: 60000, startMs: 0, lengthMs: 15000), (0, 10000));
      expect(fitPart(totalMs: 4200, startMs: 0, lengthMs: 10000), (0, 4200));
    });

    test('never shorter than 0.5 s, unless the sound is', () {
      expect(fitPart(totalMs: 8000, startMs: 0, lengthMs: 100), (0, 500));
      expect(fitPart(totalMs: 350, startMs: 0, lengthMs: 100), (0, 350));
    });
  });

  group('SoundTrimmer', () {
    late (int, int) part;
    late ScrollController scroll;

    // A 444 pt strip leaves 400 pt of track between the outside handles.
    Future<void> pump(
      WidgetTester tester, {
      int total = 10000,
      int start = 2000,
      int length = 4000,
      double width = 444,
      List<Uint8List?>? frames,
    }) async {
      part = (start, length);
      scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            // A page that scrolls, as the editors do on small phones.
            body: SingleChildScrollView(
              controller: scroll,
              child: Column(
                children: [
                  Center(
                    child: SizedBox(
                      width: width,
                      child: StatefulBuilder(
                        builder: (context, setState) => SoundTrimmer(
                          totalMs: total,
                          frames: frames,
                          startMs: part.$1,
                          lengthMs: part.$2,
                          minMs: 500,
                          maxMs: 10000,
                          onChanged: (s, l) => setState(() => part = (s, l)),
                        ),
                      ),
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

    Finder handle(String label) => find.bySemanticsLabel(label);
    Finder middle() => find.bySemanticsLabel(RegExp('^Chosen part'));

    /// Where the strip starts on screen.
    double stripLeft(WidgetTester tester) =>
        tester.getTopLeft(find.byType(SoundTrimmer)).dx;

    testWidgets('dragging the end trims it', (tester) async {
      await pump(tester);
      // 400 pt of track for 10 s: 40 pt is 1 s.
      await tester.drag(handle('End of the sound'), const Offset(-40, 0));
      expect(part, (2000, 3000));
    });

    testWidgets('dragging the start keeps the end', (tester) async {
      await pump(tester);
      await tester.drag(handle('Start of the sound'), const Offset(40, 0));
      expect(part, (3000, 3000));
    });

    testWidgets('the ends stop at 0.5 s apart', (tester) async {
      await pump(tester);
      await tester.drag(handle('End of the sound'), const Offset(-300, 0));
      expect(part, (2000, 500));
    });

    testWidgets('the part moves but stays inside the sound', (tester) async {
      await pump(tester);
      await tester.drag(middle(), const Offset(1000, 0));
      expect(part, (6000, 4000));
    });

    testWidgets('the end stops at the sound’s end', (tester) async {
      await pump(tester, total: 6000, start: 1000, length: 3000);
      await tester.drag(handle('End of the sound'), const Offset(500, 0));
      expect(part, (1000, 5000));
    });

    testWidgets('a long sound keeps the part to 10 s', (tester) async {
      await pump(tester, total: 60000, start: 0, length: 9000);
      await tester.drag(handle('End of the sound'), const Offset(200, 0));
      expect(part, (0, 10000));
    });

    testWidgets('tapping the strip moves the part there', (tester) async {
      await pump(tester);
      // 8 s along the track.
      await tester.tapAt(
        Offset(stripLeft(tester) + 22 + 320, tester.getCenter(middle()).dy),
      );
      expect(part, (6000, 4000));
    });

    testWidgets('a slanted drag trims instead of scrolling the page', (
      tester,
    ) async {
      await pump(tester);
      final finger = await tester.startGesture(
        tester.getCenter(handle('End of the sound')),
      );
      await finger.moveBy(const Offset(-4, 30));
      await finger.moveBy(const Offset(-36, 10));
      await finger.up();
      await tester.pumpAndSettle();
      expect(scroll.offset, 0);
      expect(part, (2000, 3000));
    });

    testWidgets('a half-second part of ten minutes keeps handles to hold', (
      tester,
    ) async {
      await pump(tester, total: 600000, start: 300000, length: 500, width: 332);
      for (final control in [
        handle('Start of the sound'),
        middle(),
        handle('End of the sound'),
      ]) {
        expect(tester.getSize(control).width, greaterThanOrEqualTo(48));
      }
      // The handles sit outside the part, so they never cover each other.
      expect(
        tester.getCenter(handle('End of the sound')).dx -
            tester.getCenter(handle('Start of the sound')).dx,
        greaterThanOrEqualTo(48),
      );
    });

    testWidgets('resting on a handle zooms in for fine trimming', (
      tester,
    ) async {
      // 288 pt of track for ten minutes: 2 s a point without zoom.
      await pump(tester, total: 600000, start: 300000, length: 500, width: 332);
      final end = handle('End of the sound');
      final restX = tester.getRect(end).right;
      final finger = await tester.startGesture(tester.getCenter(end));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      // The handle stays under the finger as the strip zooms in.
      expect(tester.getRect(end).right, closeTo(restX, 0.5));
      // Zoomed to 2 s across the strip: a quarter of it is half a second.
      await finger.moveBy(const Offset(72, 0));
      expect(part, (300000, 1000));
      await finger.up();
      await tester.pumpAndSettle();
      // Let go and the whole sound is back.
      final x = stripLeft(tester) + 22 + 301000 / 600000 * 288;
      expect(tester.getRect(end).right, closeTo(x + 48, 0.5));
      expect(tester.takeException(), isNull);
    });

    for (final (name, start, held, move, after) in [
      ('the end, with the start at the far left', 400, 'End', 40, (400, 6125)),
      (
        'the start, with the end at the far right',
        23700,
        'Start',
        -40,
        (22475, 6125),
      ),
    ]) {
      testWidgets('holding $name keeps both handles in view', (tester) async {
        await pump(tester, total: 29000, start: start, length: 4900);
        final left = stripLeft(tester);
        // The grips are the outer 22 pt of each 48 pt handle.
        double startGrip() =>
            tester.getRect(handle('Start of the sound')).left + 26;
        double endGrip() =>
            tester.getRect(handle('End of the sound')).right - 26;
        // The part itself, between the grips.
        double width() => endGrip() - startGrip() - 44;
        final before = width();
        final finger = await tester.startGesture(
          tester.getCenter(handle('$held of the sound')),
        );
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
        // 29 s across the strip before, 12.25 s after.
        expect(width(), closeTo(before * 29000 / 12250, 0.5));
        expect(startGrip(), greaterThanOrEqualTo(left - 0.5));
        expect(endGrip(), lessThanOrEqualTo(left + 444.5));
        // Zoomed to 12.25 s across 400 pt.
        await finger.moveBy(Offset(move.toDouble(), 0));
        expect(part, after);
        await finger.up();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a quick drag doesn’t zoom', (tester) async {
      await pump(tester, total: 600000, start: 300000, length: 500, width: 332);
      final end = handle('End of the sound');
      final finger = await tester.startGesture(tester.getCenter(end));
      await tester.pump(const Duration(milliseconds: 100));
      await finger.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 100));
      await finger.moveBy(const Offset(-20, 0));
      await tester.pump(const Duration(milliseconds: 100));
      // 20 pt at 2 s a point is ten seconds out, then back.
      expect(part, (300000, 500));
      await finger.up();
      await tester.pumpAndSettle();
    });

    testWidgets('a zoomed strip slides along at its edge', (tester) async {
      await pump(tester, total: 600000, start: 300000, length: 500, width: 332);
      final finger = await tester.startGesture(
        tester.getCenter(handle('End of the sound')),
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      // Near the right end of the strip.
      await finger.moveBy(const Offset(132, 0));
      final reached = part.$2;
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      // The end kept going with the finger held still.
      expect(part.$2, greaterThan(reached + 400));
      expect(part.$2, lessThanOrEqualTo(10000));
      await finger.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('a video shows its frames, zoomed in too', (tester) async {
      final pixel = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
      );
      await pump(
        tester,
        total: 60000,
        start: 28000,
        length: 1000,
        frames: [for (var i = 0; i < 10; i++) pixel],
      );
      expect(handle('Start of clip'), findsOneWidget);
      expect(handle('End of clip'), findsOneWidget);
      expect(find.byType(Image), findsNWidgets(10));
      final finger = await tester.startGesture(
        tester.getCenter(handle('End of clip')),
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      // 2.5 s across the strip: one frame repeats to fill it.
      expect(find.byType(Image).evaluate().length, greaterThanOrEqualTo(10));
      await finger.up();
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNWidgets(10));
      expect(tester.takeException(), isNull);
    });
  });
}
