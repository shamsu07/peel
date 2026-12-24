import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/widgets/peel_press.dart';
import '../../library/sticker_record.dart';
import '../../whatsapp/pack_models.dart';
import '../export/sticker_image.dart';

typedef LibraryPack = ({PackEntry pack, List<StickerRecord> stickers});

/// The shelf and the opened pack must describe the same handoff state.
String? packNotice(PackEntry pack, {required bool isIOS}) {
  if (isIOS) return pack.hasLocalChanges ? 'Changes in Peel only' : null;
  return pack.inWhatsApp ? null : 'Not in WhatsApp';
}

/// The first three stickers stay on the folder as more are added. Match the
/// order in the pack picker, even if the stickers were made in another order.
List<LibraryPack> libraryPacks(
  PackManifest manifest,
  List<StickerRecord> records,
) {
  final byPack = <String, List<StickerRecord>>{};
  for (final record in records) {
    if (record.packIdentifier case final id?) {
      (byPack[id] ??= []).add(record);
    }
  }
  final folders = <LibraryPack>[];
  for (final pack in manifest.packs.reversed) {
    final members = byPack[pack.identifier];
    // Packs removed in WhatsApp remain here so they can be added again.
    // Don't show empty packs or abandoned first attempts.
    if (!pack.everSent || members == null) continue;
    final byFile = {
      for (final r in members)
        if (r.packFile != null) r.packFile!: r,
    };
    final indexed = {for (final entry in pack.stickers) entry.imageFile};
    final stickers = [
      for (final entry in pack.userStickers) ?byFile[entry.imageFile],
      // Older records can lack a file reference. A partial index recovery
      // can also leave a member without a matching manifest entry.
      ...members.where((r) => !indexed.contains(r.packFile)),
    ];
    if (stickers.isNotEmpty) folders.add((pack: pack, stickers: stickers));
  }
  return folders;
}

/// The cover, count and sheet share the same ordered list.
class PackShelf extends StatelessWidget {
  const PackShelf({super.key, required this.packs, required this.onOpen});

  final List<LibraryPack> packs;
  final void Function(PackEntry, List<StickerRecord>) onOpen;

  @override
  Widget build(BuildContext context) {
    final minWidth = MediaQuery.textScalerOf(context).scale(17) * 7.6;
    const gap = 16.0;
    return SliverPadding(
      padding: const EdgeInsets.symmetric(
        horizontal: PeelSpace.gutter,
        vertical: 12,
      ),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.crossAxisExtent;
          final columns = math.max(
            1,
            ((width + gap) / (minWidth + gap)).floor(),
          );
          final cell = (width + gap) / columns - gap;
          // Each row takes the height of its longest name, including at
          // accessibility text sizes. Build only the rows near the viewport.
          return SliverList.separated(
            itemCount: (packs.length / columns).ceil(),
            separatorBuilder: (_, _) => const SizedBox(height: 20),
            itemBuilder: (context, row) => Wrap(
              spacing: gap,
              children: [
                for (final (:pack, :stickers)
                    in packs.skip(row * columns).take(columns))
                  SizedBox(
                    key: ValueKey(pack.identifier),
                    width: cell,
                    child: _PackCover(
                      pack: pack,
                      stickers: stickers,
                      onTap: () => onOpen(pack, stickers),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PackCover extends StatelessWidget {
  const _PackCover({
    required this.pack,
    required this.stickers,
    required this.onTap,
  });

  final PackEntry pack;
  final List<StickerRecord> stickers;
  final VoidCallback onTap;

  // Left to right, matching the top row inside the folder. Angles in radians.
  static const _fan = [
    [(38.0, 28.0, 92.0, -0.08)],
    [(9.0, 35.0, 80.0, -0.14), (79.0, 36.0, 80.0, 0.12)],
    [
      (4.0, 30.0, 68.0, -0.14),
      (48.0, 51.0, 72.0, -0.04),
      (96.0, 30.0, 68.0, 0.14),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final count = stickers.length;
    final caption = '$count sticker${count == 1 ? '' : 's'}';
    final spots = _fan[math.min(3, count) - 1];
    final notice = packNotice(
      pack,
      isIOS: Theme.of(context).platform == TargetPlatform.iOS,
    );
    return Semantics(
      button: true,
      label: [pack.name, caption, ?notice].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: PeelPress(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 180),
                child: FittedBox(
                  child: CustomPaint(
                    painter: _Folder(PeelPairs.forKey(pack.identifier)),
                    child: SizedBox(
                      width: 168,
                      height: 128,
                      child: Stack(
                        children: [
                          for (final (i, (x, y, size, angle)) in spots.indexed)
                            Positioned(
                              key: ValueKey(stickers[i].id),
                              left: x,
                              top: y,
                              child: Transform.rotate(
                                angle: angle,
                                child: StickerImage(stickers[i], size: size),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 9),
              Text(
                pack.name,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: PeelType.label().copyWith(
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                caption,
                textAlign: TextAlign.center,
                style: PeelType.body().copyWith(fontSize: 15),
              ),
              if (notice != null)
                Text(
                  notice,
                  textAlign: TextAlign.center,
                  style: PeelType.body(color: PeelColors.mutedStrong)
                      .copyWith(fontSize: 15, fontWeight: FontWeight.w600),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The tab, a sliver of white backing paper and a pastel front pocket.
class _Folder extends CustomPainter {
  const _Folder(this.pair);
  final InkPair pair;

  @override
  void paint(Canvas canvas, Size size) {
    final folder = Path()
      ..moveTo(5, 21)
      ..quadraticBezierTo(5, 5, 21, 5)
      ..lineTo(56, 5)
      ..cubicTo(69, 5, 69, 16, 82, 16)
      ..lineTo(147, 16)
      ..quadraticBezierTo(163, 16, 163, 32)
      ..lineTo(163, 104)
      ..quadraticBezierTo(163, 123, 144, 123)
      ..lineTo(24, 123)
      ..quadraticBezierTo(5, 123, 5, 104)
      ..close();
    canvas.drawShadow(folder, const Color(0x49301d11), 3, false);
    canvas.drawPath(
      folder,
      Paint()
        ..color = PeelColors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4,
    );
    canvas.drawPath(
      folder,
      Paint()..color = Color.lerp(pair.fill, pair.ink, 0.3)!,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(13, 21, 155, 58),
        const Radius.circular(11),
      ),
      Paint()..color = PeelColors.white,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(5, 27, 163, 123),
        const Radius.circular(17),
      ),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(pair.fill, PeelColors.white, .5)!,
            Color.lerp(pair.fill, PeelColors.paperOf(dark: false), .28)!,
          ],
        ).createShader(const Rect.fromLTRB(5, 27, 163, 123)),
    );
  }

  @override
  bool shouldRepaint(_Folder old) => old.pair != pair;
}
