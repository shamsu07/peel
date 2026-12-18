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

    Future<void> pump(
      WidgetTester tester, {
      int total = 10000,
      int start = 2000,
      int length = 4000,
      double width = 400,
      Widget? timeline,
    }) async {
      part = (start, length);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: StatefulBuilder(
                  builder: (context, setState) => SoundTrimmer(
                    totalMs: total,
                    timeline: timeline,
                    startMs: part.$1,
                    lengthMs: part.$2,
                    minMs: 500,
                    maxMs: 10000,
                    onChanged: (s, l) => setState(() => part = (s, l)),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    Finder handle(String label) => find.bySemanticsLabel(label);

    testWidgets('dragging the end trims it', (tester) async {
      await pump(tester);
      // 400 px for 10 s: 40 px is 1 s.
      await tester.drag(handle('End of the sound'), const Offset(-40, 0));
      expect(part.$1, 2000);
      expect(part.$2, closeTo(3000, 60));
    });

    testWidgets('dragging the start keeps the end', (tester) async {
      await pump(tester);
      await tester.drag(handle('Start of the sound'), const Offset(40, 0));
      expect(part.$1 + part.$2, 6000);
      expect(part.$1, closeTo(3000, 60));
    });

    testWidgets('the ends stop at 0.5 s apart', (tester) async {
      await pump(tester);
      await tester.drag(handle('End of the sound'), const Offset(-300, 0));
      expect(part, (2000, 500));
    });

    testWidgets('the part moves but stays inside the sound', (tester) async {
      await pump(tester);
      await tester.drag(
        find.bySemanticsLabel(RegExp('^Chosen part')),
        const Offset(1000, 0),
      );
      expect(part, (6000, 4000));
    });

    testWidgets('the end stops at the sound’s end', (tester) async {
      await pump(tester, total: 6000, start: 1000, length: 3000);
      await tester.drag(handle('End of the sound'), const Offset(500, 0));
      expect(part, (1000, 5000));
    });

    testWidgets('a half-second selection in ten minutes stays precise', (
      tester,
    ) async {
      await pump(tester, total: 600000, start: 300000, length: 500, width: 288);
      final start = handle('Start of the sound');
      final end = handle('End of the sound');
      final middle = find.bySemanticsLabel(RegExp('^Chosen part'));
      for (final control in [start, middle, end]) {
        expect(tester.getSize(control).width, greaterThanOrEqualTo(48));
      }
      // At 288 pt the focused strip spans one second. A quarter of the
      // strip must add 250 ms, even with a ten-minute source.
      await tester.drag(end, const Offset(72, 0));
      expect(part, (300000, 750));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('video overview jumps through the full clip without resizing', (
      tester,
    ) async {
      await pump(
        tester,
        total: 60000,
        start: 0,
        length: 4000,
        timeline: const ColoredBox(color: Color(0xFF444444)),
      );
      await tester.tap(handle('Jump through the full video'));
      await tester.pumpAndSettle();
      expect(part, (28000, 4000));
      expect(handle('Start of clip'), findsOneWidget);
      expect(handle('End of clip'), findsOneWidget);
    });

    testWidgets('a long sound keeps the part to 10 s', (tester) async {
      await pump(tester, total: 60000, start: 0, length: 9000);
      await tester.drag(handle('End of the sound'), const Offset(200, 0));
      expect(part, (0, 10000));
    });
  });
}
