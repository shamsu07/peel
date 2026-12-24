import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/widgets/peel_activity.dart';
import '../../core/widgets/peel_press.dart';
import '../../library/sticker_record.dart';
import 'sticker_actions.dart';

/// Keep copy in the header so the entire sticker stays visible.
/// Moving stickers copy as GIFs. Sound stickers have no copy action.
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
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * 0.56,
      ),
      child: Semantics(
        button: true,
        label: _busy
            ? 'Copying'
            : _copied
            ? 'Copied'
            : copyLabel(kind),
        onTap: _busy ? null : _copy,
        excludeSemantics: true,
        child: PeelPress(
          enabled: !_busy,
          child: TextButton.icon(
            onPressed: _busy ? null : _copy,
            style: TextButton.styleFrom(
              backgroundColor: _copied
                  ? PeelPairs.mint.fill
                  : PeelColors.surface,
              foregroundColor: _copied ? PeelPairs.mint.ink : PeelColors.ink,
              disabledBackgroundColor: PeelColors.surface,
              disabledForegroundColor: PeelColors.ink,
              minimumSize: const Size(0, 42),
              tapTargetSize: MaterialTapTargetSize.padded,
              textStyle: PeelType.label().copyWith(
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              shape: const StadiumBorder(),
            ),
            icon: PeelBusy(
              progress: _busy ? 'Copying' : null,
              color: PeelColors.ink,
              child: Icon(
                _copied ? Icons.check_rounded : Icons.content_copy_rounded,
                size: 18,
              ),
            ),
            label: Text(gif ? 'Copy GIF' : 'Copy', textAlign: TextAlign.center),
          ),
        ),
      ),
    );
  }
}
