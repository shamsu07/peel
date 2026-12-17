import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/features/launch/peel_launch.dart';

void main() {
  late int taps;
  late List<String> haptics;

  setUp(() {
    taps = 0;
    haptics = [];
  });

  Future<void> pumpLaunch(WidgetTester tester, {bool ios = true}) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add('${call.arguments}');
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      PeelLaunch(
        nativeWordmark: ios,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => taps++,
              child: const SizedBox(width: 200, height: 200),
            ),
          ),
        ),
      ),
    );
  }

  final overlay = find.byKey(PeelLaunch.overlayKey);

  bool letThrough(WidgetTester tester) => tester
      .widget<IgnorePointer>(
        find.descendant(of: overlay, matching: find.byType(IgnorePointer)),
      )
      .ignoring;

  testWidgets('holds, peels, lets go with one light tap, then reveals', (
    tester,
  ) async {
    await pumpLaunch(tester);
    expect(overlay, findsOneWidget);

    // Still covering the app well into the peel.
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(overlay, findsOneWidget);
    expect(letThrough(tester), isFalse);

    await tester.pumpAndSettle();
    expect(overlay, findsNothing);
    expect(haptics, ['HapticFeedbackType.lightImpact']);

    // Rebuilding the app underneath doesn't play it again.
    await pumpLaunch(tester);
    await tester.pump(const Duration(milliseconds: 100));
    expect(overlay, findsNothing);
  });

  testWidgets('Android: the wordmark sticks on first, then it ends too', (
    tester,
  ) async {
    await pumpLaunch(tester, ios: false);
    await tester.pump(const Duration(milliseconds: 1200));
    expect(overlay, findsOneWidget);
    await tester.pumpAndSettle();
    expect(overlay, findsNothing);
  });

  testWidgets('a tap skips to the end without reaching the app', (
    tester,
  ) async {
    await pumpLaunch(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.byType(GestureDetector), warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(overlay, findsNothing);
    expect(taps, 0);
  });

  testWidgets('taps reach the app once the background is mostly gone', (
    tester,
  ) async {
    await pumpLaunch(tester);
    for (var i = 0; i < 300 && !letThrough(tester); i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(overlay, findsOneWidget);

    await tester.tap(find.byType(GestureDetector));
    expect(taps, 1);
    await tester.pumpAndSettle();
  });

  testWidgets('reduced motion fades out instead of peeling', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    await pumpLaunch(tester);
    double opacity() => tester
        .widget<FadeTransition>(
          find.descendant(of: overlay, matching: find.byType(FadeTransition)),
        )
        .opacity
        .value;
    expect(opacity(), 1);

    var faded = false;
    for (var i = 0; i < 60 && overlay.evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (overlay.evaluate().isNotEmpty) {
        faded |= opacity() > 0 && opacity() < 1;
      }
    }
    expect(faded, isTrue);
    expect(overlay, findsNothing, reason: 'gone in under a second');
    expect(haptics, isEmpty);
  });
}
