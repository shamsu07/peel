import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:peel/sticker_engine/compressor.dart';
import 'package:peel/sticker_engine/webp_encoder.dart';

/// Every frame of a moving sticker must be a whole picture of its own.
///
/// Frames that only patch part of the picture, or leave unchanged parts
/// see-through for the player to fill from the frame before, came out with
/// holes or blank in WhatsApp on Android (Dec 2026), and with holes in Peel.
void main() {
  test('every frame covers the whole sticker and replaces the last', () {
    // A mostly still video: a busy background that never changes and a small
    // square moving across it, squeezed hard like a long clip.
    const side = 512;
    Uint8List frameAt(int i) {
      final out = Uint8List(side * side * 4);
      for (var y = 0; y < side; y++) {
        for (var x = 0; x < side; x++) {
          final p = (y * side + x) * 4;
          final moving =
              x >= 200 + i * 6 && x < 260 + i * 6 && y >= 220 && y < 280;
          out[p] = moving ? 250 : (x * 7 + y * 3) & 0xff;
          out[p + 1] = moving ? 40 : (x ^ y) & 0xff;
          out[p + 2] = moving ? 40 : (y * 5) & 0xff;
          out[p + 3] = 255;
        }
      }
      return out;
    }

    final writer = const WebpEncoder().startAnimation(
      side,
      side,
      const EncodeSettings(quality: 30),
    );
    final plan = framePlan(const Duration(seconds: 4), 5);
    for (var i = 0; i < plan.timestampsMs.length; i++) {
      writer.addFrame(frameAt(i), plan.timestampsMs[i]);
    }
    final frames = _frames(writer.finish(plan.endMs));

    expect(frames, hasLength(greaterThan(10)));
    for (final f in frames) {
      expect((f.x, f.y, f.width, f.height), (0, 0, side, side));
      expect(f.blends, isFalse, reason: 'frame ${frames.indexOf(f)} blends');
    }
  });
}

typedef _Frame = ({int x, int y, int width, int height, bool blends});

/// The ANMF headers of an animated WebP.
List<_Frame> _frames(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  int u24(int at) => bytes[at] | bytes[at + 1] << 8 | bytes[at + 2] << 16;
  final frames = <_Frame>[];
  var offset = 12;
  while (offset + 8 <= bytes.length) {
    final tag = String.fromCharCodes(bytes, offset, offset + 4);
    final size = data.getUint32(offset + 4, Endian.little);
    final p = offset + 8;
    if (tag == 'ANMF') {
      frames.add((
        x: u24(p) * 2,
        y: u24(p + 3) * 2,
        width: u24(p + 6) + 1,
        height: u24(p + 9) + 1,
        // Bit 1 set means "do not blend".
        blends: bytes[p + 15] & 2 == 0,
      ));
    }
    offset = p + size + (size & 1);
  }
  return frames;
}
