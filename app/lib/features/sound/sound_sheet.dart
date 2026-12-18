import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show HapticFeedback, MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../app_state.dart';
import '../../core/audio.dart';
import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/pill_buttons.dart';
import '../../library/sticker_record.dart';
import 'preview_player.dart';
import 'sound_trimmer.dart';

const _maxMs = 10000;

/// How the sheet opens: asking, or straight into recording, the file
/// picker or the video picker (for "Record again", "Pick a file" and
/// "Use a video's sound").
enum SoundStart { choose, record, file, video }

/// "Add a sound." (canvas: Add sound / Recording). Returns the chosen sound.
///
/// Every sound, recorded or picked, ends in the trimmer, where the user
/// picks the part to use. Pass [current] to trim a chosen sound again.
///
/// [clipLengthMs] is set for video stickers: a file's part starts out as
/// long as the clip. Recordings can run to 10 s either way; the video editor
/// fits the clip to the sound.
Future<StickerSound?> showSoundSheet(
  BuildContext context, {
  StickerSound? current,
  int? clipLengthMs,
  SoundStart start = SoundStart.choose,
}) => showPeelSheet<StickerSound>(
  context,
  (_) =>
      _SoundSheet(current: current, clipLengthMs: clipLengthMs, start: start),
);

enum _Mode { choose, ready, recording, paused, trim }

/// Where the sound being trimmed came from.
enum _Source { recording, file, video }

class _SoundSheet extends ConsumerStatefulWidget {
  const _SoundSheet({
    this.current,
    this.clipLengthMs,
    this.start = SoundStart.choose,
  });

  final StickerSound? current;
  final int? clipLengthMs;
  final SoundStart start;

  @override
  ConsumerState<_SoundSheet> createState() => _SoundSheetState();
}

class _SoundSheetState extends ConsumerState<_SoundSheet> {
  AudioRecorder? _session;
  AudioRecorder get _recorder => _session ??= AudioRecorder();
  final _player = PreviewPlayer();
  _Mode _mode = _Mode.choose;
  String? _message;
  bool _microphoneDenied = false;
  late final AppLifecycleListener _lifecycle;

  /// What's happening while the sheet waits, e.g. getting a video's sound.
  String? _working;

  // Recording.
  final _levels = <double>[];
  StreamSubscription<Amplitude>? _ampSub;
  Timer? _timer;
  final _clock = Stopwatch(); // Stops while paused.
  int _recordedMs = 0;

  /// True while the recorder is starting or stopping, so quick taps can't
  /// start or stop it twice.
  bool _busy = false;

  int get _limitMs => _maxMs;

