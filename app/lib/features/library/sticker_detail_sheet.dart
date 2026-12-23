import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/whatsapp_colors.dart';
import '../../core/design/typography.dart';
import '../../core/widgets/common.dart';
import '../../create/edit_sticker.dart';
import '../../library/sticker_record.dart';
import 'lifecycle_actions.dart';
import '../export/export_layout.dart';
import '../export/sticker_actions.dart';
import '../export/sticker_preview.dart';

/// Sticker details (canvas: Sticker details · share, delete).
Future<void> showStickerDetail(
  BuildContext context,
  WidgetRef ref,
  StickerRecord record,
) => showPeelSheet<void>(
  context,
  (_) => _DetailSheet(record: record, host: context, hostRef: ref),
);

class _DetailSheet extends ConsumerStatefulWidget {
  const _DetailSheet({
    required this.record,
    required this.host,
    required this.hostRef,
  });

  final StickerRecord record;

  /// The screen behind the sheet, for snack bars after it closes.
  final BuildContext host;

  // Sending can outlive the sheet. Keep using the library's scope after
  // popping the modal.
  final WidgetRef hostRef;

  @override
  ConsumerState<_DetailSheet> createState() => _DetailSheetState();
}

class _DetailSheetState extends ConsumerState<_DetailSheet> {
  @override
  Widget build(BuildContext context) {
    final r =
        ref
            .watch(libraryProvider)
            .value
            ?.where((s) => s.id == widget.record.id)
            .firstOrNull ??
        widget.record;
    final id = r.packIdentifier;
    final membership = id == null ? null : ref.watch(stickerPackProvider(id));
    final checking = membership?.isLoading == true && !membership!.hasValue;
    final pack = membership?.value;
    final isIOS = Theme.of(context).platform == TargetPlatform.iOS;
    final assigned = pack?.everSent == true;
    final localChanges =
        isIOS && assigned && (pack!.hasLocalChanges || !r.sentToWhatsApp);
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
    final made = DateUtils.isSameDay(r.createdAt, DateTime.now())
        ? 'today'
        : MaterialLocalizations.of(context).formatMediumDate(r.createdAt);
    final meta = [
      r.source == StickerSource.video ? 'Video' : 'Photo',
      if (r.hasSound) 'with sound',
      made,
    ].join(' · ');

    final compact = MediaQuery.sizeOf(context).height < 700;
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
            // The sticker on the sheet itself: its white edge is the frame.
            SizedBox(
              height: compact ? 148 : 208,
              child: Stack(
                children: [
                  Center(
                    child: Transform.rotate(
                      angle: -0.05,
                      child: StickerPreview(r, size: compact ? 128 : 184),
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
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 4,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      r.sentToWhatsApp
                          ? Icons.check_circle_rounded
                          : Icons.circle,
                      size: r.sentToWhatsApp ? 16 : 9,
                      color: r.sentToWhatsApp
                          ? (PeelColors.dark
                                ? WhatsAppColors.green
                                : WhatsAppColors.teal)
                          : PeelColors.electric,
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        status,
                        style: PeelType.caption(color: PeelColors.ink)
                            .copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                Text(
                  meta,
                  textAlign: TextAlign.center,
                  style: PeelType.caption(),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _Row(
              icon: r.recipe != null
                  ? Icons.edit_rounded
                  : Icons.volume_up_rounded,
              iconBackground: PeelPairs.butter.fill,
              iconColor: PeelPairs.butter.ink,
              label: r.recipe != null ? 'Edit sticker' : 'Change sound',
              onTap: () {
                Navigator.of(context).pop();
                editSticker(widget.host, widget.hostRef, r);
              },
            ),
            if (r.recipe == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
                child: Text(
                  'New stickers also let you edit the picture and text.',
                  style: PeelType.caption(),
                ),
              ),
            _Row(
              icon: Icons.add_rounded,
              iconBackground: WhatsAppColors.green,
              iconColor: WhatsAppColors.onGreen,
              label: checking
                  ? 'Checking pack…'
                  : assigned
                  ? localChanges
                        ? 'Send updated pack'
                        : 'Add again to WhatsApp'
                  : 'Add to WhatsApp',
              onTap: checking
                  ? null
                  : () {
                      Navigator.of(context).pop();
                      sendToWhatsApp(
                        widget.host,
                        widget.hostRef,
                        r,
                        again: assigned,
                        openSentScreen: false,
                      );
                    },
            ),
            if (assigned) ...[
              if (isIOS)
                Text(
                  'WhatsApp keeps the old pack. Sending again adds a copy.',
                  style: PeelType.caption(),
                ),
              _Row(
                icon: Icons.drive_file_move_outline,
                label: 'Move to another pack',
                onTap: () {
                  Navigator.of(context).pop();
                  sendToWhatsApp(
                    widget.host,
                    widget.hostRef,
                    r,
                    move: true,
                    openSentScreen: false,
                  );
                },
              ),
            ],
            if (copyKindFor(r) case final copy?)
              _Row(
                icon: Icons.content_copy_rounded,
                iconBackground: PeelPairs.lilac.fill,
                iconColor: PeelPairs.lilac.ink,
                label: copyLabel(copy),
                onTap: () => copySticker(context, ref, r),
              ),
            // Went into WhatsApp before packs carried sound.
            if (r.sentToWhatsApp &&
                r.hasSound &&
                r.soundFile == null &&
                r.packIdentifier != null)
              _Row(
                icon: Icons.volume_up_rounded,
                iconBackground: PeelPairs.butter.fill,
                iconColor: PeelPairs.butter.ink,
                label: 'Add its sound in WhatsApp',
                onTap: () {
                  Navigator.of(context).pop();
                  addSoundInWhatsApp(widget.host, widget.hostRef, r);
                },
              ),
            SaveAction(
              r,
              builder: (label, icon, onTap) => _Row(
                icon: icon,
                iconBackground: PeelPairs.mint.fill,
                iconColor: PeelPairs.mint.ink,
                label: label,
                onTap: onTap,
              ),
            ),
            _Row(
              icon: Icons.ios_share_rounded,
              iconBackground: PeelPairs.sky.fill,
              iconColor: PeelPairs.sky.ink,
              label: shareLabel(r),
              onTap: () => shareSticker(context, ref, r),
            ),
            Divider(color: PeelColors.paper, height: 12),
            _Row(
              icon: Icons.delete_rounded,
              iconBackground: PeelColors.closeFill,
              iconColor: PeelColors.danger,
              labelColor: PeelColors.danger,
              label: 'Delete sticker',
              onTap: () {
                Navigator.of(context).pop();
                deleteWithUndo(widget.host, widget.hostRef, [r]);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconBackground,
    this.iconColor,
    this.labelColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color? iconBackground;
  final Color? iconColor;
  final Color? labelColor;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: ShapeDecoration(
                  color: iconBackground ?? PeelColors.paper,
                  shape: RoundedSuperellipseBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                child: Icon(icon, size: 20, color: iconColor ?? PeelColors.ink),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: PeelType.label(color: labelColor ?? PeelColors.ink)
                          .copyWith(fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
