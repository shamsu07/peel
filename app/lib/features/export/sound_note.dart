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
    final (String, Widget?)? note = switch ((record.soundFile, old)) {
      (null, _) => (
        'This phone can’t add the sound, so the sticker goes in without it.',
        null,
      ),
      (_, final v?) => (
        'Your WhatsApp ($v) is too old to play sticker sounds. Update it to '
            '$soundMinWhatsApp or later, then tap the sticker to hear it.',
        const UpdateWhatsAppButton(),
      ),
      // iPhone can't check the version, so it asks, once.
      _ when Platform.isIOS && !upToDate => (
        'Sticker sounds need WhatsApp $soundMinWhatsApp or later.',
        Wrap(
          spacing: 14,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const UpdateWhatsAppButton(),
            _TextAction(
              label: 'Mine’s up to date',
              pair: PeelPairs.butter,
              onTap: () =>
                  ref.read(whatsAppUpToDateProvider.notifier).confirm(),
            ),
          ],
        ),
      ),
      _ => null,
    };
    if (note == null) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: PeelNote(
        pair: PeelPairs.butter,
        icon: Icons.volume_up_rounded,
        text: note.$1,
        action: note.$2,
      ),
    );
  }
}

/// A filled button that opens WhatsApp's page in the App Store or Google
/// Play, to update it. The arrow-out icon says it leaves Peel.
class UpdateWhatsAppButton extends ConsumerWidget {
  const UpdateWhatsAppButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pair = PeelPairs.butter;
    return FilledButton.icon(
      onPressed: () => openWhatsApp(context, ref, store: true),
      iconAlignment: IconAlignment.end,
      icon: const Icon(Icons.open_in_new_rounded, size: 16),
      label: Text(
        Platform.isIOS ? 'Update in App Store' : 'Update on Google Play',
      ),
      style: FilledButton.styleFrom(
        backgroundColor: pair.ink,
        foregroundColor: pair.fill,
        minimumSize: const Size(0, PeelSpace.minTouch),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: const StadiumBorder(),
        textStyle: PeelType.caption().copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w800,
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
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: PeelSpace.minTouch),
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            child: Text(
              label,
              style: PeelType.caption(color: pair.ink)
                  .copyWith(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ),
    );
  }
}
