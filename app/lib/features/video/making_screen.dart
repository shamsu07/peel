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

/// Keep the sticker in view as the current export step changes.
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

  String _stageTitle() => switch (_update.stage) {
    MakingStage.framing => 'Framing clip…',
    MakingStage.squeezing => 'Compressing clip…',
    MakingStage.source => 'Saving clip…',
    MakingStage.sound =>
      ref.read(videoDraftProvider)?.sound != null
          ? 'Adding sound…'
          : 'Saving video…',
    MakingStage.checking => 'Checking sticker…',
    MakingStage.publishing => 'Saving sticker…',
  };

  @override
  Widget build(BuildContext context) {
    final pct = (_update.fraction * 100).round();
    return PopScope(
      canPop: !_publishing,
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  PeelSpace.gutter,
                  8,
                  PeelSpace.gutter,
                  16,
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
                          final size = (box.maxHeight * 0.52).clamp(
                            120.0,
                            box.maxWidth,
                          );
                          return SingleChildScrollView(
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: box.maxHeight,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const SizedBox(height: 16),
                                  Center(
                                    child: Container(
                                      width: size,
                                      height: size,
                                      decoration: ShapeDecoration(
                                        color: PeelColors.track,
                                        shadows: PeelShadows.card,
                                        shape: RoundedSuperellipseBorder(
                                          borderRadius: BorderRadius.circular(
                                            32,
                                          ),
                                          side: const BorderSide(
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
                                  const SizedBox(height: 32),
                                  Semantics(
                                    liveRegion: true,
                                    child: Text(
                                      _error == null
                                          ? _stageTitle()
                                          : 'Couldn’t save sticker',
                                      textAlign: TextAlign.center,
                                      style: PeelType.title(size: 28),
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  if (_error != null)
                                    Text(
                                      'Try a different part of the clip or choose another video.',
                                      style: PeelType.body(),
                                      textAlign: TextAlign.center,
                                    )
                                  else ...[
                                    ClipRSuperellipse(
                                      borderRadius: BorderRadius.circular(5),
                                      child: LinearProgressIndicator(
                                        semanticsLabel: 'Making your sticker',
                                        value: _update.fraction,
                                        minHeight: 10,
                                        color: PeelColors.ink,
                                        backgroundColor: PeelColors.track,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            _eta(),
                                            style: PeelType.body(),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Text(
                                          '$pct%',
                                          style: PeelType.label().copyWith(
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                  const SizedBox(height: 24),
                                ],
                              ),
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
                          : 'Back to editor',
                      onPressed: _publishing ? null : _cancel,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
