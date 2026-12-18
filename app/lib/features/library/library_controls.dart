import 'package:material_ui/material_ui.dart';

import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/peel_press.dart';
import '../../core/widgets/pill_buttons.dart';
import '../../library/sticker_record.dart';
import '../create/source_art.dart';
import '../export/sticker_image.dart';

enum LibraryFilter {
  all('All stickers'),
  waiting('Not added to WhatsApp'),
  photos('Photos'),
  videos('Videos'),
  sound('With sound');

  const LibraryFilter(this.label);
  final String label;

  bool includes(StickerRecord sticker) => switch (this) {
    all => true,
    waiting => !sticker.sentToWhatsApp,
    photos => sticker.source == StickerSource.photo,
    videos => sticker.source == StickerSource.video,
    sound => sticker.hasSound,
  };

  Widget get art => switch (this) {
    photos => const SourceArt(StickerSourceArt.photo, size: 40),
    videos => const SourceArt(StickerSourceArt.video, size: 40),
    all => _icon(Icons.grid_view_rounded, PeelPairs.lilac),
    waiting => _icon(Icons.schedule_rounded, PeelPairs.mint),
    sound => _icon(Icons.graphic_eq_rounded, PeelPairs.butter),
  };

  Widget _icon(IconData icon, InkPair pair) => CircleAvatar(
    backgroundColor: pair.fill,
    radius: 20,
    child: Icon(icon, color: pair.ink, size: 23),
  );
}

Future<LibraryFilter?> showLibraryFilters(
  BuildContext context,
  Map<LibraryFilter, int> counts,
  LibraryFilter selected,
) => showPeelSheet<LibraryFilter>(
  context,
  (sheet) => PeelSheet(
    title: 'Show stickers.',
    child: Column(
      children: [
        for (final filter in counts.keys)
          Semantics(
            selected: selected == filter,
            inMutuallyExclusiveGroup: true,
            button: true,
            child: ListTile(
              minTileHeight: 62,
              contentPadding: const EdgeInsets.symmetric(horizontal: 2),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              leading: filter.art,
              title: Text(
                filter.label,
                style: PeelType.label().copyWith(fontWeight: FontWeight.w700),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${counts[filter]}', style: PeelType.body()),
                  const SizedBox(width: 10),
                  SizedBox.square(
                    dimension: 24,
                    child: selected == filter
                        ? Icon(Icons.check_rounded, color: PeelColors.ink)
                        : null,
                  ),
                ],
              ),
              onTap: () => Navigator.of(sheet).pop(filter),
            ),
          ),
      ],
    ),
  ),
);

class LibraryTabs extends StatelessWidget {
  const LibraryTabs({
    super.key,
    required this.stickers,
    required this.packs,
    required this.viewingPacks,
    required this.onSwitch,
    required this.onFilter,
    required this.filter,
  });

  final int stickers;
  final int packs;
  final bool viewingPacks;
  final ValueChanged<bool> onSwitch;
  final VoidCallback? onFilter;
  final LibraryFilter filter;

