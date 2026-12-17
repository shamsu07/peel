// Draws Peel's launch art with the app's own painter
// (lib/features/launch). Not part of the test suite; run it by hand after
// changing the wordmark or its size:
//
//   flutter test tool/render_launch_art_test.dart
//
// It writes the iOS launch image (light and dark, 1x to 3x) into
// ios/Runner/Assets.xcassets/LaunchWordmark.imageset, so the system launch
// screen matches the app's first frame. With
// --dart-define=FRAMES_DIR=<dir> it also renders the animation as frame
// strips over a stand-in Home, and the wordmark next to the brand PNG.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/core/design/tokens.dart';
import 'package:peel/core/widgets/die_cut_card.dart';
import 'package:peel/features/launch/peel_launch.dart';
import 'package:peel/features/launch/wordmark_sticker.dart';

const _imageset = 'ios/Runner/Assets.xcassets/LaunchWordmark.imageset';
const _framesDir = String.fromEnvironment('FRAMES_DIR');

/// The launch image, in points. Even sizes keep it on whole pixels.
const _launchSize = Size(240, 140);

void main() {
  testWidgets('iOS launch image', (tester) async {
    await tester.runAsync(() async {
      for (final dark in [false, true]) {
        for (final scale in [1, 2, 3]) {
          final image = await _draw(_launchSize * scale.toDouble(), (canvas) {
            _wordmark(
              canvas,
              _launchSize.center(Offset.zero),
              scale: scale.toDouble(),
              dark: dark,
            );
          });
          final suffix =
              '${dark ? '-dark' : ''}${scale == 1 ? '' : '@${scale}x'}';
          await _save(image, '$_imageset/LaunchWordmark$suffix.png');
        }
      }
    });
  });

  testWidgets('wordmark next to the brand PNG', (tester) async {
    if (_framesDir.isEmpty) return;
    await tester.runAsync(() async {
      await _compare(
        'assets/brand/3.0x/peel_logo.png',
        viewBox: WordmarkSticker.box,
        out: '$_framesDir/compare_peel_logo_3x.png',
        zoom: 3,
      );
      await _compare(
        '../design/brand/png/wordmark@3x.png',
        viewBox: const Rect.fromLTWH(-70, -350, 830, 480),
        out: '$_framesDir/compare_wordmark_3x.png',
        zoom: 0.5,
      );
    });
  });

  // Twelve frames across the whole launch, or ten across the end of the
  // peel and the reveal, which starts about 1.7 s in.
  final whole = [for (var i = 0; i < 12; i++) i * 192];
  const screen = Size(393, 852);
  final reveal = [
    for (final t in [-256, -176, -112, -48, 16, 80, 160, 256, 368, 496])
      1696 + t,
  ];
  final variants = {
    'ios_light': (ios: true, dark: false, times: whole),
    'ios_dark': (ios: true, dark: true, times: whole),
    'android_light': (ios: false, dark: false, times: whole),
    'android_dark': (ios: false, dark: true, times: whole),
    'reveal_light': (ios: true, dark: false, times: reveal),
    'reveal_dark': (ios: true, dark: true, times: reveal),
  };
  for (final MapEntry(key: name, value: v) in variants.entries) {
    testWidgets('frames $name', (tester) async {
      if (_framesDir.isEmpty) return;
      await _loadFont();
      tester.view.physicalSize = screen * 3;
      tester.view.devicePixelRatio = 3;
      tester.platformDispatcher.platformBrightnessTestValue = v.dark
          ? Brightness.dark
          : Brightness.light;
      PeelColors.dark = v.dark;
      addTearDown(() {
        tester.view.reset();
        tester.platformDispatcher.clearPlatformBrightnessTestValue();
        PeelColors.dark = false;
      });

      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: PeelLaunch(nativeWordmark: v.ios, child: const _StandInHome()),
        ),
      );
      // Pumped at 60 fps.
      final times = v.times;
      final frames = <ui.Image>[];
      var now = 0;
      for (final t in times) {
        while (now < t) {
          await tester.pump(const Duration(milliseconds: 16));
          now += 16;
        }
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(key),
        );
        final big = (await tester.runAsync(
          () => boundary.toImage(pixelRatio: 2),
        ))!;
        await tester.runAsync(
          () => _save(
            big,
            '$_framesDir/${name}_${t.toString().padLeft(4, '0')}ms.png',
          ),
        );
        frames.add(
          (await tester.runAsync(() => boundary.toImage(pixelRatio: 1)))!,
        );
      }
      await tester.runAsync(() async {
        const gap = 12.0;
        final w = frames.first.width.toDouble(), h = frames.first.height;
        final strip = await _draw(
          Size(frames.length * (w + gap) - gap, h.toDouble()),
          (canvas) {
            canvas.drawPaint(Paint()..color = const Color(0xFF7A7A80));
            for (final (i, f) in frames.indexed) {
              canvas.drawImage(f, Offset(i * (w + gap), 0), Paint());
            }
          },
        );
        await _save(strip, '$_framesDir/strip_$name.png');
      });
      await tester.pumpAndSettle();
    });
  }
}

/// The wordmark at rest with the centre of its box at [centre], at launch
/// size, drawn [scale] device pixels per point: exactly what the app's
/// first frame draws.
void _wordmark(
  Canvas canvas,
  Offset centre, {
  required double scale,
  required bool dark,
}) {
  const box = WordmarkSticker.box;
  _art(
    canvas,
    scale: scale * PeelLaunch.wordmarkWidth / box.width,
    origin:
        centre * scale -
        box.center * scale * PeelLaunch.wordmarkWidth / box.width,
    dark: dark,
  );
}

