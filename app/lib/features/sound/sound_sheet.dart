import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:just_audio/just_audio.dart';

import '../../core/audio.dart';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/pill_buttons.dart';
import '../../library/sticker_record.dart';

const _maxMs = 10000;

/// "Add a sound." (canvas: Add sound / Recording). Returns the chosen sound.
///
/// [clipLengthMs] is set for video stickers: a file's part starts out as
/// long as the clip. Recordings can run to 10 s either way; the video editor
/// fits the clip to the sound.
/// How the sheet opens: asking, or straight into recording or the file
/// picker (for "Record again" and "Pick a file").
enum SoundStart { choose, record, file }

Future<StickerSound?> showSoundSheet(
  BuildContext context, {
  StickerSound? current,
  int? clipLengthMs,
  SoundStart start = SoundStart.choose,
}) => showPeelSheet<StickerSound>(
  context,
  (_) => _SoundSheet(clipLengthMs: clipLengthMs, start: start),
);

enum _Mode { choose, ready, recording, paused, recorded, file }

class _SoundSheet extends StatefulWidget {
  const _SoundSheet({this.clipLengthMs, this.start = SoundStart.choose});

  final int? clipLengthMs;
  final SoundStart start;

  @override
  State<_SoundSheet> createState() => _SoundSheetState();
}

class _SoundSheetState extends State<_SoundSheet> {
  final _recorder = AudioRecorder();
  final _player = AudioPlayer();
  _Mode _mode = _Mode.choose;
  String? _message;

  // Recording.
  String? _recordingPath;
  final _levels = <double>[];
  StreamSubscription<Amplitude>? _ampSub;
  Timer? _timer;
  final _clock = Stopwatch(); // Stops while paused.
  int _recordedMs = 0;

  /// True while the recorder is starting or stopping, so quick taps can't
  /// start or stop it twice.
  bool _busy = false;

  int get _limitMs => _maxMs;

  // File.
  String? _filePath;
  String? _fileName;
  int _fileMs = 0;
  int _startMs = 0;
  late int _lengthMs = widget.clipLengthMs ?? 3000;

  // Playback of the recording or the chosen part of a file.
  bool _playing = false;
  int _playedMs = 0;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration>? _posSub;

  @override
  void initState() {
    super.initState();
    _stateSub = _player.playerStateStream.listen((s) {
      final playing =
          s.playing && s.processingState != ProcessingState.completed;
      if (mounted && playing != _playing) {
        setState(() {
          _playing = playing;
          if (!playing) _playedMs = 0;
        });
      }
    });
    _posSub = _player.positionStream.listen((p) {
      if (mounted && _playing) setState(() => _playedMs = p.inMilliseconds);
    });
    switch (widget.start) {
      case SoundStart.record:
        _mode = _Mode.ready;
        WidgetsBinding.instance.addPostFrameCallback((_) => _getReady());
      case SoundStart.file:
        WidgetsBinding.instance.addPostFrameCallback((_) => _pickFile());
      case SoundStart.choose:
        break;
    }
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _posSub?.cancel();
    _timer?.cancel();
    _ampSub?.cancel();
    _recorder.dispose();
    _player.dispose();
    super.dispose();
  }

  /// Opens the recorder without recording: the user taps Start when
  /// they're ready. Asks for the microphone now, so the system prompt
  /// never lands in the middle of a take.
  Future<void> _getReady() async {
    await _player.stop();
    final allowed = await _recorder.hasPermission();
    if (!mounted) return;
    setState(() {
      if (!allowed) {
        _mode = _Mode.choose;
        _message = 'Peel can’t use the microphone. Turn it on in Settings, or pick an audio file.';
        return;
      }
      _mode = _Mode.ready;
      _clock.reset();
      _recordedMs = 0;
      _levels.clear();
    });
  }

