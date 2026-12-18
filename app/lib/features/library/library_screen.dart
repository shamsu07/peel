import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/whatsapp_colors.dart';
import '../../core/design/typography.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/die_cut_card.dart';
import '../../core/widgets/peel_press.dart';
import '../../library/sticker_record.dart';
import '../../sticker_engine/sticker_check.dart';
import '../../whatsapp/pack_models.dart';
import '../create/start.dart';
import '../export/sticker_actions.dart';
import '../export/sticker_image.dart';
import 'date_scrubber.dart';
import 'pending_sheet.dart';
import 'sticker_detail_sheet.dart';
import '../home/home_header.dart';

/// "My stickers." Home once the user has made a sticker (canvas: Home · my
/// stickers). Packs sit in a row on top (tap one to see just its
/// stickers); below, every sticker, grouped by when it was made.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key, required this.stickers});

  final List<StickerRecord> stickers;

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen>
    with WidgetsBindingObserver {
  bool _sending = false;
  List<PackEntry> _packs = const [];
  final _scroll = ScrollController();

  // Date groups also change while the library stays open.
  Timer? _midnight;

  void _scheduleRollover() {
    _midnight?.cancel();
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(tomorrow.difference(now), _refreshDates);
  }

  void _refreshDates() {
    _scheduleRollover();
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshDates();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _midnight?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleRollover();
    _loadPacks();
  }

  @override
  void didUpdateWidget(LibraryScreen old) {
    super.didUpdateWidget(old);
    if (!identical(old.stickers, widget.stickers)) _loadPacks();
  }

  /// Packs in WhatsApp that hold at least one of the user's stickers.
  Future<void> _loadPacks() async {
    final records = widget.stickers;
    final ids = {for (final r in records) ?r.packIdentifier};
    if (ids.isEmpty) {
      _packs = const [];
      return;
    }
    final store = await ref.read(packStoreProvider.future);
    final packs = (await store.load()).packs.reversed
        .where((p) => p.inWhatsApp && ids.contains(p.identifier))
        .toList();
    if (!mounted || !identical(records, widget.stickers)) return;
    setState(() => _packs = packs);
  }

  Future<void> _sendNew() async {
    setState(() => _sending = true);
    try {
      if (widget.stickers.length == 1) {
        await sendToWhatsApp(
          context,
          ref,
          widget.stickers.single,
          openSentScreen: false,
        );
      } else {
        await sendWaitingStickers(context, ref);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// The stickers grouped by when they were made, newest first.
  Map<String, List<StickerRecord>> _byDate(List<StickerRecord> stickers) {
    final groups = <String, List<StickerRecord>>{};
    final now = DateTime.now();
    for (final r in stickers) {
      groups.putIfAbsent(_whenLabel(r.createdAt, now), () => []).add(r);
    }
    return groups;
  }

  /// Every sticker, under date headings.
  List<Widget> _stickerSections(
    Map<String, List<StickerRecord>> groups,
    int columns,
  ) {
    return [
      for (final e in groups.entries) ...[
        _SectionLabel(e.key),
        _grid(e.value, columns),
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
      ],
    ];
  }

  Widget _grid(List<StickerRecord> records, int columns) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: PeelSpace.gutter),
    sliver: SliverGrid.count(
      crossAxisCount: columns,
      mainAxisSpacing: 14,
      crossAxisSpacing: 14,
      children: [
        for (final r in records)
          StickerTile(
            key: ValueKey(r.id),
            record: r,
            onTap: () => showStickerDetail(context, ref, r),
          ),
      ],
    ),
  );

  static const _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  /// Today, Yesterday, This week, then the month (and year if not this one).
  static String _whenLabel(DateTime at, DateTime now) {
    // Compare calendar dates even on 23-hour or 25-hour days.
    final day = DateTime.utc(at.year, at.month, at.day);
    final today = DateTime.utc(now.year, now.month, now.day);
    final days = today.difference(day).inDays;
    if (days <= 0) return 'Today';
    if (days == 1) return 'Yesterday';
    if (days < 7) return 'This week';
    final month = _months[at.month - 1];
    return at.year == now.year ? month : '$month ${at.year}';
  }

  @override
  Widget build(BuildContext context) {
    final stickers = widget.stickers;
    final unsent = stickers.where((r) => !r.sentToWhatsApp).toList();
    final firstSticker = stickers.length == 1 && unsent.isNotEmpty;
    final groups = _byDate(stickers);
    final insets = MediaQuery.paddingOf(context);
    final width = MediaQuery.sizeOf(context).width - insets.left - insets.right;
    final columns = (width / 130).round().clamp(3, 8);
    final bottomSpace = 120 + insets.bottom;
    final heights = dateSectionHeights(
      width: width,
      columns: columns,
      labelHeight: _SectionLabel.height(context),
      counts: [for (final g in groups.values) g.length],
      gutter: PeelSpace.gutter,
    );
    final sections = [
      for (final (i, label) in groups.keys.indexed)
        (label: label, height: heights[i]),
    ];

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    PeelSpace.gutter,
                    8,
                    PeelSpace.gutter,
                    0,
                  ),
                  sliver: SliverList.list(
                    children: [
                      const HomeHeader(),
                      const SizedBox(height: 16),
                      Semantics(
                        header: true,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('Your peels.', style: PeelType.title()),
                          ),
                        ),
                      ),
                      if (firstSticker) ...[
                        const SizedBox(height: 26),
                        StickerTile(
                          record: stickers.single,
                          featured: true,
                          onTap: () =>
                              showStickerDetail(context, ref, stickers.single),
                        ),
                        const SizedBox(height: 10),
                      ] else ...[
                        const SizedBox(height: 6),
                        Text(
                          [
                            '${stickers.length} sticker${stickers.length == 1 ? '' : 's'}',
                            if (_packs.isNotEmpty)
                              '${_packs.length} pack${_packs.length == 1 ? '' : 's'}',
                          ].join(' · '),
                          style: PeelType.caption().copyWith(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      if (unsent.isNotEmpty) ...[
                        _SendBar(
                          count: unsent.length,
                          featured: firstSticker,
                          sending: _sending,
                          onSend: _sendNew,
                        ),
                        const SizedBox(height: 16),
                      ],
                    ],
                  ),
                ),
                if (_packs.isNotEmpty) ...[
                  const _SectionLabel('Packs'),
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: _PackCard.height(context),
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(
                          PeelSpace.gutter,
                          0,
                          PeelSpace.gutter,
                          4,
                        ),
                        itemCount: _packs.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (_, i) {
                          final p = _packs[i];
                          final contents = stickers
                              .where((r) => r.packIdentifier == p.identifier)
                              .toList();
                          return _PackCard(
                            pack: p,
                            stickers: contents,
                            onTap: () => showPackSheet(
                              context,
                              pack: p,
                              stickers: contents,
                              onSticker: (r) =>
                                  showStickerDetail(context, ref, r),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 12)),
                ],
                if (!firstSticker) ..._stickerSections(groups, columns),
                SliverToBoxAdapter(child: SizedBox(height: bottomSpace)),
              ],
            ),
            // Jump through the stickers by date, once there are enough.
            if (!firstSticker)
              Positioned(
                right: 0,
                top: 56,
                bottom: bottomSpace,
                child: DateScrubber(
                  controller: _scroll,
                  sections: sections,
                  bottomPadding: bottomSpace,
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0, 0.72],
                      colors: [
                        PeelColors.paper.withValues(alpha: 0),
                        PeelColors.paper,
                      ],
                    ),
                  ),
                  child: SizedBox(height: bottomSpace),
                ),
              ),
            ),
          ],
        ),
      ),
      // Scaffold can now position Undo above the button automatically.
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: PeelPress(
          child: DecoratedBox(
            decoration: ShapeDecoration(
              shape: const StadiumBorder(),
              shadows: PeelShadows.floating,
            ),
            child: FilledButton.icon(
              onPressed: () => showCreateSheet(context, ref),
              icon: const Icon(Icons.add_rounded, size: 22),
              label: const Text('New sticker'),
              style: FilledButton.styleFrom(
                backgroundColor: PeelColors.ink,
                foregroundColor: PeelColors.surface,
                minimumSize: const Size(0, 58),
                padding: const EdgeInsets.fromLTRB(22, 8, 28, 8),
                shape: const StadiumBorder(),
                textStyle: PeelType.button(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SendBar extends StatelessWidget {
  const _SendBar({
    required this.count,
    required this.featured,
    required this.sending,
    required this.onSend,
  });

  final int count;
  final bool featured;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: featured ? Alignment.center : Alignment.centerLeft,
      child: PeelPress(
        enabled: !sending,
        child: FilledButton(
          onPressed: sending ? null : onSend,
          style: FilledButton.styleFrom(
            backgroundColor: WhatsAppColors.green,
            foregroundColor: WhatsAppColors.onGreen,
            minimumSize: const Size(0, PeelSpace.minTouch),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            shape: const StadiumBorder(),
            textStyle: PeelType.label().copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                sending ? Icons.hourglass_top_rounded : Icons.add_rounded,
                size: 20,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  sending ? 'Preparing…' : 'Add to WhatsApp',
                  textAlign: TextAlign.center,
                ),
              ),
              if (!sending && !featured) ...[
                const SizedBox(width: 12),
                DecoratedBox(
                  decoration: const ShapeDecoration(
                    color: WhatsAppColors.onGreen,
                    shape: StadiumBorder(),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    child: Text(
                      '$count',
                      semanticsLabel:
                          '$count sticker${count == 1 ? '' : 's'} waiting',
                      style: PeelType.label(color: PeelColors.white)
                          .copyWith(fontSize: 13, height: 1.2),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A sticker's own white edge is the frame.
class StickerTile extends StatelessWidget {
  const StickerTile({
    super.key,
    required this.record,
    required this.onTap,
    this.featured = false,
  });

  final StickerRecord record;
  final VoidCallback onTap;
  final bool featured;

  /// The same small tilt every time for the same sticker, -2.5° to 2.5°.
  double get _tilt {
    final h = record.id.hashCode;
    return ((h % 11) - 5) / 2 * math.pi / 180;
  }

  @override
  Widget build(BuildContext context) {
    final moving = record.kind == StickerKind.moving;
    if (featured) {
      final height = MediaQuery.sizeOf(context).height;
      final size = math.min(height * 0.31, height - 438).clamp(122.0, 264.0);
      final pair = record.hasSound
          ? PeelPairs.butter
          : moving
          ? PeelPairs.bubblegum
          : PeelPairs.mint;
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 316),
          child: DieCutCard(
            color: pair.fill,
            tiltDegrees: -1.5,
            onTap: onTap,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 15),
            child: Column(
              children: [
                StickerImage(record, size: size),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (record.hasSound || moving) ...[
                      Icon(
                        record.hasSound
                            ? Icons.volume_up_rounded
                            : Icons.play_arrow_rounded,
                        color: pair.ink,
                        size: 20,
                      ),
                      const SizedBox(width: 6),
                    ],
                    Flexible(
                      child: Text(
                        'Sticker details',
                        textAlign: TextAlign.center,
                        style: PeelType.label(color: pair.ink),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: pair.ink,
                      size: 22,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: PeelPress(
          child: Stack(
            children: [
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Transform.rotate(
                    angle: _tilt,
                    child: StickerImage(record),
                  ),
                ),
              ),
              if (moving || record.hasSound)
                Positioned(
                  left: 2,
                  bottom: 2,
                  child: Row(
                    children: [
                      if (moving) const _Badge(icon: Icons.play_arrow_rounded),
                      if (moving && record.hasSound) const SizedBox(width: 4),
                      if (record.hasSound)
                        const _Badge(icon: Icons.volume_up_rounded),
                    ],
                  ),
                ),
              if (!record.sentToWhatsApp)
                Positioned(
                  top: 2,
                  right: 2,
                  child: Semantics(
                    label: 'Not added yet',
                    child: Container(
                      width: 12,
                      height: 12,
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: PeelColors.paper,
                        shape: BoxShape.circle,
                      ),
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          color: PeelColors.electric,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      decoration: const BoxDecoration(
        color: Color(0xCC111113),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 13, color: PeelColors.white),
    );
  }
}

/// A small uppercase heading over a part of the list.
class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  static double height(BuildContext context) =>
      16 + math.max(32, MediaQuery.textScalerOf(context).scale(13) * 1.35);

  final String text;

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(
        PeelSpace.gutter + 4,
        8,
        PeelSpace.gutter,
        8,
      ),
      sliver: SliverToBoxAdapter(
        child: SizedBox(
          height: height(context) - 16,
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: FittedBox(
                    alignment: Alignment.centerLeft,
                    fit: BoxFit.scaleDown,
                    child: Text(
                      text.toUpperCase(),
                      style: PeelType.caption().copyWith(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One pack, as the cover of a sticker sheet: a pastel panel (its own
/// colour, so packs are easy to tell apart) with up to three of its
/// stickers fanned out, then its name and count.
class _PackCard extends StatelessWidget {
  const _PackCard({
    required this.pack,
    required this.stickers,
    required this.onTap,
  });

  final PackEntry pack;
  final List<StickerRecord> stickers;
  final VoidCallback onTap;

  static const _coverHeight = 108.0;

  // The list needs an explicit cross-axis extent. Account for nonlinear
  // type scaling of the name and count separately, plus padding and gap.
  static double height(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return _coverHeight +
        36 +
        scaler.scale(15) * 1.25 +
        scaler.scale(13.5) * 1.35;
  }

  /// Same colour for the same pack, every time.
  InkPair get _pair => PeelPairs.forKey(pack.identifier);

  /// Where each fanned sticker sits: (dx from centre, dy, tilt°, size).
  static List<(double, double, double, double)> _fan(int n) => switch (n) {
    1 => const [(0, 2, -4, 84)],
    2 => const [(-22, 4, -10, 70), (22, 0, 8, 70)],
    _ => const [(-34, 8, -14, 60), (34, 8, 12, 60), (0, -2, -2, 70)],
  };

  @override
  Widget build(BuildContext context) {
    final width = math.max(
      150.0,
      MediaQuery.textScalerOf(context).scale(13.5) * 6.8 + 28,
    );
    final count = stickers.length;
    final shown = stickers.take(3).toList();
    final spots = _fan(shown.length);
    final more = count - shown.length;
    final pair = _pair;

    return Semantics(
      button: true,
      label: '${pack.name}, $count sticker${count == 1 ? '' : 's'}',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        onTap: onTap,
        child: PeelPress(
          child: Container(
            width: width,
            decoration: ShapeDecoration(
              color: PeelColors.surface,
              // Flat, like the stickers below: the card's own colour
              // against the page is enough.
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(24),
              ),
            ),
            padding: const EdgeInsets.all(6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The cover: pastel panel with the stickers fanned out.
                Container(
                  height: _coverHeight,
                  decoration: ShapeDecoration(
                    color: pair.fill,
                    shape: RoundedSuperellipseBorder(
                      borderRadius: BorderRadius.circular(19),
                    ),
                  ),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      for (var i = 0; i < shown.length; i++)
                        Positioned(
                          left:
                              (width - 12) / 2 + spots[i].$1 - spots[i].$4 / 2,
                          top: (_coverHeight - spots[i].$4) / 2 + spots[i].$2,
                          child: Transform.rotate(
                            angle: spots[i].$3 * math.pi / 180,
                            child: StickerImage(shown[i], size: spots[i].$4),
                          ),
                        ),
                      if (more > 0)
                        Positioned(
                          right: 8,
                          bottom: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: ShapeDecoration(
                              color: PeelColors.white,
                              shape: const StadiumBorder(),
                            ),
                            child: Text(
                              '+$more',
                              style: PeelType.caption(color: pair.ink).copyWith(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 10, 8, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pack.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PeelType.label().copyWith(
                          height: 1.25,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 1),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '$count sticker${count == 1 ? '' : 's'}',
                          style: PeelType.caption(),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A pack's stickers in a bottom sheet.
Future<void> showPackSheet(
  BuildContext context, {
  required PackEntry pack,
  required List<StickerRecord> stickers,
  required void Function(StickerRecord) onSticker,
}) {
  final n = stickers.length;
  return showPeelSheet<void>(
    context,
    (ctx) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(ctx).height * 0.8,
      ),
      child: PeelSheet(
        title: pack.name,
        subtitle:
            '$n sticker${n == 1 ? '' : 's'} · ${Platform.isIOS ? 'Sent to' : 'In'} WhatsApp',
        child: GridView.count(
          physics: const NeverScrollableScrollPhysics(),
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 8),
          crossAxisCount: 3,
          mainAxisSpacing: 14,
          crossAxisSpacing: 14,
          children: [
            for (final r in stickers)
              StickerTile(
                record: r,
                onTap: () {
                  Navigator.of(ctx).pop();
                  onSticker(r);
                },
              ),
          ],
        ),
      ),
    ),
  );
}
