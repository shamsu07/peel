import 'package:material_ui/material_ui.dart';

import '../../core/design/tokens.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/pill_buttons.dart';

/// Keeps navigation and the commit action in reach while the tools scroll.
/// The body knows its actual available height, including when typing.
class EditorScaffold extends StatelessWidget {
  const EditorScaffold({
    super.key,
    required this.title,
    required this.action,
    required this.onCommit,
    required this.dirty,
    required this.body,
    this.trailing,
    this.onSaveCopy,
    this.busy = false,
    this.discardTitle = 'Discard this sticker?',
  });

  final String title;
  final String action;
  final VoidCallback? onCommit;
  final VoidCallback? onSaveCopy;
  final bool dirty;
  final bool busy;
  final Widget? trailing;
  final String discardTitle;
  final Widget Function(BuildContext, BoxConstraints) body;

  Future<void> _confirmDiscard(BuildContext context) async {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    FocusScope.of(context).unfocus();
    final discard = await showPeelSheet<bool>(
      context,
      (sheet) => PeelSheet(
        title: discardTitle,
        child: Column(
          children: [
            PrimaryPillButton(
              label: 'Keep editing',
              onPressed: () => Navigator.of(sheet).pop(false),
            ),
            const SizedBox(height: 10),
            SecondaryPillButton(
              label: 'Discard',
              foreground: Theme.of(sheet).colorScheme.error,
              background: PeelColors.closeFill,
              onPressed: () => Navigator.of(sheet).pop(true),
            ),
          ],
        ),
      ),
    );
    if (discard == true && context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !dirty && !busy,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !busy && dirty) _confirmDiscard(context);
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  PeelSpace.gutter,
                  8,
                  PeelSpace.gutter,
                  16,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AbsorbPointer(
                      absorbing: busy,
                      child: PeelHeader(title: title, trailing: trailing),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: AbsorbPointer(
                        absorbing: busy,
                        child: LayoutBuilder(
                          builder: (context, box) => SingleChildScrollView(
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            padding: const EdgeInsets.only(bottom: 8),
                            child: body(context, box),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (onSaveCopy != null) ...[
                      SecondaryPillButton(
                        label: 'Save as a copy',
                        onPressed: busy ? null : onSaveCopy,
                      ),
                      const SizedBox(height: 8),
                    ],
                    Semantics(
                      liveRegion: busy,
                      child: PrimaryPillButton(
                        label: action,
                        onPressed: busy ? null : onCommit,
                        leading: busy
                            ? SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  color: PeelColors.mutedStrong,
                                  strokeWidth: 2.5,
                                ),
                              )
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