  @override
  Widget build(BuildContext context) {
    Widget tab(String label, int count, bool isPacks) {
      final active = viewingPacks == isPacks;
      final colour = active ? PeelColors.ink : PeelColors.muted;
      final duration = MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 190);
      final title = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TweenAnimationBuilder<double>(
            duration: duration,
            curve: Curves.easeOutCubic,
            tween: Tween(end: active ? 1.0 : 0.0),
            builder: (context, fraction, child) =>
                CustomPaint(painter: _Underline(fraction), child: child),
            child: AnimatedDefaultTextStyle(
              duration: duration,
              style: PeelType.title(size: 32, color: colour),
              child: Text(label),
            ),
          ),
          const SizedBox(width: 6),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              '$count',
              style: PeelType.caption(color: colour)
                  .copyWith(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      );
      if (packs == 0) return Semantics(header: true, child: title);
      return Semantics(
        button: true,
        selected: active,
        inMutuallyExclusiveGroup: true,
        child: PeelPress(
          enabled: !active,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onSwitch(isPacks),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: title,
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: 66,
      child: Row(
        children: [
          Expanded(
            child: FittedBox(
              alignment: Alignment.centerLeft,
              fit: BoxFit.scaleDown,
              child: Row(
                children: [
                  tab('Stickers', stickers, false),
                  if (packs > 0) ...[
                    const SizedBox(width: 24),
                    tab('Packs', packs, true),
                  ],
                ],
              ),
            ),
          ),
          // Keep the same tab widths when the filter action is hidden.
          if (onFilter != null) ...[
            const SizedBox(width: 10),
            SizedBox.square(
              dimension: PeelSpace.minTouch,
              child: viewingPacks
                  ? null
                  : PeelPress(
                      child: IconButton(
                        tooltip: 'Filter stickers',
                        onPressed: onFilter,
                        icon: const Icon(Icons.tune_rounded, size: 23),
                        style: IconButton.styleFrom(
                          backgroundColor: filter == LibraryFilter.all
                              ? Colors.transparent
                              : PeelColors.ink,
                          foregroundColor: filter == LibraryFilter.all
                              ? PeelColors.ink
                              : PeelColors.surface,
                        ),
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The marker stroke follows the actual width of the selected word.
class _Underline extends CustomPainter {
  const _Underline(this.fraction);
  final double fraction;

  @override
  void paint(Canvas canvas, Size size) {
    if (fraction == 0) return;
    final w = size.width * fraction;
    final y = size.height;
    canvas.drawPath(
      Path()
        ..moveTo(1, y + 2)
        ..quadraticBezierTo(w * 0.38, y - 4, w - 1, y)
        ..quadraticBezierTo(w + 4, y + 1, w, y + 4)
        ..quadraticBezierTo(w * 0.63, y + 1, w * 0.04, y + 8)
        ..quadraticBezierTo(-2, y + 7, 1, y + 2),
      Paint()..color = const Color(0xffff438f),
    );
  }

  @override
  bool shouldRepaint(_Underline old) => old.fraction != fraction;
}

/// Creation stays in the same place when switching tabs or finishing a pack.
class LibraryActions extends StatelessWidget {
  const LibraryActions({super.key, required this.create, this.pending});

  final VoidCallback create;
  final Widget? pending;

  @override
  Widget build(BuildContext context) {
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
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (pending != null) ...[pending!, const SizedBox(height: 10)],
              PrimaryPillButton(
                label: 'New sticker',
                leading: Transform.rotate(
                  angle: -0.12,
                  child: const CustomPaint(
                    size: Size.square(30),
                    painter: _PlusSticker(),
                  ),
                ),
                onPressed: create,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// This little folded corner follows the illustrations in the source picker.
class _PlusSticker extends CustomPainter {
  const _PlusSticker();

  @override
  void paint(Canvas canvas, Size size) {
    const ink = Color(0xff17161c);
    final pen = Paint()
      ..color = ink
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final sticker = Path()
      ..moveTo(9, 2)
      ..lineTo(21, 2)
      ..quadraticBezierTo(28, 2, 28, 9)
      ..lineTo(28, 19)
      ..lineTo(19, 28)
      ..lineTo(9, 28)
      ..quadraticBezierTo(2, 28, 2, 21)
      ..lineTo(2, 9)
      ..quadraticBezierTo(2, 2, 9, 2)
      ..close();
    canvas.drawPath(sticker, Paint()..color = const Color(0xffffd429));
    canvas.drawPath(sticker, pen);
    final corner = Path()
      ..moveTo(19, 28)
      ..quadraticBezierTo(18, 18, 28, 19)
      ..close();
    canvas.drawPath(corner, Paint()..color = PeelColors.white);
    canvas.drawPath(corner, pen);
    pen
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.8;
    canvas.drawLine(const Offset(8, 13), const Offset(18, 13), pen);
    canvas.drawLine(const Offset(13, 8), const Offset(13, 18), pen);
  }

  @override
  bool shouldRepaint(_PlusSticker oldDelegate) => false;
}

Color get pendingDotColor =>
    PeelColors.dark ? const Color(0xff8da7ff) : PeelColors.electric;

/// The count and previews refer to exactly the stickers the action opens.
class PendingStickersAction extends StatelessWidget {
  const PendingStickersAction({
    super.key,
    required this.waiting,
    required this.showDot,
    required this.sending,
    required this.send,
    this.compact = false,
  });

  final List<StickerRecord> waiting;
  final bool showDot;
  final bool sending;
  final VoidCallback send;

  /// One line of action and no previews, for large text on small screens,
  /// where it sits above the stickers instead of below them.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final busy = sending && ModalRoute.isCurrentOf(context) == true;
    final count = waiting.length;
    final status = '$count sticker${count == 1 ? '' : 's'} not added yet';
    final action = busy
        ? 'Preparing…'
        : compact
        ? 'Add $count to WhatsApp'
        : 'Add to WhatsApp';
    final green = PeelColors.dark
        ? const Color(0xff7fe6a7)
        : const Color(0xff096640);
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final onTap = sending ? null : send;
    return Semantics(
      label: '$status. $action',
      button: true,
      enabled: !sending,
      onTap: onTap,
      excludeSemantics: true,
      child: PeelPress(
        enabled: !sending,
        child: Material(
          color: PeelColors.surface,
          borderRadius: BorderRadius.circular(PeelRadii.tile),
          child: InkWell(
            borderRadius: BorderRadius.circular(PeelRadii.tile),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: LayoutBuilder(
                builder: (context, box) {
                  final previews = waiting.take(3).toList();
                  return Row(
                    children: [
                      if (compact) ...[
                        if (showDot) ...[
                          Icon(Icons.circle, size: 8, color: pendingDotColor),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: Text(
                            action,
                            style: PeelType.button(color: green)
                                .copyWith(fontSize: 16),
                          ),
                        ),
                      ] else if (box.maxWidth >= 120 + 166 * scale) ...[
                        SizedBox(
                          width: 44 + 20.0 * (previews.length - 1),
                          height: 44,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              for (final (i, sticker) in previews.indexed)
                                Positioned(
                                  key: ValueKey(sticker.id),
                                  left: 20.0 * i,
                                  child: Transform.rotate(
                                    angle:
                                        (i - (previews.length - 1) / 2) * .16,
                                    child: StickerImage(sticker, size: 44),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      if (!compact)
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (showDot) ...[
                                    Icon(
                                      Icons.circle,
                                      size: 8,
                                      color: pendingDotColor,
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  Flexible(
                                    child: Text(
                                      status,
                                      style: PeelType.caption(
                                        color: PeelColors.mutedStrong,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                action,
                                style: PeelType.button(color: green)
                                    .copyWith(fontSize: 16),
                              ),
                            ],
                          ),
                        ),
                      if (busy)
                        SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: green,
                          ),
                        )
                      else
                        Icon(Icons.chevron_right_rounded, color: green),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
