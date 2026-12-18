import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/design/tokens.dart';
import '../../core/widgets/peel_press.dart';
import '../../library/sticker_record.dart';
import 'sticker_actions.dart';

/// A copy button that sits on a sticker's corner. Tapping it copies the
/// sticker (paste it into a WhatsApp chat to send just this one) and
/// briefly turns into a tick. Moving stickers copy as a GIF, so their
/// button says "GIF"; sound stickers have none.
class CopyStickerButton extends ConsumerStatefulWidget {
  const CopyStickerButton({super.key, required this.record});

  final StickerRecord record;

  @override
  ConsumerState<CopyStickerButton> createState() => _CopyStickerButtonState();
}

class _CopyStickerButtonState extends ConsumerState<CopyStickerButton> {
  bool _copied = false;
  bool _busy = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await copySticker(context, ref, widget.record);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _copied = ok;
    });
    if (!ok) return;
    _reset?.cancel();
    _reset = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final kind = copyKindFor(widget.record);
    if (kind == null) return const SizedBox.shrink();
    final gif = kind == CopyKind.gif;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return Semantics(
      button: true,
      label: _busy
          ? 'Copying'
          : _copied
          ? 'Copied'
          : copyLabel(kind),
      onTap: _busy ? null : _copy,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _copy,
        child: PeelPress(
          child: Container(
            constraints: const BoxConstraints(minWidth: 52, minHeight: 52),
            child: Center(
              child: AnimatedContainer(
                duration: duration,
                height: 44,
                constraints: const BoxConstraints(minWidth: 44),
                padding: EdgeInsets.symmetric(horizontal: gif ? 12 : 0),
                // Electric blue with a white ring, like a small sticker on
                // the sticker, so it's noticed.
                decoration: BoxDecoration(
                  color: _copied ? PeelPairs.mint.fill : PeelColors.electric,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: PeelColors.white, width: 3),
                  boxShadow: PeelShadows.card,
                ),
                child: AnimatedSwitcher(
                  duration: duration,
                  child: _busy
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: PeelColors.white,
                          ),
                        )
                      : Row(
                          key: ValueKey(_copied),
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              _copied
                                  ? Icons.check_rounded
                                  : Icons.content_copy_rounded,
                              size: 20,
                              color: _copied
                                  ? PeelPairs.mint.ink
                                  : PeelColors.white,
                            ),
                            if (gif) ...[
                              const SizedBox(width: 5),
                              Text(
                                'GIF',
                                textScaler: MediaQuery.textScalerOf(context)
                                    .clamp(maxScaleFactor: 1.6),
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.4,
                                  color: _copied
                                      ? PeelPairs.mint.ink
                                      : PeelColors.white,
                                ),
                              ),
                            ],
                          ],
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
