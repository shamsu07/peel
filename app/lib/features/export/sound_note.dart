import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/widgets/common.dart';
import '../../library/sticker_record.dart';
import '../../sticker_engine/whatsapp_rules.dart';
import '../../whatsapp/whatsapp_bridge.dart';

/// Which WhatsApp apps are installed, and their versions (Android only).
final whatsAppStatusProvider = FutureProvider.autoDispose<WhatsAppStatus?>((
  ref,
) async {
  try {
    return await ref.read(bridgeProvider).status();
  } catch (_) {
    return null;
  }
});

/// The installed WhatsApp version too old to play sticker sounds, or null.
/// Only Android can read it; iPhone apps can't see another app's version.
String? whatsAppTooOldForSound(WhatsAppStatus? status) =>
    Platform.isAndroid ? status?.tooOldForSound() : null;

/// The oldest WhatsApp that plays sticker sounds on this phone's system.
String get soundMinWhatsApp => Platform.isIOS
    ? WhatsAppStickerRules.soundMinIosVersion
    : WhatsAppStickerRules.soundMinAndroidVersion;

/// What happens to a sticker's sound in WhatsApp, and a way to update
/// WhatsApp when it's too old to play it.
class StickerSoundNote extends ConsumerWidget {
  const StickerSoundNote({super.key, required this.record});

  final StickerRecord record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final old = whatsAppTooOldForSound(ref.watch(whatsAppStatusProvider).value);
    final update = UpdateWhatsAppLink(pair: PeelPairs.butter);
    final (text, action) = switch ((record.soundFile, old)) {
      (_, final v?) => (
        'Your WhatsApp ($v) is too old to play sticker sounds. Update it to '
            '$soundMinWhatsApp or later, then tap the sticker to hear it.',
        update,
      ),
      (null, _) => (
        'This phone can’t add the sound, so the sticker goes in without it.',
        null,
      ),
      _ when Platform.isIOS => (
        'The sound goes in too. Tap the sticker in WhatsApp to hear it. It '
            'needs WhatsApp $soundMinWhatsApp or later.',
        update,
      ),
      _ => (
        'The sound goes in too. Tap the sticker in WhatsApp to hear it.',
        null,
      ),
    };
    return PeelNote(
      pair: PeelPairs.butter,
      icon: Icons.volume_up_rounded,
      text: text,
      action: action,
    );
  }
}

/// "Update WhatsApp", opening its page in the Play Store or App Store.
class UpdateWhatsAppLink extends ConsumerWidget {
  const UpdateWhatsAppLink({super.key, required this.pair});

  final InkPair pair;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => ref.read(bridgeProvider).openStore(),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Update WhatsApp',
                style: PeelType.caption(color: pair.ink)
                    .copyWith(fontSize: 14, fontWeight: FontWeight.w800),
              ),
              const SizedBox(width: 4),
              Icon(Icons.north_east_rounded, size: 16, color: pair.ink),
            ],
          ),
        ),
      ),
    );
  }
}
