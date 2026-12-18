import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../../core/audio.dart';

/// One short preview, shared by the trimmer and the sound badge. [value]
/// turns on immediately, so even a second tap during loading cancels playback.
class PreviewPlayer extends ValueNotifier<bool> {
  PreviewPlayer() : super(false);

  final _player = AudioPlayer();
  int _request = 0;

  Future<Duration?> durationFor(String path) => _player.setFilePath(path);

  late final positions = _player.createPositionStream(
    minPeriod: const Duration(milliseconds: 16),
    maxPeriod: const Duration(milliseconds: 50),
  );

  Future<void> stop() async {
    if (!value) return;
    _request++;
    value = false;
    await _player.stop();
  }

  Future<void> toggle(String path, int startMs, int lengthMs) async {
    if (value) return stop();
    final request = ++_request;
    value = true;
    try {
      await useSpeakerForPlayback();
      if (request != _request) return;
      await _player.setFilePath(path);
      if (request != _request) return;
      await _player.setClip(
        start: Duration(milliseconds: startMs),
        end: Duration(milliseconds: startMs + lengthMs),
      );
      if (request != _request) return;
      await _player.play();
      // just_audio leaves playing=true at the end of a clip. Pause before
      // changing sources, or the next file can play before its trim is set.
      if (request == _request) await _player.pause();
    } catch (_) {
      // A new preview, cancellation or disposal can interrupt setFilePath.
      if (request == _request) rethrow;
    } finally {
      if (request == _request) value = false;
    }
  }

  @override
  void dispose() {
    _request++;
    _player.dispose();
    super.dispose();
  }
}
