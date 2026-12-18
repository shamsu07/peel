import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/peel_press.dart';
import '../../library/sticker_record.dart';
import '../../sticker_engine/sticker_check.dart';
import '../../whatsapp/pack_models.dart';
import '../create/start.dart';
import '../export/sticker_actions.dart';
import '../export/sticker_image.dart';
import 'date_scrubber.dart';
import 'library_controls.dart';
import 'pack_shelf.dart';
import 'pending_sheet.dart';
import 'sticker_detail_sheet.dart';
import '../home/home_header.dart';

/// The default view keeps each sticker in chronological order even after
/// it joins a pack. Packs have a separate shelf and scroll position.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key, required this.stickers});

  final List<StickerRecord> stickers;

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen>
    with WidgetsBindingObserver {
  bool _sending = false;
  bool _viewingPacks = false;
  LibraryFilter _filter = LibraryFilter.all;
  static const _gap = 10.0;
  static const _bottom = 16.0;
  List<LibraryPack> _packs = const [];
  final _stickerScroll = ScrollController();
  final _packScroll = ScrollController();
  ScrollController get _scroll => _viewingPacks ? _packScroll : _stickerScroll;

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
    _stickerScroll.dispose();
    _packScroll.dispose();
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
    if (identical(old.stickers, widget.stickers)) return;
    if (!widget.stickers.any(_filter.includes) ||
        widget.stickers.length > old.stickers.length) {
      _filter = LibraryFilter.all;
      _viewingPacks = false;
    }
    _loadPacks();
  }

  /// Packs in WhatsApp that hold at least one of the user's stickers.
  Future<void> _loadPacks() async {
    final records = widget.stickers;
    if (!records.any((r) => r.packIdentifier != null)) {
      _packs = const [];
      _viewingPacks = false;
      return;
    }
    final store = await ref.read(packStoreProvider.future);
    final manifest = await store.load();
    if (!mounted || !identical(records, widget.stickers)) return;
    setState(() {
      _packs = libraryPacks(manifest, records);
      if (_packs.isEmpty) _viewingPacks = false;
    });
  }

  Future<void> _sendNew(List<StickerRecord> waiting) async {
    if (_sending || waiting.isEmpty) return;
    setState(() => _sending = true);
    try {
      if (waiting.length == 1) {
        await sendToWhatsApp(
          context,
          ref,
          waiting.single,
          openSentScreen: false,
        );
      } else {
        await sendWaitingStickers(
          context,
          ref,
          ids: waiting.map((s) => s.id).toSet(),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _selectFilter(LibraryFilter filter) {
    if (!mounted || _filter == filter) return;
    HapticFeedback.selectionClick();
    setState(() => _filter = filter);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _switchTab(bool packs) {
    if (packs == _viewingPacks) {
      if (_scroll.hasClients) {
        if (MediaQuery.disableAnimationsOf(context)) {
          _scroll.jumpTo(0);
        } else {
          _scroll.animateTo(
            0,
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
          );
        }
      }
      return;
    }
    HapticFeedback.selectionClick();
    setState(() => _viewingPacks = packs);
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

  Widget _grid(
    List<StickerRecord> records,
    int columns, {
    required bool showStatus,
  }) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: PeelSpace.gutter),
    sliver: SliverGrid.builder(
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: _gap,
        crossAxisSpacing: _gap,
      ),
      itemCount: records.length,
      itemBuilder: (context, index) {
        final r = records[index];
        return StickerTile(
          key: ValueKey(r.id),
          record: r,
          showStatus: showStatus,
          onTap: () => showStickerDetail(this.context, ref, r),
        );
      },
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

  /// Today, yesterday, the rest of the past seven days, then by month.
  static String _whenLabel(DateTime at, DateTime now) {
    // Compare calendar dates even on 23-hour or 25-hour days.
    final day = DateTime.utc(at.year, at.month, at.day);
    final today = DateTime.utc(now.year, now.month, now.day);
    final days = today.difference(day).inDays;
    if (days <= 0) return 'Today';
    if (days == 1) return 'Yesterday';
    if (days < 7) return 'Past 7 days';
    final month = _months[at.month - 1];
    return at.year == now.year ? month : '$month ${at.year}';
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.stickers;
    final counts = {
      for (final f in LibraryFilter.values)
        f: f == LibraryFilter.all ? all.length : all.where(f.includes).length,
    };
    counts.removeWhere(
      (f, n) =>
          f != LibraryFilter.all && f != _filter && (n == 0 || n == all.length),
    );
    final visible = _filter == LibraryFilter.all
        ? all
        : all.where(_filter.includes).toList();
    final waiting = visible.where((r) => !r.sentToWhatsApp).toList();
    final mixed = waiting.isNotEmpty && waiting.length != visible.length;
    // Leave space to browse on short screens and at accessibility sizes.
    final inline =
        MediaQuery.sizeOf(context).height < 480 ||
        MediaQuery.textScalerOf(context).scale(16) > 24;
    final pending = _viewingPacks || waiting.isEmpty
        ? null
        : PendingStickersAction(
            waiting: waiting,
            showDot: mixed,
            sending: _sending,
            send: () => _sendNew(waiting),
            // Above the stickers, it must not push them off the screen.
            compact: inline,
          );
    final single = all.length == 1;
    final groups = _byDate(visible);
    final insets = MediaQuery.paddingOf(context);
    final width = MediaQuery.sizeOf(context).width - insets.horizontal;
    final columns = (width / 130).round().clamp(3, 8);
    final heights = dateSectionHeights(
      width: width,
      columns: columns,
      spacing: _gap,
      labelHeight: _SectionLabel.height(context),
      counts: [for (final g in groups.values) g.length],
      gutter: PeelSpace.gutter,
    );
    final sections = [
      for (final (i, label) in groups.keys.indexed)
        (label: label, height: heights[i]),
    ];

    return Scaffold(
      bottomNavigationBar: LibraryActions(
        pending: inline ? null : pending,
        create: () => showCreateSheet(context, ref),
      ),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (MediaQuery.sizeOf(context).height > 450)
              const Padding(
                padding: EdgeInsets.fromLTRB(
                  PeelSpace.gutter,
                  8,
                  PeelSpace.gutter,
                  2,
                ),
                child: HomeHeader(),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: PeelSpace.gutter),
              child: LibraryTabs(
                stickers: all.length,
                packs: _packs.length,
                viewingPacks: _viewingPacks,
                filter: _filter,
                onSwitch: _switchTab,
                onFilter: counts.length < 2
                    ? null
                    : () async {
                        final filter = await showLibraryFilters(
                          context,
                          counts,
                          _filter,
                        );
                        if (filter != null) _selectFilter(filter);
                      },
              ),
            ),
            if (!_viewingPacks && _filter != LibraryFilter.all)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: PeelSpace.gutter,
                  ),
                  child: InputChip(
                    label: Text('${_filter.label} · ${visible.length}'),
                    labelStyle: PeelType.caption(color: PeelColors.ink),
                    backgroundColor: PeelColors.surface,
                    side: BorderSide.none,
                    shape: const StadiumBorder(),
                    deleteButtonTooltipMessage: 'Clear filter',
                    deleteIcon: const Icon(Icons.close_rounded, size: 18),
                    onDeleted: () => _selectFilter(LibraryFilter.all),
                  ),
                ),
              ),
            Expanded(
              child: Stack(
                children: [
                  CustomScrollView(
                    key: PageStorageKey(_viewingPacks ? 'packs' : 'stickers'),
                    controller: _scroll,
                    slivers: [
                      if (inline && pending != null)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: PeelSpace.gutter,
                              vertical: 8,
                            ),
                            child: pending,
                          ),
                        ),
                      if (_viewingPacks)
                        PackShelf(
                          packs: _packs,
                          onOpen: (p, records) => showPackSheet(
                            context,
                            pack: p,
                            stickers: records,
                            onSticker: (r) =>
                                showStickerDetail(context, ref, r),
                          ),
                        )
                      else if (single)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(
                            child: StickerTile(
                              record: all.single,
                              featured: true,
                              onTap: () =>
                                  showStickerDetail(context, ref, all.single),
                            ),
                          ),
                        )
                      else ...[
                        for (final entry in groups.entries) ...[
                          _SectionLabel(entry.key),
                          _grid(entry.value, columns, showStatus: mixed),
                          const SliverToBoxAdapter(child: SizedBox(height: 8)),
                        ],
                        const SliverToBoxAdapter(
                          child: SizedBox(height: _bottom),
                        ),
                      ],
                    ],
                  ),
                  // Soften the edge of a partial row as it scrolls behind
                  // the controls. The last complete row stays above this fade.
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Container(
                        height: 16,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              PeelColors.paper.withValues(alpha: 0),
                              PeelColors.paper,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (!_viewingPacks && !single)
                    Positioned(
                      right: 0,
                      top: 16,
                      bottom: _bottom,
                      child: DateScrubber(
                        controller: _scroll,
                        sections: sections,
                        bottomPadding: _bottom,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  static double height(BuildContext context) =>
      16 + math.max(32, MediaQuery.textScalerOf(context).scale(14) * 1.35);

  final String text;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: SizedBox(
      height: height(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: PeelSpace.gutter),
        child: Row(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * .73,
              ),
              child: Semantics(
                header: true,
                child: Text(
                  text.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PeelType.caption(color: PeelColors.mutedStrong)
                      .copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                      ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: Divider(color: PeelColors.hairline, height: 1)),
          ],
        ),
      ),
    ),
  );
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

/// Grid previews stay still. A single sticker has room to play on its own.
class StickerTile extends StatelessWidget {
  const StickerTile({
    super.key,
    required this.record,
    required this.onTap,
    this.featured = false,
    this.showStatus = false,
  });
  final StickerRecord record;
  final VoidCallback onTap;
  final bool featured;
  final bool showStatus;

  @override
  Widget build(BuildContext context) {
    final moving = record.kind == StickerKind.moving;
    final pending = !record.sentToWhatsApp;
    final preview = featured
        ? (MediaQuery.sizeOf(context).height * .36).clamp(162.0, 310.0)
        : null;
    final hasBadge = moving || record.hasSound;
    final swatch = featured
        ? PeelColors.surface
        : Color.lerp(PeelColors.paper, PeelColors.surface, 0.72)!;
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(featured ? 36 : 22),
    );
    final art = Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: EdgeInsets.all(featured ? 14 : 5),
          child: StickerImage(
            record,
            size: preview,
            animate: featured && moving,
          ),
        ),
        if (hasBadge)
          Positioned(
            left: featured ? 16 : 6,
            bottom: featured ? 10 : 6,
            child: DecoratedBox(
              decoration: const ShapeDecoration(
                shape: StadiumBorder(),
                color: Color(0xd916161c),
              ),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (moving)
                      const Icon(
                        Icons.play_arrow_rounded,
                        size: 14,
                        color: PeelColors.white,
                      ),
                    if (record.hasSound)
                      const Icon(
                        Icons.volume_up_rounded,
                        size: 14,
                        color: PeelColors.white,
                      ),
                  ],
                ),
              ),
            ),
          ),
        if (showStatus && pending)
          Positioned(
            right: 7,
            top: 7,
            child: Semantics(
              label: LibraryFilter.waiting.label,
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: pendingDotColor,
                  border: Border.all(color: swatch, width: 2),
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
      ],
    );
    final tile = Semantics(
      button: true,
      child: PeelPress(
        child: Material(
          color: swatch,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: shape,
            onTap: onTap,
            child: featured
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(height: preview, child: art),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Flexible(
                              child: Text(
                                'Sticker details',
                                style: PeelType.label(),
                                textAlign: TextAlign.center,
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: PeelColors.ink,
                            ),
                          ],
                        ),
                      ),
                    ],
                  )
                : art,
          ),
        ),
      ),
    );
    if (!featured) return tile;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: DecoratedBox(
          decoration: ShapeDecoration(shape: shape, shadows: PeelShadows.card),
          child: tile,
        ),
      ),
    );
  }
}
