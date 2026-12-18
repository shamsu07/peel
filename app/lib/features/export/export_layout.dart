import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/design/tokens.dart';
import '../../core/widgets/pill_buttons.dart';
import '../../library/sticker_record.dart';
import 'sticker_actions.dart';

/// Keep the principal action under the thumb. Everything above it can
/// scroll together, including the secondary actions on shorter phones.
class ExportLayout extends StatelessWidget {
  const ExportLayout({
    super.key,
    required this.heading,
    required this.content,
    required this.primary,
    required this.actions,
  });

  final Widget heading;
  final Widget content;
  final Widget primary;
  final Widget actions;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: PeelSpace.gutter),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) => SingleChildScrollView(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minHeight: box.maxHeight),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: heading,
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 16,
                                ),
                                child: content,
                              ),
                              actions,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  primary,
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// For large text or narrow phones stack the buttons, keeping both labels.
class ExportActionPair extends StatelessWidget {
  const ExportActionPair({
    super.key,
    required this.first,
    required this.second,
    this.equalWidths = false,
  });

  final Widget first;
  final Widget second;
  final bool equalWidths;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(15) / 15;
        // Sent can drop its icons, while Save and Share retain theirs.
        final threshold = equalWidths ? 58 + 220 * scale : 110 + 168 * scale;
        if (box.maxWidth < threshold) {
          return Column(children: [first, const SizedBox(height: 8), second]);
        }
        return Row(
          children: [
            Expanded(flex: equalWidths ? 2 : 3, child: first),
            const SizedBox(width: 10),
            Expanded(flex: 2, child: second),
          ],
        );
      },
    );
  }
}

class SaveAndShare extends ConsumerWidget {
  const SaveAndShare(this.record, {super.key});

  final StickerRecord record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ExportActionPair(
      first: SaveAction(
        record,
        builder: (label, icon, action) => SecondaryPillButton(
          label: label,
          leading: Icon(icon, size: 18),
          onPressed: action,
        ),
      ),
      second: SecondaryPillButton(
        label: 'Share',
        leading: const Icon(Icons.ios_share_rounded, size: 18),
        onPressed: () => shareSticker(context, ref, record),
      ),
    );
  }
}

/// One save per visit. Photos can take a moment to grant access and write
/// the video, so acknowledge the tap immediately and prevent duplicates.
class SaveAction extends ConsumerStatefulWidget {
  const SaveAction(this.record, {super.key, required this.builder});

  final StickerRecord record;
  final Widget Function(String, IconData, VoidCallback?) builder;

  @override
  ConsumerState<SaveAction> createState() => _SaveActionState();
}

class _SaveActionState extends ConsumerState<SaveAction> {
  bool _busy = false;
  bool _saved = false;

  Future<void> _save() async {
    if (_busy || _saved) return;
    setState(() => _busy = true);
    final saved = await saveToPhotos(context, ref, widget.record);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _saved = saved;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_saved) return widget.builder('Saved', Icons.check_rounded, null);
    if (_busy) return widget.builder('Saving…', Icons.more_horiz_rounded, null);
    return widget.builder('Save to Photos', Icons.download_rounded, _save);
  }
}
