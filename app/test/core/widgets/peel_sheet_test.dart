import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/core/design/theme.dart';
import 'package:peel/core/widgets/common.dart';

void main() {
  const title = 'Pick a sticker.';
  const tall = SizedBox(height: 1200, child: Text('Long list'));
  Future<void> open(
    WidgetTester tester,
    Widget contents, {
    bool reduceMotion = false,
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildPeelTheme(),
        scrollBehavior: const MaterialScrollBehavior().copyWith(
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showPeelSheet<void>(
                context,
                (_) => PeelSheet(title: title, child: contents),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text(title), findsOneWidget);
  }

  testWidgets('save feedback appears inside the open sheet', (tester) async {
    await open(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showPeelSnack(context, 'Saved to Photos.'),
          child: const Text('Save to Photos'),
        ),
      ),
    );
    await tester.tap(find.text('Save to Photos'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Saved to Photos.'),
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Saved to Photos.'), findsNothing);
    expect(find.byType(BottomSheet), findsOneWidget);
  });

  for (final reduced in [false, true]) {
    testWidgets('a swipe on a short sheet closes it (reduce motion $reduced)', (
      tester,
    ) async {
      await open(
        tester,
        TextButton(
          onPressed: () => fail('Tapped while dragging'),
          child: const Text('Photo'),
        ),
        reduceMotion: reduced,
      );
      await tester.drag(find.text('Photo'), const Offset(0, 130));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('Open').hitTestable(), findsOneWidget);
    });
  }

  testWidgets(
    'pulling the content down from the top moves and closes a tall sheet',
    (tester) async {
      await open(tester, tall);
      final top = tester.getTopLeft(find.text(title)).dy;
      final gesture = await tester.startGesture(
        tester.getCenter(find.text(title)),
      );
      await gesture.moveBy(const Offset(0, 30));
      await gesture.moveBy(const Offset(0, 330));
      await tester.pump();
      expect(tester.getTopLeft(find.text(title)).dy, greaterThan(top + 260));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
    },
  );

  testWidgets(
    'scrolling back to the top or reversing a pull leaves the sheet open',
    (tester) async {
      await open(tester, tall);
      final top = tester.getTopLeft(find.text(title)).dy;
      await tester.dragFrom(const Offset(180, 460), const Offset(0, -220));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text(title)).dy, lessThan(top));
      await tester.flingFrom(
        const Offset(180, 300),
        const Offset(0, 430),
        1400,
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text(title)).dy, closeTo(top, 1));
      final gesture = await tester.startGesture(
        tester.getCenter(find.text(title)),
      );
      await gesture.moveBy(const Offset(0, 30));
      await gesture.moveBy(const Offset(0, 300));
      await tester.pump();
      await gesture.moveBy(const Offset(0, -20));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(tester.getTopLeft(find.byType(BottomSheet)).dy, closeTo(0, 1));
    },
  );

  testWidgets(
    'the fixed handle still works on a scrolled sheet with the keyboard up',
    (tester) async {
      await open(
        tester,
        const Column(children: [TextField(autofocus: true), tall]),
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 318);
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(180, 370), const Offset(0, -150));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text(title)).dy, lessThan(0));
      await tester.flingFrom(const Offset(195, 24), const Offset(0, 190), 1400);
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
    },
  );

  testWidgets('a nested sticker grid scrolls before it can dismiss', (
    tester,
  ) async {
    await open(
      tester,
      SizedBox(
        height: 240,
        child: GridView.count(
          primary: false,
          crossAxisCount: 4,
          children: List.generate(40, (i) => Center(child: Text('Sticker $i'))),
        ),
      ),
    );
    final center = tester.getCenter(find.byType(GridView));
    await tester.dragFrom(center, const Offset(0, -184));
    await tester.pumpAndSettle();
    expect(find.text('Sticker 0').hitTestable(), findsNothing);
    await tester.flingFrom(center, const Offset(0, 190), 1400);
    await tester.pumpAndSettle();
    expect(find.text('Sticker 0').hitTestable(), findsOneWidget);
    await tester.flingFrom(center, const Offset(0, 170), 1400);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets(
    'a grid at its first row cannot dismiss a partially scrolled sheet',
    (tester) async {
      await open(
        tester,
        Column(
          children: [
            const SizedBox(height: 360),
            SizedBox(
              height: 240,
              child: GridView.count(
                primary: false,
                crossAxisCount: 4,
                children: List.generate(40, (i) => Text('Sticker $i')),
              ),
            ),
            const SizedBox(height: 480),
          ],
        ),
      );
      await tester.dragFrom(const Offset(180, 370), const Offset(0, -160));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text(title)).dy, lessThan(0));
      await tester.fling(find.byType(GridView), const Offset(0, 210), 1400);
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
    },
  );

  testWidgets('horizontal editing gestures stay in the sheet', (tester) async {
    double x = 0;
    await open(
      tester,
      GestureDetector(
        onHorizontalDragUpdate: (details) => x += details.delta.dx,
        behavior: HitTestBehavior.opaque,
        child: const SizedBox(height: 64, child: Center(child: Text('Trim'))),
      ),
    );
    await tester.drag(find.text('Trim'), const Offset(112, 16));
    await tester.pumpAndSettle();
    expect(x, greaterThan(70));
    expect(find.text(title), findsOneWidget);
  });
}