  // The sound being trimmed: a recording, an audio file or a video.
  _Source _source = _Source.recording;
  String? _filePath;
  String? _fileName;
  int _fileMs = 0;
  int _startMs = 0;
  int _lengthMs = 0;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_microphoneDenied) _getReady(request: false);
      },
    );
    switch (widget.start) {
      case SoundStart.record:
        WidgetsBinding.instance.addPostFrameCallback((_) => _getReady());
      case SoundStart.file:
        WidgetsBinding.instance.addPostFrameCallback((_) => _pickFile());
      case SoundStart.video:
        WidgetsBinding.instance.addPostFrameCallback((_) => _pickVideo());
      case SoundStart.choose:
        final current = widget.current;
        if (current?.path != null && current!.origin != SoundOrigin.original) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _openCurrent(current),
          );
        }
    }
  }

  /// Opens a chosen sound in the trimmer again, as it was set.
  Future<void> _openCurrent(StickerSound sound) => _loadSource(
    'Opening your sound…',
    'That sound isn’t on this phone any more. Record or pick it again.',
    () async {
      final d = await _player.durationFor(sound.path!);
      final ms = d?.inMilliseconds ?? 0;
      if (ms < 300) throw StateError('too short');
      if (!mounted) return;
      final source = switch (sound.origin) {
        SoundOrigin.recording => _Source.recording,
        SoundOrigin.video => _Source.video,
        _ => _Source.file,
      };
      _toTrim(
        source: source,
        path: sound.path!,
        name: sound.label ?? _defaultName(source),
        totalMs: ms,
        startMs: sound.startMs,
        lengthMs: sound.durationMs,
      );
    },
  );

  // Only one picker or permission request can own the player at a time.
  Future<void> _loadSource(
    String progress,
    String failure,
    Future<void> Function() load,
  ) async {
    if (!mounted || _working != null) return;
    setState(() {
      _working = progress;
      _message = null;
      _microphoneDenied = false;
    });
    try {
      await _player.stop();
      if (mounted) await load();
    } catch (_) {
      if (mounted) setState(() => _message = failure);
    } finally {
      if (mounted) setState(() => _working = null);
    }
  }

  static String _defaultName(_Source source) => switch (source) {
    _Source.recording => 'Your voice',
    _Source.video => 'Sound from a video',
    _Source.file => 'Your sound',
  };

  /// Shows the trimmer for a sound [totalMs] long. The part is kept inside
  /// the sound and between 0.5 and 10 s (or the whole sound, if shorter).
  void _toTrim({
    required _Source source,
    required String path,
    required String name,
    required int totalMs,
    required int startMs,
    required int lengthMs,
  }) {
    final (start, length) = fitPart(
      totalMs: totalMs,
      startMs: startMs,
      lengthMs: lengthMs,
    );
    setState(() {
      _source = source;
      _filePath = path;
      _fileName = name;
      _fileMs = totalMs;
      _startMs = start;
      _lengthMs = length;
      _mode = _Mode.trim;
      _message = null;
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _timer?.cancel();
    _ampSub?.cancel();
    _session?.dispose();
    _player.dispose();
    super.dispose();
  }

  /// Opens the recorder without recording: the user taps Start when
  /// they're ready. Asks for the microphone now, so the system prompt
  /// never lands in the middle of a take.
  Future<void> _getReady({bool request = true}) => _loadSource(
    'Checking the microphone…',
    'Couldn’t check the microphone. Try again or choose a file.',
    () async {
      final allowed = await _recorder.hasPermission(request: request);
      if (!mounted) return;
      setState(() {
        if (!allowed) {
          _mode = _Mode.choose;
          _microphoneDenied = true;
          _message =
              'Allow microphone access in Settings to record your voice.';
          return;
        }
        _mode = _Mode.ready;
        _clock.reset();
        _recordedMs = 0;
        _levels.clear();
      });
    },
  );

  Future<void> _openSettings() async {
    try {
      final opened = await const MethodChannel('peel/system')
          .invokeMethod<bool>('openAppSettings');
      if (opened == true) return;
    } catch (_) {
      // Some devices don't expose a shortcut to application settings.
    }
    if (!mounted) return;
    setState(() {
      _message =
          'In your phone’s Settings, find Peel and allow microphone access.';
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
      if (!mounted) return;
      final path =
          '${dir.path}/voice_${DateTime.now().microsecondsSinceEpoch}.m4a';
      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc),
        path: path,
      );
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
    if (!mounted) return;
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
      _message = null;
      _recordedMs = math.min(_clock.elapsedMilliseconds, _limitMs);
    });
    try {
      await _recorder.pause();
    } catch (_) {
      if (!mounted) return;
      _mode = _Mode.recording;
      _message = 'Couldn’t pause. Tap Done to finish.';
      _clock.start();
      _startTicking();
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _resumeRecording() async {
    if (_mode != _Mode.paused || _busy) return;
    setState(() {
      _busy = true;
      _mode = _Mode.recording;
      _message = null;
    });
    try {
      await _recorder.resume();
      if (!mounted) return;
      _clock.start();
      _startTicking();
    } catch (_) {
      if (!mounted) return;
      _mode = _Mode.paused;
      _message = 'Couldn’t resume. Tap Done to keep this take.';
    }
    if (mounted) setState(() => _busy = false);
  }

  // A failed native stop/cancel can leave the microphone active. Dispose
  // that recorder rather than letting the next take reuse a broken session.
  Future<void> _recordingFailed() async {
    final session = _session;
    _session = null;
    try {
      await session?.dispose();
    } finally {
      await useSpeakerForPlayback();
      if (mounted) {
        setState(() {
          _busy = false;
          _mode = _Mode.ready;
          _levels.clear();
          _recordedMs = 0;
          _message = 'Couldn’t finish recording. Tap Start to try again.';
        });
      }
    }
  }

  /// Throws the take away and waits, ready to record again.
  Future<void> _discardRecording() async {
    if (_busy) return;
    setState(() => _busy = true);
    _timer?.cancel();
    _clock
      ..stop()
      ..reset();
    try {
      await _ampSub?.cancel();
      if (!mounted) return;
      await _recorder.cancel();
    } catch (_) {
      return _recordingFailed();
    }
    await useSpeakerForPlayback();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _mode = _Mode.ready;
      _recordedMs = 0;
      _levels.clear();
      _message = null;
    });
  }

  Future<void> _stopRecording() async {
    if (_mode != _Mode.recording && _mode != _Mode.paused) return;
    if (_busy) return;
    setState(() => _busy = true);
    _timer?.cancel();
    _clock.stop();
    final String? path;
    try {
      await _ampSub?.cancel();
      if (!mounted) return;
      path = await _recorder.stop();
    } catch (_) {
      return _recordingFailed();
    }
    // Recording leaves iOS routing sound to the earpiece, which sounds
    // like silence. Switch back to normal playback through the speaker.
    await useSpeakerForPlayback();
    if (!mounted) return;
    final ms = math.min(_clock.elapsedMilliseconds, _limitMs);
    if (path == null || ms < 300) {
      setState(() {
        _busy = false;
        _mode = _Mode.ready;
        _recordedMs = 0;
        _levels.clear();
        _message = path == null
            ? 'Couldn’t finish recording. Tap Start to try again.'
            : 'That was too short. Tap Start and talk a little longer.';
      });
      return;
    }
    // The file's own length is exact; the stopwatch is close.
    var total = ms;
    try {
      final d = await _player.durationFor(path);
      if (d != null && d.inMilliseconds >= 300) total = d.inMilliseconds;
    } catch (_) {}
    if (!mounted) return;
    _busy = false;
    _recordedMs = total;
    _toTrim(
      source: _Source.recording,
      path: path,
      name: 'Your voice',
      totalMs: total,
      startMs: 0,
      lengthMs: total,
    );
  }

  Future<void> _pickFile() => _loadSource(
    'Opening the audio file…',
    'Couldn’t open that sound. Try another audio file.',
    () async {
      final files = await FilePicker.pickFiles(type: FileType.audio);
      final file = files.singleOrNull;
      if (file?.path == null || !mounted) return;
      final d = await _player.durationFor(file!.path!);
      final ms = d?.inMilliseconds ?? 0;
      if (ms < 300) throw StateError('too short');
      if (!mounted) return;
      _levels.clear();
      _toTrim(
        source: _Source.file,
        path: file.path!,
        name: file.name,
        totalMs: ms,
        startMs: 0,
        lengthMs: widget.clipLengthMs ?? _maxMs,
      );
    },
  );

  /// Extract audio once so playback and export don't reopen a large video.
  Future<void> _pickVideo() => _loadSource('Getting the sound from your video…', 'Couldn’t get that video’s sound. Try another one.', () async {
    final picked = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (picked == null || !mounted) return;
    final dir = await getTemporaryDirectory();
    if (!mounted) return;
    final out =
        '${dir.path}/voice_video_${DateTime.now().microsecondsSinceEpoch}.m4a';
    final native = ref.read(nativeProvider);
    final info = await native.videoInfo(picked.path);
    final ms = info.hasAudio
        ? await native.extractAudio(picked.path, out, videoSoundMaxMs)
        : 0;
    if (!mounted) return;
    if (ms <= 0) {
      setState(() {
        _message = 'That video has no sound. Try another one.';
      });
      return;
    }
    if (ms < 300) throw StateError('too short');
    // The file's own length, as the player sees it, is what's trimmed.
    final d = await _player.durationFor(out);
    final total = math.min(d?.inMilliseconds ?? ms, ms);
    if (!mounted) return;
    _levels.clear();
    _toTrim(
      source: _Source.video,
      path: out,
      name: info.durationMs > videoSoundMaxMs
          ? 'Sound from a video (first 10 min)'
          : 'Sound from a video',
      totalMs: total,
      startMs: 0,
      lengthMs: widget.clipLengthMs ?? _maxMs,
    );
  });

  Future<void> _play() async {
    if (_message != null) setState(() => _message = null);
    try {
      await _player.toggle(_filePath!, _startMs, _lengthMs);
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
      _Mode.ready || _Mode.recording || _Mode.paused => _recordingView(),
      _Mode.trim => _trimView(),
    };
  }

  Widget _choose() {
    return PeelSheet(
      key: const ValueKey(_Mode.choose),
      title: 'Add a sound.',
      subtitle: 'Friends tap your sticker to hear it.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_working != null || _message != null) ...[
            Semantics(
              liveRegion: true,
              child: _working != null
                  ? _Working(text: _working!)
                  : PeelNote(
                      text: _message!,
                      pair: PeelPairs.butter,
                      action: _microphoneDenied
                          ? SecondaryPillButton(
                              label: 'Open Settings',
                              onPressed: _openSettings,
                            )
                          : null,
                    ),
            ),
            const SizedBox(height: 12),
          ],
          _SourceButton(
            pair: PeelPairs.bubblegum,
            icon: Icons.mic_rounded,
            title: 'Record',
            caption: 'Up to 10 seconds',
            onTap: _working == null ? _getReady : null,
          ),
          const SizedBox(height: 10),
          _SourceButton(
            pair: PeelPairs.sky,
            icon: Icons.music_note_rounded,
            title: 'Audio file',
            caption: 'Choose a clip from your phone',
            onTap: _working == null ? _pickFile : null,
          ),
          const SizedBox(height: 10),
          _SourceButton(
            pair: PeelPairs.mint,
            icon: Icons.movie_rounded,
            title: 'From a video',
            caption: 'Keep just the sound',
            onTap: _working == null ? _pickVideo : null,
          ),
          const SizedBox(height: 14),
          Text(
            'Use sounds you’re allowed to share.',
            textAlign: TextAlign.center,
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
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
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
        _Mode.ready => 'Tap Start, then talk for up to 10 seconds.',
        _Mode.recording => 'Tap Done to listen and trim.',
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
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          clock(_recordedMs),
                          style: PeelType.title(size: 52, color: pair.ink)
                              .copyWith(
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (taking) ...[
                      // A blinking red dot while recording; still when paused.
                      AnimatedOpacity(
                        duration: const Duration(milliseconds: 200),
                        opacity:
                            recording &&
                                !reduceMotion &&
                                (_recordedMs ~/ 500).isOdd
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
                      style: PeelType.button(color: pair.ink)
                          .copyWith(fontSize: 14),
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
            Center(
              child: _RoundControl(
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
            )
          else if (taking)
            Wrap(
              alignment: WrapAlignment.spaceEvenly,
              runSpacing: 8,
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
            ),
          if (_message != null) ...[
            const SizedBox(height: 12),
            PeelNote(text: _message!, pair: PeelPairs.butter),
          ],
        ],
      ),
    );
  }

  // Keep each level in the same time slot as the recording grows. Sampling
  // every nth point used to make the waveform jump backwards every 3 s.
  double _barLevel(int i) {
    final start = (i * _limitMs / 3000).floor();
    final end = math.min(_levels.length, ((i + 1) * _limitMs / 3000).ceil());
    var peak = 0.12;
    for (var sample = start; sample < end; sample++) {
      peak = math.max(peak, _levels[sample]);
    }
    return peak;
  }

  int _filledBars(int limit) => (_recordedMs / limit * 30).round();

  /// Bars fill as you speak.
  bool _barLit(int i, int limit) => i < _filledBars(limit);

  Widget _trimView() {
    final recording = _source == _Source.recording;
    // Shortcuts: the clip's length (so the sound matches it), a few common
    // lengths, and the whole sound when it's 10 s or less.
    final lengths =
        {
              2000,
              3000,
              5000,
              10000,
              ?widget.clipLengthMs,
              if (_fileMs <= _maxMs) _fileMs,
            }
            .where((l) => l <= _fileMs && l <= _maxMs && l >= _minPartMs)
            .toList()
          ..sort();
    final title = recording ? 'Trim your sound.' : 'Pick the part.';
    final pair = switch (_source) {
      _Source.recording => PeelPairs.bubblegum,
      _Source.video => PeelPairs.mint,
      _Source.file => PeelPairs.sky,
    };

    return PeelSheet(
      key: const ValueKey(_Mode.trim),
      title: title,
      subtitle: 'Drag the ends to trim or the middle to move.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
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
                    ValueListenableBuilder(
                      valueListenable: _player,
                      builder: (_, playing, _) => IconButton.filled(
                        tooltip: playing ? 'Stop' : 'Play the chosen part',
                        onPressed: _working == null ? _play : null,
                        style: IconButton.styleFrom(
                          backgroundColor: pair.fill,
                          foregroundColor: pair.ink,
                          fixedSize: const Size.square(48),
                        ),
                        icon: Icon(
                          playing
                              ? Icons.stop_rounded
                              : Icons.play_arrow_rounded,
                          size: 28,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _fileName ?? '',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: PeelType.button(color: PeelColors.ink)
                            .copyWith(fontSize: 15),
                      ),
                    ),
                    IconButton(
                      tooltip: recording ? 'Record again' : 'Change sound',
                      onPressed: _working != null
                          ? null
                          : switch (_source) {
                              _Source.recording => _getReady,
                              _Source.video => _pickVideo,
                              _Source.file => _pickFile,
                            },
                      icon: Icon(
                        recording
                            ? Icons.mic_rounded
                            : Icons.swap_horiz_rounded,
                        color: PeelColors.ink,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ValueListenableBuilder(
                  valueListenable: _player,
                  builder: (_, playing, _) => StreamBuilder<Duration>(
                    stream: playing ? _player.positions : null,
                    builder: (_, position) => SoundTrimmer(
                      totalMs: _fileMs,
                      startMs: _startMs,
                      lengthMs: _lengthMs,
                      minMs: _minPartMs,
                      maxMs: _maxMs,
                      levels: recording ? _levels : const [],
                      playheadMs: playing
                          ? _startMs + (position.data?.inMilliseconds ?? 0)
                          : null,
                      onDragStart: _player.stop,
                      onChanged: (start, length) => setState(() {
                        _startMs = start;
                        _lengthMs = length;
                      }),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (lengths.length > 1) ...[
            const SizedBox(height: 14),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final l in lengths)
                  ChoiceChip(
                    label: Text(
                      l == widget.clipLengthMs
                          ? 'Clip ${_secondsLabel(l)}'
                          : l == _fileMs
                          ? 'All ${_secondsLabel(l)}'
                          : _secondsLabel(l),
                    ),
                    selected: _lengthMs == l,
                    showCheckmark: false,
                    selectedColor: PeelColors.ink,
                    shape: const StadiumBorder(),
                    backgroundColor: PeelColors.paper,
                    side: BorderSide.none,
                    labelStyle: PeelType.button(
                      color: _lengthMs == l
                          ? PeelColors.surface
                          : PeelColors.ink,
                    ).copyWith(fontSize: 14),
                    onSelected: (_) {
                      if (_lengthMs == l) return;
                      HapticFeedback.selectionClick();
                      _player.stop();
                      final (start, length) = fitPart(
                        totalMs: _fileMs,
                        startMs: _startMs,
                        lengthMs: l,
                      );
                      setState(() {
                        _startMs = start;
                        _lengthMs = length;
                      });
                    },
                  ),
              ],
            ),
          ],
          if (_working != null) ...[
            const SizedBox(height: 12),
            _Working(text: _working!),
          ] else if (_message != null) ...[
            const SizedBox(height: 12),
            PeelNote(text: _message!, pair: PeelPairs.butter),
          ],
          const SizedBox(height: 14),
          if (!recording) ...[
            Text(
              'Use sounds you’re allowed to share.',
              style: PeelType.caption(),
            ),
            const SizedBox(height: 12),
          ],
          PrimaryPillButton(
            label: 'Use this sound',
            onPressed: _working != null
                ? null
                : () async {
                    await _player.stop();
                    if (!mounted || ModalRoute.of(context)?.isCurrent != true) {
                      return;
                    }
                    _use(
                      StickerSound(
                        origin: switch (_source) {
                          _Source.recording => SoundOrigin.recording,
                          _Source.video => SoundOrigin.video,
                          _Source.file => SoundOrigin.file,
                        },
                        path: _filePath,
                        startMs: _startMs,
                        durationMs: _lengthMs,
                        label: _fileName,
                      ),
                    );
                  },
          ),
        ],
      ),
    );
  }
}

/// The shortest part a sound can be trimmed to.
const _minPartMs = 500;

/// How much of a video's sound is taken: its first 10 minutes.
const videoSoundMaxMs = 10 * 60 * 1000;

/// A spinner and what Peel is doing.
class _Working extends StatelessWidget {
  const _Working({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            color: PeelColors.ink,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(text, style: PeelType.body(color: PeelColors.ink)),
        ),
      ],
    );
  }
}

String _secondsLabel(int ms) =>
    ms % 1000 == 0 ? '${ms ~/ 1000} s' : '${(ms / 1000).toStringAsFixed(1)} s';

/// Keeps a part of a sound [totalMs] long inside it, and between 0.5 s and
/// 10 s long (or the whole sound, when that's shorter than 0.5 s).
(int, int) fitPart({
  required int totalMs,
  required int startMs,
  required int lengthMs,
}) {
  final total = math.max(1, totalMs);
  final length = lengthMs
      .clamp(math.min(_minPartMs, total), math.min(_maxMs, total))
      .toInt();
  return (startMs.clamp(0, total - length).toInt(), length);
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
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: PeelColors.paper,
      shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(22)),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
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
                      Text(title, style: PeelType.label()),
                      Text(
                        caption,
                        style: PeelType.caption().copyWith(fontSize: 13),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: PeelColors.muted),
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
      onTap: onTap,
      enabled: onTap != null,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 90),
          child: Column(
            children: [
              SizedBox(
                height: 84,
                child: Center(
                  widthFactor: 1,
                  child: Container(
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
                textAlign: TextAlign.center,
                style: PeelType.button(color: PeelColors.ink)
                    .copyWith(fontSize: 14),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
