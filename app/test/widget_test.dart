import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:peel/app.dart';
import 'package:peel/app_state.dart';
import 'package:peel/core/appearance.dart';
import 'package:peel/core/build_info.dart';
import 'package:peel/core/design/tokens.dart';
import 'package:peel/core/routing/routes.dart';
import 'package:peel/features/home/home_screen.dart';
import 'package:peel/core/design/typography.dart';
import 'package:peel/library/sticker_record.dart';
import 'package:peel/sticker_engine/sticker_check.dart';

class _FakeLibrary extends LibraryNotifier {
  _FakeLibrary(this.records);

  final List<StickerRecord> records;

  @override
  Future<List<StickerRecord>> build() async => records;
}

StickerRecord _record(String id, {bool sent = false, bool sound = false}) =>
    StickerRecord(
      id: id,
      kind: StickerKind.still,
      source: StickerSource.photo,
      createdAt: DateTime(2026, 11, 26),
      webpFile: '$id.webp',
      previewFile: '$id.png',
      sentToWhatsApp: sent,
      sound: sound
          ? const StickerSound(
              origin: SoundOrigin.recording,
              startMs: 0,
              durationMs: 3000,
              path: '/tmp/x.m4a',
            )
          : null,
    );

void main() {
  setUpAll(() => PeelType.useBrandFonts = false);

  Future<void> pumpApp(
    WidgetTester tester, {
    List<StickerRecord> stickers = const [],
  }) async {
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [libraryProvider.overrideWith(() => _FakeLibrary(stickers))],
        child: const PeelApp(warmUp: false),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('first run shows the two ways to make a sticker', (tester) async {
    await pumpApp(tester);

    expect(find.bySemanticsLabel('Peel'), findsOneWidget);
    expect(find.bySemanticsLabel('Snap. Peel. Send.'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Photo')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Video')), findsOneWidget);
    expect(find.text('Stickers with sound'), findsOneWidget);
    expect(
      find.text('No sign-up. Your photos never leave your phone.'),
      findsOneWidget,
    );
  });

  testWidgets('the sound card opens the New sticker sheet', (tester) async {
    await pumpApp(tester);

    await tester.tap(find.text('Stickers with sound'));
    await tester.pumpAndSettle();

    expect(find.text('New sticker.'), findsOneWidget);
    expect(find.text('Take a photo now'), findsOneWidget);
  });

  testWidgets('with stickers, home becomes My stickers', (tester) async {
    await pumpApp(
      tester,
      stickers: [_record('a'), _record('b', sent: true, sound: true)],
    );

    expect(find.text('Your peels.'), findsOneWidget);
    expect(find.text('Send to WhatsApp'), findsOneWidget);

    // Sending opens the waiting stickers, all ticked, ready for one pack.
    await tester.tap(find.text('Send to WhatsApp'));
    await tester.pumpAndSettle();
    expect(find.text('1 sticker waiting'), findsOneWidget);
    expect(find.text('Add 1 to a pack'), findsOneWidget);
    expect(find.text('New sticker'), findsOneWidget);
    expect(find.byIcon(Icons.volume_up_rounded), findsOneWidget);
  });

  testWidgets('settings opens the privacy page', (tester) async {
    await pumpApp(tester);

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Your photos stay on this phone'), findsOneWidget);

    await tester.tap(find.text('Your photos stay on this phone'));
    await tester.pumpAndSettle();
    expect(find.text('Everything happens on your phone'), findsOneWidget);
  });

  testWidgets('switching to dark recolours every row in Settings', (
    tester,
  ) async {
    initialAppearance = Appearance.light;
    addTearDown(() {
      initialAppearance = Appearance.system;
      PeelColors.dark = false;
    });
    await pumpApp(tester);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(PeelColors.dark, isTrue);

    await tester.dragUntilVisible(
      find.text(appVersion),
      find.byType(ListView),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    Color? colour(String text) => tester
        .widget<RichText>(
          find.descendant(of: find.text(text), matching: find.byType(RichText)),
        )
        .text
        .style
        ?.color;
    expect(colour('Version'), PeelColors.ink);
    expect(colour(appVersion), PeelColors.muted);
  });

  testWidgets('Make another lands on Home with the New sticker sheet open', (
    tester,
  ) async {
    await pumpApp(tester);
    GoRouter.of(tester.element(find.byType(HomeScreen)))
        .go(Routes.homeNewSticker);
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.text('New sticker.'), findsOneWidget);
  });

  testWidgets('the date rail lines up with the real list', (tester) async {
    final now = DateTime.now();
    final stickers = [
      for (var i = 0; i < 60; i++)
        StickerRecord(
          id: 's$i',
          kind: StickerKind.still,
          source: StickerSource.photo,
          // Today, yesterday and two older months.
          createdAt: now.subtract(Duration(days: [0, 1, 40, 80][i % 4])),
          webpFile: 's$i.webp',
          previewFile: 's$i.png',
        ),
    ];
    await pumpApp(tester, stickers: stickers);
    // A fast fling brings the rail up.
    await tester.fling(
      find.byType(CustomScrollView),
      const Offset(0, -900),
      4000,
    );
    await tester.pumpAndSettle();

    // The top of the rail is the top of the dated stickers.
    final rail = find.bySemanticsLabel('Jump to a date');
    final gesture = await tester.startGesture(
      tester.getTopRight(rail) + const Offset(-10, 1),
    );
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    final listTop = tester.getTopLeft(find.byType(CustomScrollView)).dy;
    expect(
      tester.getTopLeft(find.text('TODAY')).dy - listTop,
      closeTo(8 + (32 - tester.getSize(find.text('TODAY')).height) / 2, 2),
    );
  });
}
