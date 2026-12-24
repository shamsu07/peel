import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../library/sticker_record.dart';
import '../../sticker_engine/whatsapp_rules.dart';
import '../../whatsapp/whatsapp_bridge.dart';
import 'sticker_actions.dart';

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

/// iPhone only: the user said their WhatsApp is up to date, so nothing
/// about versions shows again. (iPhone apps can't read another app's
/// version, so Peel has to ask.) Read before the app starts, so the Ready
/// screen never flashes the note and then hides it.
bool initialWhatsAppUpToDate = false;

Future<File> _upToDateFile() async => File(
  '${(await getApplicationSupportDirectory()).path}/whatsapp_up_to_date.txt',
);

Future<void> loadWhatsAppUpToDate() async {
  try {
    initialWhatsAppUpToDate = await (await _upToDateFile()).exists();
  } catch (_) {}
}

class WhatsAppUpToDateNotifier extends Notifier<bool> {
  @override
  bool build() => initialWhatsAppUpToDate;

  Future<void> confirm() async {
    state = true;
    try {
      await (await _upToDateFile()).writeAsString('yes', flush: true);
    } catch (_) {}
  }
}

final whatsAppUpToDateProvider =
    NotifierProvider<WhatsAppUpToDateNotifier, bool>(
      WhatsAppUpToDateNotifier.new,
    );

/// The oldest WhatsApp that plays sticker sounds on this phone's system.
String get soundMinWhatsApp => Platform.isIOS
    ? WhatsAppStickerRules.soundMinIosVersion
    : WhatsAppStickerRules.soundMinAndroidVersion;

/// Only when there's something to act on: the sound couldn't be made, or
/// WhatsApp may be too old to play it. Nothing otherwise (or while Peel is
/// still checking), so an up-to-date WhatsApp never sees a note.
/// [top] is the space above it when it shows.
class StickerSoundNote extends ConsumerWidget {
  const StickerSoundNote({super.key, required this.record, this.top = 14});

  final StickerRecord record;
  final double top;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(whatsAppStatusProvider);
    final old = whatsAppTooOldForSound(status.value);
    final upToDate = ref.watch(whatsAppUpToDateProvider);
    final missing = record.soundFile == null;
    final ask = Platform.isIOS && !upToDate;
    if (!missing && old == null && !ask) return const SizedBox.shrink();
    final message = missing
        ? 'This phone couldn’t add the sound. Your sticker will be silent.'
        : old != null
        ? 'WhatsApp $old can’t play sticker sounds. Update to $soundMinWhatsApp or later.'
        : 'Sticker sounds need WhatsApp $soundMinWhatsApp or later.';
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: Column(
        children: [
          Text(
            message,
            style: PeelType.body(
              color: missing ? PeelColors.ink : PeelColors.muted,
            ).copyWith(fontSize: 16),
            textAlign: TextAlign.center,
          ),
          if (!missing)
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                _SoundAction(
                  label: 'Update WhatsApp',
                  onTap: () => openWhatsApp(context, ref, store: true),
                ),
                if (ask)
                  _SoundAction(
                    label: 'Already updated',
                    onTap: () =>
                        ref.read(whatsAppUpToDateProvider.notifier).confirm(),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _SoundAction extends StatelessWidget {
  const _SoundAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, PeelSpace.minTouch),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        foregroundColor: PeelColors.ink,
        textStyle: PeelType.label().copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          decoration: TextDecoration.underline,
          decorationColor: PeelColors.muted,
        ),
      ),
      child: Text(label, textAlign: TextAlign.center),
    );
  }
}
