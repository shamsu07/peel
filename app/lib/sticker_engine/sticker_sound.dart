/// Sticker sounds for WhatsApp packs.
///
/// WhatsApp takes one optional sound per sticker. Opus in an Ogg container is
/// what WhatsApp recommends: it plays the same way on Android and iPhone. The
/// phone's own encoder (Apple's on iPhone, MediaCodec on Android) makes the
/// Opus packets; this file wraps them in an Ogg file and checks the result
/// the way WhatsApp does before the sound goes into a pack.
library;

import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'whatsapp_rules.dart';

/// Opus always counts time at 48 kHz.
const opusRate = 48000;

/// How many 48 kHz samples one Opus packet holds (RFC 6716 §3.1), or null if
/// the packet is malformed.
int? opusPacketSamples(Uint8List packet) {
  if (packet.isEmpty) return null;
  final toc = packet[0];
  final config = toc >> 3;
  final int frame;
  if (config < 12) {
    frame = const [480, 960, 1920, 2880][config % 4];
  } else if (config < 16) {
    frame = const [480, 960][config % 2];
  } else {
    frame = const [120, 240, 480, 960][config % 4];
  }
  final int frames;
  switch (toc & 3) {
    case 0:
      frames = 1;
    case 1:
    case 2:
      frames = 2;
    default:
      if (packet.length < 2) return null;
      frames = packet[1] & 0x3F;
  }
  final samples = frame * frames;
  // A packet can't be longer than 120 ms.
  if (frames == 0 || samples > 5760) return null;
  return samples;
}

/// Wraps Opus [packets] in an Ogg Opus file (RFC 7845).
///
/// [preSkip] is the encoder's lead-in in 48 kHz samples, and [sampleCount]
/// the real length of the sound. Granule positions follow the packets one
/// by one, so they never have gaps (WhatsApp for iPhone rejects gaps), and
/// the last page trims the encoder's padding so the length is exact.
Uint8List writeOggOpus({
  required List<Uint8List> packets,
  required int preSkip,
  required int sampleCount,
  int channels = 1,
  int inputRate = opusRate,
  int serial = 0x5045454C, // "PEEL"
}) {
  if (packets.isEmpty) throw ArgumentError('No Opus packets');
  final out = BytesBuilder(copy: false);
  var sequence = 0;

  void page(List<Uint8List> pagePackets, int granule, int flags) {
    final lacing = <int>[];
    for (final p in pagePackets) {
      var left = p.length;
      while (left >= 255) {
        lacing.add(255);
        left -= 255;
      }
      lacing.add(left);
    }
    final bodyLength = pagePackets.fold<int>(0, (n, p) => n + p.length);
    final bytes = Uint8List(27 + lacing.length + bodyLength);
    final data = ByteData.sublistView(bytes);
    bytes.setAll(0, 'OggS'.codeUnits);
    bytes[4] = 0; // version
    bytes[5] = flags;
    data.setInt64(6, granule, Endian.little);
    data.setUint32(14, serial, Endian.little);
    data.setUint32(18, sequence++, Endian.little);
    bytes[26] = lacing.length;
    bytes.setAll(27, lacing);
    var offset = 27 + lacing.length;
    for (final p in pagePackets) {
      bytes.setAll(offset, p);
      offset += p.length;
    }
    data.setUint32(22, oggCrc(bytes), Endian.little);
    out.add(bytes);
  }

  // Identification header.
  final head = ByteData(19);
  final headBytes = head.buffer.asUint8List();
  headBytes.setAll(0, 'OpusHead'.codeUnits);
  head.setUint8(8, 1); // version
  head.setUint8(9, channels);
  head.setUint16(10, preSkip, Endian.little);
  head.setUint32(12, inputRate, Endian.little);
  head.setInt16(16, 0, Endian.little); // output gain
  head.setUint8(18, 0); // channel mapping family
  page([headBytes], 0, 0x02); // beginning of stream

  // Comment header: vendor "Peel", no comments.
  const vendor = 'Peel';
  final tags = ByteData(8 + 4 + vendor.length + 4);
  final tagBytes = tags.buffer.asUint8List();
  tagBytes.setAll(0, 'OpusTags'.codeUnits);
  tags.setUint32(8, vendor.length, Endian.little);
  tagBytes.setAll(12, vendor.codeUnits);
  tags.setUint32(12 + vendor.length, 0, Endian.little);
  page([tagBytes], 0, 0);

  // Audio pages: at most 50 packets (about a second) and 255 lacing values.
  final end = preSkip + sampleCount;
  var granule = 0;
  var pagePackets = <Uint8List>[];
  var lacingCount = 0;
  for (var i = 0; i < packets.length; i++) {
    final p = packets[i];
    final samples = opusPacketSamples(p);
    if (samples == null) throw ArgumentError('Bad Opus packet $i');
    final lacing = p.length ~/ 255 + 1;
    if (pagePackets.isNotEmpty &&
        (lacingCount + lacing > 255 || pagePackets.length >= 50)) {
      page(pagePackets, granule, 0);
      pagePackets = [];
      lacingCount = 0;
    }
    pagePackets.add(p);
    lacingCount += lacing;
    granule += samples;
    // Stop once the real sound is covered; the rest is encoder padding.
    if (granule >= end) break;
  }
  // The last page ends exactly at the sound's end (end trimming), but never
  // before the samples the earlier pages already covered.
  final lastStart =
      granule - pagePackets.fold<int>(0, (n, p) => n + opusPacketSamples(p)!);
  final last = end.clamp(lastStart + 1, granule);
  page(pagePackets, last, 0x04); // end of stream
  return out.toBytes();
}

