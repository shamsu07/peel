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
  @override
  Future<PackManifest> load() async => const PackManifest(packs: [_pack]);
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
        packStoreProvider.overrideWith((_) async => _Packs()),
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
      expect(find.text('Not added yet'), findsOneWidget);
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
      await tester.ensureVisible(find.text('1 sticker'));
      await tester.pumpAndSettle();
      expect(find.text('1 sticker'), findsOneWidget);
      await tester.ensureVisible(find.byType(StickerTile).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(StickerTile).last);
      await tester.pumpAndSettle();
      expect(find.text('Not added yet'), findsOneWidget);
      await tester.ensureVisible(find.text('Delete sticker'));
      await tester.pumpAndSettle();
      expect(find.text('Delete sticker').hitTestable(), findsOneWidget);
    });
  }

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
