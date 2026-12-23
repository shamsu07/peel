import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:peel/app_state.dart';
import 'package:peel/library/library_store.dart';
import 'package:peel/library/sticker_record.dart';
import 'package:peel/sticker_engine/sticker_check.dart';
import 'package:peel/whatsapp/exporter.dart';
import 'package:peel/whatsapp/pack_models.dart';
import 'package:peel/whatsapp/pack_store.dart';
import 'package:peel/whatsapp/whatsapp_bridge.dart';

import '../whatsapp/pack_store_test.dart'
    show FakeBonus, fakeTrayPng, stillSticker;

class _Bridge extends Fake implements WhatsAppBridge {
  final seen = <String>[];
  final payloads = <Map>[];
  AddPackOutcome outcome = AddPackOutcome.sentToWhatsApp;
  WhatsAppStatus answer = const WhatsAppStatus(
    consumerInstalled: true,
    businessInstalled: false,
    consumerHasPack: false,
  );

  @override
  Future<WhatsAppStatus> status({String? identifier}) async {
    seen.add(identifier!);
    return answer;
  }

  @override
  Future<AddPackResult> addPack(PackStore store, PackEntry pack) async {
    expect(await store.validate(pack), isEmpty);
    final data = await store.iosPayload(pack);
    payloads.add(jsonDecode(utf8.decode(data)) as Map);
    return AddPackResult(outcome);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late LibraryStore library;
  late PackStore packs;
  late _Bridge bridge;
  late Uint8List webp;
  late Uint8List png;
  final fixed = DateTime(2026, 12, 22);
  const kind = StickerKind.still;

  setUpAll(() {
    webp = stillSticker(0);
    // One real, square preview for cover regeneration.
    png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
  });
  setUp(() async {
    root = await Directory.systemTemp.createTemp('peel_lifecycle');
    packs = PackStore(
      Directory('${root.path}/packs'),
      bonus: FakeBonus(webp, webp),
      clock: () => fixed,
    );
    library = LibraryStore(
      Directory('${root.path}/library'),
      packs,
      clock: () => fixed,
    );
    bridge = _Bridge();
  });
  tearDown(() => root.delete(recursive: true));

  Future<StickerRecord> add({bool staged = false}) => library.add(
    webp: webp,
    previewPng: png,
    source: StickerSource.photo,
    kind: kind,
    staged: staged,
  );
  Future<List<StickerRecord>> put(int count, {String? name}) async {
    final pack = await packs.createPack(kind, name: name);
    final items = [for (var i = 0; i < count; i++) await add()];
    await library.assignMany(items, pack.identifier, tray: fakeTrayPng());
    await library.setPresence({pack.identifier: true});
    final all = await library.load();
    return [for (final item in items) all.firstWhere((r) => r.id == item.id)];
  }

  WhatsAppExporter exporter({bool ios = true}) => WhatsAppExporter(
    library: library,
    packs: packs,
    bridge: bridge,
    isIOS: ios,
  );
  Future<PackEntry> packOf(StickerRecord r) async => (await packs.load()).packs
      .firstWhere((p) => p.identifier == r.packIdentifier);

  test(
    'unrecoverable library surfaces immediately and accepts manual retry',
    () async {
      await library.root.create(recursive: true);
      final index = library.file('stickers.json');
      await index.writeAsString('{');
      final scope = ProviderContainer.test(
        overrides: [libraryStoreProvider.overrideWith((ref) async => library)],
      );
      await expectLater(
        scope.read(libraryProvider.future).timeout(const Duration(seconds: 2)),
        throwsFormatException,
      );
      expect(scope.read(libraryProvider).hasError, isTrue);
      expect(await library.file('stickers.json.bad').readAsString(), '{');
      await index.writeAsString('[]');
      scope.invalidate(libraryProvider);
      expect(await scope.read(libraryProvider.future), isEmpty);
    },
  );

  test('concurrent additions, deletes and stamps across store instances survive a failed job', () async {
    final initial = await Future.wait(List.generate(8, (_) => add()));
    final peer = LibraryStore(library.root, packs, clock: () => fixed);
    await Future.wait([
      peer.delete(initial.first),
      library.markSent(initial.skip(1).map((r) => r.id)),
      expectLater(packs.renamePack('missing', 'new'), throwsStateError),
      for (var i = 0; i < 6; i++) add(),
    ]);
    final kept = await peer.load();
    expect(kept, hasLength(13));
    expect(kept.map((r) => r.id).toSet(), hasLength(13));
    expect(kept.where((r) => r.sentToWhatsApp), hasLength(7));
    expect(kept.any((r) => r.id == initial.first.id), isFalse);
    expect(
      root.listSync(recursive: true).where((f) => f.path.endsWith('.tmp')),
      isEmpty,
    );
    await expectLater(peer.update(initial.first), throwsStateError);
  });

  test(
    'backup protects both indexes and a corrupt journal cannot brick startup',
    () async {
      final items = await put(2);
      final index = library.file('stickers.json');
      await index.writeAsString(
        jsonEncode([
          items.first.toJson(),
          {'id': 3},
        ]),
      );
      await File('${packs.root.path}/packs.json').writeAsString('{bad');
      await library.file('commit.json').writeAsString('not json');
      await library.finishInterruptedWork();
      final recovered = await library.load();
      expect(recovered, hasLength(2));
      expect(
        recovered.every((r) => r.packIdentifier == items.first.packIdentifier),
        isTrue,
      );
      expect(await library.file('stickers.json.bad').exists(), isTrue);
      expect(
        await File('${packs.root.path}/packs.json.bad').readAsString(),
        '{bad',
      );
      expect(await packs.validate(await packOf(items.first)), isEmpty);
      await add();
      expect(await library.load(), hasLength(3));
    },
  );

  test(
    'legacy damaged indexes recover safe rows then finished image pairs',
    () async {
      final a = await add();
      final b = await add();
      final index = library.file('stickers.json');
      await library.file('stickers.json.bak').delete();
      await index.writeAsString(
        jsonEncode([
          a.toJson(),
          {...b.toJson(), 'webpFile': '../other'},
        ]),
      );
      expect((await library.load()).single.id, a.id);
      await library.file('stickers.json.bak').delete();
      await index.writeAsString('truncated');
      expect(
        (await library.load()).map((r) => r.id),
        unorderedEquals([a.id, b.id]),
      );
    },
  );

  test(
    'restart clears abandoned edit sources and keeps published assets',
    () async {
      final published = await add();
      final source = File(library.newPath('mp4'));
      await source.writeAsBytes([1, 2, 3]);
      final abandoned = await add(staged: true);
      final reopened = LibraryStore(library.root, packs);
      await reopened.finishInterruptedWork();
      expect((await reopened.load()).single.id, published.id);
      expect(await source.exists(), isFalse);
      expect(await reopened.file(abandoned.webpFile).exists(), isFalse);
      expect(await reopened.file(abandoned.previewFile).exists(), isFalse);
      expect(await reopened.file(published.webpFile).exists(), isTrue);
    },
  );

  test('a lost preview cannot block deletion of the previous cover', () async {
    final pair = await put(2);
    await library.file(pair.last.previewFile).delete();
    await library.delete(pair.first);
    final pack = await packOf(pair.last);
    expect(pack.userStickers.single.imageFile, pair.last.packFile);
    expect(await packs.validate(pack), isEmpty);
  });

  test(
    'failed legacy additions never claim the latest revision was sent',
    () async {
      final pair = await put(2);
      final old = await packOf(pair.first);
      await library
          .file('stickers.json')
          .writeAsString(
            jsonEncode([
              pair.first.toJson(),
              pair.last.copyWith(sentToWhatsApp: false).toJson(),
            ]),
          );
      await library.finishInterruptedWork();
      expect((await packOf(pair.first)).hasLocalChanges, isTrue);
      expect((await packOf(pair.first)).identifier, old.identifier);
      expect((await exporter().resend(pair.last)).ok, isTrue);
      expect((await packOf(pair.first)).hasLocalChanges, isFalse);
      expect((await library.load()).every((r) => r.sentToWhatsApp), isTrue);
    },
  );

  test('an interrupted two-index commit completes only once', () async {
    final a = await add();
    final journal = library.file('commit.json');
    await journal.writeAsString(
      jsonEncode({
        'records': [a.copyWith(sentToWhatsApp: true).toJson()],
        'manifest': PackManifest.empty.toJson(),
      }),
    );
    await library.finishInterruptedWork();
    expect((await library.load()).single.sentToWhatsApp, isTrue);
    expect(await journal.exists(), isFalse);
    await add();
    expect(await library.load(), hasLength(2));
  });

  test(
    'deleting a pack keeps its members as waiting and undo preserves new saves',
    () async {
      final items = await put(3);
      final id = items.first.packIdentifier!;
      await expectLater(
        library.remove([items.first.id], deletePack: id),
        throwsStateError,
      );
      final removed = await library.remove(
        items.map((r) => r.id),
        deletePack: id,
        keepStickers: true,
      );
      expect((await packs.load()).packs, isEmpty);
      expect(
        (await library.load()).every(
          (r) =>
              !r.sentToWhatsApp &&
              r.packIdentifier == null &&
              r.packFile == null,
        ),
        isTrue,
      );
      final fresh = await add();
      await removed.undo();
      expect(await library.load(), hasLength(4));
      expect(
        (await library.load())
            .singleWhere((r) => r.id == fresh.id)
            .packIdentifier,
        isNull,
      );
      expect(await packs.validate(await packOf(items.first)), isEmpty);
      final gone = await library.remove(items.map((r) => r.id), deletePack: id);
      await gone.finish();
      expect((await library.load()).single.id, fresh.id);
      expect(await packs.packDir(id).exists(), isFalse);
      expect(await library.file(items.first.webpFile).exists(), isFalse);
    },
  );

  test(
    'finishing keep-stickers cannot delete media awaiting a later Undo',
    () async {
      final r = (await put(1)).single;
      final packOnly = await library.remove(
        [r.id],
        deletePack: r.packIdentifier,
        keepStickers: true,
      );
      final sticker = await library.remove([r.id]);
      await packOnly.finish();
      await sticker.undo();
      final restored = (await library.load()).single;
      expect(restored.packIdentifier, isNull);
      expect(await library.file(restored.webpFile).readAsBytes(), webp);
      expect(await library.file(restored.previewFile).readAsBytes(), png);
    },
  );

  test(
    'app restart finalizes committed deletion and clears recipe media',
    () async {
      final f = library.file('source.png');
      await f.parent.create(recursive: true);
      await f.writeAsBytes(png);
      final r = await library.add(
        webp: webp,
        previewPng: png,
        source: StickerSource.photo,
        kind: kind,
        recipe: {'version': 1},
        recipeFiles: ['source.png'],
      );
      await library.remove([r.id]);
      expect(await f.exists(), isTrue);
      final next = LibraryStore(library.root, packs);
      await next.finishInterruptedWork();
      expect(await next.load(), isEmpty);
      expect(await f.exists(), isFalse);
    },
  );

  test('finalizing deletion A cannot break undo B in the same pack', () async {
    final items = await put(2);
    final a = await library.remove([items.first.id]);
    final b = await library.remove([items.last.id]);
    await a.finish();
    await b.undo();
    final restored = (await library.load()).single;
    expect(restored.id, items.last.id);
    final pack = await packOf(restored);
    expect(pack.userStickers, hasLength(1));
    expect(await packs.validate(pack), isEmpty);
  });

  test('iPhone rename keeps identity and signals pending changes until a successful handoff', () async {
    final items = await put(2);
    final record = items.first;
    final old = await packOf(record);
    await packs.renamePack(old.identifier, '  Weekend  ');
    final changed = await packOf(record);
    expect(changed.identifier, old.identifier);
    expect(changed.name, 'Weekend');
    expect(changed.imageDataVersion, old.imageDataVersion + 1);
    expect(changed.hasLocalChanges, isTrue);
    expect(await exporter().refreshPresence(), isFalse);
    expect(bridge.seen, isEmpty);
    bridge.outcome = AddPackOutcome.cancelled;
    expect((await exporter().resend(record)).ok, isFalse);
    expect((await packOf(record)).hasLocalChanges, isTrue);
    bridge.outcome = AddPackOutcome.sentToWhatsApp;
    expect((await exporter().resend(record)).ok, isTrue);
    expect((await packOf(record)).hasLocalChanges, isFalse);
    expect(bridge.payloads.last['name'], 'Weekend');
    expect(bridge.payloads.last['identifier'], old.identifier);
    expect(bridge.payloads.last['stickers'], hasLength(3));
    await expectLater(
      packs.renamePack(old.identifier, '  '),
      throwsArgumentError,
    );
  });

  test('moves keep both packs intact on cancellation and commit together on acceptance', () async {
    final source = await put(3, name: 'Old');
    final dest = (await put(1, name: 'New')).single;
    final app = exporter();
    final before = (await packs.load()).toJson();
    final files = root.listSync(recursive: true).map((f) => f.path).toSet();
    bridge.outcome = AddPackOutcome.cancelled;
    final move = source.take(2).toList();
    expect(
      (await app.send(move, packIdentifier: dest.packIdentifier)).outcome,
      SendOutcome.cancelled,
    );
    expect((await packs.load()).toJson(), before);
    expect(root.listSync(recursive: true).map((f) => f.path).toSet(), files);
    bridge.outcome = AddPackOutcome.sentToWhatsApp;
    expect(
      (await app.send(move, packIdentifier: dest.packIdentifier)).ok,
      isTrue,
    );
    final original = await packOf(source.last);
    expect(original.userStickers, hasLength(1));
    expect(original.hasLocalChanges, isTrue);
    expect(await packs.validate(original), isEmpty);
    expect((await packOf(dest)).userStickers, hasLength(3));
    expect(
      (await app.resend(source.first)).ok,
      isFalse,
      reason: 'a stale sheet cannot resend a different pack',
    );
    expect(bridge.payloads, hasLength(2));
  });

  test('a removed pack keeps its members, re-add restores all, unknown reads do nothing', () async {
    final items = await put(2);
    final record = items.first;
    final app = exporter(ios: false);
    expect(await app.refreshPresence(), isTrue);
    expect(
      (await library.load()).every(
        (r) => !r.sentToWhatsApp && r.packIdentifier == record.packIdentifier,
      ),
      isTrue,
    );
    final missing = await packOf(record);
    expect(missing.everSent, isTrue);
    expect(missing.inWhatsApp, isFalse);
    bridge.outcome = AddPackOutcome.added;
    expect((await app.resend(record)).ok, isTrue);
    expect((await library.load()).every((r) => r.sentToWhatsApp), isTrue);
    bridge.answer = const WhatsAppStatus(
      consumerInstalled: true,
      businessInstalled: true,
      consumerHasPack: false,
    );
    expect(await app.refreshPresence(), isFalse);
    expect((await packOf(record)).inWhatsApp, isTrue);
    bridge.answer = const WhatsAppStatus(
      consumerInstalled: true,
      businessInstalled: true,
      consumerHasPack: false,
      businessHasPack: true,
    );
    expect(await app.refreshPresence(), isFalse);
    expect((await packOf(record)).inWhatsApp, isTrue);
  });

  test('never send a hidden pack entry after a partial recovery', () async {
    final a = (await put(2)).first;
    await library.file('stickers.json').writeAsString(jsonEncode([a.toJson()]));
    expect((await exporter().resend(a)).ok, isFalse);
    expect(bridge.payloads, isEmpty);
    expect(
      (await exporter().send([
        await add(),
      ], packIdentifier: a.packIdentifier)).ok,
      isFalse,
    );
    expect(bridge.payloads, isEmpty);
  });
}
