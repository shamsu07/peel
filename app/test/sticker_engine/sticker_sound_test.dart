import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:peel/sticker_engine/sticker_sound.dart';
import 'package:peel/sticker_engine/whatsapp_rules.dart';

/// A fake 20 ms Opus packet (TOC 0x78: hybrid, fullband, one frame).
Uint8List packet(int length, [int seed = 1]) => Uint8List.fromList([
  0x78,
  for (var i = 1; i < length; i++) (i * 31 + seed) & 0xFF,
]);

void main() {
  group('opusPacketSamples', () {
    test('reads frame size and count from the TOC byte', () {
      expect(opusPacketSamples(Uint8List.fromList([0x78, 0])), 960);
      expect(opusPacketSamples(Uint8List.fromList([0x08])), 960); // SILK 20
      expect(opusPacketSamples(Uint8List.fromList([0x18])), 2880); // SILK 60
      expect(opusPacketSamples(Uint8List.fromList([0xF8])), 960); // CELT 20
      expect(
        opusPacketSamples(Uint8List.fromList([0xF9, 0])),
        1920,
      ); // 2 frames
      expect(
        opusPacketSamples(Uint8List.fromList([0xE3, 3])),
        360,
      ); // 3 × 2.5 ms
      expect(opusPacketSamples(Uint8List(0)), isNull);
    });
  });

  group('writeOggOpus', () {
    test('makes a file WhatsApp accepts, with the exact length', () {
      // 1 s of sound: 312 lead-in + 48000 samples = 51 packets of 960.
      final ogg = writeOggOpus(
        packets: [for (var i = 0; i < 51; i++) packet(80, i)],
        preSkip: 312,
        sampleCount: 48000,
      );
      expect(isOggOpus(ogg), isTrue);
      expect(oggOpusDurationMs(ogg), 1000);
      expect(oggGranulesContinuous(ogg), isTrue);
      expect(checkStickerSound(ogg), isEmpty);
    });

    test('drops encoder padding past the end', () {
      final ogg = writeOggOpus(
        packets: [for (var i = 0; i < 20; i++) packet(60, i)],
        preSkip: 312,
        sampleCount: 4800, // 100 ms: needs 6 packets
      );
      expect(oggOpusDurationMs(ogg), 100);
      expect(checkStickerSound(ogg), isEmpty);
      expect(ogg.length, lessThan(27 * 6 + 20 * 60));
    });

    test('splits long sounds over pages and keeps granules continuous', () {
      final ogg = writeOggOpus(
        packets: [for (var i = 0; i < 460; i++) packet(300, i)],
        preSkip: 312,
        sampleCount: 9 * opusRate,
      );
      expect(oggGranulesContinuous(ogg), isTrue);
      expect(oggOpusDurationMs(ogg), 9000);
    });

    test('uses Ogg\'s CRC (checked against WhatsApp\'s sample sound)', () {
      final page = Uint8List.fromList([
        ...'OggS'.codeUnits,
        ...List.filled(23, 0),
        1,
        3,
        ...'abc'.codeUnits,
      ]);
      expect(oggCrc(page), 0xfbffd92f);
    });
  });

  group('checkStickerSound', () {
    test('rejects every truncation, including lacing and page boundaries', () {
      final ogg = writeOggOpus(
        packets: [for (var i = 0; i < 51; i++) packet(5, i)],
        preSkip: 312,
        sampleCount: opusRate,
      );
      expect(checkStickerSound(ogg), isEmpty);
      for (var end = 0; end < ogg.length; end++) {
        final cut = Uint8List.sublistView(ogg, 0, end);
        expect(checkStickerSound(cut), isNotEmpty, reason: 'cut at $end');
      }
      expect(checkStickerSound(Uint8List.fromList([...ogg, 0])), isNotEmpty);
    });

    test('refuses sounds over 10 seconds', () {
      final ogg = writeOggOpus(
        packets: [for (var i = 0; i < 530; i++) packet(20, i)],
        preSkip: 312,
        sampleCount: 10500 * opusRate ~/ 1000,
      );
      expect(checkStickerSound(ogg), contains(contains('over 10 s')));
    });

    test('refuses sounds over 256 KB', () {
      final ogg = writeOggOpus(
        packets: [for (var i = 0; i < 400; i++) packet(700, i)],
        preSkip: 312,
        sampleCount: 8 * opusRate,
      );
      expect(ogg.length, greaterThan(WhatsAppStickerRules.soundMaxBytes));
      expect(checkStickerSound(ogg), contains(contains('over 256 KB')));
    });

    test('refuses timestamp gaps', () {
      final ogg = writeOggOpus(
        packets: [for (var i = 0; i < 120; i++) packet(50, i)],
        preSkip: 312,
        sampleCount: 2 * opusRate,
      );
      // Push the first audio page's granule forward: a gap.
      final data = ByteData.sublistView(ogg);
      var offset = 0;
      for (var pageNo = 0; pageNo < 2; pageNo++) {
        offset +=
            27 +
            ogg[offset + 26] +
            ogg
                .sublist(offset + 27, offset + 27 + ogg[offset + 26])
                .fold<int>(0, (a, b) => a + b);
      }
      data.setInt64(
        offset + 6,
        data.getInt64(offset + 6, Endian.little) + 960,
        Endian.little,
      );
      expect(oggGranulesContinuous(ogg), isFalse);
      expect(checkStickerSound(ogg), contains(contains('gaps')));
    });

    test('refuses other formats', () {
      expect(
        checkStickerSound(Uint8List.fromList(List.filled(64, 1))),
        contains('Sound is not Ogg Opus'),
      );
    });
  });
}
