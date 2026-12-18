import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/core/design/theme.dart';
import 'package:peel/core/design/tokens.dart';
import 'package:peel/core/design/typography.dart';
import 'package:peel/core/widgets/common.dart';
import 'package:peel/create/drafts.dart';
import 'package:peel/features/photo/photo_editor_screen.dart';
import 'package:peel/features/text/text_editor_screen.dart';
import 'package:peel/sticker_engine/composer.dart';

void main() {
  setUpAll(() => PeelType.useBrandFonts = false);

  Future<ProviderContainer> openEditor(
    WidgetTester tester,
    Widget screen, {
    bool compact = false,
    bool cutout = false,
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = compact ? const Size(320, 568) : const Size(393, 852);
    addTearDown(tester.view.reset);
    PeelColors.dark = compact;
    addTearDown(() => PeelColors.dark = false);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildPeelTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(compact ? 2 : 1),
              disableAnimations: compact,
            ),
            child: child!,
          ),
          home: const Scaffold(body: Text('Library')),
        ),
      ),
    );
    final context = tester.element(find.text('Library'));
    final container = ProviderScope.containerOf(context, listen: false);
    final original = (await tester.runAsync(
      () => createTestImage(width: 512, height: 512),
    ))!;
    container
        .read(photoDraftProvider.notifier)
        .start(
          PhotoDraft(
            sourcePath: 'test.jpg',
            segmentStatus: cutout ? 'ok' : 'noSubject',
            composition: PhotoComposition(
              original: original,
              cutout: cutout ? original.clone() : null,
              mode: cutout ? CutMode.cutout : CutMode.whole,
            ),
          ),
        );
    if (context.mounted) {
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => screen));
    }
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('large text and keyboard keep navigation and Done in reach', (
    tester,
  ) async {
    final container = await openEditor(
      tester,
      const TextEditorScreen(forVideo: false),
      compact: true,
    );
    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(find.byTooltip('Remove text'), findsNothing);
    await tester.ensureVisible(field);
    await tester.enterText(field, '0123456789012345678901234567890123456789');
    tester.view.viewInsets = const FakeViewPadding(bottom: 268);
    await tester.pumpAndSettle();
    expect(find.text('40/40'), findsOneWidget);
    expect(find.byTooltip('Hide keyboard'), findsOneWidget);
    expect(find.text('Aa'), findsNothing);
    expect(find.byTooltip('Back').hitTestable(), findsOneWidget);
    expect(find.text('Done').hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(find.text('Done')).dy, lessThan(300));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
    expect(
      container.read(photoDraftProvider)!.composition.caption!.text.length,
      40,
    );
  });

  testWidgets(
    'back protects changed photos and leaves untouched photos alone',
    (tester) async {
      final container = await openEditor(
        tester,
        const PhotoEditorScreen(),
        compact: true,
      );
      expect(find.text('Cut-out'), findsNothing);
      expect(find.text('Save sticker').hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text('White edge'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('White edge'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Discard this sticker?'), findsOneWidget);
      await tester.ensureVisible(find.text('Keep editing'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(
        container.read(photoDraftProvider)!.composition.whiteEdge,
        isFalse,
      );
      await tester.tap(find.text('White edge'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Library'), findsOneWidget);
      expect(container.read(photoDraftProvider), isNull);
    },
  );

  testWidgets('switching cut-out modes preserves framing until discard', (
    tester,
  ) async {
    final container = await openEditor(
      tester,
      const PhotoEditorScreen(),
      cutout: true,
    );
    await tester.drag(find.byType(Checkerboard), const Offset(60, 0));
    await tester.pumpAndSettle();
    Offset pan() => container.read(photoDraftProvider)!.composition.pan;
    final moved = pan();
    expect(moved.dx, greaterThan(0));
    await tester.tap(find.text('Whole photo'));
    await tester.pumpAndSettle();
    expect(pan(), Offset.zero);
    await tester.tap(find.text('Cut-out'));
    await tester.pumpAndSettle();
    expect(pan(), moved);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
    expect(container.read(photoDraftProvider), isNull);
  });
}
