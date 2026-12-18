import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/whatsapp_colors.dart';
import '../../core/design/typography.dart';
import '../../core/routing/routes.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/pill_buttons.dart';
import '../../sticker_engine/sticker_check.dart';
import '../../whatsapp/whatsapp_bridge.dart';
import 'export_layout.dart';
import 'sticker_actions.dart';
import 'sticker_image.dart';

/// "It’s in WhatsApp." (canvas: Sent).
class SentScreen extends ConsumerStatefulWidget {
  const SentScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<SentScreen> createState() => _SentScreenState();
}

class _SentScreenState extends ConsumerState<SentScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _slap = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 430),
  );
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _slap.value = 1;
    } else if (_slap.value == 0) {
      _slap.forward();
    }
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
  void dispose() {
    _slap.dispose();
    super.dispose();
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

    final compact = MediaQuery.sizeOf(context).height < 700;
    final handoff = Platform.isIOS;
    // Leave the labels intact before stacking the secondary actions.
    final scale = MediaQuery.textScalerOf(context).scale(15) / 15;
    final iconsFit =
        MediaQuery.sizeOf(context).width - 2 * PeelSpace.gutter >=
        114 + 224 * scale;
    return ExportLayout(
      heading: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PeelHeader(
            close: true,
            onBack: () => context.go(Routes.home),
            trailing: PeelChip(
              label: handoff ? 'Sent' : 'Added',
              pair: PeelPairs.mint,
              icon: Icons.check_rounded,
            ),
          ),
          const SizedBox(height: 12),
          Semantics(
            header: true,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text.rich(
                TextSpan(
                  // iOS reports a handoff, never a confirmed add.
                  text: handoff ? 'Sent to\n' : 'It’s in\n',
                  children: [
                    TextSpan(
                      text: 'WhatsApp',
                      style: TextStyle(
                        color: PeelColors.dark
                            ? WhatsAppColors.green
                            : WhatsAppColors.teal,
                      ),
                    ),
                    const TextSpan(text: '.'),
                  ],
                ),
                style: PeelType.title(size: compact ? 40 : 54),
              ),
            ),
          ),
        ],
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ChatScene(
            slap: _slap,
            sticker: StickerImage(
              record,
              size: compact ? 84 : 144,
              animate: true,
            ),
          ),
          SizedBox(height: compact ? 12 : 18),
          Text.rich(
            TextSpan(
              text: handoff
                  ? 'After saving the pack, open the sticker tray in any chat and look for '
                  : 'Open the sticker tray in any chat and look for ',
              children: [
                TextSpan(
                  text: packName,
                  style: TextStyle(
                    color: PeelColors.ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const TextSpan(text: '.'),
              ],
            ),
            style: PeelType.body().copyWith(fontSize: 16),
          ),
          if (offerBusiness) ...[
            const SizedBox(height: 14),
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
          ],
        ],
      ),
      actions: ExportActionPair(
        equalWidths: true,
        first: SecondaryPillButton(
          label: 'Open WhatsApp',
          leading: iconsFit
              ? const Icon(Icons.open_in_new_rounded, size: 18)
              : null,
          background: WhatsAppColors.green,
          foreground: WhatsAppColors.onGreen,
          onPressed: () => openWhatsApp(context, ref),
        ),
        second: SecondaryPillButton(
          label: 'Make another',
          leading: iconsFit ? const Icon(Icons.add_rounded, size: 18) : null,
          onPressed: () => context.go(Routes.homeNewSticker),
        ),
      ),
      primary: PrimaryPillButton(
        label: 'Done',
        onPressed: () => context.go(Routes.home),
      ),
    );
  }
}

/// A chat illustration, without fake controls or a contact name that
/// could make it look as though Peel actually messaged someone.
class _ChatScene extends StatelessWidget {
  const _ChatScene({required this.slap, required this.sticker});

  final Animation<double> slap;
  final Widget sticker;

  @override
  Widget build(BuildContext context) {
    final dark = PeelColors.dark;
    return ExcludeSemantics(
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: ShapeDecoration(
          color: dark ? const Color(0xFF0B141A) : WhatsAppColors.wallpaper,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(PeelRadii.card),
          ),
          shadows: PeelShadows.card,
        ),
        child: CustomPaint(
          painter: _DoodlePainter(dark),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: dark ? const Color(0xFF202C33) : PeelColors.white,
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(3),
                        topRight: Radius.circular(16),
                        bottomLeft: Radius.circular(16),
                        bottomRight: Radius.circular(16),
                      ),
                    ),
                    child: Text(
                      'Got a sticker for that?',
                      style: PeelType.body(color: PeelColors.ink)
                          .copyWith(fontSize: 15),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: AnimatedBuilder(
                    animation: slap,
                    builder: (context, child) {
                      final t = Curves.easeOutBack.transform(slap.value);
                      return Opacity(
                        opacity: slap.value,
                        child: Transform.translate(
                          offset: Offset(0, -24 * (1 - t)),
                          child: Transform.rotate(
                            angle: (-12 + 9 * t) * math.pi / 180,
                            child: Transform.scale(
                              scale: 1.15 - 0.15 * t,
                              child: child,
                            ),
                          ),
                        ),
                      );
                    },
                    child: sticker,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A faint doodle pattern, like WhatsApp's chat wallpaper.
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
