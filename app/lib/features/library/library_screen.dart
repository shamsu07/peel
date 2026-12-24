import 'dart:async';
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
import 'library_action.dart';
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

enum _Task { browse, send, selection }

class _LibraryScreenState extends ConsumerState<LibraryScreen>
    with WidgetsBindingObserver {
  _Task? _task;
  bool get _busy => _task != null;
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

  Future<void> _runAction(_Task task, Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _task = task);
    try {
      await action();
    } catch (error, stack) {
      unawaited(ErrorLog.record('Library action', error, stack));
      if (mounted) {
        showPeelSnack(context, 'Couldn’t finish that. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _task = null);
    }
  }

  Future<void> _sendNew(List<StickerRecord> waiting) =>
      _runAction(_Task.send, () async {
        if (waiting.length == 1) {
          await sendToWhatsApp(
            context,
            ref,
            waiting.single,
            openSentScreen: false,
          );
        } else if (waiting.isNotEmpty) {
          await sendWaitingStickers(
            context,
            ref,
            ids: waiting.map((s) => s.id).toSet(),
          );
        }
      });

  Future<void> _browse(Future<LibraryAction?> Function() choose) =>
      _runAction(_Task.browse, () async {
        final action = await choose();
        if (mounted && action != null) await action(context, ref);
      });

  Future<void> _openPack(PackEntry pack, List<StickerRecord> records) =>
      _browse(() => _showPackSheet(context, pack: pack, stickers: records));

  void _toggleSelection(String id) {
    if (_busy) return;
    HapticFeedback.selectionClick();
    setState(() {
      if (!_selected.add(id)) _selected.remove(id);
    });
  }

  void _cancelSelection() => setState(_selected.clear);

  Future<void> _sendSelected(List<StickerRecord> records) =>
      _runAction(_Task.selection, () async {
        final sent = await sendSelection(context, ref, records);
        if (mounted && sent) _cancelSelection();
      });

  Future<void> _deleteSelected(List<StickerRecord> records) =>
      _runAction(_Task.selection, () async {
        final choice = await confirmDeletion(
          context,
          records.length,
          hasSentStickers: records.any((r) => r.sentToWhatsApp),
        );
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
        final id = record.packIdentifier;
        _browse(
          () => showStickerDetail(
            context,
            record,
            initialPack: id == null
                ? null
                : _packs
                      .where((p) => p.pack.identifier == id)
                      .firstOrNull
                      ?.pack,
          ),
        );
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
            sending: _task == _Task.send,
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
                    label: Text(
                      '${_filter.label} · ${visible.length}',
                      semanticsLabel:
                          '${_filter.semanticLabel}, ${visible.length}',
                    ),
                    labelStyle: PeelType.label().copyWith(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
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
      16 + math.max(32, MediaQuery.textScalerOf(context).scale(17) * 1.25);

  final String text;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: SizedBox(
      height: height(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: PeelSpace.gutter),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Semantics(
            header: true,
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PeelType.label(color: PeelColors.mutedStrong)
                  .copyWith(fontWeight: FontWeight.w600, height: 1.25),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Return the choice to the library so the next sheet opens on the
/// library's own route, even if removing this pack empties the shelf.
Future<LibraryAction?> _showPackSheet(
  BuildContext context, {
  required PackEntry pack,
  required List<StickerRecord> stickers,
}) {
  final n = stickers.length;
  final isIOS = Theme.of(context).platform == TargetPlatform.iOS;
  final resend = resendAction(isIOS: isIOS, changed: pack.hasLocalChanges);
  final status =
      packNotice(pack, isIOS: isIOS) ??
      (isIOS ? 'Sent to WhatsApp' : 'In WhatsApp');
  Future<void> send(BuildContext host, WidgetRef ref) => sendToWhatsApp(
    host,
    ref,
    stickers.first,
    again: true,
    openSentScreen: false,
  );

  Future<void> rename(BuildContext host, WidgetRef ref) async {
    final name = await choosePackName(host, current: pack.name);
    if (!host.mounted || name == null || name == pack.name) return;
    final library = ref.read(libraryProvider.notifier);
    final store = await ref.read(packStoreProvider.future);
    await store.renamePack(pack.identifier, name);
    await library.reload();
    if (host.mounted) showPeelSnack(host, 'Pack renamed.');
  }

  Future<void> delete(BuildContext host, WidgetRef ref) async {
    final choice = await confirmDeletion(host, stickers.length, pack: pack);
    if (!host.mounted || choice == null) return;
    await deleteWithUndo(
      host,
      ref,
      stickers,
      pack: pack,
      keepStickers: choice == DeleteChoice.packOnly,
    );
  }

  return showPeelSheet<LibraryAction>(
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
            GridView.count(
              primary: false,
              physics: const NeverScrollableScrollPhysics(),
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 20),
              crossAxisCount: 3,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              children: [
                for (final r in stickers)
                  StickerTile(
                    record: r,
                    background: PeelColors.paper,
                    onTap: () async {
                      if (ModalRoute.isCurrentOf(ctx) != true) return;
                      final action = await showStickerDetail(
                        ctx,
                        r,
                        initialPack: pack,
                      );
                      // Only leave the pack for an action that needs the library.
                      if (action != null &&
                          ctx.mounted &&
                          ModalRoute.isCurrentOf(ctx) == true) {
                        Navigator.of(ctx).pop(action);
                      }
                    },
                  ),
              ],
            ),
            PrimaryPillButton(
              label: resend.label,
              leading: const Icon(Icons.refresh_rounded, size: 21),
              onPressed: () => Navigator.of(ctx).pop(send),
            ),
            if (resend.notice case final notice?) ...[
              const SizedBox(height: 8),
              Text(
                notice,
                textAlign: TextAlign.center,
                style: PeelType.body().copyWith(fontSize: 16),
              ),
            ],
            const SizedBox(height: 16),
            LibraryActionGroup(
              children: [
                LibraryActionRow(
                  icon: Icons.edit_outlined,
                  label: 'Rename pack',
                  onTap: () => Navigator.of(ctx).pop(rename),
                ),
                LibraryActionRow(
                  icon: Icons.delete_outline_rounded,
                  label: 'Delete pack',
                  destructive: true,
                  onTap: () => Navigator.of(ctx).pop(delete),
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
    this.background,
  });
  final StickerRecord record;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// Null outside multi-select. False is an unselected, selectable tile.
  final bool? selected;
  final bool featured;
  final bool showStatus;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final moving = record.kind == StickerKind.moving;
    final pending = !record.sentToWhatsApp;
    final preview = featured
        ? (MediaQuery.sizeOf(context).height * .36).clamp(162.0, 310.0)
        : null;
    final hasBadge = moving || record.hasSound;
    final swatch = selected == true
        ? Color.lerp(PeelColors.surface, PeelColors.ink, 0.08)!
        : background ?? PeelColors.surface;
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(featured ? 36 : 22),
      side: selected == true
          ? BorderSide(color: PeelColors.ink, width: 2)
          : BorderSide.none,
    );
    final art = Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: EdgeInsets.all(featured ? 14 : 7),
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
              decoration: ShapeDecoration(
                shape: const StadiumBorder(),
                color: PeelColors.surface.withValues(alpha: .94),
              ),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (moving)
                      Icon(
                        Icons.play_arrow_rounded,
                        size: 15,
                        color: PeelColors.ink,
                      ),
                    if (record.hasSound)
                      Icon(
                        Icons.volume_up_rounded,
                        size: 15,
                        color: PeelColors.ink,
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
                border: Border.all(
                  color: selected! ? PeelColors.surface : PeelColors.muted,
                  width: 2,
                ),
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
              label: LibraryFilter.waiting.semanticLabel,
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
