import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';
import '../design/whatsapp_colors.dart';
import '../design/typography.dart';
import 'peel_activity.dart';
import 'peel_press.dart';

/// The one black button per screen: the next step, at the bottom.
class PrimaryPillButton extends StatelessWidget {
  const PrimaryPillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.leading,
    this.progress,
    this.trailing,
    this.background,
    this.foreground,
  });

  /// A WhatsApp-green button for actions that go to WhatsApp.
  const PrimaryPillButton.whatsApp({
    super.key,
    required this.label,
    required this.onPressed,
    this.leading,
    this.progress,
    this.trailing,
  }) : background = WhatsAppColors.green,
       foreground = WhatsAppColors.onGreen;

  final String label;
  final String? progress;
  final VoidCallback? onPressed;
  final Widget? leading;
  final Widget? trailing;
  final Color? background;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final fg = foreground ?? PeelColors.surface;
    return PeelPress(
      enabled: progress == null && onPressed != null,
      child: FilledButton(
        onPressed: progress == null ? onPressed : null,
        style: FilledButton.styleFrom(
          backgroundColor: background ?? PeelColors.ink,
          foregroundColor: fg,
          disabledBackgroundColor: progress != null
              ? background ?? PeelColors.ink
              : PeelColors.hairline,
          disabledForegroundColor: progress != null
              ? fg
              : PeelColors.mutedStrong,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          minimumSize: const Size.fromHeight(58),
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(21),
          ),
          textStyle: PeelType.button(color: fg),
        ),
        child: PeelBusy(
          progress: progress,
          color: fg,
          child: _PillContent(
            label: label,
            leading: leading,
            trailing: trailing,
          ),
        ),
      ),
    );
  }
}

/// Quieter white pill for secondary actions such as "Share".
class SecondaryPillButton extends StatelessWidget {
  const SecondaryPillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.leading,
    this.progress,
    this.background,
    this.foreground,
  });

  final String label;
  final String? progress;
  final VoidCallback? onPressed;
  final Widget? leading;

  /// White by default; pass a tint when the button sits on a white card.
  final Color? background;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    return PeelPress(
      enabled: progress == null && onPressed != null,
      child: FilledButton(
        onPressed: progress == null ? onPressed : null,
        style: FilledButton.styleFrom(
          backgroundColor: background ?? PeelColors.surface,
          foregroundColor: foreground ?? PeelColors.ink,
          disabledBackgroundColor: progress != null
              ? background ?? PeelColors.surface
              : null,
          disabledForegroundColor: progress != null
              ? foreground ?? PeelColors.ink
              : null,
          minimumSize: const Size.fromHeight(52),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(21),
          ),
          textStyle: PeelType.button(color: PeelColors.ink)
              .copyWith(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        child: PeelBusy(
          progress: progress,
          color: foreground ?? PeelColors.ink,
          child: _PillContent(label: label, leading: leading),
        ),
      ),
    );
  }
}

class _PillContent extends StatelessWidget {
  const _PillContent({required this.label, this.leading, this.trailing});

  final String label;
  final Widget? leading;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (leading != null) ...[leading!, const SizedBox(width: 10)],
        Flexible(child: Text(label, textAlign: TextAlign.center)),
        if (trailing != null) ...[const SizedBox(width: 10), trailing!],
      ],
    );
  }
}

/// A compact visible disc inside a full-size touch target.
class RoundIconButton extends StatelessWidget {
  const RoundIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return PeelPress(
      enabled: onPressed != null,
      child: IconButton(
        onPressed: onPressed,
        tooltip: tooltip,
        icon: Icon(icon, size: icon == Icons.chevron_left_rounded ? 27 : 22),
        style: IconButton.styleFrom(
          backgroundColor: PeelColors.surface,
          foregroundColor: PeelColors.ink,
          minimumSize: const Size.square(42),
          fixedSize: const Size.square(42),
          tapTargetSize: MaterialTapTargetSize.padded,
        ),
      ),
    );
  }
}
