import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider/path_provider.dart';

import '../core/design/tokens.dart';
import '../core/design/typography.dart';
import '../sticker_engine/background.dart';
import '../sticker_engine/render.dart';
import '../sticker_engine/sticker_check.dart';
import '../sticker_engine/webp_encoder.dart';
import 'pack_store.dart';

/// The filler stickers that bring a pack up to WhatsApp's minimum of 3: the
/// PEEL sticker (from the app icon) and a "HI!" in the logo's colours.
///
/// The order matters: a pack takes only as many as it's missing, from the
/// front. One sticker of the user's gets both; two get just PEEL; three or
/// more get none.
class DrawnBonusSource implements BonusSource {
  DrawnBonusSource({this.encoder = const WebpEncoder()});

  final WebpEncoder encoder;
  final _cache = <StickerKind, Future<List<BonusSticker>>>{};

  static const _designs = [
    _BonusDesign(
      id: 'peel',
      emojis: ['👋', '😀'],
      alt: 'Colourful sticker with text that reads "PEEL" in English',
    ),
    _BonusDesign(
      id: 'hi',
      emojis: ['👋', '🙋'],
      alt: 'Colourful sticker with text that reads "HI!" in English',
    ),
  ];

  /// The PEEL sticker art, cut from the app icon's foreground.
  static const logoAsset = 'assets/brand/peel_sticker.png';

  // The logo's letter colours.
  static const _hiColours = [
    ui.Color(0xFFFF3EA5), // pink
    ui.Color(0xFFFF7A00), // orange
    ui.Color(0xFF31B248), // green
  ];

  @override
  Future<List<BonusSticker>> bonusFor(StickerKind kind) =>
      _cache[kind] ??= _make(kind);

  Future<List<BonusSticker>> _make(StickerKind kind) async {
    final cache = await _cacheDir();
    _Art? art;
    final out = <BonusSticker>[];
    for (final d in _designs) {
      final name =
          'bonus_${d.id}_${kind == StickerKind.still ? 'still' : 'moving'}.webp';
      final cached = cache == null ? null : File('${cache.path}/$name');
      Uint8List bytes;
      if (cached != null && await cached.exists()) {
        bytes = await cached.readAsBytes();
      } else {
        art ??= await _Art.load();
        bytes = kind == StickerKind.still
            ? await _still(d, art)
            : await _moving(d, art);
        if (cached != null) await cached.writeAsBytes(bytes, flush: true);
      }
      out.add(
        BonusSticker(
          fileName: name,
          bytes: bytes,
          emojis: d.emojis,
          accessibilityText: d.alt,
        ),
      );
    }
    return out;
  }

