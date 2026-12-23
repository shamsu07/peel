import 'package:flutter_test/flutter_test.dart';
import 'package:peel/create/drafts.dart';
import 'package:peel/library/sticker_record.dart';
import 'package:peel_native/peel_native.dart';

VideoDraft draft({int videoMs = 20000, int start = 2000, int length = 6000}) =>
    VideoDraft(
      path: 'clip.mp4',
      info: VideoInfo(
        durationMs: videoMs,
        width: 1080,
        height: 1920,
        hasAudio: true,
      ),
      startMs: start,
      lengthMs: length,
      crop: SquareCrop(left: 0, top: 0, size: 1),
    );

StickerSound voice(int ms) => StickerSound(
  origin: SoundOrigin.recording,
  path: 'voice.m4a',
  startMs: 0,
  durationMs: ms,
);

VideoDraft withSound(VideoDraft d, int ms) =>
    d.copyWith(soundMode: VideoSoundMode.replace, newSound: voice(ms));

void main() {
  test('a shorter sound shortens the clip to match', () {
    final d = withSound(draft(), 3200).fittedToSound();
    expect((d.startMs, d.lengthMs), (2000, 3200));
    expect(d.sound!.durationMs, 3200);
    expect(d.clipLoopsUnderSound, isFalse);
  });

  test('a longer sound lengthens the clip, starting earlier if needed', () {
    final d = withSound(
      draft(videoMs: 9000, start: 5000),
      8000,
    ).fittedToSound();
    expect((d.startMs, d.lengthMs), (1000, 8000));
    expect(d.sound!.durationMs, 8000);
  });

  test('a sound longer than the whole video plays on as the clip loops', () {
    final d = withSound(
      draft(videoMs: 3000, start: 0, length: 3000),
      7000,
    ).fittedToSound();
    expect((d.startMs, d.lengthMs), (0, 3000));
    expect(d.sound!.durationMs, 7000, reason: 'the whole sound is kept');
    expect(d.clipLoopsUnderSound, isTrue);
  });

  test('sounds and clips stay within 10 seconds', () {
    final d = withSound(draft(videoMs: 60000), 15000).fittedToSound();
    expect(d.lengthMs, 10000);
    expect(d.sound!.durationMs, 10000);
  });

  test('a very short sound still leaves a usable clip', () {
    final d = withSound(draft(), 200).fittedToSound();
    expect(d.lengthMs, VideoDraft.minClipMs);
  });

  test('with fitting off a short sound never plays past its selected end', () {
    final d = draft().copyWith(
      soundMode: VideoSoundMode.replace,
      newSound: const StickerSound(
        origin: SoundOrigin.file,
        startMs: 3200,
        durationMs: 1000,
      ),
      fitToSound: false,
    );
    expect(d.lengthMs, 6000);
    expect(d.soundMs, 1000);
    expect(d.sound!.startMs + d.sound!.durationMs, 4200);
    expect(d.clipLoopsUnderSound, isFalse);
  });

  test('with fitting off, the sound is cut to the clip', () {
    final d = withSound(draft(), 9000).copyWith(fitToSound: false);
    expect(d.lengthMs, 6000);
    expect(d.sound!.durationMs, 6000);
  });
}
