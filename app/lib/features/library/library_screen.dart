import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/error_log.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/peel_press.dart';
import '../../core/widgets/pill_buttons.dart';
import '../../library/sticker_record.dart';
import '../../sticker_engine/sticker_check.dart';
import '../../whatsapp/pack_models.dart';
import '../create/start.dart';
import '../export/pack_picker.dart';
import '../export/sticker_actions.dart';
import '../export/sticker_image.dart';
import '../home/home_header.dart';
import 'date_scrubber.dart';
import 'library_controls.dart';
import 'lifecycle_actions.dart';
import 'pack_shelf.dart';
import 'pending_sheet.dart';
import 'selection_controls.dart';
import 'sticker_detail_sheet.dart';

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
  bool _busy = false;
  bool _viewingPacks = false;
  final _selected = <String>{};
  bool get _selecting => _selected.isNotEmpty;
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
    if (_selecting) {
      _selected.retainAll(
        widget.stickers.where(_filter.includes).map((r) => r.id),
      );
    }
    if (!widget.stickers.any(_filter.includes) ||
        widget.stickers.length > old.stickers.length) {
      _filter = LibraryFilter.all;
      _viewingPacks = false;
    }
    _loadPacks();
  }

  /// Keep sent packs available even after they're removed in WhatsApp.
  Future<void> _loadPacks() async {
    final records = widget.stickers;
    if (!records.any((r) => r.packIdentifier != null)) {
      _packs = const [];
      _viewingPacks = false;
      return;
    }
    final PackManifest manifest;
    try {
      final store = await ref.read(packStoreProvider.future);
      manifest = await store.load();
    } catch (error, stack) {
      unawaited(ErrorLog.record('Loading packs', error, stack));
      if (mounted && identical(records, widget.stickers)) {
        showPeelSnack(context, 'Couldn’t load your packs. Try again.');
      }
      return;
    }
    if (!mounted || !identical(records, widget.stickers)) return;
    setState(() {
      _packs = libraryPacks(manifest, records);
      if (_packs.isEmpty) _viewingPacks = false;
    });
  }

  Future<void> _runAction(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error, stack) {
      unawaited(ErrorLog.record('Library action', error, stack));
      if (mounted) {
        showPeelSnack(context, 'Couldn’t finish that. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendNew(List<StickerRecord> waiting) => _runAction(() async {
    if (waiting.length == 1) {
      await sendToWhatsApp(context, ref, waiting.single, openSentScreen: false);
    } else if (waiting.isNotEmpty) {
      await sendWaitingStickers(
        context,
        ref,
        ids: waiting.map((s) => s.id).toSet(),
      );
    }
  });

  Future<void> _openPack(PackEntry pack, List<StickerRecord> records) =>
      _runAction(() async {
        final action = await _showPackSheet(
          context,
          pack: pack,
          stickers: records,
          onSticker: (r) => showStickerDetail(context, ref, r),
        );
        if (!mounted || action == null) return;
        switch (action) {
          case _PackAction.addAgain:
            await sendToWhatsApp(
              context,
              ref,
              records.first,
              again: true,
              openSentScreen: false,
            );
          case _PackAction.rename:
            final name = await choosePackName(context, current: pack.name);
            if (!mounted || name == null || name == pack.name) return;
            final library = ref.read(libraryProvider.notifier);
            final store = await ref.read(packStoreProvider.future);
            await store.renamePack(pack.identifier, name);
            await library.reload();
            if (mounted) {
              showPeelSnack(
                context,
                Platform.isIOS
                    ? 'Renamed in Peel. The copy already in WhatsApp keeps its name.'
                    : 'Pack renamed.',
              );
            }
          case _PackAction.delete:
            final choice = await confirmDeletion(
              context,
              records.length,
              pack: pack,
            );
            if (!mounted || choice == null) return;
            await deleteWithUndo(
              context,
              ref,
              records,
              pack: pack,
              keepStickers: choice == DeleteChoice.packOnly,
            );
        }
      });

  void _toggleSelection(String id) {
    if (_busy) return;
    HapticFeedback.selectionClick();
    setState(() {
      if (!_selected.add(id)) _selected.remove(id);
    });
  }

  void _cancelSelection() => setState(_selected.clear);

  Future<void> _sendSelected(List<StickerRecord> records) =>
      _runAction(() async {
        final sent = await sendSelection(context, ref, records);
        if (mounted && sent) _cancelSelection();
      });

  Future<void> _deleteSelected(List<StickerRecord> records) =>
      _runAction(() async {
        final choice = await confirmDeletion(context, records.length);
        if (!mounted || choice != DeleteChoice.stickers) return;
        await deleteWithUndo(context, ref, records);
        if (mounted) _cancelSelection();
      });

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
      itemBuilder: (_, index) => _tile(records[index], showStatus: showStatus),
    ),
  );

  Widget _tile(
    StickerRecord record, {
    bool featured = false,
    bool showStatus = false,
  }) => StickerTile(
    key: ValueKey(record.id),
    record: record,
    featured: featured,
    showStatus: showStatus && !_selecting,
    selected: _selecting ? _selected.contains(record.id) : null,
    onLongPress: () => _toggleSelection(record.id),
    onTap: () {
      if (_busy) return;
      if (_selecting) {
        _toggleSelection(record.id);
      } else {
        showStickerDetail(context, ref, record);
      }
    },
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
    final selected = _selecting
        ? visible.where((r) => _selected.contains(r.id)).toList()
        : const <StickerRecord>[];
    final mixed = waiting.isNotEmpty && waiting.length != visible.length;
    // Leave space to browse on short screens and at accessibility sizes.
    final inline =
        MediaQuery.sizeOf(context).height < 480 ||
        MediaQuery.textScalerOf(context).scale(16) > 24;
    final pending = _selecting || _viewingPacks || waiting.isEmpty
        ? null
        : PendingStickersAction(
            waiting: waiting,
            showDot: mixed,
            sending: _busy,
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

    final page = Scaffold(
      bottomNavigationBar: _selecting
          ? SelectionActions(
              stickers: selected,
              busy: _busy && ModalRoute.isCurrentOf(context) == true,
              add: () => _sendSelected(selected),
              delete: () => _deleteSelected(selected),
            )
          : LibraryActions(
              pending: inline ? null : pending,
              create: () => showCreateSheet(context, ref),
            ),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // Selection needs the space for its own header and actions.
            if (!_selecting && MediaQuery.sizeOf(context).height > 450)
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
              child: _selecting
                  ? SelectionHeader(
                      count: selected.length,
                      cancel: _cancelSelection,
                      selectAll: _busy || selected.length == visible.length
                          ? null
                          : () => setState(
                              () => _selected.addAll(visible.map((r) => r.id)),
                            ),
                    )
                  : LibraryTabs(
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
            if (!_selecting && !_viewingPacks && _filter != LibraryFilter.all)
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
                        PackShelf(packs: _packs, onOpen: _openPack)
                      else if (single)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(
                            child: _tile(all.single, featured: true),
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
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _selecting) _cancelSelection();
      },
      child: page,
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

enum _PackAction { addAgain, rename, delete }

/// Return the choice to the library so the next sheet opens on the
/// library's own route, even if removing this pack empties the shelf.
Future<_PackAction?> _showPackSheet(
  BuildContext context, {
  required PackEntry pack,
  required List<StickerRecord> stickers,
  required void Function(StickerRecord) onSticker,
}) {
  final n = stickers.length;
  final isIOS = Theme.of(context).platform == TargetPlatform.iOS;
  final status =
      packNotice(pack, isIOS: isIOS) ??
      (isIOS ? 'Sent to WhatsApp' : 'In WhatsApp');
  ButtonStyle actionStyle(Color ink) => TextButton.styleFrom(
    minimumSize: const Size.square(PeelSpace.minTouch),
    foregroundColor: ink,
    textStyle: PeelType.caption().copyWith(
      fontSize: 15,
      fontWeight: FontWeight.w700,
    ),
  );
  return showPeelSheet<_PackAction>(
    context,
    (ctx) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(ctx).height * 0.8,
      ),
      child: PeelSheet(
        title: pack.name,
        subtitle: '$n sticker${n == 1 ? '' : 's'} · $status',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isIOS) ...[
              const PeelNote(
                text: 'WhatsApp keeps its own copy. Adding this pack again sends a new copy.',
              ),
              const SizedBox(height: 12),
            ],
            SecondaryPillButton(
              label: isIOS && pack.hasLocalChanges
                  ? 'Send updated pack'
                  : 'Add again to WhatsApp',
              background: PeelPairs.mint.fill,
              foreground: PeelPairs.mint.ink,
              leading: const Icon(Icons.add_rounded, size: 20),
              onPressed: () => Navigator.of(ctx).pop(_PackAction.addAgain),
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.spaceEvenly,
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  label: const Text('Rename pack'),
                  style: actionStyle(PeelColors.ink),
                  onPressed: () => Navigator.of(ctx).pop(_PackAction.rename),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.delete_outline_rounded, size: 20),
                  label: const Text('Delete pack'),
                  style: actionStyle(PeelColors.danger),
                  onPressed: () => Navigator.of(ctx).pop(_PackAction.delete),
                ),
              ],
            ),
            const SizedBox(height: 12),
            GridView.count(
              primary: false,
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
    this.onLongPress,
    this.selected,
    this.featured = false,
    this.showStatus = false,
  });
  final StickerRecord record;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// Null outside multi-select. False is an unselected, selectable tile.
  final bool? selected;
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
      side: selected == true
          ? BorderSide(color: PeelColors.ink, width: 3)
          : BorderSide.none,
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
        if (selected != null)
          Positioned(
            right: featured ? 16 : 6,
            top: featured ? 16 : 6,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: selected! ? PeelColors.ink : PeelColors.surface,
                shape: BoxShape.circle,
                border: Border.all(color: PeelColors.ink, width: 2),
              ),
              child: SizedBox.square(
                dimension: 20,
                child: selected!
                    ? Icon(
                        Icons.check_rounded,
                        size: 17,
                        color: PeelColors.surface,
                      )
                    : null,
              ),
            ),
          )
        else if (showStatus && pending)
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
      selected: selected,
      onLongPressHint: onLongPress != null ? 'Select stickers' : null,
      child: PeelPress(
        child: Material(
          color: swatch,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: shape,
            onTap: onTap,
            onLongPress: onLongPress,
            child: featured && selected == null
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
                : featured
                ? SizedBox(height: preview, child: art)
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