  Future<void> _startRecording() async {
    if (_mode != _Mode.ready || _busy) return;
    // Show the recording controls straight away; the clock only runs once
    // the microphone is actually listening.
    setState(() {
      _busy = true;
      _mode = _Mode.recording;
      _message = null;
    });
    try {
      await _player.stop();
      final dir = await getTemporaryDirectory();
      final path =
          '${dir.path}/voice_${DateTime.now().microsecondsSinceEpoch}.m4a';
      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc),
        path: path,
      );
      _recordingPath = path;
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _mode = _Mode.ready;
          _message = 'Couldn’t start recording. Please try again.';
        });
      }
      return;
    }
    _ampSub = _recorder
        .onAmplitudeChanged(const Duration(milliseconds: 100))
        .listen((a) {
          // The clock's tick repaints; this only collects levels.
          if (_mode == _Mode.recording) {
            _levels.add(((a.current + 45) / 45).clamp(0.08, 1.0));
          }
        });
    _clock
      ..reset()
      ..start();
    _startTicking();
    if (mounted) setState(() => _busy = false);
  }

  /// Repaints the timer and bars, and stops at the limit. Time comes from
  /// a stopwatch, so it stays exact however busy the phone is.
  void _startTicking() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      setState(
        () => _recordedMs = math.min(_clock.elapsedMilliseconds, _limitMs),
      );
      if (_clock.elapsedMilliseconds >= _limitMs) _stopRecording();
    });
  }

  Future<void> _pauseRecording() async {
    if (_mode != _Mode.recording || _busy) return;
    _clock.stop();
    _timer?.cancel();
    setState(() {
      _busy = true;
      _mode = _Mode.paused;
      _recordedMs = math.min(_clock.elapsedMilliseconds, _limitMs);
    });
    await _recorder.pause();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _resumeRecording() async {
    if (_mode != _Mode.paused || _busy) return;
    setState(() {
      _busy = true;
      _mode = _Mode.recording;
    });
    await _recorder.resume();
    _clock.start();
    _startTicking();
    if (mounted) setState(() => _busy = false);
  }

  /// Throws the take away and waits, ready to record again.
  Future<void> _discardRecording() async {
    if (_busy) return;
    _busy = true;
    _timer?.cancel();
    _clock
      ..stop()
      ..reset();
    await _ampSub?.cancel();
    await _recorder.cancel();
    await useSpeakerForPlayback();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _mode = _Mode.ready;
      _recordedMs = 0;
      _levels.clear();
    });
  }

  Future<void> _stopRecording() async {
    if (_mode != _Mode.recording && _mode != _Mode.paused) return;
    if (_busy) return;
    _busy = true;
    _timer?.cancel();
    _clock.stop();
    await _ampSub?.cancel();
    final path = await _recorder.stop();
    // Recording leaves iOS routing sound to the earpiece, which sounds
    // like silence. Switch back to normal playback through the speaker.
    await useSpeakerForPlayback();
    if (!mounted) return;
    final ms = math.min(_clock.elapsedMilliseconds, _limitMs);
    setState(() {
      _busy = false;
      if (path == null || ms < 300) {
        _mode = _Mode.ready;
        _recordedMs = 0;
        _levels.clear();
        _message = 'That was too short. Tap Start and talk a little longer.';
        return;
      }
      _recordedMs = ms;
      _recordingPath = path;
      _mode = _Mode.recorded;
    });
  }

  Future<void> _pickFile() async {
    final files = await FilePicker.pickFiles(type: FileType.audio);
    final file = files.singleOrNull;
    if (file?.path == null || !mounted) return;
    try {
      final d = await _player.setFilePath(file!.path!);
      final ms = d?.inMilliseconds ?? 0;
      if (ms < 300) throw StateError('too short');
      setState(() {
        _filePath = file.path;
        _fileName = file.name;
        _fileMs = ms;
        _startMs = 0;
        _lengthMs = math.min(widget.clipLengthMs ?? 3000, ms);
        _mode = _Mode.file;
        _message = null;
      });
    } catch (_) {
      setState(() => _message = 'That file can’t be played. Try another one.');
    }
  }

  /// Plays [path] from [startMs] for [lengthMs], or stops if playing.
  Future<void> _play(String path, int startMs, int lengthMs) async {
    if (_playing) {
      await _player.stop();
      return;
    }
    try {
      await useSpeakerForPlayback();
      await _player.setFilePath(path);
      await _player.setClip(
        start: Duration(milliseconds: startMs),
        end: Duration(milliseconds: startMs + lengthMs),
      );
      _player.play();
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Couldn’t play that sound. Try again.');
      }
    }
  }

  void _use(StickerSound sound) => Navigator.of(context).pop(sound);

  @override
  Widget build(BuildContext context) {
    return switch (_mode) {
      _Mode.choose => _choose(),
      _Mode.ready ||
      _Mode.recording ||
      _Mode.paused ||
      _Mode.recorded => _recordingView(),
      _Mode.file => _fileView(),
    };
  }

  Widget _choose() {
    return PeelSheet(
      title: 'Add a sound.',
      subtitle: 'Friends tap your sticker to hear it.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _SourceButton(
                  pair: PeelPairs.bubblegum,
                  icon: Icons.mic_rounded,
                  title: 'Record',
                  caption: 'Your voice',
                  onTap: _getReady,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _SourceButton(
                  pair: PeelPairs.sky,
                  icon: Icons.music_note_rounded,
                  title: 'Audio file',
                  caption: 'From your phone',
                  onTap: _pickFile,
                ),
              ),
            ],
          ),
          if (_message != null) ...[
            const SizedBox(height: 12),
            PeelNote(text: _message!, pair: PeelPairs.butter),
          ],
          const SizedBox(height: 14),
          Text(
            'Use sounds you’re allowed to share.',
            style: PeelType.caption(),
          ),
        ],
      ),
    );
  }

  Widget _recordingView() {
    final ready = _mode == _Mode.ready;
    final recording = _mode == _Mode.recording;
    final paused = _mode == _Mode.paused;
    final taking = recording || paused;
    final limit = _limitMs;
    const pair = PeelPairs.bubblegum;
    return PeelSheet(
      title: switch (_mode) {
        _Mode.ready => 'Record a sound.',
        _Mode.recording => 'Recording.',
        _Mode.paused => 'Paused.',
        _ => 'Sounds good.',
      },
      subtitle: switch (_mode) {
        _Mode.ready => 'Tap Start when you’re ready.',
        _Mode.recording => 'Up to ${limit ~/ 1000} s.',
        _Mode.paused => 'Carry on, or tap Done.',
        _ => 'Play it back. Not happy? Record again.',
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
            decoration: ShapeDecoration(
              color: pair.fill,
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(24),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '0:${(_recordedMs / 1000).toStringAsFixed(1).padLeft(4, '0')}',
                      style: PeelType.title(size: 52, color: pair.ink).copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const Spacer(),
                    if (taking) ...[
                      // A blinking red dot while recording; still when paused.
                      AnimatedOpacity(
                        duration: const Duration(milliseconds: 200),
                        opacity: recording && (_recordedMs ~/ 500).isOdd
                            ? 0.25
                            : 1,
                        child: Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: paused
                                ? pair.ink.withValues(alpha: 0.4)
                                : const Color(0xFFE5383B),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      'of ${limit ~/ 1000} s',
                      style: PeelType.caption(color: pair.ink)
                          .copyWith(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 52,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      for (var i = 0; i < 30; i++) ...[
                        Expanded(
                          child: FractionallySizedBox(
                            heightFactor: _barLevel(i),
                            child: DecoratedBox(
                              decoration: ShapeDecoration(
                                color: _barLit(i, limit)
                                    ? pair.ink
                                    : pair.ink.withValues(alpha: 0.22),
                                shape: RoundedSuperellipseBorder(
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (i < 29) const SizedBox(width: 3),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                ClipRSuperellipse(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: _recordedMs / limit,
                    minHeight: 6,
                    color: pair.ink,
                    backgroundColor: pair.ink.withValues(alpha: 0.18),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          // Recorder controls: one big button in the middle for the main
          // action, a smaller one each side; labels say what each does.
          if (ready)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _RoundControl(
                  big: true,
                  label: 'Start',
                  onTap: _busy ? null : _startRecording,
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: const BoxDecoration(
                      color: Color(0xFFE5383B),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            )
          else if (taking)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _RoundControl(
                  label: 'Start over',
                  icon: Icons.delete_rounded,
                  onTap: _busy ? null : _discardRecording,
                ),
                _RoundControl(
                  big: true,
                  label: recording ? 'Pause' : 'Resume',
                  onTap: _busy
                      ? null
                      : recording
                      ? _pauseRecording
                      : _resumeRecording,
                  child: recording
                      ? Icon(
                          Icons.pause_rounded,
                          color: PeelColors.surface,
                          size: 40,
                        )
                      : Container(
                          width: 26,
                          height: 26,
                          decoration: const BoxDecoration(
                            color: Color(0xFFE5383B),
                            shape: BoxShape.circle,
                          ),
                        ),
                ),
                _RoundControl(
                  label: 'Done',
                  icon: Icons.stop_rounded,
                  onTap: _busy ? null : _stopRecording,
                ),
              ],
            )
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _RoundControl(
                  label: 'Record again',
                  icon: Icons.mic_rounded,
                  onTap: _getReady,
                ),
                _RoundControl(
                  big: true,
                  label: _playing ? 'Stop' : 'Play',
                  onTap: () => _play(_recordingPath!, 0, _recordedMs),
                  child: Icon(
                    _playing ? Icons.stop_rounded : Icons.play_arrow_rounded,
                    color: PeelColors.surface,
                    size: 40,
                  ),
                ),
                // Keeps the big button centred.
                const SizedBox(width: 64),
              ],
            ),
          if (_message != null && ready) ...[
            const SizedBox(height: 12),
            PeelNote(text: _message!, pair: PeelPairs.butter),
          ],
          const SizedBox(height: 14),
          if (_mode == _Mode.recorded)
            PrimaryPillButton(
              label: 'Use this sound',
              onPressed: () => _use(
                StickerSound(
                  origin: SoundOrigin.recording,
                  path: _recordingPath,
                  startMs: 0,
                  durationMs: _recordedMs,
                  label: 'Your voice',
                ),
              ),
            )
          else
            Text(
              'Tip: keep it short and loud. It plays when friends tap the sticker.',
              textAlign: TextAlign.center,
              style: PeelType.caption(),
            ),
        ],
      ),
    );
  }

  double _barLevel(int i) {
    if (_levels.isEmpty) return 0.12;
    final step = math.max(1, (_levels.length / 30).ceil());
    final idx = i * step;
    if (idx >= _levels.length) return 0.12;
    return _levels[idx];
  }

  int _filledBars(int limit) => (_recordedMs / limit * 30).round();

  /// While recording, bars fill as you speak; while playing back, they
  /// light up as the sound plays.
  bool _barLit(int i, int limit) {
    if (_mode == _Mode.recorded && _playing && _recordedMs > 0) {
      return i < (_playedMs / _recordedMs * _filledBars(limit)).round();
    }
    return i < _filledBars(limit);
  }

  Widget _fileView() {
    final maxStart = math.max(0, _fileMs - _lengthMs);
    // A video's clip length is one of the choices, so the sound can match it.
    final lengths = {
      2000,
      3000,
      5000,
      10000,
      ?widget.clipLengthMs,
    }.where((l) => l <= _fileMs).toList()..sort();
    return PeelSheet(
      title: 'Add a sound.',
      subtitle: 'Pick the part you want.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: ShapeDecoration(
              color: PeelColors.paper,
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(22),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _fileName ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PeelType.label().copyWith(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _pickFile,
                      child: const Text('Change'),
                    ),
                  ],
                ),
                Row(
                  children: [
                    IconButton.filled(
                      tooltip: _playing ? 'Stop' : 'Play the chosen part',
                      onPressed: () => _play(_filePath!, _startMs, _lengthMs),
                      style: IconButton.styleFrom(
                        backgroundColor: PeelColors.ink,
                        fixedSize: const Size.square(48),
                      ),
                      icon: Icon(
                        _playing
                            ? Icons.stop_rounded
                            : Icons.play_arrow_rounded,
                        color: PeelColors.surface,
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        value: _startMs.toDouble().clamp(
                          0,
                          maxStart.toDouble(),
                        ),
                        max: math.max(1, maxStart).toDouble(),
                        activeColor: PeelColors.ink,
                        inactiveColor: PeelColors.hairline,
                        label: _range(),
                        semanticFormatterCallback: (_) => _range(),
                        onChanged: maxStart == 0
                            ? null
                            : (v) => setState(() => _startMs = v.round()),
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Slide to pick the best part',
                      style: PeelType.caption(),
                    ),
                    Text(
                      _range(),
                      style: PeelType.caption(color: PeelColors.ink)
                          .copyWith(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (lengths.isNotEmpty) ...[
            const SizedBox(height: 14),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 6,
              children: [
                Text(
                  'How long',
                  style: PeelType.caption().copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 8),
                for (final l in lengths) ...[
                  ChoiceChip(
                    label: Text(
                      l % 1000 == 0
                          ? '${l ~/ 1000} s'
                          : '${(l / 1000).toStringAsFixed(1)} s',
                    ),
                    selected: _lengthMs == l,
                    showCheckmark: false,
                    selectedColor: PeelColors.ink,
                    labelStyle: TextStyle(
                      color: _lengthMs == l
                          ? PeelColors.surface
                          : PeelColors.ink,
                      fontWeight: FontWeight.w700,
                    ),
                    onSelected: (_) => setState(() {
                      _lengthMs = l;
                      _startMs = math.min(_startMs, math.max(0, _fileMs - l));
                    }),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ],
          const SizedBox(height: 14),
          Text(
            'Use sounds you’re allowed to share.',
            style: PeelType.caption(),
          ),
          const SizedBox(height: 12),
          PrimaryPillButton(
            label: 'Use this sound',
            onPressed: () => _use(
              StickerSound(
                origin: SoundOrigin.file,
                path: _filePath,
                startMs: _startMs,
                durationMs: _lengthMs,
                label: _fileName,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _range() {
    String f(int ms) =>
        '${ms ~/ 60000}:${((ms ~/ 1000) % 60).toString().padLeft(2, '0')}';
    return '${f(_startMs)} – ${f(_startMs + _lengthMs)}';
  }
}

class _SourceButton extends StatelessWidget {
  const _SourceButton({
    required this.pair,
    required this.icon,
    required this.title,
    required this.caption,
    required this.onTap,
  });

  final InkPair pair;
  final IconData icon;
  final String title;
  final String caption;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: PeelColors.paper,
      shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(22)),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 84),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: pair.fill,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, color: pair.ink, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: PeelType.label().copyWith(fontSize: 16),
                      ),
                      Text(
                        caption,
                        style: PeelType.caption().copyWith(fontSize: 13),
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

/// A recorder button: a round control with its label underneath. [big]
/// is the main action (record, pause, play).
class _RoundControl extends StatelessWidget {
  const _RoundControl({
    required this.label,
    required this.onTap,
    this.icon,
    this.child,
    this.big = false,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final Widget? child;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final d = big ? 84.0 : 56.0;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 96,
          child: Column(
            children: [
              SizedBox(
                height: 84,
                child: Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: d,
                    height: d,
                    decoration: BoxDecoration(
                      color: big ? PeelColors.ink : PeelColors.paper,
                      shape: BoxShape.circle,
                      border: big
                          ? Border.all(color: PeelColors.surface, width: 5)
                          : null,
                      boxShadow: big ? PeelShadows.floating : null,
                    ),
                    child: Center(
                      child:
                          child ?? Icon(icon, color: PeelColors.ink, size: 24),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: PeelType.caption(color: PeelColors.ink)
                    .copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
