import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/core/design/typography.dart';
import 'package:peel/features/sound/sound_sheet.dart';
import 'package:peel/features/sound/sound_trimmer.dart';

void main() {
  setUpAll(() => PeelType.useBrandFonts = false);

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
    }) async {
      part = (start, length);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                child: StatefulBuilder(
                  builder: (context, setState) => SoundTrimmer(
                    totalMs: total,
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

    testWidgets('a long sound keeps the part to 10 s', (tester) async {
      await pump(tester, total: 60000, start: 0, length: 9000);
      await tester.drag(handle('End of the sound'), const Offset(200, 0));
      expect(part, (0, 10000));
    });
  });
}