/// Draws the resting sticker the way the app does, [scale] device pixels
/// per wordmark unit with its (0, 0) at [origin], on an unscaled canvas.
void _art(
  Canvas canvas, {
  required double scale,
  required Offset origin,
  required bool dark,
}) {
  final art = WordmarkArt(scale: scale, origin: origin);
  canvas
    ..save()
    ..translate(origin.dx, origin.dy)
    ..scale(scale);
  art.paint(canvas, StickerPose.rest, dark: dark);
  canvas.restore();
}

/// The brand PNG, this painter's wordmark in the same frame, and their
/// difference (x4), on paper.
Future<void> _compare(
  String png, {
  required Rect viewBox,
  required String out,
  required double zoom,
}) async {
  final codec = await ui.instantiateImageCodec(await File(png).readAsBytes());
  final brand = (await codec.getNextFrame()).image;
  final size = Size(brand.width.toDouble(), brand.height.toDouble());
  final paper = PeelColors.paperOf(dark: false);

  final original = await _draw(size, (canvas) {
    canvas.drawColor(paper, BlendMode.src);
    canvas.drawImage(brand, Offset.zero, Paint());
  });
  final ours = await _draw(size, (canvas) {
    canvas.drawColor(paper, BlendMode.src);
    // SVG's preserveAspectRatio: xMidYMid meet.
    final unit = [
      size.width / viewBox.width,
      size.height / viewBox.height,
    ].reduce((a, b) => a < b ? a : b);
    _art(
      canvas,
      scale: unit,
      origin: size.center(Offset.zero) - viewBox.center * unit,
      dark: false,
    );
  });

  final a = await _rgba(original), b = await _rgba(ours);
  final diff = Uint8List(a.length);
  var total = 0, big = 0;
  for (var i = 0; i < a.length; i += 4) {
    var most = 0;
    for (var c = 0; c < 3; c++) {
      final d = (a[i + c] - b[i + c]).abs();
      total += d;
      if (d > most) most = d;
      diff[i + c] = 255 - (d * 4).clamp(0, 255);
    }
    if (most > 48) big++;
    diff[i + 3] = 255;
  }
  final pixels = a.length ~/ 4;
  // ignore: avoid_print
  print(
    '$png: mean difference ${(total / pixels / 3).toStringAsFixed(2)}/255, '
    '${(100 * big / pixels).toStringAsFixed(2)}% of pixels off by more than 48',
  );
  final diffImage = await _fromRgba(diff, brand.width, brand.height);

  const gap = 16.0;
  final w = size.width * zoom, h = size.height * zoom;
  final sheet = await _draw(Size(w * 3 + gap * 2, h), (canvas) {
    canvas.drawColor(const Color(0xFF7A7A80), BlendMode.src);
    final paint = Paint()..filterQuality = FilterQuality.medium;
    for (final (i, img) in [original, ours, diffImage].indexed) {
      canvas.drawImageRect(
        img,
        Offset.zero & size,
        Rect.fromLTWH(i * (w + gap), 0, w, h),
        paint,
      );
    }
  });
  await _save(sheet, out);
}

Future<ui.Image> _draw(Size size, void Function(Canvas) paint) {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder));
  return recorder.endRecording().toImage(size.width.ceil(), size.height.ceil());
}

Future<Uint8List> _rgba(ui.Image image) async =>
    (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!.buffer
        .asUint8List();

Future<ui.Image> _fromRgba(Uint8List pixels, int width, int height) {
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels,
    width,
    height,
    ui.PixelFormat.rgba8888,
    done.complete,
  );
  return done.future;
}

Future<void> _save(ui.Image image, String path) async {
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  await File(path).create(recursive: true);
  await File(path).writeAsBytes(png!.buffer.asUint8List());
}

Future<void> _loadFont() async {
  final loader = FontLoader('InterTight')
    ..addFont(rootBundle.load('assets/google_fonts/InterTight-ExtraBold.ttf'));
  await loader.load();
}

/// Roughly Home's first screen, to see the launch over.
class _StandInHome extends StatelessWidget {
  const _StandInHome();

  @override
  Widget build(BuildContext context) {
    TextStyle type(double size, {Color? color, double? height}) => TextStyle(
      fontFamily: 'InterTight',
      fontSize: size,
      fontWeight: FontWeight.w800,
      height: height,
      letterSpacing: -size * 0.045,
      color: color ?? PeelColors.ink,
    );
    Widget card(InkPair pair, String title, {double tilt = 0}) => DieCutCard(
      color: pair.fill,
      tiltDegrees: tilt,
      child: SizedBox(
        height: 120,
        child: Align(
          alignment: Alignment.bottomLeft,
          child: Text(title, style: type(26, color: pair.ink)),
        ),
      ),
    );
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: PeelColors.paper,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 70, 20, 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 95,
                height: 52,
                child: CustomPaint(painter: _SmallWordmark()),
              ),
              const SizedBox(height: 28),
              Text('Snap.\nPeel.\nSend.', style: type(72, height: 0.88)),
              const SizedBox(height: 28),
              Row(
                children: [
                  Expanded(child: card(PeelPairs.mint, 'Photo', tilt: -1)),
                  const SizedBox(width: 14),
                  Expanded(child: card(PeelPairs.bubblegum, 'Video', tilt: 1)),
                ],
              ),
              const SizedBox(height: 14),
              card(PeelPairs.butter, 'Stickers with sound'),
              const Spacer(),
              Text(
                'No sign-up. Your photos never leave your phone.',
                style: type(13.5, color: PeelColors.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SmallWordmark extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const box = WordmarkSticker.box;
    final scale = 3 * size.width / box.width;
    canvas
      ..save()
      ..scale(1 / 3);
    _art(
      canvas,
      scale: scale,
      origin: -box.topLeft * scale,
      dark: PeelColors.dark,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SmallWordmark old) => false;
}
