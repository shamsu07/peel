import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/app_state.dart';
import 'package:peel/core/design/theme.dart';
import 'package:peel/core/design/tokens.dart';
import 'package:peel/core/design/typography.dart';
import 'package:peel/core/widgets/pill_buttons.dart';
import 'package:peel/features/export/no_whatsapp_screen.dart';
import 'package:peel/features/export/ready_screen.dart';
import 'package:peel/features/export/sent_screen.dart';
import 'package:peel/features/export/sticker_image.dart';
import 'package:peel/features/home/home_screen.dart';
import 'package:peel/features/library/library_screen.dart';
import 'package:peel/library/library_store.dart';
import 'package:peel/library/sticker_record.dart';
import 'package:peel/sticker_engine/sticker_check.dart';
import 'package:peel/whatsapp/exporter.dart';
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

  @override
  File stickerFile(String identifier, String name) =>
      File('build/missing/$name');

  @override
  Future<void> renamePack(String identifier, String name) async {
    final index = packs.indexWhere((p) => p.identifier == identifier);
    packs[index] = packs[index].copyWith(name: name);
  }
}

class _Store extends Fake implements LibraryStore {
  String? pack;
  bool? kept;
  Set<String>? removed;
  bool undone = false;
  bool finished = false;
  List<StickerRecord>? records;
  Completer<void>? beforeRemove;

  @override
  File file(String name) => File('build/missing/$name');

  @override
  ({String path, int startMs, int durationMs})? soundSource(StickerRecord r) =>
      null;

  @override
  Future<LibraryDeletion> remove(
    Iterable<String> ids, {
    String? deletePack,
    bool keepStickers = false,
  }) async {
    pack = deletePack;
    kept = keepStickers;
    removed = ids.toSet();
    if (beforeRemove != null) await beforeRemove!.future;
    final before = records?.toList();
    records?.removeWhere((r) => removed!.contains(r.id));
    return LibraryDeletion(
      () async {
        undone = true;
        if (before != null) {
          records!
            ..clear()
            ..addAll(before);
        }
      },
      () async {
        finished = true;
      },
    );
  }
}

class _Exporter extends Fake implements WhatsAppExporter {
  String? resent;
  PackEntry? previousPack;
  void Function()? onResend;
  @override
  Future<PackEntry?> packOf(StickerRecord record) async =>
      previousPack?.identifier == record.packIdentifier ? previousPack : null;

  List<String>? sent;
  String? destination;
  List<PackEntry> candidates = const [];

  @override
  bool get updatesMakeCopies => false;

  @override
  Future<SendResult> resend(StickerRecord record) async {
    resent = record.packIdentifier;
    onResend?.call();
    return const SendResult(SendOutcome.sent);
  }

  @override
  Future<List<PackEntry>> packsToJoin(
    StickerKind kind, {
    int count = 1,
  }) async => candidates
      .where((p) => p.kind == kind && p.userStickers.length + count <= 30)
      .toList();

  @override
  Future<String> suggestPackName(StickerKind kind) async => 'Test pack';

  @override
  Future<SendResult> send(
    List<StickerRecord> records, {
    String? packIdentifier,
    String? newPackName,
  }) async {
    sent = records.map((r) => r.id).toList();
    destination = packIdentifier;
    return const SendResult(SendOutcome.sent);
  }
}

class _Bridge extends Fake implements WhatsAppBridge {
  @override
  Future<WhatsAppStatus> status({String? identifier}) async =>
      const WhatsAppStatus(consumerInstalled: true, businessInstalled: false);
}

StickerRecord _sticker(int i, {bool sent = false, bool moving = false}) =>
    StickerRecord(
      id: '$i',
      kind: moving ? StickerKind.moving : StickerKind.still,
      source: moving ? StickerSource.video : StickerSource.photo,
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
  Future<List<StickerRecord>> build() async => [...records];

  @override
  Future<void> reload() async => state = AsyncData([...records]);
}

