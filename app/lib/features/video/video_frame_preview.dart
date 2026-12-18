import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../create/drafts.dart';
import '../../sticker_engine/caption.dart';

/// The first frame as the sticker will look: your framing, with your text.
class VideoFramePreview extends StatelessWidget {
  const VideoFramePreview({
    super.key,
    required this.frame,
    required this.draft,
    this.showCaption = true,
  });

  final bool showCaption;

  final Uint8List? frame;
  final VideoDraft? draft;

  @override
  Widget build(BuildContext context) {
    final d = draft;
    final bytes = frame;
    if (d == null || bytes == null) return const SizedBox();
    return LayoutBuilder(
      builder: (context, box) {
        final inner = box.maxWidth;
        final w = d.info.width.toDouble();
        final h = d.info.height.toDouble();
        final scale = inner / (math.min(w, h) * d.crop.size);
        final vw = w * scale;
        final vh = h * scale;
        return Stack(
          children: [
            Positioned(
              left: -d.crop.left * vw,
              top: -d.crop.top * vh,
              width: vw,
              height: vh,
              child: Image.memory(
                bytes,
                fit: BoxFit.fill,
                gaplessPlayback: true,
              ),
            ),
            if (showCaption && d.caption != null)
              Positioned.fill(
                child: CustomPaint(painter: CaptionPainter(d.caption!)),
              ),
          ],
        );
      },
    );
  }
}
