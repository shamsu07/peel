import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/pill_buttons.dart';
import '../../library/sticker_record.dart';
import '../../sticker_engine/whatsapp_rules.dart';
import '../../whatsapp/pack_models.dart';

/// Replaces the tabs while choosing stickers. Select all follows the filter.
class SelectionHeader extends StatelessWidget {
  const SelectionHeader({
    super.key,
    required this.count,
    required this.cancel,
    required this.selectAll,
  });

  final int count;
  final VoidCallback cancel;
  final VoidCallback? selectAll;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 9),
    child: Row(
      children: [
        RoundIconButton(
          icon: Icons.close_rounded,
          tooltip: 'Cancel selection',
          onPressed: cancel,
        ),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(
              '$count selected',
              style: PeelType.label(),
              textAlign: TextAlign.center,
            ),
          ),
        ),
        if (selectAll != null)
          RoundIconButton(
            icon: Icons.select_all_rounded,
            tooltip: 'Select all',
            onPressed: selectAll,
          )
        else
          const SizedBox(width: PeelSpace.minTouch),
      ],
    ),
  );
}

/// All combinations can be deleted. A single WhatsApp pack has stricter rules.
class SelectionActions extends StatelessWidget {
  const SelectionActions({
    super.key,
    required this.stickers,
    required this.busy,
    required this.add,
    required this.delete,
  });

  final List<StickerRecord> stickers;
  final bool busy;
  final VoidCallback add;
  final VoidCallback delete;

  @override
  Widget build(BuildContext context) {
    const limit = WhatsAppStickerRules.maxStickersPerPack;
    final hint = stickers.length > limit
        ? 'Pick up to $limit per pack.'
        : stickers.any((s) => s.kind != stickers.first.kind)
        ? 'Pick only photos or only videos.'
        : null;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(
        PeelSpace.gutter,
        8,
        PeelSpace.gutter,
        16,
      ),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hint != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      hint,
                      textAlign: TextAlign.center,
                      style: PeelType.caption(),
                    ),
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    child: PrimaryPillButton(
                      label: busy
                          ? 'Working…'
                          : hint == null
                          ? 'Add to a pack'
                          : 'Add',
                      onPressed: busy || hint != null ? null : add,
                    ),
                  ),
                  const SizedBox(width: 10),
                  IconButton.filled(
                    tooltip: 'Delete selected stickers',
                    onPressed: busy ? null : delete,
                    icon: const Icon(Icons.delete_outline_rounded),
                    style: IconButton.styleFrom(
                      backgroundColor: PeelColors.closeFill,
                      foregroundColor: PeelColors.danger,
                      fixedSize: const Size.square(58),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum DeleteChoice { packOnly, stickers }

/// Keep the stickers unless the user explicitly opts into deleting them too.
/// Dismissing the route always cancels the whole operation.
Future<DeleteChoice?> confirmDeletion(
  BuildContext context,
  int count, {
  PackEntry? pack,
}) {
  final stickers = '$count sticker${count == 1 ? '' : 's'}';
  final warning = Platform.isIOS
      ? ' WhatsApp keeps its copy. To remove it, manage your sticker packs in WhatsApp.'
      : '';
  var removeStickers = pack == null;
  return showPeelSheet<DeleteChoice>(
    context,
    (sheet) => StatefulBuilder(
      builder: (context, setState) => PeelSheet(
        title: pack == null ? 'Delete $stickers?' : 'Delete pack?',
        subtitle: pack == null
            ? 'This removes the selected stickers from Peel and their packs.$warning'
            : '“${pack.name}” will be removed from Peel.$warning',
        child: Column(
          children: [
            if (pack != null) ...[
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text('Delete $stickers too', style: PeelType.label()),
                subtitle: Text(
                  removeStickers
                      ? 'Also remove from your library.'
                      : 'Keep in your library.',
                  style: PeelType.caption(),
                ),
                value: removeStickers,
                onChanged: (v) => setState(() => removeStickers = v == true),
              ),
              const SizedBox(height: 16),
            ],
            PrimaryPillButton(
              label: pack == null
                  ? 'Delete $stickers'
                  : removeStickers
                  ? 'Delete pack and stickers'
                  : 'Delete pack',
              background: PeelColors.danger,
              foreground: PeelColors.surface,
              onPressed: () => Navigator.of(sheet).pop(
                removeStickers ? DeleteChoice.stickers : DeleteChoice.packOnly,
              ),
            ),
            const SizedBox(height: 10),
            SecondaryPillButton(
              label: 'Cancel',
              background: PeelColors.paper,
              onPressed: () => Navigator.of(sheet).pop(),
            ),
          ],
        ),
      ),
    ),
  );
}
