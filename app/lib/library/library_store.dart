import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../core/error_log.dart';
import '../core/storage.dart';
import '../sticker_engine/render.dart';
import '../sticker_engine/sticker_check.dart';
import '../sticker_engine/webp_inspector.dart';
import '../whatsapp/pack_models.dart';
import '../whatsapp/pack_store.dart';
import 'sticker_record.dart';

/// All the stickers the user made, kept on the phone only.
///
/// Layout: `<app support>/library/stickers.json` plus each sticker's WebP,
/// PNG preview, sound and hand-off video. A sticker joins a WhatsApp pack
/// (through [PackStore]) when the user adds it to WhatsApp.
class LibraryStore {
  LibraryStore(this.root, this.packs, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static Future<LibraryStore> open(PackStore packs) async {
    final support = await getApplicationSupportDirectory();
    final store = LibraryStore(Directory('${support.path}/library'), packs);
    await store.finishInterruptedWork();
    return store;
  }

  final Directory root;
  final PackStore packs;
  final DateTime Function() _clock;

  Future<int> storageBytes() async {
    var bytes = 0;
    for (final dir in [root, packs.root]) {
      if (!await dir.exists()) continue;
      await for (final entry in dir.list(recursive: true, followLinks: false)) {
        if (entry is File) bytes += (await entry.stat()).size;
      }
    }
    return bytes;
  }

  File get _index => File('${root.path}/stickers.json');

  File file(String name) => File('${root.path}/${localName(name)}');
  File get _journal => file('commit.json');
  final _staged = <String>{};

  /// A single atomic rename commits a change spanning the two indexes.
  /// Replay is idempotent. No old media is removed before both are durable.
  Future<void> _commit(
    List<StickerRecord> records,
    PackManifest manifest,
  ) async {
    await atomicWrite(
      _journal,
      jsonEncode({'records': _encode(records), 'manifest': manifest.toJson()}),
    );
    await _apply(records, manifest);
  }

  Future<void> _apply(
    List<StickerRecord> records,
    PackManifest manifest,
  ) async {
    await packs.saveManifest(manifest);
    await _save(records);
    await _journal.delete();
  }

  Future<void> _replay() async {
    if (!await _journal.exists()) return;
    final bytes = await _journal.readAsBytes();
    final List<StickerRecord> records;
    final PackManifest manifest;
    try {
      final data = jsonDecode(utf8.decode(bytes)) as Map;
      records = [
        for (final item in data['records'] as List)
          StickerRecord.fromJson((item as Map).cast()),
      ];
      manifest = PackManifest.fromJson((data['manifest'] as Map).cast());
    } on Object {
      // A corrupt transaction must not mask two otherwise readable indexes.
      await _journal.rename('${_journal.path}.bad.${uniqueSuffix()}');
      await ErrorLog.record('index recovery', 'Unreadable pending change');
      return;
    }
    await _apply(records, manifest);
  }

  Future<void> finishInterruptedWork() => StoreLock.run(() async {
    if (!await root.exists()) return;
    await _replay();
    // Legacy packs can be unrecoverable even though the sticker images
    // are intact. Detach dangling references so they can be added again.
    final all = await load();
    if (all.any((r) => r.packIdentifier != null)) {
      final manifest = await packs.load();
      final members = {
        for (final p in manifest.packs)
          p.identifier: {for (final entry in p.userStickers) entry.imageFile},
      };
      bool valid(StickerRecord r) {
        if (r.packIdentifier == null) return true;
        final names = members[r.packIdentifier];
        return names != null &&
            (r.packFile == null || names.contains(r.packFile));
      }

      // 1.2.3 could leave a failed addition inside an already sent pack.
      // Its old copy on iPhone does not include that pending sticker.
      final pending = {
        for (final r in all)
          if (!r.sentToWhatsApp && valid(r)) ?r.packIdentifier,
      };
      if (manifest.packs.any(
        (p) =>
            p.inWhatsApp &&
            !p.hasLocalChanges &&
            pending.contains(p.identifier),
      )) {
        await packs.saveManifest(
          manifest.withPacks([
            for (final p in manifest.packs)
              p.inWhatsApp && pending.contains(p.identifier)
                  ? p.copyWith(hasLocalChanges: true)
                  : p,
          ]),
        );
      }
      if (all.any((r) => !valid(r))) {
        await _save([
          for (final r in all) valid(r) ? r : r.copyWith(clearPack: true),
        ]);
      }
    }
    final contents = await root
        .list(followLinks: false)
        .where((f) => f is File)
        .cast<File>()
        .toList();
    for (final f in contents) {
      final name = f.uri.pathSegments.last;
      if (name.startsWith('trash_') && name.endsWith('.json')) {
        await _emptyTrash(f);
      }
    }
    // Only reap files from the new save pipeline, after journal replay.
    // A quarantined index may still describe valuable media. In that case
    // retain files for recovery instead of guessing which were abandoned.
    if (!await _index.exists() ||
        contents.any((f) => f.uri.pathSegments.last.contains('.json.bad'))) {
      return;
    }
    final live = all.expand(_assets).toSet();
    final owned = RegExp(
      r'^(media_\d+_\d+\.[a-zA-Z0-9]+|st_\d+_\d+_\d+\.(png|webp))$',
    );
    await _unlink(
      contents.where((f) {
        final name = f.uri.pathSegments.last;
        return owned.hasMatch(name) && !live.contains(name);
      }),
    );
  });

  /// Newest first. Never let one malformed record hide all its neighbours.
  Future<List<StickerRecord>> load() => StoreLock.run(() async {
    await _replay();
    final records = await readIndex<List<StickerRecord>>(
      _index,
      empty: [],
      encode: _encode,
      identifiers: (records) => records.map((r) => r.id),
      decode: (data, damaged) {
        final items = data as List;
        final records = <String, StickerRecord>{};
        for (final item in items) {
          try {
            final r = StickerRecord.fromJson((item as Map).cast());
            if (records.containsKey(r.id)) {
              damaged();
            } else {
              records[r.id] = r;
            }
          } on Object {
            damaged();
          }
        }
        if (items.isNotEmpty && records.isEmpty) {
          throw const FormatException('No readable stickers');
        }
        return records.values.toList();
      },
      recover: _recoverImages,
    );
    return records..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  });

  /// Pre-1.3 installs have no backup. Recover finished images from matching
  /// WebP/PNG pairs without guessing audio, recipes or pack membership.
  Future<List<StickerRecord>> _recoverImages() async {
    final records = <StickerRecord>[];
    await for (final entry in root.list(followLinks: false)) {
      if (entry is! File) continue;
      final name = entry.uri.pathSegments.last;
      if (!name.startsWith('st_') || !name.endsWith('.webp')) continue;
      final id = name.replaceFirst(RegExp(r'\.webp$'), '');
      if (_staged.contains(id) || !await file('$id.png').exists()) continue;
      try {
        final moving = inspectWebp(await entry.readAsBytes()).animated;
        records.add(
          StickerRecord(
            id: id,
            kind: moving ? StickerKind.moving : StickerKind.still,
            source: moving ? StickerSource.video : StickerSource.photo,
            createdAt: await entry.lastModified(),
            webpFile: name,
            previewFile: '$id.png',
          ),
        );
      } on WebpFormatException {
        continue;
      }
    }
    if (records.isEmpty) {
      throw const FormatException('Sticker index needs recovery');
    }
    await _save(records);
    return records;
  }

  List<Object> _encode(List<StickerRecord> records) => [
    for (final r in records) r.toJson(),
  ];

  Future<void> _save(List<StickerRecord> records) =>
      writeIndex(_index, _encode(records));

  /// Saves a finished sticker. It joins a pack later, in [assignToPack].
  Future<StickerRecord> add({
    required Uint8List webp,
    required Uint8List previewPng,
    Uint8List? trayPng,
    required StickerKind kind,
    required StickerSource source,
    StickerSound? sound,
    String accessibilityText = '',
    Map<String, Object?>? recipe,
    List<String> recipeFiles = const [],
    bool staged = false,
  }) => StoreLock.run(() async {
    await root.create(recursive: true);
    final now = _clock();
    final id = 'st_${now.microsecondsSinceEpoch}_${uniqueSuffix()}';
    final record = StickerRecord(
      id: id,
      kind: kind,
      source: source,
      createdAt: now,
      webpFile: '$id.webp',
      previewFile: '$id.png',
      sound: sound,
      recipe: recipe,
      recipeFiles: recipeFiles,
      accessibilityText: accessibilityText,
    );
    _staged.add(id);
    try {
      await file(record.webpFile).writeAsBytes(webp, flush: true);
      await file(record.previewFile).writeAsBytes(previewPng, flush: true);
      return staged ? record : await publish(record);
    } catch (_) {
      await discard(record);
      rethrow;
    }
  });

  /// Save an independent sticker or replace the original in place. An edit
  /// never resurrects a deleted sticker or reapplies an old pack assignment.
  Future<StickerRecord> publish(
    StickerRecord staged, {
    StickerRecord? replace,
  }) => StoreLock.run(() async {
    if (!_staged.contains(staged.id)) throw StateError('Unknown draft');
    final all = await load();
    if (replace == null) {
      await _save([...all, staged]);
      _staged.remove(staged.id);
      return staged;
    }
    final i = all.indexWhere((r) => r.id == replace.id);
    if (i < 0 ||
        all[i].webpFile != replace.webpFile ||
        all[i].kind != staged.kind) {
      throw StateError('The sticker changed during editing');
    }
    final old = all[i];
    var saved = staged.copyWith(id: old.id, createdAt: old.createdAt);
    final before = await packs.load();
    var manifest = before;
    final pack = before.packs
        .where((p) => p.identifier == old.packIdentifier)
        .firstOrNull;
    if (pack != null &&
        old.packFile != null &&
        pack.userStickers.any((s) => s.imageFile == old.packFile)) {
      final (next, name) = await _stage(pack, staged, replacing: old.packFile);
      manifest = before.withPacks([
        for (final p in before.packs) p == pack ? next : p,
      ]);
      saved = saved.copyWith(
        packIdentifier: pack.identifier,
        packFile: name,
        sentToWhatsApp: old.sentToWhatsApp,
      );
    }
    all[i] = saved;
    await _commit(all, manifest);
    _staged.remove(staged.id);
    await _cleanup([old], before, all, manifest);
    return saved;
  });

  Future<void> discard(StickerRecord record) => StoreLock.run(() async {
    if (!_staged.remove(record.id)) return;
    // A failed second index write can still have a durable commit.
    if (await _journal.exists()) return;
    await _unlink(_assets(record).where(_isMedia).map(file));
  });

  Future<(PackEntry, String)> _stage(
    PackEntry pack,
    StickerRecord r, {
    String? replacing,
    Uint8List? tray,
  }) async {
    final sound = r.soundFile == null ? null : file(r.soundFile!);
    return packs.stageSticker(
      pack,
      webp: await file(r.webpFile).readAsBytes(),
      trayPng:
          tray ??
          (pack.userStickers.isEmpty || replacing != null
              ? await trayPngFromImageFile(file(r.previewFile).path)
              : Uint8List(0)),
      sound: sound != null && await sound.exists()
          ? await sound.readAsBytes()
          : null,
      emojis: r.emojis,
      accessibilityText: r.accessibilityText,
      replacing: replacing,
    );
  }

  Future<StickerRecord> assignToPack(
    StickerRecord record,
    String identifier,
    Uint8List trayPng,
  ) async {
    await assignMany([record], identifier, tray: trayPng);
    return (await load()).firstWhere((r) => r.id == record.id);
  }

  /// WhatsApp receives every file named in the pack. A damaged index
  /// must not send a hidden entry or silently omit a selected sticker.
  static void checkMembership(PackEntry pack, Iterable<StickerRecord> all) {
    final visible = all
        .where((r) => r.packIdentifier == pack.identifier)
        .toList();
    final files = {for (final s in pack.userStickers) s.imageFile};
    if (visible.length != files.length ||
        files.length != pack.userStickers.length ||
        visible.map((r) => r.packFile).toSet().length != files.length ||
        !visible.every(
          (r) => r.kind == pack.kind && files.contains(r.packFile),
        )) {
      throw StateError('Pack and library disagree. Make a new pack instead.');
    }
  }

  /// Stage the entire destination first. WhatsApp reads only the preview
  /// manifest while its dialog is open. A cancellation, rejection or process
  /// death must leave all source packs and their files intact.
  Future<bool> assignMany(
    List<StickerRecord> records,
    String identifier, {
    Uint8List? tray,
    Future<bool> Function(PackEntry)? handoff,
  }) => StoreLock.run(() async {
    final all = await load();
    final ids = records.map((r) => r.id).toSet();
    final selected = [for (final id in ids) all.firstWhere((r) => r.id == id)];
    if (selected.isEmpty ||
        records.any((r) {
          final current = selected.firstWhere((s) => s.id == r.id);
          return current.webpFile != r.webpFile ||
              (handoff != null && current.packIdentifier != r.packIdentifier);
        })) {
      throw StateError('Selected stickers changed');
    }
    final before = await packs.load();
    var dest = before.packs.firstWhere((p) => p.identifier == identifier);
    checkMembership(dest, all);
    final changes = <String, StickerRecord>{};
    var preview = before;
    try {
      for (final r in selected) {
        if (r.kind != dest.kind) throw ArgumentError('Mixed sticker types');
        if (r.packIdentifier == identifier &&
            dest.userStickers.any((s) => s.imageFile == r.packFile)) {
          continue;
        }
        final (next, name) = await _stage(dest, r, tray: tray);
        dest = next;
        changes[r.id] = r.copyWith(
          packIdentifier: identifier,
          packFile: name,
          sentToWhatsApp: handoff != null,
        );
      }
      final after = await _without(before, [
        for (final r in selected)
          if (changes.containsKey(r.id)) r,
      ], except: identifier);
      preview = after.withPacks([
        for (final p in after.packs) p.identifier == identifier ? dest : p,
      ]);
      if (handoff != null) {
        // If Android kills us while WhatsApp is in front, restore the
        // precise pre-move manifest before showing the library again.
        await atomicWrite(
          _journal,
          jsonEncode({'records': _encode(all), 'manifest': before.toJson()}),
        );
        await packs.saveManifest(
          before.withPacks([
            for (final p in before.packs) p.identifier == identifier ? dest : p,
          ]),
        );
        if (!await handoff(dest)) {
          await _replay();
          await _cleanup([], preview, all, before);
          return false;
        }
        dest = dest.copyWith(inWhatsApp: true, hasLocalChanges: false);
      }
      final manifest = after.withPacks([
        for (final p in after.packs) p.identifier == identifier ? dest : p,
      ]);
      final updated = [
        for (final r in all)
          changes[r.id] ??
              (handoff != null && r.packIdentifier == identifier
                  ? r.copyWith(sentToWhatsApp: true)
                  : r),
      ];
      await _commit(updated, manifest);
      await _cleanup([], before, updated, manifest);
      return true;
    } catch (_) {
      await _replay();
      await _cleanup(
        [],
        preview.withPacks([
          for (final p in preview.packs) p.identifier == identifier ? dest : p,
        ]),
        all,
        await packs.load(),
      );
      rethrow;
    }
  });

  Future<bool> addSoundToPack(StickerRecord record) => StoreLock.run(() async {
    final r = (await load()).where((v) => v.id == record.id).firstOrNull;
    if (r == null ||
        r.packFile == null ||
        r.packIdentifier == null ||
        r.soundFile == null) {
      return false;
    }
    return packs.setStickerSound(
      r.packIdentifier!,
      r.packFile!,
      await file(r.soundFile!).readAsBytes(),
    );
  });

  /// What a sticker's sound is made from: its audio file, or the sound
  /// track of its video (for a video's original sound). Null when it has no
  /// sound.
  ({String path, int startMs, int durationMs})? soundSource(StickerRecord r) {
    final sound = r.sound;
    if (sound == null) return null;
    // The original is in temp storage, which is cleared after an hour (and
    // an app update can move it), so fall back to the sticker's own video.
    final kept = sound.path == null ? null : _existing(sound.path!);
    if (kept != null) {
      return (path: kept, startMs: sound.startMs, durationMs: sound.durationMs);
    }
    if (sound.origin == SoundOrigin.original &&
        r.recipeFiles.isNotEmpty &&
        (r.handoffVideo == null || !file(r.handoffVideo!).existsSync())) {
      return (
        path: file(r.recipeFiles.first).path,
        startMs: switch (r.recipe?['start']) {
          int ms when ms >= 0 => ms,
          _ => 0,
        },
        durationMs: sound.durationMs,
      );
    }
    if (r.handoffVideo != null) {
      return (
        path: file(r.handoffVideo!).path,
        startMs: 0,
        durationMs: sound.durationMs,
      );
    }
    return null;
  }

  /// [path] if it's there, or the same file in the library (iPhone moves
  /// the app's folder on updates, so stored full paths go stale).
  String? _existing(String path) {
    if (File(path).existsSync()) return path;
    final moved = file(path.split('/').last);
    return moved.existsSync() ? moved.path : null;
  }

  Future<StickerRecord> update(StickerRecord record) => StoreLock.run(() async {
    if (_staged.contains(record.id)) return record;
    final all = await load();
    final i = all.indexWhere((r) => r.id == record.id);
    if (i == -1 || all[i].webpFile != record.webpFile) {
      throw StateError('Sticker was deleted or edited');
    }
    // A delayed audio encode must never restore an old pack or sent flag.
    final current = all[i];
    all[i] = current.copyWith(
      soundFile: record.soundFile,
      handoffVideo: record.handoffVideo,
    );
    await _save(all);
    return all[i];
  });

  Future<void> markSent(Iterable<String> ids) => StoreLock.run(() async {
    final set = ids.toSet();
    final all = await load();
    await _save([
      for (final r in all)
        set.contains(r.id) ? r.copyWith(sentToWhatsApp: true) : r,
    ]);
  });

  /// Ignore a stale provider response if this pack changed since the query.
  Future<bool> setPresence(
    Map<String, bool> answers, {
    PackManifest? queried,
  }) => StoreLock.run(() async {
    final all = await load();
    final manifest = await packs.load();
    final changes = <String, bool>{};
    for (final p in manifest.packs) {
      final answer = answers[p.identifier];
      if (answer == null) continue;
      final old = queried?.packs
          .where((v) => v.identifier == p.identifier)
          .firstOrNull;
      if (queried != null &&
          (old == null ||
              old.inWhatsApp != p.inWhatsApp ||
              old.imageDataVersion != p.imageDataVersion)) {
        continue;
      }
      if ((queried == null && answer && p.hasLocalChanges) ||
          p.inWhatsApp != answer ||
          all.any(
            (r) =>
                r.packIdentifier == p.identifier && r.sentToWhatsApp != answer,
          )) {
        changes[p.identifier] = answer;
      }
    }
    if (changes.isEmpty) return false;
    await _commit(
      [
        for (final r in all)
          if (changes[r.packIdentifier] case final value?)
            r.copyWith(sentToWhatsApp: value)
          else
            r,
      ],
      manifest.withPacks([
        for (final p in manifest.packs)
          p.copyWith(
            inWhatsApp: changes[p.identifier],
            hasLocalChanges: queried == null && changes[p.identifier] == true
                ? false
                : null,
          ),
      ]),
    );
    return true;
  });

  /// Remove all selected files at once, refilling each affected pack only
  /// once. If the cover goes away its replacement must not show deleted art.
  Future<PackManifest> _without(
    PackManifest manifest,
    List<StickerRecord> removed, {
    String? except,
    String? deletePack,
  }) async {
    final files = <String, Set<String>>{};
    for (final r in removed) {
      if (r.packIdentifier != null && r.packFile != null) {
        (files[r.packIdentifier!] ??= {}).add(r.packFile!);
      }
    }
    final result = <PackEntry>[];
    for (var pack in manifest.packs) {
      final id = pack.identifier;
      if (id == deletePack) continue;
      final drop = files[id];
      if (drop == null || id == except) {
        result.add(pack);
        continue;
      }
      final users = pack.userStickers
          .where((s) => !drop.contains(s.imageFile))
          .toList();
      if (users.isEmpty) continue;
      if (drop.contains(pack.userStickers.first.imageFile)) {
        final first = (await load())
            .where(
              (r) =>
                  r.packIdentifier == id && r.packFile == users.first.imageFile,
            )
            .firstOrNull;
        if (first != null) {
          final tray = 'cover_${uniqueSuffix()}.png';
          Uint8List png;
          try {
            png = await trayPngFromImageFile(file(first.previewFile).path);
          } catch (_) {
            // A lost or damaged preview must not prevent deleting another
            // sticker, or leave its picture behind as the pack cover.
            png = await trayPngFromImageFile(
              packs.stickerFile(id, users.first.imageFile).path,
            );
          }
          await packs.stickerFile(id, tray).writeAsBytes(png, flush: true);
          pack = pack.copyWith(trayImageFile: tray);
        }
      }
      result.add(await packs.withBonus(pack, users));
    }
    return manifest.withPacks(result);
  }

  Future<void> delete(StickerRecord record) async {
    final deletion = await remove([record.id]);
    await deletion.finish();
  }

  /// Delete now, retaining just the unreferenced files until Undo expires.
  /// If Peel exits during that window the deletion stays committed.
  Future<LibraryDeletion> remove(
    Iterable<String> ids, {
    String? deletePack,
    bool keepStickers = false,
  }) => StoreLock.run(() async {
    final all = await load();
    final manifest = await packs.load();
    final selected = ids.toSet();
    final removed = all
        .where(
          (r) => deletePack == null
              ? selected.contains(r.id)
              : r.packIdentifier == deletePack,
        )
        .toList();
    if (removed.isEmpty || (keepStickers && deletePack == null)) {
      throw StateError('No matching stickers');
    }
    if (deletePack != null &&
        (removed.length != selected.length ||
            removed.any((r) => !selected.contains(r.id)))) {
      throw StateError('Pack membership changed since confirmation');
    }
    final affected = {for (final r in removed) ?r.packIdentifier};
    final original = manifest.packs
        .where((p) => affected.contains(p.identifier))
        .toList();
    final next = await _without(manifest, removed, deletePack: deletePack);
    final remaining = [
      for (final r in all)
        if (!removed.contains(r))
          r
        else if (keepStickers)
          r.copyWith(clearPack: true),
    ];
    final trash = file('trash_${uniqueSuffix()}.json');
    await atomicWrite(
      trash,
      jsonEncode({
        'records': keepStickers ? [] : _encode(removed),
        'manifest': manifest.withPacks(original).toJson(),
        // Cleanup must never claim assets of a *later* deletion awaiting undo.
        'retained': next
            .withPacks(next.packs.where((p) => affected.contains(p.identifier)))
            .toJson(),
      }),
    );
    await _commit(remaining, next);
    return LibraryDeletion(
      () => StoreLock.run(() async {
        final current = await load();
        final live = await packs.load();
        // Never undo a newer edit, pack move or rename. Unrelated saves
        // and changes in WhatsApp presence are safe to keep.
        for (final p in original) {
          final expected = next.packs
              .where((v) => v.identifier == p.identifier)
              .firstOrNull;
          final now = live.packs
              .where((v) => v.identifier == p.identifier)
              .firstOrNull;
          if (expected?.imageDataVersion != now?.imageDataVersion) {
            throw StateError('Pack changed after deletion');
          }
        }
        for (final old in removed) {
          final now = current.where((r) => r.id == old.id).firstOrNull;
          if (keepStickers
              ? (now?.webpFile != old.webpFile || now?.packIdentifier != null)
              : now != null) {
            throw StateError('Sticker changed after deletion');
          }
          current.remove(now);
        }
        final restored = [...live.packs];
        for (final p in original) {
          final i = restored.indexWhere((v) => v.identifier == p.identifier);
          final newer = i < 0 ? null : restored.removeAt(i);
          restored.insert(
            i < 0 ? restored.length : i,
            p.copyWith(
              imageDataVersion:
                  (newer?.imageDataVersion ?? p.imageDataVersion) + 1,
              inWhatsApp: newer?.inWhatsApp,
            ),
          );
        }
        final after = live.withPacks(restored);
        for (final r in removed) {
          final p = restored
              .where((v) => v.identifier == r.packIdentifier)
              .firstOrNull;
          current.add(r.copyWith(sentToWhatsApp: p?.inWhatsApp));
        }
        await _commit(current, after);
        await _cleanup([], live, current, after);
        if (await trash.exists()) await trash.delete();
      }),
      () => StoreLock.run(() => _emptyTrash(trash)),
    );
  });

  Future<void> _emptyTrash(File trash) async {
    if (!await trash.exists()) return;
    try {
      final retired = jsonDecode(await trash.readAsString()) as Map;
      await _cleanup(
        [
          for (final item in retired['records'] as List)
            StickerRecord.fromJson((item as Map).cast()),
        ],
        PackManifest.fromJson((retired['manifest'] as Map).cast()),
        await load(),
        await packs.load(),
        retained: PackManifest.fromJson((retired['retained'] as Map).cast()),
      );
      await trash.delete();
    } catch (e) {
      await ErrorLog.record('trash cleanup', e.runtimeType);
    }
  }

  bool _isMedia(String name) =>
      !name.contains('.json') && !name.endsWith('.tmp');

  Set<String> _assets(StickerRecord r) {
    final path = r.sound?.path;
    return {
      r.webpFile,
      r.previewFile,
      ?r.soundFile,
      ?r.handoffVideo,
      ...r.recipeFiles,
      if (path != null &&
          (File(path).parent.path == root.path ||
              File(path).parent.uri.pathSegments
                      .where((v) => v.isNotEmpty)
                      .lastOrNull ==
                  'library'))
        path.split('/').last,
    };
  }

  Set<String> _packAssets(PackEntry p) => {
    p.trayImageFile,
    // Bonus files are shared across pack revisions. They may be needed
    // by a pending Undo. Retire them only with the pack directory.
    for (final s in p.userStickers) ...[s.imageFile, ?s.soundFile],
  };

  Future<void> _cleanup(
    List<StickerRecord> old,
    PackManifest before,
    List<StickerRecord> all,
    PackManifest after, {
    PackManifest retained = PackManifest.empty,
  }) async {
    final live = all.expand(_assets).toSet();
    await _unlink(
      old
          .expand(_assets)
          .where((f) => !live.contains(f) && _isMedia(f))
          .map(file),
    );
    for (final p in before.packs) {
      final current = after.packs
          .where((v) => v.identifier == p.identifier)
          .firstOrNull;
      final keep = retained.packs
          .where((v) => v.identifier == p.identifier)
          .firstOrNull;
      if (current == null && keep == null) {
        final dir = packs.packDir(p.identifier);
        try {
          if (await dir.exists()) await dir.delete(recursive: true);
        } on FileSystemException catch (e) {
          await ErrorLog.record('pack cleanup', e.runtimeType);
        }
      } else {
        final unused = _packAssets(p);
        if (current != null) unused.removeAll(_packAssets(current));
        if (keep != null) unused.removeAll(_packAssets(keep));
        await _unlink(unused.map((f) => packs.stickerFile(p.identifier, f)));
      }
    }
  }

  Future<void> _unlink(Iterable<File> files) async {
    for (final f in files) {
      try {
        if (await f.exists()) await f.delete();
      } on FileSystemException catch (e) {
        await ErrorLog.record('asset cleanup', e.runtimeType);
      }
    }
  }

  String newPath(String extension) =>
      file('media_${uniqueSuffix()}.${localName(extension)}').path;
}

class LibraryDeletion {
  LibraryDeletion(this._undo, this._finish);
  final Future<void> Function() _undo;
  final Future<void> Function() _finish;
  bool _closed = false;

  Future<void> undo() async {
    if (_closed) return;
    _closed = true;
    try {
      await _undo();
    } catch (_) {
      await _finish();
      rethrow;
    }
  }

  Future<void> finish() async {
    if (_closed) return;
    _closed = true;
    await _finish();
  }
}
