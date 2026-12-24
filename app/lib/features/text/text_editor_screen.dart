import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/peel_segmented.dart';
import '../../core/widgets/pill_buttons.dart';
import '../../create/draft_recovery.dart';
import '../../create/drafts.dart';
import '../../sticker_engine/caption.dart';
import '../../sticker_engine/composer.dart';
import '../create/editor_scaffold.dart';
import '../video/video_frame_preview.dart';

/// "Add text": sticker fonts and bright colours (canvas: Add text).
class TextEditorScreen extends ConsumerStatefulWidget {
  const TextEditorScreen({super.key, required this.forVideo});

  final bool forVideo;

  @override
  ConsumerState<TextEditorScreen> createState() => _TextEditorScreenState();
}

class _TextEditorScreenState extends ConsumerState<TextEditorScreen> {
  late Caption _caption;
  late final Caption? _initial;
  static const _maxLength = 40;
  late final TextEditingController _text;
  late final DraftArchive _archive;
  bool _previewing = false;
  Uint8List? _videoFrame;

  @override
  void initState() {
    super.initState();
    _archive = ref.read(draftArchiveProvider);
    _initial = widget.forVideo
        ? ref.read(videoDraftProvider)?.caption
        : ref.read(photoDraftProvider)?.composition.caption;
    _caption = _initial ?? const Caption(text: '');
    _text = TextEditingController(text: _caption.text);
    Caption.ensureFontsLoaded().then((_) {
      if (mounted) setState(() {});
    });
    if (widget.forVideo) _loadFrame();
  }

  Future<void> _loadFrame() async {
    final d = ref.read(videoDraftProvider);
    if (d == null) return;
    try {
      final bytes = await ref
          .read(nativeProvider)
          .videoThumbnail(d.path, d.startMs, 720);
      if (mounted) setState(() => _videoFrame = bytes);
    } catch (_) {
      if (mounted) {
        showPeelSnack(
          context,
          'Couldn’t show the video here. You can still add text.',
        );
      }
    }
  }

  @override
  void dispose() {
    // Back/discard must undo any typing that was checkpointed before Done.
    if (_previewing) {
      _archive.previewCaption(_initial);
      _archive.flush();
    }
    _text.dispose();
    super.dispose();
  }

  void _set(Caption c) {
    setState(() => _caption = c);
    _previewing = true;
    _archive.previewCaption(c.isEmpty ? null : c);
  }

