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
import '../../core/widgets/pill_buttons.dart';
import '../../create/drafts.dart';
import '../../create/maker.dart';
import 'video_frame_preview.dart';

/// "Making it.": the video sticker being encoded (canvas: Making).
class MakingScreen extends ConsumerStatefulWidget {
  const MakingScreen({super.key, this.asCopy = false});

  final bool asCopy;

  @override
  ConsumerState<MakingScreen> createState() => _MakingScreenState();
}

class _MakingScreenState extends ConsumerState<MakingScreen> {
  VideoMaking? _making;
  MakingUpdate _update = const MakingUpdate(MakingStage.framing, 0);
  Uint8List? _frame;
  String? _error;
  final _watch = Stopwatch()..start();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    if (!mounted) return;
    final draft = ref.read(videoDraftProvider);
    if (draft == null) return;
    final native = ref.read(nativeProvider);
    native.videoThumbnail(draft.path, draft.startMs, 480).then((b) {
      if (mounted) setState(() => _frame = b);
    }).ignore();
    final library = await ref.read(libraryStoreProvider.future);
    if (!mounted) return;
    _making = VideoMaking.start(
      draft: draft,
      asCopy: widget.asCopy,
      library: library,
      native: native,
      onUpdate: (u) {
        if (mounted) setState(() => _update = u);
      },
      onDone: (record) async {
        if (!mounted) return;
        await ref.read(libraryProvider.notifier).showSaved(record);
        if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
        ref.read(videoDraftProvider.notifier).clear();
        HapticFeedback.lightImpact();
        context.go(Routes.home);
        context.push(Routes.ready(record.id));
      },
      onError: (e) {
        ErrorLog.record('make video sticker', e);
        if (mounted) setState(() => _error = '$e');
      },
    );
  }

  @override
  void dispose() {
    _making?.cancel();
    super.dispose();
  }

  void _cancel() {
    if (_publishing) return;
    _making?.cancel();
    Navigator.of(context).maybePop();
  }

  bool get _publishing =>
      _error == null && _update.stage == MakingStage.publishing;

  String _eta() {
    final f = _update.fraction;
    if (f < 0.08) return 'Getting started';
    final total = _watch.elapsedMilliseconds / f;
    final left = ((total - _watch.elapsedMilliseconds) / 1000).ceil();
    return left <= 1 ? 'Almost done' : 'About $left seconds left';
  }

  @override
  Widget build(BuildContext context) {
    final pct = (_update.fraction * 100).round();
    final stage = _update.stage;
    return PopScope(
      canPop: !_publishing,
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              PeelSpace.gutter,
              8,
              PeelSpace.gutter,
              20,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PeelHeader(
                  title: 'Video sticker',
                  close: true,
                  onBack: _cancel,
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final size = (box.maxHeight * 0.36).clamp(120.0, 236.0);
                      return SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Center(
                              child: Container(
                                width: size,
                                height: size,
                                decoration: ShapeDecoration(
                                  color: PeelPairs.lilac.fill,
                                  shadows: PeelShadows.card,
                                  shape: RoundedSuperellipseBorder(
                                    borderRadius: BorderRadius.circular(32),
                                    side: BorderSide(
                                      color: PeelColors.white,
                                      width: 6,
                                    ),
                                  ),
                                ),
                                child: ClipRSuperellipse(
                                  borderRadius: BorderRadius.circular(26),
                                  child: VideoFramePreview(
                                    frame: _frame,
                                    draft: ref.read(videoDraftProvider),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 26),
                            Text(
                              _error == null
                                  ? 'Making it.'
                                  : 'That didn’t work.',
                              style: PeelType.title(size: 44),
                            ),
                            const SizedBox(height: 16),
                            if (_error != null) ...[
                              PeelNote(
                                pair: PeelPairs.bubblegum,
                                text: 'We couldn’t make a sticker from this clip. Try a different part of the video, or another video.',
                              ),
                            ] else ...[
                              Semantics(
                                label: 'Making your sticker',
                                value: '$pct%',
                                child: ClipRSuperellipse(
                                  borderRadius: BorderRadius.circular(7),
                                  child: LinearProgressIndicator(
                                    value: _update.fraction,
                                    minHeight: 14,
                                    color: PeelColors.ink,
                                    backgroundColor: PeelColors.track,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      _eta(),
                                      style: PeelType.caption().copyWith(
                                        fontSize: 14,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '$pct%',
                                    style: PeelType.label().copyWith(
                                      fontSize: 14,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              _Step(
                                text: stage == MakingStage.framing
                                    ? 'Framing your clip'
                                    : 'Trimmed and cropped square',
                                state: stage == MakingStage.framing
                                    ? _StepState.now
                                    : _StepState.done,
                              ),
                              _Step(
                                text: _update.attempt > 1
                                    ? 'Fitting WhatsApp’s size limit (try ${_update.attempt})'
                                    : 'Fitting WhatsApp’s size limit',
                                state: switch (stage) {
                                  MakingStage.framing => _StepState.todo,
                                  MakingStage.squeezing => _StepState.now,
                                  _ => _StepState.done,
                                },
                              ),
                              _Step(
                                text: switch (stage) {
                                  MakingStage.source =>
                                    'Keeping your edit clip',
                                  MakingStage.publishing =>
                                    'Saving your sticker',
                                  MakingStage.sound
                                      when ref
                                              .read(videoDraftProvider)
                                              ?.sound !=
                                          null =>
                                    'Adding your sound',
                                  MakingStage.sound => 'Saving your video',
                                  _ => 'Final check',
                                },
                                state: switch (stage) {
                                  MakingStage.framing ||
                                  MakingStage.squeezing => _StepState.todo,
                                  _ => _StepState.now,
                                },
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
                SecondaryPillButton(
                  label: _publishing
                      ? 'Saving…'
                      : _error == null
                      ? 'Cancel'
                      : 'Back to the editor',
                  onPressed: _publishing ? null : _cancel,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _StepState { done, now, todo }

class _Step extends StatelessWidget {
  const _Step({required this.text, required this.state});

  final String text;
  final _StepState state;

  @override
  Widget build(BuildContext context) {
    final icon = switch (state) {
      _StepState.done => Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: PeelPairs.mint.fill,
          shape: BoxShape.circle,
        ),
        child: Icon(Icons.check_rounded, size: 16, color: PeelPairs.mint.ink),
      ),
      _StepState.now => Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: PeelColors.ink, width: 3),
        ),
        child: Center(
          child: Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: PeelColors.ink,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
      _StepState.todo => Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: PeelColors.hairline, width: 2),
        ),
      ),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          icon,
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style:
                  PeelType.body(
                    color: state == _StepState.now
                        ? PeelColors.ink
                        : PeelColors.muted,
                  ).copyWith(
                    fontSize: 15,
                    fontWeight: state == _StepState.now
                        ? FontWeight.w700
                        : FontWeight.w400,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}
