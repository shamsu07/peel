import 'package:peel_native/peel_native.dart';

import '../core/error_log.dart';
import '../library/library_store.dart';
import '../library/sticker_record.dart';
import '../sticker_engine/sticker_sound.dart';
import '../sticker_engine/whatsapp_rules.dart';

/// Makes the sound a sticker carries into its WhatsApp pack: the phone's
/// Opus encoder, wrapped in Ogg and checked the way WhatsApp checks it.
///
/// Best effort: returns [record] unchanged when it has no sound, already
/// has its file, or the phone can't make one (Android 9 and older). The
/// sticker still works, just without sound in WhatsApp.
Future<StickerRecord> ensureStickerSound(
  StickerRecord record, {
  required LibraryStore library,
  required PeelNativeApi native,
}) async {
  if (!record.hasSound) return record;
  final existing = record.soundFile;
  if (existing != null && await library.file(existing).exists()) {
    return record;
  }
  final source = library.soundSource(record);
  if (source == null) return record;
  try {
    final clip = await native.encodeStickerSound(
      source.path,
      source.startMs,
      source.durationMs.clamp(
        1,
        WhatsAppStickerRules.soundTargetDuration.inMilliseconds,
      ),
    );
    if (clip == null) return record;
    final ogg = writeOggOpus(
      packets: clip.packets,
      preSkip: clip.preSkip,
      sampleCount: clip.sampleCount,
    );
    final problems = checkStickerSound(ogg);
    if (problems.isNotEmpty) {
      await ErrorLog.record('sticker sound', StateError('$problems'), null);
      return record;
    }
    final path = library.newPath('opus');
    await library.file(path.split('/').last).writeAsBytes(ogg, flush: true);
    return await library.update(
      record.copyWith(soundFile: path.split('/').last),
    );
  } catch (e, s) {
    await ErrorLog.record('sticker sound', e, s);
    return record;
  }
}
