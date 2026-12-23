import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'core/appearance.dart';
import 'core/audio.dart';
import 'core/design/theme.dart';
import 'core/design/tokens.dart';
import 'core/error_log.dart';
import 'core/temp_cleanup.dart';
import 'core/updates.dart';
import 'core/routing/router.dart';
import 'sticker_engine/sticker_check.dart';

class PeelApp extends ConsumerStatefulWidget {
  const PeelApp({super.key, this.warmUp = true});

  /// Prepares slow one-off work (bonus stickers, the cut-out model) after
  /// the first frame, so the first "Add to WhatsApp" doesn't stall.
  final bool warmUp;

  @override
  ConsumerState<PeelApp> createState() => _PeelAppState();
}

class _PeelAppState extends ConsumerState<PeelApp> with WidgetsBindingObserver {
  late final GoRouter _router = buildRouter();

  /// The mode of the last build, to spot a change.
  bool? _builtDark;

  bool get _systemDark =>
      WidgetsBinding.instance.platformDispatcher.platformBrightness ==
      Brightness.dark;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.warmUp) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _refreshPacks();
        _warmUp();
      });
    }
  }

  bool _refreshing = false;
  bool _refreshAgain = false;

  Future<void> _refreshPacks() async {
    if (!Platform.isAndroid || !widget.warmUp) return;
    if (_refreshing) {
      _refreshAgain = true;
      return;
    }
    _refreshing = true;
    try {
      do {
        _refreshAgain = false;
        final exporter = await ref.read(exporterProvider.future);
        if (await exporter.refreshPresence() && mounted) {
          await ref.read(libraryProvider.notifier).reload();
        }
      } while (_refreshAgain && mounted);
    } catch (e, stack) {
      await ErrorLog.record('pack status', e.runtimeType, stack);
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _warmUp() async {
    // Let the first screens settle before doing background work.
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted) return;
    sweepTempFiles().ignore();
    try {
      await useSpeakerForPlayback();
      ref.read(nativeProvider).prepareSegmenter();
      final bonus = ref.read(bonusProvider);
      for (final kind in StickerKind.values) {
        await bonus.bonusFor(kind);
      }
    } catch (e, s) {
      await ErrorLog.record('warm up', e, s);
    }
  }

  /// Gives memory back when Peel goes to the background or the phone is
  /// short of memory, so the system is less likely to close it.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshPacks();
    if (state == AppLifecycleState.paused) _trimMemory();
    // A provider can outlive the one-hour disk cache across many visits.
    if (state == AppLifecycleState.resumed && checksForUpdates) {
      ref.invalidate(updateProvider);
    }
  }

  @override
  void didHaveMemoryPressure() => _trimMemory();

  void _trimMemory() {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  }

  /// Follows the phone's light/dark setting while the app is open.
  @override
  void didChangePlatformBrightness() {
    // Only matters on Auto; build() works out the mode.
    if (ref.read(appearanceProvider) == Appearance.system) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = switch (ref.watch(appearanceProvider)) {
      Appearance.system => _systemDark,
      Appearance.light => false,
      Appearance.dark => true,
    };
    PeelColors.dark = dark;
    // Colours are read when widgets build, so a mode change rebuilds the
    // whole app (the key); the router keeps where you were. The open
    // screens survive that (GoRouter keeps its navigator), and their const
    // widgets wouldn't build again, so every one is marked to build too.
    if (_builtDark != null && _builtDark != dark) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) rebuildEverything(context);
      });
    }
    _builtDark = dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: MaterialApp.router(
        key: ValueKey(dark),
        title: 'Peel',
        debugShowCheckedModeBanner: false,
        theme: buildPeelTheme(),
        scrollBehavior: const PeelScrollBehavior(),
        routerConfig: _router,
      ),
    );
  }
}

/// Builds every widget under [context] again, const ones included.
void rebuildEverything(BuildContext context) {
  void visit(Element e) {
    e.markNeedsBuild();
    e.visitChildren(visit);
  }

  (context as Element).visitChildren(visit);
}

/// The same soft bounce at the ends of every list on both platforms, in
/// place of Android's stretch, which distorts the whole screen.
class PeelScrollBehavior extends MaterialScrollBehavior {
  const PeelScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}
