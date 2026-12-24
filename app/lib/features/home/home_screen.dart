import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/widgets/design_sticker.dart';
import '../../core/widgets/peel_press.dart';
import '../../core/widgets/pill_buttons.dart';
import '../create/source_art.dart';
import '../create/start.dart';
import '../library/library_screen.dart';
import 'home_header.dart';
import 'sample_sticker.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(libraryProvider);
    if (library.isLoading && !library.hasValue) {
      return Scaffold(
        body: Center(
          child: CircularProgressIndicator.adaptive(
            semanticsLabel: 'Loading stickers',
          ),
        ),
      );
    }
    if (library.hasError && !library.hasValue) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(PeelSpace.gutter),
              child: Column(
                children: [
                  const DesignStickerImage(DesignSticker.cloud),
                  Text(
                    'Couldn’t load your stickers.',
                    textAlign: TextAlign.center,
                    style: PeelType.title(size: 30),
                  ),
                  const SizedBox(height: 20),
                  PrimaryPillButton(
                    label: 'Try again',
                    onPressed: () {
                      ref.invalidate(packStoreProvider);
                      ref.invalidate(libraryStoreProvider);
                      ref.invalidate(libraryProvider);
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    final stickers = library.value ?? const [];
    if (stickers.isNotEmpty) return LibraryScreen(stickers: stickers);
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final height = constraints.maxHeight;
            final compact = height < 670;
            final artHeight = (height - 398).clamp(138.0, 302.0);
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: PeelSpace.gutter),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: 480, minHeight: height),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: HomeHeader(),
                      ),
                      Padding(
                        padding: EdgeInsets.only(
                          top: compact ? 8 : 20,
                          bottom: compact ? 14 : 24,
                        ),
                        child: Column(
                          children: [
                            SizedBox(
                              height: artHeight,
                              child: const SampleSticker(),
                            ),
                            SizedBox(height: compact ? 14 : 26),
                            Semantics(
                              header: true,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'Make a sticker.',
                                  style: PeelType.title(
                                    size: compact ? 36 : 43,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Column(
                        children: [
                          _StartButton(
                            art: StickerSourceArt.photo,
                            label: 'Choose a photo',
                            primary: true,
                            onTap: () =>
                                startPhoto(context, ImageSource.gallery),
                          ),
                          const SizedBox(height: 12),
                          _StartButton(
                            art: StickerSourceArt.video,
                            label: 'Choose a video',
                            onTap: () => startVideo(context, ref),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: compact ? 4 : 16,
                            children: [
                              _Shortcut(
                                icon: Icons.photo_camera_outlined,
                                label: 'Camera',
                                onTap: () =>
                                    startPhoto(context, ImageSource.camera),
                              ),
                              _Shortcut(
                                icon: Icons.graphic_eq_rounded,
                                label: 'Sound stickers',
                                onTap: () => showCreateSheet(
                                  context,
                                  ref,
                                  forSound: true,
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: compact ? 8 : 18),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _StartButton extends StatelessWidget {
  const _StartButton({
    required this.art,
    required this.label,
    required this.onTap,
    this.primary = false,
  });
  final StickerSourceArt art;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? PeelColors.surface : PeelColors.ink;
    return PeelPress(
      child: FilledButton(
        style: FilledButton.styleFrom(
          foregroundColor: fg,
          backgroundColor: primary ? PeelColors.ink : PeelColors.surface,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          minimumSize: const Size.fromHeight(66),
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(23),
          ),
          textStyle: PeelType.label().copyWith(
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
        onPressed: onTap,
        child: Row(
          children: [
            SourceArt(art, size: 44),
            const SizedBox(width: 12),
            Expanded(child: Text(label)),
            const SizedBox(width: 8),
            Icon(
              Icons.chevron_right_rounded,
              size: 24,
              color: fg.withValues(alpha: 0.68),
            ),
          ],
        ),
      ),
    );
  }
}

class _Shortcut extends StatelessWidget {
  const _Shortcut({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => PeelPress(
    child: TextButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 20),
      label: Text(label),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        minimumSize: const Size(48, 48),
        foregroundColor: PeelColors.ink,
        textStyle: PeelType.label().copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}
