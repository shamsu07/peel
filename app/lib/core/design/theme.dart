import 'package:material_ui/material_ui.dart';

import 'tokens.dart';
import 'typography.dart';

/// App-wide Material theme. Most screens draw their own die-cut pieces; the
/// theme keeps stock widgets (dialogs, text fields, snackbars) on brand.
ThemeData buildPeelTheme() {
  final dark = PeelColors.dark;
  final scheme = ColorScheme(
    brightness: dark ? Brightness.dark : Brightness.light,
    primary: PeelColors.ink,
    onPrimary: PeelColors.surface,
    secondary: PeelColors.electric,
    onSecondary: PeelColors.white,
    surface: PeelColors.surface,
    onSurface: PeelColors.ink,
    error: PeelColors.danger,
    onError: PeelColors.surface,
  );

  return ThemeData(
    useMaterial3: true,
    fontFamily: PeelType.useBrandFonts ? PeelType.family : null,
    brightness: dark ? Brightness.dark : Brightness.light,
    colorScheme: scheme,
    scaffoldBackgroundColor: PeelColors.paper,
    // Suppress long-press bubbles on touch without removing VoiceOver and
    // TalkBack descriptions. A mouse or trackpad can still hover for help.
    tooltipTheme: const TooltipThemeData(
      triggerMode: TooltipTriggerMode.manual,
      waitDuration: Duration(milliseconds: 650),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      dragHandleColor: PeelColors.muted.withValues(alpha: 0.34),
      dragHandleSize: const Size(36, 4),
    ),
    // Keep the pressed highlight and focus ring without a second wave
    // travelling over a control that is already responding to touch.
    splashFactory: NoSplash.splashFactory,
    textTheme: TextTheme(
      displayLarge: PeelType.display(),
      headlineLarge: PeelType.title(),
      titleLarge: PeelType.label(),
      bodyLarge: PeelType.body(color: PeelColors.ink),
      bodyMedium: PeelType.body(),
      bodySmall: PeelType.caption(),
      labelLarge: PeelType.button(),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      actionTextColor: PeelPairs.butter.fill,
      contentTextStyle: PeelType.body(color: const Color(0xEBFFFFFF))
          .copyWith(fontSize: 15, fontWeight: FontWeight.w500),
    ),
  );
}
