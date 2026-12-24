import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/pill_buttons.dart';
import '../../library/sticker_record.dart';
import '../../sticker_engine/sticker_check.dart';
import '../../sticker_engine/whatsapp_rules.dart';
import '../../whatsapp/pack_models.dart';
import '../../whatsapp/pack_store.dart';

/// Where new stickers go: an existing pack, or a new one ([identifier]
/// null) called [name].
class PackChoice {
  const PackChoice(this.identifier) : name = null;

  const PackChoice.newPack(this.name) : identifier = null;

  final String? identifier;
  final String? name;
}

/// Picked "New pack" in the list; the name is asked next.
const _newPack = PackChoice(null);

/// Asks which pack [count] stickers of [kind] should join. Skips the
/// list when there's no pack in WhatsApp to join yet.
/// Returns null if the user closes the sheet.
Future<PackChoice?> choosePack(
  BuildContext context,
  WidgetRef ref, {
  required StickerKind kind,
  int count = 1,
  String? excludeIdentifier,
  List<StickerRecord> selection = const [],
}) async {
  assert(selection.isEmpty || count == selection.length);
  final exporter = await ref.read(exporterProvider.future);
  // A selection can include members of a nearly full pack. Only stickers
  // actually joining it consume slots. Never offer a no-op destination.
  final candidates = await exporter.packsToJoin(
    kind,
    count: selection.isEmpty ? count : 1,
  );
  final packs = candidates.where((pack) {
    if (pack.identifier == excludeIdentifier) return false;
    final files = pack.userStickers.map((s) => s.imageFile).toSet();
    final members = selection
        .where(
          (r) =>
              r.packIdentifier == pack.identifier && files.contains(r.packFile),
        )
        .length;
    final added = count - members;
    return added > 0 &&
        pack.userStickers.length + added <=
            WhatsAppStickerRules.maxStickersPerPack;
  }).toList();
  final moving =
      excludeIdentifier != null ||
      selection.any((r) => r.packIdentifier != null);
  if (packs.isNotEmpty) {
    if (!context.mounted) return null;
    final picked = await showPeelSheet<PackChoice>(
      context,
      (_) => _PackSheet(
        packs: packs,
        count: count,
        moving: moving,
        updatesMakeCopies: exporter.updatesMakeCopies,
      ),
    );
    if (picked == null || !identical(picked, _newPack)) return picked;
  }
  final suggested = await exporter.suggestPackName(kind);
  if (!context.mounted) return null;
  final name = await showPeelSheet<String>(
    context,
    (_) => _NameSheet(suggested: suggested, moving: moving),
  );
  return name == null ? null : PackChoice.newPack(name);
}

Future<String?> choosePackName(
  BuildContext context, {
  required String current,
}) => showPeelSheet<String>(
  context,
  (_) => _NameSheet(suggested: current, renaming: true),
);

class _NameSheet extends StatefulWidget {
  const _NameSheet({
    required this.suggested,
    this.renaming = false,
    this.moving = false,
  });

  final String suggested;
  final bool renaming;
  final bool moving;

  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> {
  // The suggested name is real text. Start selected so typing replaces
  // it, while tapping Done keeps it.
  late final _controller = TextEditingController(text: widget.suggested)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.suggested.length,
    );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool _missing = false;

  void _done() {
    final name = _controller.text.trim();
    if (widget.renaming && name.isEmpty) {
      setState(() => _missing = true);
      return;
    }
    Navigator.of(context).pop(name.isEmpty ? widget.suggested : name);
  }

