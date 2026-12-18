import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/app_state.dart';
import 'package:peel/core/design/theme.dart';
import 'package:peel/core/design/tokens.dart';
import 'package:peel/core/design/typography.dart';
import 'package:peel/features/export/no_whatsapp_screen.dart';
import 'package:peel/features/export/ready_screen.dart';
import 'package:peel/features/export/sent_screen.dart';
import 'package:peel/features/export/sticker_image.dart';
import 'package:peel/features/home/home_screen.dart';
import 'package:peel/features/library/library_screen.dart';
import 'package:peel/library/library_store.dart';
import 'package:peel/library/sticker_record.dart';
import 'package:peel/sticker_engine/sticker_check.dart';
import 'package:peel/whatsapp/pack_models.dart';
import 'package:peel/whatsapp/pack_store.dart';
import 'package:peel/whatsapp/whatsapp_bridge.dart';

const _pack = PackEntry(
  identifier: 'pack',
  name: 'My favourite stickers from the weekend',
  publisher: 'Peel',
  kind: StickerKind.still,
  trayImageFile: 'tray.png',
  imageDataVersion: 1,
  stickers: [],
  inWhatsApp: true,
);

class _Packs extends Fake implements PackStore {
  _Packs(this.packs);
  final List<PackEntry> packs;

  @override
  Future<PackManifest> load() async => PackManifest(packs: packs);
}

class _Bridge extends Fake implements WhatsAppBridge {
  @override
  Future<WhatsAppStatus> status({String? identifier}) async =>
      const WhatsAppStatus(consumerInstalled: true, businessInstalled: false);
}

StickerRecord _sticker(int i, {bool sent = false}) => StickerRecord(
  id: '$i',
  kind: StickerKind.still,
  source: StickerSource.photo,
  createdAt: DateTime.now(),
  webpFile: '$i.webp',
  previewFile: '$i.png',
  sentToWhatsApp: sent,
  packIdentifier: sent ? _pack.identifier : null,
);

class _Library extends LibraryNotifier {
  _Library(this.records);

  final List<StickerRecord> records;

  @override
  Future<List<StickerRecord>> build() async => records;
}

