import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/error_log.dart';
import '../../core/design/typography.dart';
import '../../core/routing/routes.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/framing_gestures.dart';
import '../../core/widgets/peel_segmented.dart';
import '../../core/widgets/pill_buttons.dart';
import '../../core/widgets/tool_tile.dart';
import '../../create/drafts.dart';
import '../../library/sticker_record.dart';
import '../../create/maker.dart';
import '../../sticker_engine/caption.dart';
import '../../sticker_engine/composer.dart';
import '../create/editor_scaffold.dart';
import '../sound/sound_play_button.dart';
import '../sound/sound_sheet.dart';

/// Photo sticker editor (canvas: Photo sticker).
class PhotoEditorScreen extends ConsumerStatefulWidget {
  const PhotoEditorScreen({super.key});

  @override
  ConsumerState<PhotoEditorScreen> createState() => _PhotoEditorScreenState();
}

class _PhotoEditorScreenState extends ConsumerState<PhotoEditorScreen> {
  bool _saving = false;
  bool _previewNewSound = false;
  PhotoStage _stage = PhotoStage.rendering;
  late final PhotoDraft? _initial;
  // Switching between modes should not throw away careful framing.
  (double, Offset) _otherFrame = (1, Offset.zero);
  late final PhotoDraftNotifier _drafts;

