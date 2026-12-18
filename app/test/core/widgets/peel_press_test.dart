import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:peel/core/widgets/peel_press.dart';

void main() {
  int taps = 0;

  Future<TestGesture> press(WidgetTester tester, {bool reduced = false}) async {
    taps = 0;
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Center(
          child: PeelPress(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => taps++,
              child: const SizedBox.square(dimension: 80),
            ),
          ),
        ),
      ),
    );
    final finger = await tester.startGesture(
      tester.getCenter(find.byType(PeelPress)),
    );
    await tester.pumpAndSettle();
    return finger;
  }

  double scale(WidgetTester tester) =>
      tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;

  testWidgets('press shrinks the control and releases with one tap', (
    tester,
  ) async {
    final finger = await press(tester);
    expect(scale(tester), lessThan(1));
    expect(taps, 0);
    await finger.up();
    await tester.pumpAndSettle();
    expect(scale(tester), 1);
    expect(taps, 1);
  });

  testWidgets('a drag or cancelled touch restores the control without a tap', (
    tester,
  ) async {
    final drag = await press(tester);
    await drag.moveBy(const Offset(0, 28));
    await tester.pumpAndSettle();
    expect(scale(tester), 1);
    await drag.up();
    expect(taps, 0);

    final finger = await press(tester);
    expect(scale(tester), lessThan(1));
    await finger.cancel();
    await tester.pumpAndSettle();
    expect(scale(tester), 1);
    expect(taps, 0);
  });

  testWidgets('reduced motion keeps the target still and tappable', (
    tester,
  ) async {
    final finger = await press(tester, reduced: true);
    expect(scale(tester), 1);
    await finger.up();
    await tester.pumpAndSettle();
    expect(scale(tester), 1);
    expect(taps, 1);
  });
}
