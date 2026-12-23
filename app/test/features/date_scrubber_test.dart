import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/core/design/typography.dart';
import 'package:peel/features/library/date_scrubber.dart';

void main() {
  setUpAll(() => PeelType.useBrandFonts = false);

  test('section heights follow the 3-column grid', () {
    // 400 wide: tiles are (400 - 40 - 28) / 3 = 110.67.
    final h = dateSectionHeights(width: 400, counts: [1, 3, 4, 7]);
    const tile = (400 - 40 - 28) / 3;
    expect(h[0], closeTo(48 + tile + 8, 0.01));
    expect(h[1], closeTo(48 + tile + 8, 0.01));
    expect(h[2], closeTo(48 + 2 * tile + 14 + 8, 0.01));
    expect(h[3], closeTo(48 + 3 * tile + 28 + 8, 0.01));
  });

  group('DateScrubber', () {
    late ScrollController controller;
    final haptics = <String>[];

    setUp(() {
      haptics.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'HapticFeedback.vibrate') {
              haptics.add(call.arguments as String);
            }
            return null;
          });
    });

    /// A 600 px header (the packs), then dated sections, then 140 px.
    Future<void> pump(
      WidgetTester tester,
      List<DateSection> sections, {
      VoidCallback? onStickerTap,
    }) async {
      controller = ScrollController();
      addTearDown(controller.dispose);
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                CustomScrollView(
                  controller: controller,
                  slivers: [
                    const SliverToBoxAdapter(child: SizedBox(height: 600)),
                    for (final s in sections)
                      SliverToBoxAdapter(
                        child: GestureDetector(
                          onTap: onStickerTap,
                          behavior: HitTestBehavior.opaque,
                          child: SizedBox(height: s.height),
                        ),
                      ),
                    const SliverToBoxAdapter(child: SizedBox(height: 140)),
                  ],
                ),
                Positioned(
                  right: 0,
                  top: 50,
                  bottom: 100,
                  child: DateScrubber(
                    controller: controller,
                    sections: sections,
                    bottomPadding: 140,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    double opacity(WidgetTester tester) => tester
        .widget<AnimatedOpacity>(
          find.descendant(
            of: find.byType(DateScrubber),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .opacity;

    const many = [
      (label: 'Today', height: 900.0),
      (label: 'Yesterday', height: 700.0),
      (label: 'March', height: 1200.0),
    ];

    Future<void> fling(WidgetTester tester) async {
      await tester.fling(
        find.byType(CustomScrollView),
        const Offset(0, -900),
        4000,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('a slow scroll leaves it hidden', (tester) async {
      await pump(tester, many);
      expect(opacity(tester), 0);
      await tester.timedDrag(
        find.byType(CustomScrollView),
        const Offset(0, -700),
        const Duration(seconds: 2),
      );
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(600), reason: 'past the packs');
      expect(opacity(tester), 0, reason: 'browsing the recent ones');
    });

    testWidgets('a fast fling shows it once past the packs, then it fades', (
      tester,
    ) async {
      await pump(tester, many);
      await fling(tester);
      expect(opacity(tester), 1);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pumpAndSettle();
      expect(opacity(tester), 0);
    });

    testWidgets('hidden when the stickers fit in about a screen', (
      tester,
    ) async {
      await pump(tester, const [
        (label: 'Today', height: 500.0),
        (label: 'Yesterday', height: 400.0),
      ]);
      await fling(tester);
      expect(opacity(tester), 0);
    });

    testWidgets(
      'the label changes at the top edge, not the next visible date',
      (tester) async {
        await pump(tester, const [
          (label: 'Today', height: 900.0),
          (label: 'Yesterday', height: 1000.0),
          (label: 'March', height: 240.0),
        ]);
        await fling(tester);
        await tester.pumpAndSettle();
        final rail = find.bySemanticsLabel('Jump to a date');
        final top = tester.getTopRight(rail) - const Offset(10, 0);
        final gesture = await tester.startGesture(top + const Offset(0, 200));
        await tester.pumpAndSettle();
        // 600 px of header, 900 px of Today. Yesterday is already visible.
        expect(controller.offset, inExclusiveRange(1300, 1500));
        expect(find.text('Today'), findsOneWidget);
        await gesture.moveTo(top + const Offset(0, 240));
        await tester.pumpAndSettle();
        expect(controller.offset, greaterThan(1500));
        expect(find.text('Yesterday'), findsOneWidget);
        await gesture.moveTo(top + const Offset(0, 380));
        await tester.pumpAndSettle();
        expect(controller.offset, controller.position.maxScrollExtent);
        expect(find.text('Yesterday'), findsOneWidget);
        await gesture.up();
        await tester.pumpAndSettle();
      },
    );

    testWidgets('taps beside the active rail still reach the sticker', (
      tester,
    ) async {
      var taps = 0;
      await pump(tester, many, onStickerTap: () => taps++);
      await fling(tester);
      await tester.pumpAndSettle();
      final rail = find.bySemanticsLabel('Jump to a date');
      final stickerEdge = tester.getTopRight(rail) + const Offset(-21, 120);
      final before = controller.offset;
      await tester.tapAt(stickerEdge);
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(controller.offset, before);
    });

    testWidgets('dragging the rail jumps through the dates, with clicks', (
      tester,
    ) async {
      await pump(tester, many);
      await fling(tester);
      await tester.pumpAndSettle();
      final rail = find.bySemanticsLabel('Jump to a date');
      final top = tester.getTopRight(rail) + const Offset(-10, 1);
      final gesture = await tester.startGesture(top);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.offset, closeTo(600, 1), reason: 'top of the dates');
      expect(find.text('Today'), findsOneWidget, reason: 'the date label');
      await gesture.moveBy(const Offset(0, 400));
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.offset, controller.position.maxScrollExtent);
      expect(find.text('March'), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('March'), findsNothing, reason: 'label goes away');
      expect(opacity(tester), 1, reason: 'lingers just after');
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pumpAndSettle();
      expect(opacity(tester), 0, reason: 'then fades');
      expect(haptics, contains('HapticFeedbackType.selectionClick'));
      expect(haptics, contains('HapticFeedbackType.lightImpact'));
    });
  });
}
