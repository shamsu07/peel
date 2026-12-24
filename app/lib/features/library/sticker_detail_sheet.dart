import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/pill_buttons.dart';
import '../../create/edit_sticker.dart';
import '../../library/sticker_record.dart';
import '../export/export_layout.dart';
import '../export/sticker_actions.dart';
import '../export/sticker_preview.dart';
import 'library_action.dart';
import 'lifecycle_actions.dart';

// Use the library's context and ref after dismissing the preview. An action
// can outlive both the preview and the pack it was opened from.
typedef _DetailAction = Future<void> Function(BuildContext, WidgetRef);

Future<void> showStickerDetail(
  BuildContext context,
  WidgetRef ref,
  StickerRecord record, {
  VoidCallback? closePack,
}) async {
  final action = await showPeelSheet<_DetailAction>(
    context,
    (_) => _DetailSheet(record),
  );
  // Close, drag, back and a tap on the scrim all leave the pack untouched.
  if (action == null || !context.mounted) return;
  closePack?.call();
  await action(context, ref);
}

class _DetailSheet extends ConsumerWidget {
  const _DetailSheet(this.record);

  final StickerRecord record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void choose(_DetailAction action) => Navigator.of(context).pop(action);

    final r =
        ref
            .watch(libraryProvider)
            .value
            ?.where((s) => s.id == record.id)
            .firstOrNull ??
        record;
    final id = r.packIdentifier;
    final membership = id == null ? null : ref.watch(stickerPackProvider(id));
    final checking = membership?.isLoading == true && !membership!.hasValue;
    final pack = membership?.value;
    final isIOS = Theme.of(context).platform == TargetPlatform.iOS;
    final assigned = pack?.everSent == true;
    final localChanges =
        isIOS && assigned && (pack!.hasLocalChanges || !r.sentToWhatsApp);
    final resend = assigned
        ? resendAction(isIOS: isIOS, changed: localChanges)
        : null;
    final status = checking
        ? 'Checking pack…'
        : assigned
        ? isIOS
              ? localChanges
                    ? '${pack.name} · Changes in Peel only'
                    : 'Sent in ${pack!.name}'
              : pack!.inWhatsApp
              ? 'In ${pack.name}'
              : '${pack.name} · Not in WhatsApp'
        : r.sentToWhatsApp
        ? (isIOS ? 'Sent to WhatsApp' : 'In WhatsApp')
        : 'Not added to WhatsApp';
    final previewSize = (MediaQuery.sizeOf(context).height * .23).clamp(
      128.0,
      210.0,
    );
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.fromLTRB(
          PeelSpace.gutter,
          0,
          PeelSpace.gutter,
          16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: previewSize + 16,
              child: Stack(
                children: [
                  Center(
                    child: Transform.rotate(
                      angle: -0.035,
                      child: StickerPreview(r, size: previewSize),
                    ),
                  ),
                  const Positioned(
                    right: 0,
                    top: 0,
                    child: PeelSheetCloseButton(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              status,
              textAlign: TextAlign.center,
              style: PeelType.body(color: PeelColors.mutedStrong)
                  .copyWith(fontSize: 16, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 18),
            PrimaryPillButton(
              leading: Icon(
                r.recipe != null
                    ? Icons.edit_outlined
                    : Icons.volume_up_outlined,
                size: 21,
              ),
              label: r.recipe != null ? 'Edit sticker' : 'Change sound',
              onPressed: () => choose((host, ref) => editSticker(host, ref, r)),
            ),
            const SizedBox(height: 14),
            LibraryActionGroup(
              children: [
                LibraryActionRow(
                  icon: assigned ? Icons.refresh_rounded : Icons.add_rounded,
                  label: resend?.label ?? 'Add to WhatsApp',
                  note: resend?.notice,
                  onTap: checking
                      ? null
                      : () => choose(
                          (host, ref) => sendToWhatsApp(
                            host,
                            ref,
                            r,
                            again: assigned,
                            openSentScreen: false,
                          ),
                        ),
                ),
                if (assigned)
                  LibraryActionRow(
                    icon: Icons.drive_file_move_outline,
                    label: 'Move to another pack',
                    onTap: () => choose(
                      (host, ref) => sendToWhatsApp(
                        host,
                        ref,
                        r,
                        move: true,
                        openSentScreen: false,
                      ),
                    ),
                  ),
                // Went into WhatsApp before packs carried sound.
                if (r.sentToWhatsApp &&
                    r.hasSound &&
                    r.soundFile == null &&
                    r.packIdentifier != null)
                  LibraryActionRow(
                    icon: Icons.volume_up_outlined,
                    label: 'Add its sound in WhatsApp',
                    onTap: () =>
                        choose((host, ref) => addSoundInWhatsApp(host, ref, r)),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            LibraryActionGroup(
              children: [
                if (copyKindFor(r) case final copy?)
                  LibraryActionRow(
                    icon: Icons.content_copy_rounded,
                    label: copyLabel(copy),
                    onTap: () => copySticker(context, ref, r),
                  ),
                SaveAction(
                  r,
                  builder: (label, icon, onTap) =>
                      LibraryActionRow(icon: icon, label: label, onTap: onTap),
                ),
                LibraryActionRow(
                  icon: Icons.ios_share_rounded,
                  label: shareLabel(r),
                  onTap: () => shareSticker(context, ref, r),
                ),
              ],
            ),
            const SizedBox(height: 8),
            LibraryActionRow(
              icon: Icons.delete_outline_rounded,
              destructive: true,
              label: 'Delete sticker',
              onTap: () => choose(
                (host, ref) => deleteWithUndo(host, ref, [
                  r,
                ], warnAboutCopy: assigned || r.sentToWhatsApp),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