  void _done({bool remove = false}) {
    _previewing = false;
    final caption = remove || _caption.isEmpty ? null : _caption;
    if (widget.forVideo) {
      ref
          .read(videoDraftProvider.notifier)
          .update(
            (d) => caption == null
                ? d.copyWith(clearCaption: true)
                : d.copyWith(caption: caption),
          );
    } else {
      ref
          .read(photoDraftProvider.notifier)
          .update(
            (d) => d.copyWith(
              composition: caption == null
                  ? d.composition.copyWith(clearCaption: true)
                  : d.composition.copyWith(caption: caption),
            ),
          );
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final photo = widget.forVideo ? null : ref.watch(photoDraftProvider);
    final video = widget.forVideo ? ref.watch(videoDraftProvider) : null;
    // The keyboard covers the bottom safe area before it takes any space
    // away from the editor. Read both before Scaffold consumes the insets.
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    final covered = math.max(
      0.0,
      inset - MediaQuery.viewPaddingOf(context).bottom,
    );
    final length = _caption.text.characters.length;
    final old = _initial;
    final changed = old == null
        ? !_caption.isEmpty
        : old.text != _caption.text ||
              old.centerY != _caption.centerY ||
              old.font != _caption.font ||
              old.size != _caption.size ||
              old.look != _caption.look ||
              old.color != _caption.color;
    return EditorScaffold(
      title: old == null ? 'Add text' : 'Edit text',
      trailing: old == null
          ? null
          : RoundIconButton(
              icon: Icons.delete_outline_rounded,
              tooltip: 'Remove text',
              onPressed: () => _done(remove: true),
            ),
      action: 'Done',
      onCommit: _caption.isEmpty ? null : () => _done(),
      discardTitle: 'Discard text changes?',
      dirty: changed,
      body: (context, box) {
        // Cap the preview at its keyboard-free size throughout the gesture.
        // As the keyboard retreats the scroll viewport reveals the tools
        // instead of first stretching the sticker into their space.
        const inputSpace = 88.0;
        const toolsSpace = 260.0;
        final restingHeight = math.min(
          box.maxWidth,
          (box.maxHeight + covered - inputSpace - toolsSpace).clamp(
            174.0,
            350.0,
          ),
        );
        final height = math.min(
          restingHeight,
          math.max(108.0, box.maxHeight - inputSpace),
        );
        final showTools = inset == 0 || box.maxHeight > height + inputSpace;
        final side = height - 20;
        final large =
            MediaQuery.textScalerOf(context).scale(17) > box.maxWidth / 19;
        double position(double dy) => (_caption.centerY + dy).clamp(0.12, 0.9);
        void move(double dy) => _set(_caption.copyWith(centerY: position(dy)));
        String? describePosition(double dy) => _caption.isEmpty
            ? null
            : '${(position(dy) * 100).round()}% from top';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: height,
              child: Checkerboard(
                child: Semantics(
                  label: _caption.isEmpty ? 'Sticker preview' : 'Text position',
                  value: describePosition(0),
                  increasedValue: describePosition(0.05),
                  decreasedValue: describePosition(-0.05),
                  onIncrease: _caption.isEmpty ? null : () => move(0.05),
                  onDecrease: _caption.isEmpty ? null : () => move(-0.05),
                  child: Center(
                    child: SizedBox.square(
                      dimension: side,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragUpdate: _caption.isEmpty
                            ? null
                            : (d) => move(d.delta.dy / side),
                        // A stable canvas keeps the cached caption valid
                        // while the keyboard changes the preview scale.
                        child: FittedBox(
                          child: SizedBox.square(
                            dimension: restingHeight - 20,
                            child: ClipRect(
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (photo != null)
                                    RepaintBoundary(
                                      child: CustomPaint(
                                        painter: _PhotoPainter(
                                          photo.composition,
                                        ),
                                      ),
                                    )
                                  else if (_videoFrame != null && video != null)
                                    ClipRSuperellipse(
                                      borderRadius: BorderRadius.circular(
                                        (restingHeight - 20) * 0.11,
                                      ),
                                      child: VideoFramePreview(
                                        frame: _videoFrame,
                                        draft: video,
                                        showCaption: false,
                                      ),
                                    ),
                                  CustomPaint(
                                    painter: CaptionPainter(_caption),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _text,
              maxLength: _maxLength,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              style: PeelType.body(color: PeelColors.ink)
                  .copyWith(fontWeight: FontWeight.w600),
              decoration: InputDecoration(
                hintText: 'Type your text',
                hintStyle: PeelType.body(),
                filled: true,
                fillColor: PeelColors.surface,
                counterText: '',
                suffixIcon: inset > 0
                    ? IconButton(
                        tooltip: 'Hide keyboard',
                        color: PeelColors.ink,
                        icon: const Icon(Icons.keyboard_hide_rounded),
                        onPressed: () => FocusScope.of(context).unfocus(),
                      )
                    : null,
                suffixText: length >= 30 ? '$length/$_maxLength' : null,
                suffixStyle: PeelType.caption(
                  color: length == _maxLength
                      ? PeelColors.ink
                      : PeelColors.muted,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: PeelColors.ink, width: 2),
                ),
              ),
              onChanged: (v) => _set(_caption.copyWith(text: v)),
            ),
            if (showTools) ...[
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final f in CaptionFont.values)
                    SizedBox(
                      width: large
                          ? (box.maxWidth - 8) / 2
                          : (box.maxWidth - 24) / 4,
                      child: _FontTile(
                        font: f,
                        selected: _caption.font == f,
                        onTap: () {
                          if (f == _caption.font) return;
                          HapticFeedback.selectionClick();
                          _set(_caption.copyWith(font: f));
                        },
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Semantics(
                label: 'Colour',
                container: true,
                child: Wrap(
                  alignment: WrapAlignment.spaceEvenly,
                  children: [
                    for (final c in StickerTextColors.all)
                      SizedBox(
                        width:
                            box.maxWidth <
                                StickerTextColors.all.length *
                                    PeelSpace.minTouch
                            ? box.maxWidth / 4
                            : PeelSpace.minTouch,
                        child: Center(
                          child: _Swatch(
                            color: c,
                            selected:
                                _caption.color.toARGB32() == c.color.toARGB32(),
                            onTap: () {
                              if (_caption.color == c.color) return;
                              HapticFeedback.selectionClick();
                              _set(_caption.copyWith(color: c.color));
                            },
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              PeelSegmented<CaptionLook>(
                semanticLabel: 'Text style',
                options: const [
                  SegmentOption(CaptionLook.outline, 'White outline'),
                  SegmentOption(CaptionLook.block, 'Colour block'),
                ],
                selected: _caption.look,
                onChanged: (l) => _set(_caption.copyWith(look: l)),
              ),
              const SizedBox(height: 10),
              PeelSegmented<CaptionSize>(
                semanticLabel: 'Text size',
                options: const [
                  SegmentOption(CaptionSize.regular, 'Regular'),
                  SegmentOption(CaptionSize.big, 'Large'),
                ],
                selected: _caption.size,
                onChanged: (v) => _set(_caption.copyWith(size: v)),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _PhotoPainter extends CustomPainter {
  const _PhotoPainter(this.c);

  final PhotoComposition c;

  @override
  void paint(Canvas canvas, Size size) =>
      c.copyWith(clearCaption: true).paint(canvas, size);

  @override
  bool shouldRepaint(_PhotoPainter old) => old.c != c;
}

class _FontTile extends StatelessWidget {
  const _FontTile({
    required this.font,
    required this.selected,
    required this.onTap,
  });

  final CaptionFont font;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      button: true,
      label: '${font.label} font',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected ? PeelColors.ink : PeelColors.surface,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(18),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
            alignment: Alignment.center,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                font.uppercase ? font.label.toUpperCase() : font.label,
                style: font.style(
                  size: font == CaptionFont.classy ? 22 : 18,
                  color: selected ? PeelColors.surface : PeelColors.ink,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final NamedColor color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final lowContrast =
        color ==
        (PeelColors.dark ? StickerTextColors.black : StickerTextColors.white);
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      button: true,
      label: color.name,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox.square(
          dimension: PeelSpace.minTouch,
          child: Center(
            child: AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 150),
              width: selected ? 44 : 38,
              height: selected ? 44 : 38,
              decoration: BoxDecoration(
                color: color.color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? PeelColors.ink
                      : lowContrast
                      ? PeelColors.ink.withValues(alpha: .28)
                      : PeelColors.surface,
                  width: selected
                      ? 3
                      : lowContrast
                      ? 1
                      : 2,
                ),
              ),
              child: selected
                  ? Icon(
                      Icons.check_rounded,
                      size: 22,
                      color: color.color.computeLuminance() > 0.18
                          ? PeelColors.onPastel
                          : PeelColors.white,
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
