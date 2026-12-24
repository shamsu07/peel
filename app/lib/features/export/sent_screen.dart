import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/design/whatsapp_colors.dart';
import '../../core/routing/routes.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/pill_buttons.dart';
import '../../sticker_engine/sticker_check.dart';
import '../../whatsapp/whatsapp_bridge.dart';
import 'export_layout.dart';
import 'sticker_actions.dart';
import 'sticker_image.dart';

/// iOS only reports a handoff. Android can confirm the add.
class SentScreen extends ConsumerStatefulWidget {
  const SentScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<SentScreen> createState() => _SentScreenState();
}

class _SentScreenState extends ConsumerState<SentScreen> {
  WhatsAppStatus? _status;
  String? _packName;

  @override
  void initState() {
    super.initState();
    _checkBusiness();
    _loadPackName();
  }

  Future<void> _loadPackName() async {
    final record = findSticker(ref, widget.id);
    if (record == null) return;
    final pack = await (await ref.read(exporterProvider.future)).packOf(record);
    if (mounted && pack != null) setState(() => _packName = pack.name);
  }

  Future<void> _checkBusiness() async {
    if (!Platform.isAndroid) return;
    final record = findSticker(ref, widget.id);
    try {
      final status = await ref
          .read(bridgeProvider)
          .status(identifier: record?.packIdentifier);
      if (mounted) setState(() => _status = status);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final record = (ref.watch(libraryProvider).value ?? const [])
        .where((r) => r.id == widget.id)
        .firstOrNull;
    if (record == null) return const Scaffold(body: SizedBox());
    final packName =
        _packName ??
        (record.kind == StickerKind.still
            ? 'My Stickers'
            : 'My Video Stickers');
    final status = _status;
    final offerBusiness =
        status != null &&
        status.businessInstalled &&
        status.businessHasPack == false;

    final handoff = Theme.of(context).platform == TargetPlatform.iOS;
    // Leave the labels intact before stacking the secondary actions.
    final scale = MediaQuery.textScalerOf(context).scale(15) / 15;
    final iconsFit =
        MediaQuery.sizeOf(context).width - 2 * PeelSpace.gutter >=
        114 + 224 * scale;
    return ExportLayout(
      heading: PeelHeader(close: true, onBack: () => context.go(Routes.home)),
      content: ExportResult(
        sticker: (size) => StickerImage(record, size: size, animate: true),
        animate: true,
        frame: (sticker) => _ChatPreview(child: sticker),
        title: handoff ? 'Sent to WhatsApp' : 'Added to WhatsApp',
        detail: Text.rich(
          TextSpan(
            text: handoff ? 'Save ' : 'Find ',
            children: [
              TextSpan(
                text: packName,
                style: TextStyle(
                  color: PeelColors.ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
              TextSpan(
                text: handoff ? ' in WhatsApp.' : ' in the sticker tray.',
              ),
            ],
          ),
          textAlign: TextAlign.center,
          style: PeelType.body(),
        ),
      ),
      actions: Column(
        children: [
          if (offerBusiness) ...[
            SecondaryPillButton(
              label: 'Add to WhatsApp Business',
              leading: const Icon(Icons.add_rounded, size: 20),
              onPressed: () => sendToWhatsApp(
                context,
                ref,
                record,
                openSentScreen: false,
                again: true,
              ),
            ),
            const SizedBox(height: 10),
          ],
          ExportActionPair(
            equalWidths: true,
            first: SecondaryPillButton(
              label: 'Open WhatsApp',
              leading: iconsFit
                  ? const Icon(Icons.open_in_new_rounded, size: 18)
                  : null,
              onPressed: () => openWhatsApp(context, ref),
            ),
            second: SecondaryPillButton(
              label: 'Make another',
              leading: iconsFit
                  ? const Icon(Icons.add_rounded, size: 18)
                  : null,
              onPressed: () => context.go(Routes.homeNewSticker),
            ),
          ),
        ],
      ),
      primary: PrimaryPillButton(
        label: 'Done',
        onPressed: () => context.go(Routes.home),
      ),
    );
  }
}

/// Show the sticker against a chat background without implying that a
/// message was sent. Keep the pattern faint, including in dark mode.
class _ChatPreview extends StatelessWidget {
  const _ChatPreview({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: ShapeDecoration(
        color: PeelColors.dark
            ? const Color(0xFF0B141A)
            : WhatsAppColors.wallpaper,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(PeelRadii.card),
        ),
      ),
      child: CustomPaint(
        painter: _DoodlePainter(PeelColors.dark),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: child,
        ),
      ),
    );
  }
}

class _DoodlePainter extends CustomPainter {
  const _DoodlePainter(this.dark);

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = dark ? const Color(0x19FFFFFF) : const Color(0x155E4B3C)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    const step = 46.0;
    var row = 0;
    for (var y = 12.0; y < size.height; y += step, row++) {
      for (var x = (row.isEven ? 10.0 : 33.0); x < size.width; x += step) {
        switch (((x / step).floor() + row) % 4) {
          case 0:
            canvas.drawCircle(Offset(x, y), 5, paint);
          case 1:
            canvas.drawLine(Offset(x - 5, y + 4), Offset(x + 5, y - 4), paint);
            canvas.drawLine(Offset(x - 5, y - 4), Offset(x + 5, y + 4), paint);
          case 2:
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                Rect.fromCenter(center: Offset(x, y), width: 10, height: 8),
                const Radius.circular(2),
              ),
              paint,
            );
          default:
            final path = Path()
              ..moveTo(x - 5, y + 3)
              ..quadraticBezierTo(x, y - 6, x + 5, y + 3);
            canvas.drawPath(path, paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_DoodlePainter old) => old.dark != dark;
}
