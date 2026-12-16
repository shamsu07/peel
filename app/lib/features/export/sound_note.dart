import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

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

/// iPhone only: the user said their WhatsApp is up to date, so the note
/// about which version plays sounds isn't shown again. (iPhone apps can't
/// read another app's version, so Peel has to ask.)
class WhatsAppUpToDateNotifier extends AsyncNotifier<bool> {
  static Future<File> _file() async => File(
    '${(await getApplicationSupportDirectory()).path}/whatsapp_up_to_date.txt',
  );

  @override
  Future<bool> build() async {
    try {
      return await (await _file()).exists();
    } catch (_) {
      return false;
    }
  }

  Future<void> confirm() async {
    state = const AsyncData(true);
    try {
      await (await _file()).writeAsString('yes', flush: true);
    } catch (_) {}
  }
}

final whatsAppUpToDateProvider =
    AsyncNotifierProvider<WhatsAppUpToDateNotifier, bool>(
      WhatsAppUpToDateNotifier.new,
    );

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
    // iPhone can't check the version, so it asks once.
    final upToDate = ref.watch(whatsAppUpToDateProvider).value ?? false;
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
      _ when Platform.isIOS && !upToDate => (
        'The sound goes in too. Tap the sticker in WhatsApp to hear it. It '
            'needs WhatsApp $soundMinWhatsApp or later.',
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            update,
            _TextAction(
              label: 'Mine’s up to date',
              pair: PeelPairs.butter,
              onTap: () =>
                  ref.read(whatsAppUpToDateProvider.notifier).confirm(),
            ),
          ],
        ),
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

/// A quiet text button for a note, e.g. "Mine's up to date".
class _TextAction extends StatelessWidget {
  const _TextAction({
    required this.label,
    required this.pair,
    required this.onTap,
  });

  final String label;
  final InkPair pair;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            label,
            style: PeelType.caption(color: pair.ink)
                .copyWith(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}
