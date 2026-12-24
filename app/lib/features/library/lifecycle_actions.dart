import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/error_log.dart';
import '../../core/routing/routes.dart';
import '../../core/widgets/common.dart';
import '../../library/library_store.dart';
import '../../library/sticker_record.dart';
import '../../sticker_engine/whatsapp_rules.dart';
import '../../whatsapp/exporter.dart';
import '../../whatsapp/pack_models.dart';
import '../export/pack_picker.dart';
import '../export/sticker_actions.dart';

/// The last sticker can take the entire library screen with it. Its Undo
/// belongs to the app's messenger and provider scope, not the old widget.
Future<void> deleteWithUndo(
  BuildContext context,
  WidgetRef ref,
  List<StickerRecord> records, {
  PackEntry? pack,
  bool keepStickers = false,
  bool warnAboutCopy = false,
}) async {
  // Pack and batch deletion already explain this on the confirmation sheet.
  final keepsCopy =
      warnAboutCopy && Theme.of(context).platform == TargetPlatform.iOS;
  final scope = ProviderScope.containerOf(context, listen: false);
  final messenger = ScaffoldMessenger.of(context);
  final motion = MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : peelSnackMotion;
  final LibraryDeletion deletion;
  try {
    final library = await ref.read(libraryStoreProvider.future);
    deletion = await library.remove(
      records.map((r) => r.id),
      deletePack: pack?.identifier,
      keepStickers: keepStickers,
    );
  } catch (error, stack) {
    unawaited(ErrorLog.record('Delete', error.runtimeType, stack));
    if (messenger.mounted) {
      messenger.showSnackBar(
        peelSnackBar('Couldn’t delete. Please try again.'),
      );
    }
    return;
  }

  if (!messenger.mounted) {
    await deletion.finish();
    return;
  }
  HapticFeedback.lightImpact();
  final count = records.length;
  final message = pack == null
      ? count == 1
            ? 'Sticker deleted.'
            : '$count stickers deleted.'
      : keepStickers
      ? 'Pack deleted. Stickers kept.'
      : 'Pack and stickers deleted.';
  messenger.hideCurrentSnackBar();
  final notice = messenger.showSnackBar(
    peelSnackBar(
      keepsCopy ? '$message WhatsApp keeps its copy.' : message,
      actionLabel: 'Undo',
      duration: const Duration(seconds: 5),
    ),
    snackBarAnimationStyle: motion,
  );
  unawaited(
    notice.closed.then((reason) async {
      try {
        if (reason != SnackBarClosedReason.action) {
          await deletion.finish();
          return;
        }
        await deletion.undo();
        if (messenger.mounted) {
          await scope.read(libraryProvider.notifier).reload();
        }
      } catch (error, stack) {
        unawaited(ErrorLog.record('Undo deletion', error.runtimeType, stack));
        if (messenger.mounted) {
          messenger.showSnackBar(peelSnackBar('Couldn’t undo that deletion.'));
        }
      }
    }),
  );
  await scope.read(libraryProvider.notifier).reload();
}

/// Leave selection intact when the user backs out or WhatsApp refuses a pack.
Future<bool> sendSelection(
  BuildContext context,
  WidgetRef ref,
  List<StickerRecord> records,
) async {
  if (records.isEmpty ||
      records.length > WhatsAppStickerRules.maxStickersPerPack ||
      records.any((r) => r.kind != records.first.kind)) {
    return false;
  }
  if (!await checkWhatsApp(context, ref) || !context.mounted) return false;
  final choice = await choosePack(
    context,
    ref,
    kind: records.first.kind,
    count: records.length,
    selection: records,
  );
  if (choice == null || !context.mounted) return false;
  final library = ref.read(libraryProvider.notifier);
  final exporter = await ref.read(exporterProvider.future);
  final result = await exporter.send(
    records,
    packIdentifier: choice.identifier,
    newPackName: choice.name,
  );
  await library.reload();
  if (!context.mounted) return result.ok;
  switch (result.outcome) {
    case SendOutcome.sent:
      HapticFeedback.lightImpact();
      showPeelSnack(
        context,
        exporter.updatesMakeCopies
            ? 'Sent the pack to WhatsApp.'
            : 'Added to ${result.packName ?? 'WhatsApp'}.',
      );
    case SendOutcome.notInstalled:
      context.push(Routes.noWhatsApp);
    case SendOutcome.cancelled:
      showPeelSnack(context, 'Cancelled. Your stickers are still in Peel.');
    case SendOutcome.nothingToSend:
      showPeelSnack(context, 'These stickers are already in that pack.');
    case SendOutcome.failed:
    case SendOutcome.rejected:
      showPeelSnack(context, 'Couldn’t add these stickers. Please try again.');
  }
  return result.ok;
}