  @override
  Widget build(BuildContext context) {
    return PeelSheet(
      title: widget.renaming ? 'Rename pack' : 'Name your pack',
      subtitle: widget.renaming
          ? Theme.of(context).platform == TargetPlatform.iOS
                ? 'The copy in WhatsApp keeps its name.'
                : null
          : widget.moving
          ? Theme.of(context).platform == TargetPlatform.iOS
                ? 'Stickers move in Peel. WhatsApp keeps earlier copies.'
                : 'Stickers will leave their current packs.'
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            maxLength: PackStore.maxNameLength,
            buildCounter:
                (
                  context, {
                  required currentLength,
                  required isFocused,
                  maxLength,
                }) {
                  if (maxLength == null || maxLength - currentLength > 10) {
                    return null;
                  }
                  return Text(
                    '$currentLength/$maxLength',
                    style: PeelType.caption(
                      color: currentLength == maxLength
                          ? PeelColors.ink
                          : PeelColors.muted,
                    ),
                  );
                },
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _done(),
            onChanged: (value) {
              if (_missing && value.trim().isNotEmpty) {
                setState(() => _missing = false);
              }
            },
            style: PeelType.body(color: PeelColors.ink)
                .copyWith(fontSize: 18, fontWeight: FontWeight.w500),
            decoration: InputDecoration(
              filled: true,
              fillColor: PeelColors.paper,
              hintText: widget.renaming ? 'Pack name' : widget.suggested,
              errorText: _missing ? 'Enter a pack name.' : null,
              hintStyle: PeelType.label(color: PeelColors.mutedStrong)
                  .copyWith(fontSize: 18),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 16,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(PeelRadii.control),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(PeelRadii.control),
                borderSide: BorderSide(color: PeelColors.ink, width: 1.5),
              ),
              suffixIcon: IconButton(
                tooltip: 'Clear',
                onPressed: _controller.clear,
                icon: Icon(Icons.cancel_rounded, color: PeelColors.muted),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (widget.renaming)
            PrimaryPillButton(label: 'Save name', onPressed: _done)
          else
            PrimaryPillButton.whatsApp(
              label: 'Add to WhatsApp',
              leading: const Icon(Icons.add_rounded, size: 20),
              onPressed: _done,
            ),
        ],
      ),
    );
  }
}

class _PackSheet extends ConsumerWidget {
  const _PackSheet({
    required this.packs,
    required this.count,
    required this.moving,
    required this.updatesMakeCopies,
  });

  final List<PackEntry> packs;
  final int count;
  final bool moving;
  final bool updatesMakeCopies;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(packStoreProvider).value;
    final hint = switch ((moving, updatesMakeCopies)) {
      (true, true) => 'Stickers move in Peel. WhatsApp keeps the old packs and adds a new copy.',
      (false, true) => 'WhatsApp adds a new copy when you update a pack.',
      (true, false) => 'Stickers will leave their current packs.',
      (false, false) => null,
    };
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: PeelSheet(
        title: moving
            ? count == 1
                  ? 'Move sticker'
                  : 'Move $count stickers'
            : count == 1
            ? 'Add to a pack'
            : 'Add $count stickers',
        subtitle: hint,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PackRow(
              title: 'New pack',
              cover: DecoratedBox(
                decoration: BoxDecoration(
                  color: PeelColors.paper,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.add_rounded, color: PeelColors.ink),
              ),
              onTap: () => Navigator.of(context).pop(_newPack),
            ),
            for (final p in packs) ...[
              Divider(
                indent: 62,
                height: 1,
                thickness: 0.5,
                color: PeelColors.hairline,
              ),
              _PackRow(
                title: p.name,
                detail:
                    '${p.userStickers.length} sticker${p.userStickers.length == 1 ? '' : 's'}',
                cover: store == null || p.userStickers.isEmpty
                    ? Icon(Icons.layers_outlined, color: PeelColors.muted)
                    : Image.file(
                        store.stickerFile(
                          p.identifier,
                          p.userStickers.first.imageFile,
                        ),
                        cacheWidth: 128,
                        fit: BoxFit.contain,
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) => Icon(
                          Icons.layers_outlined,
                          color: PeelColors.muted,
                        ),
                      ),
                onTap: () =>
                    Navigator.of(context).pop(PackChoice(p.identifier)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PackRow extends StatelessWidget {
  const _PackRow({
    required this.title,
    required this.cover,
    required this.onTap,
    this.detail,
  });

  final String title;
  final Widget cover;
  final VoidCallback onTap;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(PeelRadii.control),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            children: [
              SizedBox.square(dimension: 48, child: cover),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: PeelType.label().copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (detail != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        detail!,
                        style: PeelType.body().copyWith(fontSize: 16),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: PeelColors.muted),
            ],
          ),
        ),
      ),
    );
  }
}