  /// Bonus stickers are made once and kept on disk (versioned folder, so a
  /// design change makes new ones). Null where there's no app folder (tests).
  static Future<Directory?> _cacheDir() async {
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory('${support.path}/bonus_v3');
      await dir.create(recursive: true);
      return dir;
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List> _still(_BonusDesign d, _Art art) async {
    final rgba = await renderRgba((c, s) => _paint(c, s, d, art, 0));
    return (await encodeStillInBackground(rgba)).bytes;
  }

  /// A gentle wiggle, 8 frames over 0.8 s. The first frame is the full
  /// sticker, as WhatsApp requires.
  Future<Uint8List> _moving(_BonusDesign d, _Art art) async {
    const frames = 8;
    final rgba = <Uint8List>[
      for (var i = 0; i < frames; i++)
        await renderRgba(
          (c, s) =>
              _paint(c, s, d, art, math.sin(i / frames * math.pi * 2) * 0.07),
        ),
    ];
    return _encodeOffThread(rgba);
  }

  static void _paint(
    ui.Canvas canvas,
    ui.Size size,
    _BonusDesign d,
    _Art art,
    double wiggle,
  ) {
    final center = size.center(ui.Offset.zero);
    canvas
      ..save()
      ..translate(center.dx, center.dy)
      ..rotate((d.id == 'hi' ? -0.1 : 0.04) + wiggle)
      ..translate(-center.dx, -center.dy);
    if (d.id == 'peel') {
      _paintLogo(canvas, size, art.logo);
    } else {
      _paintHi(canvas, size, art.family);
    }
    canvas.restore();
  }

  /// The icon art already has its white edge, shadow and peeled corner.
  static void _paintLogo(ui.Canvas canvas, ui.Size size, ui.Image logo) {
    final scale = math.min(
      (size.width - 40) / logo.width,
      (size.height - 40) / logo.height,
    );
    final w = logo.width * scale, h = logo.height * scale;
    canvas.drawImageRect(
      logo,
      ui.Rect.fromLTWH(0, 0, logo.width.toDouble(), logo.height.toDouble()),
      ui.Rect.fromCenter(
        center: size.center(ui.Offset.zero),
        width: w,
        height: h,
      ),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
  }

  /// "HI!" in rounded letters, one logo colour each, on a white die-cut
  /// edge with a soft shadow, like the PEEL sticker.
  static void _paintHi(ui.Canvas canvas, ui.Size size, String? family) {
    ui.Paragraph build(ui.Paint? Function(int letter) paintFor) {
      final b = ui.ParagraphBuilder(
        ui.ParagraphStyle(
          textAlign: ui.TextAlign.center,
          fontFamily: family,
          fontWeight: ui.FontWeight.w800,
          fontSize: 280,
          height: 1.0,
        ),
      );
      const text = 'HI!';
      for (var i = 0; i < text.length; i++) {
        b
          ..pushStyle(ui.TextStyle(foreground: paintFor(i)))
          ..addText(text[i])
          ..pop();
      }
      return b.build()..layout(ui.ParagraphConstraints(width: size.width));
    }

    ui.Paint edge(ui.Color colour, {double blur = 0}) {
      final p = ui.Paint()
        ..color = colour
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 56
        ..strokeJoin = ui.StrokeJoin.round
        ..strokeCap = ui.StrokeCap.round;
      if (blur > 0) {
        p.maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, blur);
      }
      return p;
    }

    final shadow = build((_) => edge(const ui.Color(0x33111113), blur: 12));
    final white = build((_) => edge(PeelColors.white));
    final letters = build((i) => ui.Paint()..color = _hiColours[i]);
    // The line box leaves room for descenders that "HI!" doesn't have, so
    // the letters sit a little lower than the box's centre.
    final at = ui.Offset(0, (size.height - letters.height) / 2 + 34);
    canvas
      ..drawParagraph(shadow, at + const ui.Offset(0, 10))
      ..drawParagraph(white, at)
      ..drawParagraph(letters, at);
  }
}

/// Drawing needs the UI thread; encoding doesn't, so it runs off it. A
/// function of its own, so the isolate's closure holds only the frames (not
/// the logo image, which can't be sent).
Future<Uint8List> _encodeOffThread(List<Uint8List> rgba) =>
    Isolate.run(() => encodeWiggle(rgba));

/// What the bonus stickers are drawn from.
class _Art {
  const _Art(this.logo, this.family);

  final ui.Image logo;

  /// Baloo 2 when brand fonts are on (the logo's rounded letters).
  final String? family;

  static Future<_Art> load() async {
    final data = await rootBundle.load(DrawnBonusSource.logoAsset);
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    final logo = (await codec.getNextFrame()).image;
    String? family;
    if (PeelType.useBrandFonts) {
      try {
        family = GoogleFonts.baloo2(fontWeight: ui.FontWeight.w800).fontFamily;
        await GoogleFonts.pendingFonts();
      } catch (_) {}
    }
    return _Art(logo, family);
  }
}

class _BonusDesign {
  const _BonusDesign({
    required this.id,
    required this.emojis,
    required this.alt,
  });

  final String id;
  final List<String> emojis;
  final String alt;
}

/// Encodes the 8 wiggle frames (100 ms each) as an animated WebP. Top-level
/// so it can run on a background isolate.
Uint8List encodeWiggle(List<Uint8List> frames) {
  const frameMs = 100;
  final writer = const WebpEncoder().startAnimation(
    512,
    512,
    const EncodeSettings(quality: 75),
  );
  try {
    for (var i = 0; i < frames.length; i++) {
      writer.addFrame(frames[i], i * frameMs);
    }
    return writer.finish(frames.length * frameMs);
  } catch (_) {
    writer.dispose();
    rethrow;
  }
}