  @override
  void initState() {
    super.initState();
    _initial = ref.read(photoDraftProvider);
    _drafts = ref.read(photoDraftProvider.notifier);
    // Captions paint on a canvas, so wait for their fonts, then repaint.
    Caption.ensureFontsLoaded().then((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _addSound(
    PhotoDraft draft, {
    SoundStart start = SoundStart.choose,
  }) async {
    final sound = await showSoundSheet(
      context,
      current: draft.sound,
      start: start,
    );
    if (sound == null || !mounted) return;
    // Preview once on “Use this sound”, never when returning from Text
    // or reopening a sticker for editing.
    _previewNewSound = true;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _previewNewSound = false,
    );
    ref
        .read(photoDraftProvider.notifier)
        .update((d) => d.copyWith(sound: sound));
  }

  /// With a sound already added: record again, pick a file, or remove it.
  Future<void> _soundOptions(PhotoDraft draft) async {
    final choice = await showPeelSheet<String>(
      context,
      (ctx) => PeelSheet(
        title: 'Change sound.',
        subtitle:
            '${draft.sound?.label ?? 'Your sound'}, ${((draft.sound?.durationMs ?? 0) / 1000).toStringAsFixed(1)} s',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (id, icon, label) in [
              ('trim', Icons.content_cut_rounded, 'Trim the sound'),
              (
                'record',
                Icons.mic_rounded,
                draft.sound?.origin == SoundOrigin.recording
                    ? 'Record again'
                    : 'Record',
              ),
              ('file', Icons.music_note_rounded, 'Pick a file'),
              ('video', Icons.movie_rounded, 'Use a video’s sound'),
              ('remove', Icons.delete_rounded, 'Remove sound'),
            ])
              ListTile(
                leading: Icon(
                  icon,
                  color: id == 'remove'
                      ? Theme.of(ctx).colorScheme.error
                      : PeelColors.ink,
                ),
                title: Text(
                  label,
                  style: PeelType.label(
                    color: id == 'remove'
                        ? Theme.of(ctx).colorScheme.error
                        : null,
                  ),
                ),
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                onTap: () => Navigator.of(ctx).pop(id),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'trim':
        await _addSound(draft);
      case 'record':
        await _addSound(draft, start: SoundStart.record);
      case 'file':
        await _addSound(draft, start: SoundStart.file);
      case 'video':
        await _addSound(draft, start: SoundStart.video);
      case 'remove':
        ref
            .read(photoDraftProvider.notifier)
            .update((d) => d.copyWith(clearSound: true));
    }
  }

  Future<void> _save(PhotoDraft draft, {bool asCopy = false}) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final native = ref.read(nativeProvider);
      final notifier = ref.read(libraryProvider.notifier);
      final record = await savePhotoSticker(
        draft: draft,
        library: await ref.read(libraryStoreProvider.future),
        native: native,
        asCopy: asCopy,
        onUpdate: (stage) {
          if (mounted) setState(() => _stage = stage);
        },
      );
      await notifier.showSaved(record);
      if (!mounted) return;
      HapticFeedback.lightImpact();
      context.pushReplacement(Routes.ready(record.id));
    } catch (e, st) {
      await ErrorLog.record('save photo sticker', e, st);
      if (mounted) {
        showPeelSnack(context, 'Couldn’t save the sticker. Please try again.');
        setState(() => _saving = false);
      }
    }
  }

  /// Leaving the editor (not just opening Text on top) frees the photo.
  @override
  void dispose() {
    Future.microtask(_drafts.clear);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final draft = ref.watch(photoDraftProvider);
    if (draft == null) {
      return const Scaffold(body: SizedBox());
    }
    final c = draft.composition;
    final original = _initial?.composition;
    final editing = draft.editing != null;
    final sound = draft.sound;
    final framed = c.zoom != 1 || c.pan != Offset.zero;
    final tiny = math.min(c.original.width, c.original.height) < 256;

    void compose(PhotoComposition next) =>
        _drafts.update((d) => d.copyWith(composition: next));
    void reset() {
      if (!framed) return;
      HapticFeedback.selectionClick();
      compose(c.copyWith(zoom: 1, pan: Offset.zero));
    }

    return EditorScaffold(
      title: editing ? 'Edit photo sticker' : 'Photo sticker',
      trailing: framed
          ? RoundIconButton(
              icon: Icons.center_focus_strong_rounded,
              tooltip: 'Reset framing',
              onPressed: reset,
            )
          : null,
      dirty:
          draft.recovered ||
          (editing
              ? c.zoom != original?.zoom ||
                    c.pan != original?.pan ||
                    c.mode != original?.mode ||
                    c.whiteEdge != original?.whiteEdge ||
                    c.caption != original?.caption ||
                    sound != _initial?.sound
              : framed ||
                    !c.whiteEdge ||
                    c.caption != null ||
                    sound != null ||
                    c.mode != original?.mode),
      discardTitle: editing ? 'Discard changes?' : 'Discard this sticker?',
      busy: _saving,
      action: _saving
          ? switch (_stage) {
              PhotoStage.rendering => 'Making sticker…',
              PhotoStage.images => 'Saving photo…',
              PhotoStage.sound => 'Adding sound…',
              PhotoStage.saving => 'Saving…',
            }
          : editing
          ? 'Save changes'
          : 'Save sticker',
      onSaveCopy: editing ? () => _save(draft, asCopy: true) : null,
      onCommit: () => _save(draft),
      body: (context, box) {
        final size = math.min(
          box.maxWidth,
          (box.maxHeight * 0.58).clamp(210.0, 400.0),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: size,
              child: Checkerboard(
                child: Center(
                  child: SizedBox.square(
                    dimension: size - 24,
                    child: Semantics(
                      image: true,
                      label: c.usesCutout
                          ? 'Your photo, cut out as a sticker'
                          : 'Your whole photo as a sticker',
                      child: ClipRect(
                        child: _Framing(
                          composition: c,
                          onChanged: compose,
                          onReset: reset,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Pinch to zoom · Drag to move · Double-tap to reset',
              style: PeelType.caption(),
              textAlign: TextAlign.center,
            ),
            if (draft.hasCutout) ...[
              const SizedBox(height: 16),
              PeelSegmented<CutMode>(
                semanticLabel: 'Background',
                options: const [
                  SegmentOption(CutMode.cutout, 'Cut-out'),
                  SegmentOption(CutMode.whole, 'Whole photo'),
                ],
                selected: c.mode,
                onChanged: (mode) {
                  final (zoom, pan) = _otherFrame;
                  _otherFrame = (c.zoom, c.pan);
                  compose(
                    c.copyWith(mode: mode).copyWith(zoom: zoom, pan: pan),
                  );
                },
              ),
            ],
            const SizedBox(height: 12),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ToolTile(
                      label: 'White edge',
                      isToggle: true,
                      selected: c.whiteEdge,
                      icon: c.whiteEdge
                          ? Icons.toggle_on_rounded
                          : Icons.toggle_off_rounded,
                      onTap: () => compose(c.copyWith(whiteEdge: !c.whiteEdge)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ToolTile(
                      label: c.caption == null ? 'Add text' : 'Edit text',
                      selected: c.caption != null,
                      icon: Icons.text_fields_rounded,
                      badge: c.caption == null ? ToolBadge.add : ToolBadge.edit,
                      onTap: () => context.push(Routes.photoText),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ToolTile(
                      label: sound == null ? 'Add sound' : 'Edit sound',
                      selected: sound != null,
                      icon: switch (sound?.origin) {
                        null => Icons.volume_up_rounded,
                        SoundOrigin.recording => Icons.mic_rounded,
                        SoundOrigin.video => Icons.movie_rounded,
                        _ => Icons.music_note_rounded,
                      },
                      badge: sound == null ? ToolBadge.add : ToolBadge.edit,
                      onTap: () => sound == null
                          ? _addSound(draft)
                          : _soundOptions(draft),
                    ),
                  ),
                ],
              ),
            ),
            if (sound != null && sound.path != null) ...[
              const SizedBox(height: 12),
              DecoratedBox(
                decoration: ShapeDecoration(
                  color: PeelPairs.butter.fill,
                  shape: RoundedSuperellipseBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 6, 16, 6),
                  child: Row(
                    children: [
                      if (!_saving && ModalRoute.isCurrentOf(context) == true)
                        SoundPlayButton(
                          key: ValueKey(sound),
                          autoplay: _previewNewSound,
                          path: sound.path!,
                          startMs: sound.startMs,
                          durationMs: sound.durationMs,
                        )
                      else
                        const SizedBox.square(dimension: PeelSpace.minTouch),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          sound.label ?? 'Your sound',
                          style: PeelType.button(color: PeelPairs.butter.ink),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${(sound.durationMs / 1000).toStringAsFixed(1)} s',
                        style: PeelType.caption(color: PeelPairs.butter.ink),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (!draft.hasCutout && draft.segmentStatus != 'skipped') ...[
              const SizedBox(height: 12),
              PeelNote(
                text: switch (draft.segmentStatus) {
                  'modelDownloading' => 'The cut-out tool is downloading. Try again in a minute or use the whole photo.',
                  'noSubject' => 'We couldn’t find a clear subject, so we kept the whole photo.',
                  _ => 'Cut-out was unavailable. You can still use the whole photo.',
                },
              ),
            ],
            if (tiny) ...[
              const SizedBox(height: 12),
              const PeelNote(
                text: 'This photo is small. Your sticker may look blurry.',
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Pinch to zoom, drag to move, double-tap to reset.
class _Framing extends StatefulWidget {
  const _Framing({
    required this.composition,
    required this.onChanged,
    required this.onReset,
  });

  final PhotoComposition composition;
  final ValueChanged<PhotoComposition> onChanged;
  final VoidCallback onReset;

  @override
  State<_Framing> createState() => _FramingState();
}

class _FramingState extends State<_Framing> {
  /// The framing as the fingers last left it. The screen only rebuilds once
  /// a frame, so several moves can arrive before [widget] catches up.
  PhotoComposition? _live;

  @override
  void didUpdateWidget(_Framing old) {
    super.didUpdateWidget(old);
    // Something else changed the photo mid-gesture, such as a second finger
    // on the cut-out switch: carry on from that.
    if (_live != null && !identical(widget.composition, _live)) {
      _live = widget.composition;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.composition;
    return LayoutBuilder(
      builder: (context, box) => FramingGestures(
        onStart: () => _live = widget.composition,
        onUpdate: (pan, zoom, focal) {
          var next = (_live ?? widget.composition).dragBy(pan, box.maxWidth);
          if (zoom != 1) {
            next = next.zoomAround(next.zoom * zoom, focal, box.maxWidth);
          }
          _live = next;
          widget.onChanged(next);
        },
        onEnd: () => _live = null,
        onDoubleTap: widget.onReset,
        child: RepaintBoundary(
          child: CustomPaint(painter: _CompositionPainter(c)),
        ),
      ),
    );
  }
}

class _CompositionPainter extends CustomPainter {
  const _CompositionPainter(this.composition);

  final PhotoComposition composition;

  @override
  void paint(Canvas canvas, Size size) => composition.paint(canvas, size);

  @override
  bool shouldRepaint(covariant _CompositionPainter old) =>
      !identical(old.composition, composition);
}
