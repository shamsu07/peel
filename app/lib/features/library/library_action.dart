import 'package:material_ui/material_ui.dart';

import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';

/// Resending from a sticker or the pack itself creates the same iPhone copy.
({String label, String? notice}) resendAction({
  required bool isIOS,
  required bool changed,
}) {
  if (!isIOS) return (label: 'Add again to WhatsApp', notice: null);
  return changed
      ? (label: 'Send updated pack', notice: 'WhatsApp keeps both copies.')
      : (label: 'Send a copy to WhatsApp', notice: null);
}

/// One quiet surface per related set of actions. Keep the dividers aligned
/// with the labels so the artwork above remains the focus of the sheet.
class LibraryActionGroup extends StatelessWidget {
  const LibraryActionGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    color: Color.lerp(PeelColors.surface, PeelColors.paper, .65),
    shape: RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(PeelRadii.tile),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (index, child) in children.indexed) ...[
          if (index != 0)
            Divider(
              height: 1,
              thickness: .6,
              indent: 52,
              color: PeelColors.hairline,
            ),
          child,
        ],
      ],
    ),
  );
}

class LibraryActionRow extends StatelessWidget {
  const LibraryActionRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.note,
    this.semanticLabel,
    this.destructive = false,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final String? note;
  final String? semanticLabel;
  final bool destructive;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final ink = onTap == null
        ? PeelColors.muted
        : destructive
        ? PeelColors.danger
        : PeelColors.ink;
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(PeelRadii.control),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 54),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Icon(icon, size: 22, color: ink),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        semanticsLabel: semanticLabel,
                        style: PeelType.label(
                          color: ink,
                        ).copyWith(fontWeight: FontWeight.w600, height: 1.25),
                      ),
                      if (note != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          note!,
                          style: PeelType.body().copyWith(
                            fontSize: 16,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[const SizedBox(width: 8), trailing!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