Future<void> _pump(
  WidgetTester tester,
  Widget screen,
  List<StickerRecord> stickers, {
  double scale = 2,
  List<PackEntry> packs = const [_pack],
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 568);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        libraryProvider.overrideWith(() => _Library(stickers)),
        // Don't load images from disk in layout tests.
        libraryStoreProvider.overrideWith(
          (_) => Completer<LibraryStore>().future,
        ),
        packStoreProvider.overrideWith((_) async => _Packs(packs)),
        bridgeProvider.overrideWith((_) => _Bridge()),
      ],
      child: MaterialApp(
        theme: buildPeelTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            padding: const EdgeInsets.only(top: 24, bottom: 20),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: screen,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => PeelType.useBrandFonts = false);
  tearDown(() => PeelColors.dark = false);

  for (final (page, primary, secondary) in [
    (const ReadyScreen(id: '0'), 'Add to WhatsApp', 'Save to Photos'),
    (const SentScreen(id: '0'), 'Done', 'Open WhatsApp'),
    (const NoWhatsAppScreen(id: '0'), 'Get WhatsApp', 'Save to Photos'),
  ]) {
    testWidgets(
      '${page.runtimeType} keeps actions reachable on a small phone with large text',
      (tester) async {
        PeelColors.dark = page is SentScreen;
        await _pump(tester, page, [_sticker(0)]);
        expect(tester.takeException(), isNull);
        expect(find.text(primary).hitTestable(), findsOneWidget);
        await tester.ensureVisible(find.text(secondary));
        await tester.pumpAndSettle();
        expect(find.text(secondary).hitTestable(), findsOneWidget);
        expect(find.text(primary).hitTestable(), findsOneWidget);
      },
    );
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets('first sticker is visible and opens details at ${scale}x', (
      tester,
    ) async {
      final stickers = [_sticker(0)];
      await _pump(
        tester,
        LibraryScreen(stickers: stickers),
        stickers,
        scale: scale,
      );
      expect(find.text('TODAY'), findsNothing);
      expect(find.byType(StickerTile), findsOneWidget);
      await tester.ensureVisible(find.text('Sticker details'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(StickerTile));
      await tester.pumpAndSettle();
      expect(find.text('Not added to WhatsApp'), findsOneWidget);
      await tester.flingFrom(
        tester.getTopLeft(find.byType(BottomSheet)) +
            Offset(160, scale == 1 ? 24 : 125),
        const Offset(0, 180),
        1200,
      );
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('pack counts and sticker details fit at ${scale}x', (
      tester,
    ) async {
      final stickers = [_sticker(0, sent: true), _sticker(1)];
      await _pump(
        tester,
        LibraryScreen(stickers: stickers),
        stickers,
        scale: scale,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Packs'));
      await tester.pumpAndSettle();
      expect(find.text('Add to WhatsApp'), findsNothing);
      await tester.ensureVisible(find.text('1 sticker'));
      await tester.pumpAndSettle();
      expect(find.text('1 sticker'), findsOneWidget);
      await tester.tap(find.text(_pack.name));
      await tester.pumpAndSettle();
      expect(find.byType(StickerTile), findsOneWidget);
      expect(
        tester.widget<StickerTile>(find.byType(StickerTile)).record.id,
        '0',
      );
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stickers'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(StickerTile).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(StickerTile).last);
      await tester.pumpAndSettle();
      expect(find.text('Not added to WhatsApp'), findsOneWidget);
      await tester.ensureVisible(find.text('Delete sticker'));
      await tester.pumpAndSettle();
      expect(find.text('Delete sticker').hitTestable(), findsOneWidget);
    });
  }

  testWidgets('each folder shows its own first row in pack order', (
    tester,
  ) async {
    StickerEntry entry(String file, {bool bonus = false}) =>
        StickerEntry(imageFile: file, emojis: const [], bonus: bonus);
    final first = _pack.copyWith(
      name: 'Cats',
      stickers: [entry('a'), entry('b'), entry('c'), entry('d')],
    );
    final second = PackEntry(
      identifier: 'other',
      name: 'Dogs',
      publisher: 'Peel',
      kind: StickerKind.still,
      trayImageFile: 'tray.png',
      imageDataVersion: 1,
      stickers: [entry('a'), entry('extra', bonus: true), entry('b')],
      inWhatsApp: true,
    );
    StickerRecord member(int i, PackEntry pack, String file) => _sticker(
      i,
      sent: true,
    ).copyWith(packIdentifier: pack.identifier, packFile: file);
    await _pump(
      tester,
      const HomeScreen(),
      [
        _sticker(0),
        member(1, first, 'd'),
        member(2, second, 'b'),
        member(3, first, 'c'),
        member(4, second, 'a'),
        member(5, first, 'b'),
        member(6, first, 'a'),
        member(7, second, 'extra'),
      ],
      scale: 1,
      packs: [first, second],
    );
    await tester.tap(find.text('Packs'));
    await tester.pumpAndSettle();

    Iterable<String> cover(PackEntry pack) => tester
        .widgetList<StickerImage>(
          find.descendant(
            of: find.byKey(ValueKey(pack.identifier)),
            matching: find.byType(StickerImage),
          ),
        )
        .map((image) => image.record.id);
    expect(cover(first), ['6', '5', '3']);
    expect(cover(second), ['4', '2']);
    expect(find.text('4 stickers'), findsOneWidget);
    expect(find.text('2 stickers'), findsOneWidget);
    await tester.tap(find.text(first.name));
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<StickerTile>(find.byType(StickerTile))
          .map((tile) => tile.record.id),
      ['6', '5', '3', '1'],
    );
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    // Removing a sticker promotes the next one in that pack only.
    ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen)),
      listen: false,
    ).read(libraryProvider.notifier).hide('6');
    await tester.pumpAndSettle();
    expect(cover(first), ['5', '3', '1']);
    expect(cover(second), ['4', '2']);
  });

  testWidgets(
    'Add to WhatsApp uses only visible unsent stickers, newest first',
    (tester) async {
      StickerRecord sound(int i, {bool sent = false}) =>
          _sticker(i, sent: sent).copyWith(
            sound: const StickerSound(
              origin: SoundOrigin.recording,
              startMs: 0,
              durationMs: 1000,
            ),
          );
      final records = [
        sound(1),
        _sticker(2),
        sound(3, sent: true),
        sound(4),
        _sticker(5),
      ];
      await _pump(tester, const HomeScreen(), records, scale: 1);
      await tester.tap(find.byTooltip('Filter stickers'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('With sound'));
      await tester.tap(find.text('With sound'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<StickerTile>(find.byType(StickerTile))
            .map((t) => t.record.id),
        ['1', '3', '4'],
      );
      expect(find.text('With sound · 3'), findsOneWidget);
      await tester.tap(find.text('Add to WhatsApp'));
      await tester.pumpAndSettle();
      expect(
        find.text('Choose which stickers to add to WhatsApp.'),
        findsOneWidget,
      );
      final picks = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(StickerImage),
      );
      expect(tester.widgetList<StickerImage>(picks).map((t) => t.record.id), [
        '1',
        '4',
      ]);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Clear filter'));
      await tester.pumpAndSettle();
      expect(find.byType(StickerTile), findsNWidgets(5));
    },
  );

  testWidgets('switching tabs keeps scroll position and the action reachable', (
    tester,
  ) async {
    final records = [for (int i = 0; i < 45; i++) _sticker(i, sent: i == 0)];
    await _pump(tester, const HomeScreen(), records, scale: 1);
    final grid = find.byType(CustomScrollView);
    await tester.drag(grid, const Offset(0, -270));
    await tester.pumpAndSettle();
    double offset() => tester.widget<CustomScrollView>(grid).controller!.offset;
    final before = offset();
    expect(before, greaterThan(100));
    expect(find.text('Add to WhatsApp').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Packs'));
    await tester.pumpAndSettle();
    expect(offset(), 0);
    await tester.tap(find.text('Stickers'));
    await tester.pumpAndSettle();
    expect(offset(), closeTo(before, 1));
    await tester.tap(find.text('Stickers'));
    await tester.pumpAndSettle();
    expect(offset(), 0);
  });

  testWidgets('a large batch starts at the pack limit and can be cleared', (
    tester,
  ) async {
    final stickers = [for (var i = 0; i < 31; i++) _sticker(i)];
    await _pump(tester, const HomeScreen(), stickers, scale: 1);
    await tester.tap(find.text('Add to WhatsApp'));
    await tester.pumpAndSettle();
    expect(find.text('Add 30 to a pack'), findsOneWidget);
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('Select stickers'), findsOneWidget);
    expect(find.text('First 30'), findsOneWidget);
  });
}
