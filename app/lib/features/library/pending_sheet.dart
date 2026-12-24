import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/routing/routes.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/peel_segmented.dart';
import '../../core/widgets/pill_buttons.dart';
import '../../library/sticker_record.dart';
import '../../sticker_engine/sticker_check.dart';
import '../../sticker_engine/whatsapp_rules.dart';
import '../../whatsapp/exporter.dart';
import '../export/pack_picker.dart';
import '../export/sticker_actions.dart';
import '../export/sticker_image.dart';

/// Sends waiting stickers to WhatsApp in as many packs as the user likes.
///
/// The sheet opens with up to 30 waiting stickers ticked, so "all into one
/// pack" is one tap. Untick some to make a pack of just those; the sheet
/// then comes back with the rest for the next pack, until none are left
/// or the user closes it.
Future<void> sendWaitingStickers(
  BuildContext context,
  WidgetRef ref, {
  required Set<String> ids,
}) async {
  List<StickerRecord>? previous;
  while (context.mounted) {
    final waiting = (ref.read(libraryProvider).value ?? const [])
        // Match the visible library order, including after sending a batch.
        .where((r) => ids.contains(r.id) && !r.sentToWhatsApp)
        .toList();
    if (waiting.isEmpty || !context.mounted) return;
    if (previous == null) {
      final id = waiting.length == 1 ? waiting.single.id : null;
      if (!await checkWhatsApp(context, ref, id: id) || !context.mounted) {
        return;
      }
    }
    final picked = await showPeelSheet<List<StickerRecord>>(
      context,
      (_) => _WaitingSheet(waiting: waiting, previous: previous),
    );
    if (picked == null || picked.isEmpty || !context.mounted) return;

    final library = ref.read(libraryProvider.notifier);
    final exporter = await ref.read(exporterProvider.future);
    final id = picked.first.packIdentifier;
    final existing = id != null && picked.every((r) => r.packIdentifier == id)
        ? await exporter.packOf(picked.first)
        : null;
    if (!context.mounted) return;
    final SendResult result;
    if (existing != null &&
        existing.everSent &&
        !existing.inWhatsApp &&
        existing.userStickers.length == picked.length) {
      // A whole removed pack has a stable identity. Restore that pack
      // instead of asking for a new name and moving all of its members.
      result = await exporter.resend(picked.first);
    } else {
      final choice = await choosePack(
        context,
        ref,
        kind: picked.first.kind,
        count: picked.length,
        selection: picked,
      );
      if (!context.mounted) return;
      if (choice == null) {
        previous = picked;
        continue;
      }
      result = await exporter.send(
        picked,
        packIdentifier: choice.identifier,
        newPackName: choice.name,
      );
    }
    previous = null;
    await library.reload();
    if (!context.mounted) return;
    switch (result.outcome) {
      case SendOutcome.sent:
        HapticFeedback.lightImpact();
        final n = picked.length;
        final destination = Platform.isIOS
            ? 'WhatsApp'
            : result.packName ?? 'WhatsApp';
        showPeelSnack(
          context,
          '${Platform.isIOS ? 'Sent' : 'Added'} $n sticker${n == 1 ? '' : 's'} to $destination.',
        );
      case SendOutcome.notInstalled:
        context.push(Routes.noWhatsApp);
        return;
      case SendOutcome.cancelled:
        showPeelSnack(context, 'Not added. Your stickers are still in Peel.');
        return;
      case SendOutcome.rejected:
      case SendOutcome.failed:
        showPeelSnack(context, 'WhatsApp didn’t take them. Please try again.');
        return;
      case SendOutcome.nothingToSend:
        return;
    }
  }
}

/// The waiting stickers, with one button to send the ticked
/// ones. Photo and video stickers can't share a pack, so when there are
/// both, a switch shows one kind at a time.
class _WaitingSheet extends StatefulWidget {
  const _WaitingSheet({required this.waiting, this.previous});

  final List<StickerRecord>? previous;

  final List<StickerRecord> waiting;

  @override
  State<_WaitingSheet> createState() => _WaitingSheetState();
}

class _WaitingSheetState extends State<_WaitingSheet> {
  static const _limit = WhatsAppStickerRules.maxStickersPerPack;
  late StickerKind _kind =
      widget.previous?.first.kind ?? widget.waiting.first.kind;
  late final Set<String> _ticked = {
    for (final kind in StickerKind.values)
      for (final r
          in (widget.previous?.first.kind == kind
              ? widget.previous!
              : widget.waiting.where((r) => r.kind == kind).take(_limit)))
        r.id,
  };