/// Why WhatsApp would refuse [bytes] as a sticker sound; empty when it's
/// fine. Mirrors the checks in WhatsApp's sample apps (SoundData.swift,
/// StickerPackValidator.java). Peel only makes Ogg Opus sounds.
List<String> checkStickerSound(Uint8List bytes) {
  final problems = <String>[];
  if (bytes.isEmpty) return ['Sound is empty'];
  if (bytes.length > WhatsAppStickerRules.soundMaxBytes) {
    problems.add('Sound is ${bytes.length ~/ 1024} KB, over 256 KB');
  }
  if (!isOggOpus(bytes)) return [...problems, 'Sound is not Ogg Opus'];
  final ms = oggOpusDurationMs(bytes);
  if (ms == null || ms <= 0) {
    problems.add('Sound length can’t be read');
  } else if (ms > WhatsAppStickerRules.soundMaxDuration.inMilliseconds) {
    problems.add('Sound is ${ms.toStringAsFixed(0)} ms, over 10 s');
  }
  if (!oggGranulesContinuous(bytes)) {
    problems.add('Sound is incomplete or has gaps in its timestamps');
  }
  return problems;
}

/// An Ogg page whose first packet is the Opus identification header.
bool isOggOpus(Uint8List b) =>
    b.length >= 36 && _ascii(b, 0, 'OggS') && _ascii(b, 28, 'OpusHead');

/// Length of an Ogg Opus file: the last page's granule position less the
/// pre-skip, at 48 kHz (as WhatsApp measures it).
double? oggOpusDurationMs(Uint8List b) {
  if (b.length < 47) return null;
  final preSkip = b[38] | (b[39] << 8);
  for (var i = b.length - 27; i >= 0; i--) {
    if (_ascii(b, i, 'OggS')) {
      final granule = ByteData.sublistView(b).getInt64(i + 6, Endian.little);
      if (granule < 0 || granule <= preSkip) return null;
      return (granule - preSkip) * 1000 / opusRate;
    }
  }
  return null;
}

/// True when every audio page's granule position equals the samples of all
/// the packets before it (the last page may trim) and the stream ends
/// cleanly. Gaps make WhatsApp for iPhone refuse the sound.
bool oggGranulesContinuous(Uint8List b) {
  final data = ByteData.sublistView(b);
  var offset = 0;
  var headers = 0;
  var samples = 0;
  var pending = BytesBuilder(copy: false);
  while (offset + 27 <= b.length) {
    if (!_ascii(b, offset, 'OggS')) return false;
    final flags = b[offset + 5];
    final granule = data.getInt64(offset + 6, Endian.little);
    final count = b[offset + 26];
    var body = offset + 27 + count;
    // A partial page may end inside the lacing table itself.
    if (body > b.length) return false;
    var completed = false;
    for (var s = 0; s < count; s++) {
      final len = b[offset + 27 + s];
      if (body + len > b.length) return false;
      pending.add(Uint8List.sublistView(b, body, body + len));
      body += len;
      if (len < 255) {
        final packet = pending.takeBytes();
        pending = BytesBuilder(copy: false);
        completed = true;
        if (headers < 2) {
          headers++;
        } else {
          final n = opusPacketSamples(packet);
          if (n == null) return false;
          samples += n;
        }
      }
    }
    final isLast = flags & 0x04 != 0;
    if (completed && headers == 2 && granule != 0) {
      if (isLast ? granule > samples : granule != samples) return false;
    }
    if (isLast) {
      return body == b.length && pending.isEmpty && samples > 0 && granule > 0;
    }
    offset = body;
  }
  // An exact page boundary is still a truncation without the EOS flag.
  return false;
}

bool _ascii(Uint8List b, int at, String s) {
  if (at + s.length > b.length) return false;
  for (var i = 0; i < s.length; i++) {
    if (b[at + i] != s.codeUnitAt(i)) return false;
  }
  return true;
}

final _crcTable = List<int>.generate(256, (i) {
  var r = i << 24;
  for (var j = 0; j < 8; j++) {
    r = (r & 0x80000000) != 0 ? ((r << 1) ^ 0x04C11DB7) : (r << 1);
  }
  return r & 0xFFFFFFFF;
});

/// Ogg's CRC-32 (polynomial 0x04C11DB7, no reflection, starting at 0), over
/// the page with its CRC field set to zero.
@visibleForTesting
int oggCrc(Uint8List page) {
  var crc = 0;
  for (final byte in page) {
    crc = ((crc << 8) ^ _crcTable[((crc >> 24) & 0xFF) ^ byte]) & 0xFFFFFFFF;
  }
  return crc;
}
