import 'dart:io';

import '../library/library_store.dart';
import '../library/sticker_record.dart';
import '../core/storage.dart';
import '../sticker_engine/whatsapp_rules.dart';
import '../sticker_engine/sticker_check.dart';
import 'pack_models.dart';
import 'pack_store.dart';
import 'whatsapp_bridge.dart';

enum SendOutcome {
  /// Android: WhatsApp confirmed. iOS: handed over to WhatsApp's preview.
  sent,
  cancelled,
  rejected,
  notInstalled,
  nothingToSend,
  failed,
}

class SendResult {
  const SendResult(this.outcome, {this.message, this.packName});

  final SendOutcome outcome;
  final String? message;

  /// The pack the stickers went into, when sent.
  final String? packName;

  bool get ok => outcome == SendOutcome.sent;
}

/// Gets the user's stickers into WhatsApp, into a pack they pick: an
/// existing one, or a new one.
///
/// - Android: WhatsApp re-reads a pack from our ContentProvider, so adding a
///   sticker to a pack it already has updates that pack in place.
/// - iPhone: WhatsApp can't update a pack. Sending a pack it already has
///   adds a second copy with the new stickers (Phase 0, 26 Nov 2026); the
///   pack picker says so.
class WhatsAppExporter {
  WhatsAppExporter({
    required this.library,
    required this.packs,
    required this.bridge,
    this.prepareSound,
    bool? isIOS,
  }) : _isIOS = isIOS ?? Platform.isIOS;

  final LibraryStore library;
  final PackStore packs;
  final WhatsAppBridge bridge;

  /// Makes a sticker's pack sound if it has none yet (stickers made before
  /// WhatsApp took sounds). Best effort.
  final Future<StickerRecord> Function(StickerRecord)? prepareSound;

  final bool _isIOS;

  /// True when adding to a pack WhatsApp already has makes a second copy.
  bool get updatesMakeCopies => _isIOS;

  /// Packs already in WhatsApp that [count] more stickers of [kind] fit in.
  Future<List<PackEntry>> packsToJoin(StickerKind kind, {int count = 1}) =>
      packs.packsInWhatsApp(kind, room: count);

  /// The name offered for a new pack of [kind].
  Future<String> suggestPackName(StickerKind kind) => packs.suggestName(kind);

  /// Adds [records] (all one kind) to the pack [packIdentifier], or to a new
  /// pack called [newPackName] when it's null, and sends that pack to
  /// WhatsApp.
  Future<SendResult> send(
    List<StickerRecord> records, {
    String? packIdentifier,
    String? newPackName,
  }) async {
    if (records.isEmpty) return const SendResult(SendOutcome.nothingToSend);
    final kind = records.first.kind;
    if (records.length > WhatsAppStickerRules.maxStickersPerPack ||
        records.any((r) => r.kind != kind)) {
      return const SendResult(
        SendOutcome.failed,
        message: 'Choose up to 30 stickers of one kind.',
      );
    }
    try {
      for (final r in records) {
        await prepareSound?.call(r);
      }
      return await StoreLock.run(() async {
        final id = packIdentifier ?? await _newPackFor(records, newPackName);
        late SendResult result;
        await library.assignMany(
          records,
          id,
          handoff: (pack) async {
            result = await _sendPack(pack);
            return result.ok;
          },
        );
        return result;
      });
    } catch (e) {
      return SendResult(SendOutcome.failed, message: '$e');
    }
  }

  Future<SendResult> _sendPack(PackEntry pack) async {
    // A lost Android activity result must not keep the store locked forever.
    final result = await bridge
        .addPack(packs, pack)
        .timeout(const Duration(minutes: 2));
    return _map(result, pack.name);
  }

