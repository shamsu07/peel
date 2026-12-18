import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/core/design/theme.dart';
import 'package:peel/core/design/typography.dart';
import 'package:peel/features/sound/sound_play_button.dart';
import 'package:peel/features/sound/sound_sheet.dart';

void main() {
  setUpAll(() => PeelType.useBrandFonts = false);

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildPeelTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showSoundSheet(context, clipLengthMs: 4000),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('a sound can come from a recording, a file or a video', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Record'), findsOneWidget);
    expect(find.text('Audio file'), findsOneWidget);
    expect(find.text('From a video'), findsOneWidget);
    await tester.fling(find.text('Record'), const Offset(0, 200), 1300);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('open').hitTestable(), findsOneWidget);
  });

  testWidgets('all sound sources are reachable on a small phone at 200%', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await open(tester);
    for (final label in ['Record', 'Audio file', 'From a video']) {
      final option = find.text(label);
      await tester.ensureVisible(option);
      await tester.pumpAndSettle();
      expect(option.hitTestable(), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('sound badge has a 48 pt hit target and a spoken action', (
    tester,
  ) async {
    var count = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(child: SoundBadge(on: false, onTap: () => count++)),
      ),
    );
    final badge = find.bySemanticsLabel('Play sound');
    expect(tester.getSize(badge), const Size.square(48));
    await tester.tap(badge);
    expect(count, 1);
  });
}
