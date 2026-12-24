import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/core/design/theme.dart';
import 'package:peel/core/design/typography.dart';
import 'package:peel/core/widgets/peel_activity.dart';
import 'package:peel/core/widgets/peel_press.dart';
import 'package:peel/core/widgets/pill_buttons.dart';
import 'package:peel/create/maker.dart';
import 'package:peel/features/create/editor_scaffold.dart';
import 'package:peel/features/video/making_screen.dart';

void main() {
  setUpAll(() => PeelType.useBrandFonts = false);

  testWidgets(
    'a short press settles without snapping or overshooting when disabled',
    (tester) async {
      var enabled = true;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => MediaQuery(
            data: const MediaQueryData(),
            child: Center(
              child: PeelPress(
                enabled: enabled,
                child: GestureDetector(
                  onTap: () => setState(() => enabled = false),
                  behavior: HitTestBehavior.opaque,
                  child: const SizedBox.square(dimension: 80),
                ),
              ),
            ),
          ),
        ),
      );
      double scale() => tester
          .widget<Transform>(find.byType(Transform))
          .transform
          .entry(0, 0);
      final finger = await tester.startGesture(
        tester.getCenter(find.byType(PeelPress)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      final down = scale();
      expect(down, inExclusiveRange(.98, 1));
      await finger.up();
      await tester.pump();
      expect(enabled, isFalse);
      expect(scale(), closeTo(down, .0001));
      var previous = down;
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(scale(), inInclusiveRange(previous, 1));
        if (i == 0) expect(scale(), lessThan(1));
        previous = scale();
      }
      expect(scale(), 1);
    },
  );

  for (final reduced in [false, true]) {
    testWidgets(
      'save feedback stays on the tapped button without moving the canvas (reduced = $reduced)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 568);
        addTearDown(tester.view.reset);
        EditorSave? save;
        late StateSetter update;
        const canvas = Key('canvas');
        await tester.pumpWidget(
          MaterialApp(
            theme: buildPeelTheme(),
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(320, 568),
                textScaler: const TextScaler.linear(2),
                disableAnimations: reduced,
              ),
              child: StatefulBuilder(
                builder: (context, setState) {
                  update = setState;
                  return EditorScaffold(
                    title: 'Edit',
                    action: 'Save changes',
                    dirty: false,
                    saving: save,
                    onCommit: () => setState(() => save = EditorSave.sticker),
                    onSaveCopy: () => setState(() => save = EditorSave.copy),
                    body: (_, box) =>
                        SizedBox(key: canvas, height: box.maxHeight - 8),
                  );
                },
              ),
            ),
          ),
        );
        final original = tester.getRect(find.byKey(canvas));
        final primary = find.byType(PrimaryPillButton);
        final copy = find.byType(SecondaryPillButton);
        for (final button in [copy, primary]) {
          await tester.tap(button);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 120));
          expect(find.byType(PeelActivity), findsNothing);
          await tester.pump(const Duration(milliseconds: 180));
          expect(find.byType(PeelActivity), findsOneWidget);
          expect(
            find.descendant(of: button, matching: find.byType(PeelActivity)),
            findsOneWidget,
          );
          expect(
            find.byType(CircularProgressIndicator),
            reduced ? findsNothing : findsOneWidget,
          );
          expect(tester.getRect(find.byKey(canvas)), original);
          expect(
            tester
                .widgetList<FilledButton>(find.byType(FilledButton))
                .every((button) => button.onPressed == null),
            isTrue,
          );
          update(() => save = null);
          await tester.pumpAndSettle();
          expect(find.byType(PeelActivity), findsNothing);
          expect(tester.getRect(find.byKey(canvas)), original);
        }
      },
    );
  }

  test('video progress never reverses when an encoding pass retries', () {
    var previous = .2;
    for (var pass = 1; pass <= 8; pass++) {
      final start = MakingUpdate.encoding(pass, 0).fraction;
      expect(start, closeTo(previous, .000001));
      for (var step = 1; step <= 20; step++) {
        final value = MakingUpdate.encoding(pass, step / 20).fraction;
        expect(value, greaterThan(previous));
        expect(value, lessThan(.8));
        previous = value;
      }
    }
  });

  testWidgets(
    'progress interpolates between updates and respects reduced motion',
    (tester) async {
      Future<void> show(double fraction, {bool reduced = false}) =>
          tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(disableAnimations: reduced),
                child: Center(child: MakingProgress(fraction)),
              ),
            ),
          );
      double value() => tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value!;
      await show(0);
      await show(.4);
      await tester.pump(const Duration(milliseconds: 32));
      final first = value();
      expect(first, inExclusiveRange(0, .4));
      await show(.6);
      expect(value(), closeTo(first, .001));
      await tester.pump(const Duration(milliseconds: 16));
      expect(value(), inExclusiveRange(first, .6));
      await tester.pumpAndSettle();
      expect(value(), .6);
      await show(.9, reduced: true);
      await tester.pump();
      expect(value(), .9);
    },
  );
}
