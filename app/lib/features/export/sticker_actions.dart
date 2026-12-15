import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../app_state.dart';
import '../../core/routing/routes.dart';
import '../../core/widgets/common.dart';
import '../../library/library_store.dart';
import '../../library/sticker_record.dart';
import '../../sticker_engine/render.dart';
import '../../sticker_engine/sticker_check.dart';
import '../../whatsapp/exporter.dart';
import 'pack_picker.dart';

/// Things you can do with a finished sticker, shared by Ready, Sent and the
/// sticker details sheet.

/// Asks which pack the sticker joins (skipped when there's none to join),
/// then sends it. With [again], re-sends the pack it's already in (e.g. to
/// WhatsApp Business as well).
Future<void> sendToWhatsApp(
  BuildContext context,
  WidgetRef ref,
  StickerRecord record, {
  bool openSentScreen = true,
  bool again = false,
}) async {
  final exporter = await ref.read(exporterProvider.future);
  final SendResult result;
  if (again) {
    result = await exporter.resend(record);
  } else {
    if (!context.mounted) return;
    final choice = await choosePack(context, ref, kind: record.kind);
    if (choice == null) return;
    result = await exporter.send(
      [record],
      packIdentifier: choice.identifier,
      newPackName: choice.name,
    );
  }
  await ref.read(libraryProvider.notifier).reload();
  if (!context.mounted) return;
  switch (result.outcome) {
    case SendOutcome.sent:
      if (openSentScreen) {
        context.pushReplacement(Routes.sent(record.id));
      } else {
        showPeelSnack(
          context,
          result.packName == null
              ? 'Sent to WhatsApp.'
              : 'Added to ${result.packName} in WhatsApp.',
        );
      }
    case SendOutcome.notInstalled:
      context.push(Routes.noWhatsAppFor(record.id));
    case SendOutcome.cancelled:
      showPeelSnack(context, 'Not added. Tap Add to WhatsApp to try again.');
    case SendOutcome.nothingToSend:
      showPeelSnack(context, 'It’s already in WhatsApp.');
    case SendOutcome.rejected:
      showPeelSnack(
        context,
        'WhatsApp didn’t accept it${result.message == null ? '' : ': ${result.message}'}.',
      );
    case SendOutcome.failed:
      showPeelSnack(context, 'Something went wrong. Please try again.');
  }
}

/// For a sticker that went into WhatsApp before packs carried sound:
/// gives it its sound there in one tap.
Future<void> addSoundInWhatsApp(
  BuildContext context,
  WidgetRef ref,
  StickerRecord record,
) async {
  final exporter = await ref.read(exporterProvider.future);
  final result = await exporter.addSound(record);
  await ref.read(libraryProvider.notifier).reload();
  if (!context.mounted) return;
  showPeelSnack(context, switch (result.outcome) {
    SendOutcome.sent when exporter.updatesMakeCopies =>
      'WhatsApp got a new copy of the pack with the sound. You can remove '
          'the old one there.',
    SendOutcome.sent => 'Sound added. Tap the sticker in WhatsApp to hear it.',
    SendOutcome.notInstalled => 'WhatsApp isn’t installed.',
    SendOutcome.cancelled => 'Not added. Try again from the sticker.',
    _ => 'Couldn’t add the sound. Please try again.',
  });
}

Future<void> saveToPhotos(
  BuildContext context,
  WidgetRef ref,
  StickerRecord record,
) async {
  final library = await ref.read(libraryStoreProvider.future);
  try {
    if (!await Gal.hasPermission() && !await Gal.requestPermission()) {
      if (context.mounted) {
        showPeelSnack(
          context,
          'Peel can’t save to Photos. Allow it in Settings.',
        );
      }
      return;
    }
    // Saves with add-only access (no album): that needs one "Allow" and
    // works with Limited Photos access, which album saving would keep
    // asking about.
    // Stickers with a square video (moving ones, and any with sound) save
    // as that video, sound included: Photos shows an animated WebP as a
    // still, and a picture can't carry sound. Silent stills save as a PNG.
    final video = record.handoffVideo;
    if (video != null && await library.file(video).exists()) {
      await Gal.putVideo(library.file(video).path);
    } else if (record.kind == StickerKind.moving) {
      await Gal.putImage(library.file(record.webpFile).path);
    } else {
      await Gal.putImage(library.file(record.previewFile).path);
    }
    if (context.mounted) showPeelSnack(context, 'Saved to Photos.');
  } on GalException catch (e) {
    if (context.mounted) {
      showPeelSnack(context, 'Couldn’t save: ${e.type.message}');
    }
  }
}