Future<void> _pump(
  WidgetTester tester,
  Widget screen,
  List<StickerRecord> stickers, {
  double scale = 2,
  bool animations = false,
  TargetPlatform? platform,
  List<PackEntry> packs = const [_pack],
  LibraryStore? store,
  WhatsAppExporter? exporter,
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
          (_) => store == null
              ? Completer<LibraryStore>().future
              : Future.value(store),
        ),
        if (exporter != null)
          exporterProvider.overrideWith((_) async => exporter),
        packStoreProvider.overrideWith((_) async => _Packs(packs)),
        bridgeProvider.overrideWith((_) => _Bridge()),
      ],
      child: MaterialApp(
        theme: buildPeelTheme().copyWith(platform: platform),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            padding: const EdgeInsets.only(top: 24, bottom: 20),
            disableAnimations: !animations,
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

  Future<void> tap(WidgetTester tester, String text) async {
    final target = find.text(text);
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('first-run headline and sources fit at 1.3x and 2x', (
    tester,
  ) async {
    for (final scale in [1.3, 2.0]) {
      await _pump(tester, const HomeScreen(), [], scale: scale);
      expect(find.text('Make a sticker.').hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text('Choose a video'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a video').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('closing a preview returns to the same row in its pack', (
    tester,
  ) async {
    await _pump(
      tester,
      const HomeScreen(),
      [for (var i = 0; i < 24; i++) _sticker(i, sent: true)],
      scale: 1,
      animations: true,
      packs: [_pack.copyWith(name: 'Pets')],
      platform: TargetPlatform.iOS,
    );
    await tap(tester, 'Packs');
    await tap(tester, 'Pets');
    final tile = find.byType(StickerTile).last;
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    final position = tester.getCenter(tile);
    for (final dismiss in ['close', 'back', 'swipe', 'outside']) {
      await tester.tap(tile);
      await tester.pump();
      expect(find.text('Sent in Pets'), findsOneWidget);
      expect(find.text('Move to another pack'), findsOneWidget);
      await tester.pumpAndSettle();
      switch (dismiss) {
        case 'close':
          await tester.tap(find.byTooltip('Close').hitTestable());
        case 'back':
          await tester.binding.handlePopRoute();
        case 'swipe':
          await tester.flingFrom(
            tester.getTopLeft(find.byType(BottomSheet).last) +
                const Offset(160, 24),
            const Offset(0, 200),
            1400,
          );
        case 'outside':
          await tester.tapAt(const Offset(10, 8));
      }
      await tester.pumpAndSettle();
      expect(find.text('Sent in Pets'), findsNothing, reason: dismiss);
      expect(find.byType(BottomSheet), findsOneWidget, reason: dismiss);
      expect(find.text('Rename pack'), findsOneWidget);
      expect(tester.getCenter(tile), position, reason: dismiss);
      expect(tile.hitTestable(), findsOneWidget);
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Pets').hitTestable(), findsOneWidget);
  });

  testWidgets('pack preview actions leave the editor and Undo accessible', (
    tester,
  ) async {
    final records = [_sticker(1, sent: true), _sticker(2, sent: true)];
    final store = _Store()..records = records;
    await _pump(
      tester,
      const HomeScreen(),
      records,
      store: store,
      scale: 1,
      animations: true,
      packs: [_pack.copyWith(name: 'Pets')],
      platform: TargetPlatform.iOS,
    );
    await tap(tester, 'Packs');
    Future<void> openSticker() async {
      await tap(tester, 'Pets');
      final tile = find.byType(StickerTile).first;
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
    }

    await openSticker();
    await tap(tester, 'Change sound');
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('Save as a copy'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await openSticker();
    store.beforeRemove = Completer<void>();
    await tap(tester, 'Delete sticker');
    expect(find.byType(BottomSheet), findsNothing);
    expect(store.removed, {'1'});
    // A quick tap while the library is writing must not reopen stale members
    // or cover the Undo action with another pack sheet.
    await tap(tester, 'Pets');
    expect(find.byType(BottomSheet), findsNothing);
    store.beforeRemove!.complete();
    await tester.pumpAndSettle();
    expect(find.text('1 sticker'), findsOneWidget);
    await tap(tester, 'Undo');
    expect(store.undone, isTrue);
    await tap(tester, 'Packs');
    expect(find.text('2 stickers'), findsOneWidget);
  });

  testWidgets('a removed pack stays on the shelf and re-adds by identifier', (
    tester,
  ) async {
    final exporter = _Exporter();
    final pack = _pack.copyWith(name: 'Pets', inWhatsApp: false);
    await _pump(
      tester,
      const HomeScreen(),
      [_sticker(0).copyWith(packIdentifier: pack.identifier)],
      exporter: exporter,
      packs: [pack],
    );
    await tap(tester, 'Packs');
    expect(find.text('Not in WhatsApp'), findsOneWidget);
    await tap(tester, pack.name);
    expect(find.text('1 sticker · Not in WhatsApp'), findsOneWidget);
    await tap(tester, 'Add again to WhatsApp');
    expect(exporter.resent, pack.identifier);
    expect(find.byType(TextField), findsNothing);
  });

  for (final wholePack in [true, false]) {
    testWidgets(
      'waiting list only restores a whole removed pack (whole = $wholePack)',
      (tester) async {
        final pack = _pack.copyWith(
          inWhatsApp: false,
          stickers: [
            for (var i = 1; i <= 2; i++)
              StickerEntry(imageFile: '$i.webp', emojis: const []),
          ],
        );
        final records = [
          for (var i = 1; i <= 2; i++)
            _sticker(i)
                .copyWith(packIdentifier: pack.identifier, packFile: '$i.webp'),
        ];
        final exporter = _Exporter()
          ..previousPack = pack
          ..onResend = () {
            for (var i = 0; i < records.length; i++) {
              records[i] = records[i].copyWith(sentToWhatsApp: true);
            }
          };
        await _pump(
          tester,
          const HomeScreen(),
          records,
          exporter: exporter,
          packs: [pack],
          scale: 1,
        );
        await tap(tester, 'Add to WhatsApp');
        if (!wholePack) {
          await tester.tap(find.bySemanticsLabel('Sticker 2'));
          await tester.pumpAndSettle();
        }
        await tap(tester, wholePack ? 'Add 2 to a pack' : 'Add 1 to a pack');
        expect(exporter.resent, wholePack ? pack.identifier : null);
        expect(exporter.sent, isNull);
        expect(
          find.byType(TextField),
          wholePack ? findsNothing : findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('iPhone distinguishes a local pack edit from a sent revision', (
    tester,
  ) async {
    final pack = _pack.copyWith(name: 'Pets', hasLocalChanges: true);
    final exporter = _Exporter();
    await _pump(
      tester,
      const HomeScreen(),
      [_sticker(0, sent: true)],
      exporter: exporter,
      packs: [pack],
      platform: TargetPlatform.iOS,
    );
    await tap(tester, 'Packs');
    expect(find.text('Changes in Peel only'), findsOneWidget);
    expect(find.text('Not in WhatsApp'), findsNothing);
    await tap(tester, pack.name);
    expect(find.text('1 sticker · Changes in Peel only'), findsOneWidget);
    expect(find.text('WhatsApp keeps both copies.'), findsOneWidget);
    await tap(tester, 'Send updated pack');
    expect(exporter.resent, pack.identifier);
    expect(tester.takeException(), isNull);
  });

  testWidgets('assigned sticker shows its pack and can re-add or move', (
    tester,
  ) async {
    final other = PackEntry(
      identifier: 'dogs',
      name: 'Dogs',
      publisher: 'Peel',
      kind: StickerKind.still,
      trayImageFile: 'tray.png',
      imageDataVersion: 1,
      stickers: [],
      inWhatsApp: true,
    );
    final exporter = _Exporter()..candidates = [_pack, other];
    await _pump(tester, const HomeScreen(), [
      _sticker(1, sent: true),
    ], exporter: exporter);
    await tap(tester, 'Sticker details');
    expect(find.text('In ${_pack.name}'), findsOneWidget);
    expect(find.text('Change sound'), findsOneWidget);
    expect(find.text('Edit sticker'), findsNothing);
    expect(find.text('Add to WhatsApp'), findsNothing);
    await tap(tester, 'Add again to WhatsApp');
    expect(exporter.resent, _pack.identifier);
    expect(find.byType(TextField), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tap(tester, 'Sticker details');
    await tap(tester, 'Move to another pack');
    expect(find.text(_pack.name), findsNothing);
    await tap(tester, 'Dogs');
    expect(exporter.destination, 'dogs');
    expect(exporter.sent, ['1']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Change sound opens the older sticker editor', (tester) async {
    await _pump(tester, const HomeScreen(), [_sticker(1)], store: _Store());
    await tap(tester, 'Sticker details');
    await tap(tester, 'Change sound');
    expect(find.text('Change sound'), findsOneWidget);
    await tester.ensureVisible(find.text('Save as a copy'));
    await tester.pumpAndSettle();
    expect(find.text('Save as a copy').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('editable stickers expose editing, older ones offer sound', (
    tester,
  ) async {
    final saved = StickerRecord.fromJson({
      ..._sticker(1).toJson(),
      'recipe': {'type': 'photo'},
      'recipeFiles': ['original.webp'],
    });
    await _pump(tester, const HomeScreen(), [saved]);
    await tap(tester, 'Sticker details');
    expect(find.text('Edit sticker'), findsOneWidget);
    expect(find.text('Change sound'), findsNothing);
    expect(find.text('Move to another pack'), findsNothing);
    expect(find.text('Add again to WhatsApp'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('iPhone explains the WhatsApp copy once for direct deletion', (
    tester,
  ) async {
    final store = _Store();
    await _pump(
      tester,
      const HomeScreen(),
      [_sticker(1, sent: true)],
      packs: [_pack.copyWith(name: 'Pets')],
      store: store,
      platform: TargetPlatform.iOS,
    );
    await tap(tester, 'Sticker details');
    expect(find.text('Sent in Pets'), findsOneWidget);
    expect(find.text('Send a copy to WhatsApp'), findsOneWidget);
    expect(find.text('WhatsApp keeps both copies.'), findsNothing);
    await tap(tester, 'Delete sticker');
    expect(find.textContaining('WhatsApp keeps its copy.'), findsOneWidget);
    await tap(tester, 'Undo');
    expect(store.undone, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Undo survives the last sticker leaving the library', (
    tester,
  ) async {
    final records = [_sticker(1)];
    final store = _Store()..records = records;
    await _pump(tester, const HomeScreen(), records, store: store);
    await tap(tester, 'Sticker details');
    await tap(tester, 'Delete sticker');
    expect(find.text('Make a sticker.'), findsOneWidget);
    expect(store.removed, {'1'});
    await tap(tester, 'Undo');
    expect(find.text('Sticker details'), findsOneWidget);
    expect(store.undone, isTrue);
    expect(store.finished, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rename updates the shelf without changing the pack identifier', (
    tester,
  ) async {
    final packs = [_pack.copyWith(name: 'Pets')];
    await _pump(tester, const HomeScreen(), [
      _sticker(1, sent: true),
    ], packs: packs);
    await tap(tester, 'Packs');
    await tap(tester, 'Pets');
    await tap(tester, 'Rename pack');
    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).controller!.text, 'Pets');
    await tester.enterText(field, '   ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Enter a pack name.'), findsOneWidget);
    expect(packs.single.name, 'Pets');
    await tester.enterText(field, '  Cats  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Cats'), findsOneWidget);
    expect(find.byKey(ValueKey(_pack.identifier)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final keep in [true, false]) {
    testWidgets('pack deletion asks first and offers Undo (keep = $keep)', (
      tester,
    ) async {
      final store = _Store();
      await _pump(
        tester,
        const HomeScreen(),
        [_sticker(1, sent: true), _sticker(2, sent: true)],
        store: store,
        packs: [_pack.copyWith(name: 'Pets')],
        platform: TargetPlatform.iOS,
      );
      await tap(tester, 'Packs');
      await tap(tester, 'Pets');
      expect(find.text('Send a copy to WhatsApp'), findsOneWidget);
      expect(find.text('WhatsApp keeps both copies.'), findsNothing);
      await tap(tester, 'Delete pack');
      expect(find.textContaining('WhatsApp keeps its copy.'), findsOneWidget);
      expect(store.removed, isNull);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      if (!keep) await tap(tester, 'Delete 2 stickers too');
      await tap(tester, keep ? 'Delete pack' : 'Delete pack and stickers');
      expect(store.kept, keep);
      expect(find.textContaining('WhatsApp keeps its copy.'), findsNothing);
      expect(store.pack, _pack.identifier);
      await tap(tester, 'Undo');
      expect(store.undone, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'moving and still stickers can be deleted together, never sent together',
    (tester) async {
      final store = _Store();
      await _pump(tester, const HomeScreen(), [
        _sticker(1),
        _sticker(2, moving: true),
        _sticker(3),
      ], store: store);
      Finder tile(String id) => find.byWidgetPredicate(
        (widget) => widget is StickerTile && widget.record.id == id,
      );
      await tester.scrollUntilVisible(
        tile('1'),
        80,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.longPress(tile('1'));
      await tester.pumpAndSettle();
      await tester.tap(tile('2'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      // Even at twice the text size, leave a full row to change the selection.
      expect(
        tester.getSize(find.byType(CustomScrollView)).height,
        greaterThanOrEqualTo(tester.getSize(tile('1')).height),
      );
      expect(find.text('Pick only photos or only videos.'), findsOneWidget);
      expect(
        tester
            .widget<PrimaryPillButton>(find.byType(PrimaryPillButton))
            .onPressed,
        isNull,
      );
      await tester.tap(find.byTooltip('Delete selected stickers'));
      await tester.pumpAndSettle();
      await tap(tester, 'Cancel');
      expect(store.removed, isNull);
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.byTooltip('Delete selected stickers'));
      await tester.pumpAndSettle();
      await tap(tester, 'Delete 2 stickers');
      expect(store.removed, {'1', '2'});
      expect(find.text('2 selected'), findsNothing);
      await tap(tester, 'Undo');
      expect(store.undone, isTrue);
    },
  );

  testWidgets('a selected member does not consume another pack slot', (
    tester,
  ) async {
    final largePack = _pack.copyWith(
      name: 'Weekend',
      stickers: [
        for (var i = 0; i < 29; i++)
          StickerEntry(imageFile: '$i.webp', emojis: const []),
      ],
    );
    final exporter = _Exporter()..candidates = [largePack];
    await _pump(
      tester,
      const HomeScreen(),
      [_sticker(1, sent: true).copyWith(packFile: '1.webp'), _sticker(2)],
      exporter: exporter,
      packs: [largePack],
      scale: 1,
    );
    await tester.longPress(find.byType(StickerTile).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Select all'));
    await tester.pumpAndSettle();
    await tap(tester, 'Add to a pack');
    await tap(tester, 'Weekend');
    expect(exporter.destination, largePack.identifier);
    expect(exporter.sent, ['1', '2']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('select all honours the pack limit and back cancels selection', (
    tester,
  ) async {
    await _pump(tester, const HomeScreen(), [
      for (var i = 0; i < 31; i++) _sticker(i),
    ], scale: 1);
    await tester.longPress(find.byType(StickerTile).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Select all'));
    await tester.pumpAndSettle();
    expect(find.text('31 selected'), findsOneWidget);
    expect(find.text('Pick up to 30 per pack.'), findsOneWidget);
    expect(
      tester
          .widget<PrimaryPillButton>(find.byType(PrimaryPillButton))
          .onPressed,
      isNull,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('31 selected'), findsNothing);
    expect(find.text('New sticker'), findsOneWidget);
  });

  testWidgets(
    'bulk add follows filter and preserves selection after cancelling',
    (tester) async {
      final exporter = _Exporter();
      await _pump(
        tester,
        const HomeScreen(),
        [_sticker(1), _sticker(2, moving: true), _sticker(3)],
        scale: 1,
        exporter: exporter,
      );
      await tester.tap(find.byTooltip('Filter stickers'));
      await tester.pumpAndSettle();
      await tap(tester, 'Photos');
      await tester.longPress(find.byType(StickerTile).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      await tap(tester, 'Add to a pack');
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      expect(exporter.sent, isNull);
      await tap(tester, 'Add to a pack');
      await tap(tester, 'Add to WhatsApp');
      expect(exporter.sent, ['1', '3']);
      expect(find.text('2 selected'), findsNothing);
    },
  );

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
      expect(find.text('Today'), findsNothing);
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
    final library = ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen)),
      listen: false,
    ).read(libraryProvider.notifier) as _Library;
    library.records.removeWhere((r) => r.id == '6');
    await library.reload();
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
      expect(find.text('Pick stickers'), findsOneWidget);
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

  testWidgets('compact filter preserves the WhatsApp label for VoiceOver', (
    tester,
  ) async {
    await _pump(tester, const HomeScreen(), [
      _sticker(1),
      _sticker(2, sent: true),
      _sticker(3),
    ], platform: TargetPlatform.iOS);
    await tester.tap(find.byTooltip('Filter stickers'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.text('Not added')).semanticsLabel,
      'Not added to WhatsApp',
    );
    await tap(tester, 'Not added');
    expect(
      tester.widget<Text>(find.text('Not added · 2')).semanticsLabel,
      'Not added to WhatsApp, 2',
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('1')),
      80,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<StickerTile>(find.byType(StickerTile))
          .map((tile) => tile.record.id),
      ['1', '3'],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('mixed picker keeps separate selections at 2x on iPhone', (
    tester,
  ) async {
    await _pump(tester, const HomeScreen(), [
      _sticker(1),
      _sticker(2, moving: true),
      _sticker(3),
    ], platform: TargetPlatform.iOS);
    await tap(tester, 'Add 3 to WhatsApp');
    expect(find.text('Photos and videos need separate packs.'), findsOneWidget);
    expect(find.text('Add 2 to a pack'), findsOneWidget);
    await tap(tester, 'Clear');
    expect(find.text('Select stickers'), findsOneWidget);
    await tap(tester, 'Videos (1)');
    expect(find.text('Add 1 to a pack'), findsOneWidget);
    await tap(tester, 'Photos (2)');
    expect(find.text('Select stickers'), findsOneWidget);
    await tap(tester, 'Select all');
    expect(find.text('Add 2 to a pack'), findsOneWidget);
    expect(tester.takeException(), isNull);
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