  List<StickerRecord> get _shown =>
      widget.waiting.where((r) => r.kind == _kind).toList();

  List<StickerRecord> get _picked =>
      _shown.where((r) => _ticked.contains(r.id)).toList();

  bool get _bothKinds => widget.waiting.map((r) => r.kind).toSet().length > 1;

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    final picked = _picked;
    final n = picked.length;
    final allTicked = n == shown.length || n == _limit;
    final longList = shown.length > _limit;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: PeelSheet(
        title: 'Pick stickers',
        subtitle: _bothKinds ? 'Photos and videos need separate packs.' : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_bothKinds) ...[
              PeelSegmented<StickerKind>(
                semanticLabel: 'Sticker type',
                options: [
                  SegmentOption(
                    StickerKind.still,
                    'Photos (${widget.waiting.where((r) => r.kind == StickerKind.still).length})',
                  ),
                  SegmentOption(
                    StickerKind.moving,
                    'Videos (${widget.waiting.where((r) => r.kind == StickerKind.moving).length})',
                  ),
                ],
                selected: _kind,
                onChanged: (k) => setState(() => _kind = k),
              ),
              const SizedBox(height: 12),
            ],
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    longList
                        ? '$n of $_limit selected'
                        : '$n of ${shown.length} selected',
                    style: PeelType.body().copyWith(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    _ticked.removeAll(shown.map((r) => r.id));
                    if (!allTicked) {
                      _ticked.addAll(shown.take(_limit).map((r) => r.id));
                    }
                  }),
                  style: TextButton.styleFrom(
                    foregroundColor: PeelColors.ink,
                    minimumSize: const Size(0, PeelSpace.minTouch),
                  ),
                  child: Text(
                    allTicked
                        ? 'Clear'
                        : longList
                        ? 'First $_limit'
                        : 'Select all',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.39,
              ),
              child: GridView.builder(
                primary: false,
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount:
                      shown.length <= 3 ||
                          MediaQuery.sizeOf(context).width < 350
                      ? 3
                      : 4,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                ),
                itemCount: shown.length,
                itemBuilder: (context, i) {
                  final r = shown[i];
                  return _PickTile(
                    record: r,
                    index: i + 1,
                    ticked: _ticked.contains(r.id),
                    onTap: () {
                      if (!_ticked.contains(r.id) && n == _limit) {
                        showPeelSnack(
                          context,
                          'A pack holds $_limit stickers. Deselect one first.',
                        );
                        return;
                      }
                      HapticFeedback.selectionClick();
                      setState(() {
                        if (!_ticked.remove(r.id)) _ticked.add(r.id);
                      });
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
            PrimaryPillButton.whatsApp(
              label: n == 0 ? 'Select stickers' : 'Add $n to a pack',
              leading: const Icon(Icons.add_rounded, size: 20),
              onPressed: n == 0
                  ? null
                  : () => Navigator.of(context).pop(picked),
            ),
          ],
        ),
      ),
    );
  }
}

/// The same selection outline and checkmark as the library grid.
class _PickTile extends StatelessWidget {
  const _PickTile({
    required this.record,
    required this.index,
    required this.ticked,
    required this.onTap,
  });

  final StickerRecord record;
  final int index;
  final bool ticked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 120);
    return Semantics(
      button: true,
      selected: ticked,
      label: 'Sticker $index${record.hasSound ? ', with sound' : ''}',
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(
          children: [
            Positioned.fill(
              child: AnimatedContainer(
                duration: duration,
                decoration: ShapeDecoration(
                  shape: RoundedSuperellipseBorder(
                    borderRadius: BorderRadius.circular(PeelRadii.tile),
                    side: ticked
                        ? BorderSide(color: PeelColors.ink, width: 2)
                        : BorderSide.none,
                  ),
                  color: ticked
                      ? Color.lerp(PeelColors.surface, PeelColors.ink, .08)
                      : PeelColors.paper,
                ),
                padding: const EdgeInsets.all(5),
                child: StickerImage(record),
              ),
            ),
            Positioned(
              top: 5,
              right: 5,
              child: AnimatedContainer(
                duration: duration,
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: ticked ? PeelColors.ink : PeelColors.surface,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: ticked ? PeelColors.surface : PeelColors.muted,
                    width: 2,
                  ),
                ),
                child: ticked
                    ? Icon(
                        Icons.check_rounded,
                        size: 15,
                        color: PeelColors.surface,
                      )
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