/// Shares a sticker to another app. A sticker with sound goes as its video
/// (with the sound): a WebP image can't carry sound, and chat apps turn a
/// shared WebP into a silent sticker. Others go as the sticker image.
Future<void> shareSticker(WidgetRef ref, StickerRecord record) async {
  final library = await ref.read(libraryStoreProvider.future);
  final video = record.handoffVideo;
  final XFile file;
  if (record.hasSound && video != null && await library.file(video).exists()) {
    file = XFile(library.file(video).path, mimeType: 'video/mp4');
  } else if (Platform.isIOS && record.kind == StickerKind.still) {
    // WhatsApp on iPhone turns any shared image into a photo and fills
    // the see-through parts with black, so share it on white instead.
    // (WhatsApp on Android also takes a shared WebP as a photo, not a
    // sticker; only a pack brings real stickers in. The WebP still suits
    // apps that do read it as a sticker.)
    final png = await pngOnWhite(library.file(record.previewFile).path);
    final tmp = await getTemporaryDirectory();
    final path = '${tmp.path}/peel_share_${record.id}.png';
    await File(path).writeAsBytes(png, flush: true);
    file = XFile(path, mimeType: 'image/png');
  } else {
    file = XFile(library.file(record.webpFile).path, mimeType: 'image/webp');
  }
  await SharePlus.instance.share(ShareParams(files: [file]));
}

/// The label for the share action: says when it shares a video.
String shareLabel(StickerRecord record) =>
    record.hasSound && record.handoffVideo != null
    ? 'Share as video with sound'
    : Platform.isIOS
    ? 'Share as image'
    : 'Share to another app';

/// What Copy gives for a sticker, or null when there's nothing useful to
/// copy.
enum CopyKind { sticker, gif }

/// Still stickers paste into WhatsApp as stickers. Moving ones only paste
/// as a GIF (WhatsApp shows anything else frozen), and only the iPhone can
/// make the GIF. A copy can't carry sound, so sound stickers have no Copy.
CopyKind? copyKindFor(StickerRecord record) {
  if (record.hasSound) return null;
  if (record.kind == StickerKind.still) return CopyKind.sticker;
  return Platform.isIOS ? CopyKind.gif : null;
}

String copyLabel(CopyKind kind) =>
    kind == CopyKind.gif ? 'Copy as GIF' : 'Copy sticker';

Future<bool> copySticker(
  BuildContext context,
  WidgetRef ref,
  StickerRecord record,
) async {
  final kind = copyKindFor(record);
  if (kind == null) return false;
  final library = await ref.read(libraryStoreProvider.future);
  final native = ref.read(nativeProvider);
  final webp = library.file(record.webpFile).path;
  var ok = false;
  try {
    if (kind == CopyKind.gif) {
      final tmp = await getTemporaryDirectory();
      final gif = '${tmp.path}/peel_copy.gif';
      ok =
          await native.convertAnimatedWebp(webp, gif, 'gif') &&
          await native.copyFilesToClipboard({'com.compuserve.gif': gif});
    } else {
      ok = await native.copyStickerToClipboard(
        webp,
        library.file(record.previewFile).path,
      );
    }
  } catch (_) {
    ok = false;
  }
  if (context.mounted) {
    showPeelSnack(
      context,
      !ok
          ? 'Couldn’t copy this sticker.'
          : kind == CopyKind.gif
          ? 'GIF copied. Paste it into any chat.'
          : 'Copied. Paste it into a WhatsApp chat.',
    );
  }
  return ok;
}

/// What to play for a sticker's sound: its audio file, or the sound track of
/// its video (for a video's original sound). Null when it has no sound.
({String path, int startMs, int durationMs})? soundSource(
  LibraryStore? library,
  StickerRecord r,
) {
  if (library != null) return library.soundSource(r);
  final sound = r.sound;
  if (sound?.path == null) return null;
  return (
    path: sound!.path!,
    startMs: sound.startMs,
    durationMs: sound.durationMs,
  );
}
