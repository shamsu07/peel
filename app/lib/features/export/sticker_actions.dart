import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../app_state.dart';
import '../../core/routing/routes.dart';
import '../../core/widgets/common.dart';
import '../../create/maker.dart';
import '../../library/library_store.dart';
import '../../library/sticker_record.dart';
import '../../sticker_engine/render.dart';
import '../../sticker_engine/sticker_check.dart';
import '../../whatsapp/exporter.dart';
import 'pack_picker.dart';

/// Check before asking for a pack name. If the status query itself fails,
/// let the normal handoff make the final call.
Future<bool> checkWhatsApp(
  BuildContext context,
  WidgetRef ref, {
  String? id,
}) async {
  try {
    final status = await ref.read(bridgeProvider).status();
    if (!context.mounted) return false;
    if (!status.anyInstalled) {
      context.push(id == null ? Routes.noWhatsApp : Routes.noWhatsAppFor(id));
      return false;
    }
  } on PlatformException {
    // Some platform versions cannot report installer status.
  } on MissingPluginException {
    // An older bridge can still support adding the pack.
  }
  return context.mounted;
}

Future<void> openWhatsApp(
  BuildContext context,
  WidgetRef ref, {
  bool store = false,
  bool? business,
}) async {
  final bridge = ref.read(bridgeProvider);
  try {
    final opened = await (store
        ? bridge.openStore(business: business)
        : bridge.open());
    if (opened) return;
  } on PlatformException {
    // Explain how to continue manually below.
  } on MissingPluginException {
    // The platform may lack the shortcut.
  }
  if (!context.mounted) return;
  showPeelSnack(
    context,
    store
        ? 'Couldn’t open the store. Search for WhatsApp in your app store.'
        : 'Couldn’t open WhatsApp. Try opening it from your home screen.',
  );
}

/// Asks which pack the sticker joins (skipped when there's none to join),
/// then sends it. With [again], re-sends the pack it's already in (e.g. to
/// WhatsApp Business as well).
Future<void> sendToWhatsApp(
  BuildContext context,
  WidgetRef ref,
  StickerRecord record, {
  bool openSentScreen = true,
  bool again = false,
  bool move = false,
}) async {
  if (!await checkWhatsApp(context, ref, id: record.id) || !context.mounted) {
    return;
  }
  final library = ref.read(libraryProvider.notifier);
  final exporter = await ref.read(exporterProvider.future);
  final SendResult result;
  final restore =
      !move &&
      !again &&
      !record.sentToWhatsApp &&
      record.packIdentifier != null &&
      (await exporter.packOf(record))?.everSent == true;
  if (again || restore) {
    result = await exporter.resend(record);
  } else {
    if (!context.mounted) return;
    final choice = await choosePack(
      context,
      ref,
      kind: record.kind,
      excludeIdentifier: move ? record.packIdentifier : null,
    );
    if (choice == null || !context.mounted) return;
    result = await exporter.send(
      [record],
      packIdentifier: choice.identifier,
      newPackName: choice.name,
    );
  }
  await library.reload();
  if (!context.mounted) return;
  switch (result.outcome) {
    case SendOutcome.sent:
      HapticFeedback.lightImpact();
      if (openSentScreen) {
        context.pushReplacement(Routes.sent(record.id));
      } else {
        showPeelSnack(
          context,
          result.packName == null || Platform.isIOS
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
  final library = ref.read(libraryProvider.notifier);
  final exporter = await ref.read(exporterProvider.future);
  final result = await exporter.addSound(record);
  await library.reload();
  if (!context.mounted) return;
  showPeelSnack(context, switch (result.outcome) {
    SendOutcome.sent when exporter.updatesMakeCopies => 'Sent a copy with sound to WhatsApp. Save it there before removing the old pack.',
    SendOutcome.sent => 'Sound added. Tap the sticker in WhatsApp to hear it.',
    SendOutcome.notInstalled => 'WhatsApp isn’t installed.',
    SendOutcome.cancelled => 'Not added. Try again from the sticker.',
    _ => 'Couldn’t add the sound. Please try again.',
  });
}

Future<bool> saveToPhotos(
  BuildContext context,
  WidgetRef ref,
  StickerRecord record,
) async {
  try {
    final native = ref.read(nativeProvider);
    final library = await ref.read(libraryStoreProvider.future);
    if (!await Gal.hasPermission() && !await Gal.requestPermission()) {
      if (context.mounted) {
        showPeelSnack(
          context,
          'Peel can’t save to Photos. Allow it in Settings.',
        );
      }
      return false;
    }
    // Saves with add-only access (no album): that needs one "Allow" and
    // works with Limited Photos access, which album saving would keep
    // asking about.
    // Stickers with a square video (moving ones, and any with sound) save
    // as that video, sound included: Photos shows an animated WebP as a
    // still, and a picture can't carry sound. Silent stills save as a PNG.
    final video = await handoffForExport(
      record,
      library: library,
      native: native,
    );
    if (video != null) {
      await Gal.putVideo(video);
    } else if (record.kind == StickerKind.moving) {
      await Gal.putImage(library.file(record.webpFile).path);
    } else {
      await Gal.putImage(library.file(record.previewFile).path);
    }
    if (context.mounted) {
      HapticFeedback.lightImpact();
      showPeelSnack(context, 'Saved to Photos.');
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      final message = e is GalException ? e.type.message : 'Please try again.';
      showPeelSnack(context, 'Couldn’t save to Photos. $message');
    }
    return false;
  }
}

/// Shares a sticker to another app. A sticker with sound goes as its video
/// (with the sound): a WebP image can't carry sound, and chat apps turn a
/// shared WebP into a silent sticker. Others go as the sticker image.
Future<void> shareSticker(
  BuildContext context,
  WidgetRef ref,
  StickerRecord record,
) async {
  try {
    final file = await _shareFile(ref, record);
    if (!context.mounted) return;
    final render = context.findRenderObject() as RenderBox?;
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [file],
        sharePositionOrigin: render == null
            ? null
            : render.localToGlobal(Offset.zero) & render.size,
      ),
    );
    if (result.status == ShareResultStatus.unavailable && context.mounted) {
      showPeelSnack(
        context,
        'Sharing isn’t available here. Try Save to Photos.',
      );
    }
  } catch (_) {
    if (context.mounted) {
      showPeelSnack(
        context,
        'Couldn’t share this sticker. Try Save to Photos.',
      );
    }
  }
}

Future<XFile> _shareFile(WidgetRef ref, StickerRecord record) async {
  final native = ref.read(nativeProvider);
  final library = await ref.read(libraryStoreProvider.future);
  final video = record.hasSound
      ? await handoffForExport(record, library: library, native: native)
      : null;
  final XFile file;
  if (video != null) {
    file = XFile(video, mimeType: 'video/mp4');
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
  return file;
}

/// The label for the share action: says when it shares a video.
String shareLabel(StickerRecord record) =>
    record.hasSound &&
        (record.kind == StickerKind.still ||
            record.handoffVideo != null ||
            record.recipe != null)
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
  var ok = false;
  try {
    final native = ref.read(nativeProvider);
    final library = await ref.read(libraryStoreProvider.future);
    final webp = library.file(record.webpFile).path;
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
    if (ok) HapticFeedback.lightImpact();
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