  /// Refresh only confirmed answers. Failure in one provider must not
  /// disconnect a pack that may still be in the other WhatsApp app.
  Future<bool> refreshPresence() async {
    if (_isIOS) return false;
    final manifest = await packs.load();
    final answers = <String, bool>{};
    for (final pack in manifest.packs) {
      if (pack.userStickers.isEmpty) continue;
      try {
        final status = await bridge
            .status(identifier: pack.identifier)
            .timeout(const Duration(seconds: 4));
        final present = status.hasPack;
        if (present != null) answers[pack.identifier] = present;
      } on Exception {
        // An unavailable WhatsApp provider is not evidence of removal.
      }
    }
    if (answers.isEmpty) return false;
    return library.setPresence(answers, queried: manifest);
  }

  /// A new pack for [records], or the unsent one they were put in by an
  /// earlier try that was cancelled.
  Future<String> _newPackFor(List<StickerRecord> records, String? name) async {
    final earlier = records.first.packIdentifier;
    if (earlier != null && records.every((r) => r.packIdentifier == earlier)) {
      final pack = (await packs.load()).packs
          .where((p) => p.identifier == earlier)
          .firstOrNull;
      if (pack != null &&
          !pack.everSent &&
          pack.userStickers.length == records.length) {
        final wanted = name?.trim() ?? '';
        if (wanted.isNotEmpty && wanted != pack.name) {
          await packs.renamePack(earlier, wanted);
        }
        return earlier;
      }
    }
    return (await packs.createPack(records.first.kind, name: name)).identifier;
  }

  /// For a sticker that went into WhatsApp before packs carried sound:
  /// makes its sound, adds it to the sticker's pack and sends the pack
  /// again. On Android WhatsApp updates the pack; on iPhone it gets a new
  /// copy with the sound.
  Future<SendResult> addSound(StickerRecord record) async {
    try {
      final r = await prepareSound?.call(record) ?? record;
      if (r.soundFile == null || !await library.addSoundToPack(r)) {
        return const SendResult(
          SendOutcome.failed,
          message: 'the sound couldn’t be made',
        );
      }
      return await resend(r);
    } catch (e) {
      return SendResult(SendOutcome.failed, message: '$e');
    }
  }

  /// Sends the pack [record] is in again, e.g. to WhatsApp Business too.
  Future<SendResult> resend(StickerRecord record) async {
    try {
      return await StoreLock.run(() async {
        final all = await library.load();
        final current = all.firstWhere((r) => r.id == record.id);
        if (current.packIdentifier != record.packIdentifier ||
            current.webpFile != record.webpFile) {
          throw StateError('Sticker changed');
        }
        final pack = await packOf(current);
        if (pack == null) {
          if (current.packIdentifier != null) {
            throw StateError('Pack was removed');
          }
          return send([current]);
        }
        LibraryStore.checkMembership(pack, all);
        final result = await _sendPack(pack);
        if (result.ok) await library.setPresence({pack.identifier: true});
        return result;
      });
    } catch (e) {
      return SendResult(SendOutcome.failed, message: '$e');
    }
  }

  static SendResult _map(AddPackResult r, String packName) =>
      switch (r.outcome) {
        AddPackOutcome.added || AddPackOutcome.sentToWhatsApp => SendResult(
          SendOutcome.sent,
          packName: packName,
        ),
        AddPackOutcome.cancelled => const SendResult(SendOutcome.cancelled),
        AddPackOutcome.rejected => SendResult(
          SendOutcome.rejected,
          message: r.message,
        ),
        AddPackOutcome.notInstalled => const SendResult(
          SendOutcome.notInstalled,
        ),
        AddPackOutcome.invalid => SendResult(
          SendOutcome.failed,
          message: r.problems.join(', '),
        ),
      };

  /// The pack that holds [record], if any.
  Future<PackEntry?> packOf(StickerRecord record) async {
    final id = record.packIdentifier;
    if (id == null) return null;
    return (await packs.load()).packs
        .where((p) => p.identifier == id)
        .firstOrNull;
  }
}
