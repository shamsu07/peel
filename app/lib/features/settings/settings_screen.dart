import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/build_info.dart';
import '../../core/appearance.dart';
import '../../core/design/tokens.dart';
import '../../core/design/typography.dart';
import '../../core/routing/routes.dart';
import '../../core/updates.dart' show checksForUpdates;
import '../../core/widgets/common.dart';
import '../../core/widgets/peel_press.dart';
import '../export/sound_note.dart';
import '../export/sticker_actions.dart';
import '../../whatsapp/whatsapp_bridge.dart';

// Walk the library only while Settings is open. Reopening it after an edit
// or deletion should show the new size.
final _storageProvider = FutureProvider.autoDispose<int>((ref) async {
  final store = await ref.watch(libraryStoreProvider.future);
  return store.storageBytes();
}, retry: (_, _) => null);

String _storageSize(int bytes) {
  if (bytes < 1000) return '$bytes B';
  if (bytes < 1000000) return '${(bytes / 1000).toStringAsFixed(1)} KB';
  if (bytes < 1000000000) return '${(bytes / 1000000).toStringAsFixed(1)} MB';
  return '${(bytes / 1000000000).toStringAsFixed(1)} GB';
}

/// Settings: grouped sections of rows, the pattern people know from their
/// phone's own settings. Explanations live on their own pages.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.invalidate(whatsAppStatusProvider),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// Android only: [version] if it's too old to play sticker sounds.
  String? _tooOld(String? version) =>
      Platform.isAndroid &&
          version != null &&
          compareVersions(version, soundMinWhatsApp) < 0
      ? version
      : null;

  @override
  Widget build(BuildContext context) {
    final check = ref.watch(whatsAppStatusProvider);
    final status = check.value;
    final appearance = ref.watch(appearanceProvider);
    final storage = ref.watch(_storageProvider);

    Widget appRow({required bool business}) {
      final name = business ? 'WhatsApp Business' : 'WhatsApp';
      final installed = business
          ? status?.businessInstalled
          : status?.consumerInstalled;
      final old = _tooOld(
        business ? status?.businessVersion : status?.consumerVersion,
      );
      final offerStore = installed == false || old != null;
      return SettingsRow(
        icon: business ? Icons.storefront_rounded : Icons.chat_bubble_rounded,
        pair: business ? PeelPairs.sky : PeelPairs.mint,
        title: name,
        subtitle: old != null ? 'Update to play sticker sounds.' : null,
        value: switch (installed) {
          null => check.isLoading ? 'Checking…' : 'Check again',
          true => old == null ? 'Installed' : 'Update',
          false => 'Get app',
        },
        onTap: offerStore
            ? () => openWhatsApp(context, ref, store: true, business: business)
            : installed == null && !check.isLoading
            ? () => ref.invalidate(whatsAppStatusProvider)
            : null,
      );
    }

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            PeelSpace.gutter,
            8,
            PeelSpace.gutter,
            32,
          ),
          children: [
            const PeelHeader(),
            const SizedBox(height: 16),
            Semantics(
              header: true,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text('Settings', style: PeelType.title()),
              ),
            ),
            const SizedBox(height: 24),
            SettingsGroup(
              title: 'Appearance',
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
                  child: Row(
                    children: [
                      for (final a in Appearance.values)
                        Expanded(
                          child: _AppearanceOption(
                            appearance: a,
                            selected: appearance == a,
                            onTap: () {
                              if (appearance == a) return;
                              HapticFeedback.selectionClick();
                              ref.read(appearanceProvider.notifier).set(a);
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            SettingsGroup(
              title: 'WhatsApp',
              children: [
                appRow(business: false),
                if (Platform.isAndroid) appRow(business: true),
                if (status?.anyInstalled == true)
                  SettingsRow(
                    icon: Icons.north_east_rounded,
                    pair: PeelPairs.butter,
                    title: status!.consumerInstalled
                        ? 'Open WhatsApp'
                        : 'Open WhatsApp Business',
                    onTap: () => openWhatsApp(context, ref),
                  ),
              ],
            ),
            SettingsGroup(
              title: 'Privacy',
              children: [
                SettingsRow(
                  icon: Icons.lock_rounded,
                  pair: PeelPairs.mint,
                  title: 'Your photos stay on this phone',
                  subtitle: 'No account, no uploads',
                  onTap: () => context.push(Routes.privacy),
                ),
              ],
            ),
            SettingsGroup(
              title: 'Storage',
              children: [
                SettingsRow(
                  icon: Icons.storage_rounded,
                  pair: PeelPairs.lilac,
                  title: 'Stickers and packs',
                  subtitle: 'Includes files kept for editing.',
                  value: storage.when(
                    data: _storageSize,
                    loading: () => 'Checking…',
                    error: (_, _) => 'Unavailable',
                  ),
                ),
              ],
            ),
            SettingsGroup(
              title: 'Help',
              children: [
                SettingsRow(
                  icon: Icons.volume_up_rounded,
                  pair: PeelPairs.butter,
                  title: 'How stickers with sound work',
                  onTap: () => context.push(Routes.soundHelp),
                ),
                SettingsRow(
                  icon: Icons.rule_rounded,
                  pair: PeelPairs.sky,
                  title: 'WhatsApp’s sticker rules',
                  onTap: () => context.push(Routes.rulesHelp),
                ),
              ],
            ),
            SettingsGroup(
              title: 'About',
              children: [
                const SettingsRow(
                  icon: Icons.info_rounded,
                  pair: PeelPairs.lilac,
                  title: 'Version',
                  value: appVersion,
                ),
                SettingsRow(
                  icon: Icons.description_rounded,
                  pair: PeelPairs.sky,
                  title: 'Licences',
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: 'Peel',
                    applicationVersion: appVersion,
                  ),
                ),
                if (showTestLab)
                  SettingsRow(
                    icon: Icons.science_rounded,
                    pair: PeelPairs.bubblegum,
                    title: 'Test lab',
                    subtitle: 'For testing only',
                    onTap: () => context.push(Routes.lab),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            // A quiet sign-off: the logo, faded.
            const Center(
              child: ExcludeSemantics(
                child: PeelLogo(height: 44, opacity: 0.45),
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: Text(
                'Made for WhatsApp stickers',
                style: PeelType.caption(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A titled white card of rows with inset dividers.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Semantics(
              container: true,
              header: true,
              child: Text(
                title.toUpperCase(),
                style: PeelType.caption().copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                ),
              ),
            ),
          ),
          Material(
            clipBehavior: Clip.antiAlias,
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            color: PeelColors.surface,
            child: Semantics(
              container: true,
              explicitChildNodes: true,
              child: Column(
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    children[i],
                    if (i < children.length - 1)
                      Padding(
                        padding: EdgeInsets.only(left: 60),
                        child: Divider(
                          height: 1,
                          thickness: 1,
                          color: PeelColors.hairline,
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One settings row: icon tile, title, optional subtitle, value or chevron.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.icon,
    required this.pair,
    required this.title,
    this.subtitle,
    this.value,
    this.onTap,
  });

  final IconData icon;
  final InkPair pair;
  final String title;
  final String? subtitle;
  final String? value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final stacked =
        MediaQuery.textScalerOf(context).scale(15) > 18 ||
        MediaQuery.sizeOf(context).width < 360;
    final detail = Text(
      value ?? '',
      style: PeelType.caption().copyWith(fontSize: 15),
    );
    return Semantics(
      container: true,
      button: onTap != null,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: ShapeDecoration(
                    color: pair.fill,
                    shape: RoundedSuperellipseBorder(
                      borderRadius: BorderRadius.circular(11),
                    ),
                  ),
                  child: Icon(icon, size: 20, color: pair.ink),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: PeelType.body(color: PeelColors.ink).copyWith(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          height: 1.25,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 3),
                        Text(subtitle!, style: PeelType.caption()),
                      ],
                      if (value != null && stacked) detail,
                    ],
                  ),
                ),
                if (value != null && !stacked) ...[
                  const SizedBox(width: 8),
                  detail,
                ],
                if (onTap != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Icon(
                      Icons.chevron_right_rounded,
                      color: PeelColors.muted,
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

/// A plain page of short sections, for Privacy and Help.
class InfoPage extends StatelessWidget {
  const InfoPage({super.key, required this.title, required this.sections});

  final String title;
  final List<(String heading, String body)> sections;

  static InfoPage privacy() => InfoPage(
    title: 'Privacy.',
    sections: [
      (
        'Everything happens on your phone',
        'Peel makes stickers on your phone. It doesn’t upload your media '
            'to a server or ask you to create an account.',
      ),
      (
        'While you edit',
        'Peel keeps one draft so you can pick up where you left off. '
            'It can include the full video and sound file you picked. '
            'Saving, discarding or replacing the draft clears it.',
      ),
      (
        'What a saved sticker keeps',
        'To let you edit again, Peel keeps a resized, uncropped photo and '
            'its cut-out, or the square video clip you first saved. The clip '
            'keeps its original audio even if you mute or replace it. '
            'An added sound can include the full recording or audio file '
            'so you can change the trim.',
      ),
      (
        'Sharing and deleting',
        'WhatsApp gets the finished pack, including the sounds you chose '
            'to share. Deleting a pack in Peel keeps your stickers unless '
            'you choose to delete them too. Deleting a sticker removes its '
            'editing files after Undo expires. Copies you saved or shared '
            'are separate.',
      ),
      if (Platform.isIOS)
        (
          'WhatsApp on iPhone',
          'WhatsApp keeps its own copy. Editing or deleting a pack here '
              'doesn’t change that copy. Remove it in WhatsApp separately.',
        ),
      if (Platform.isAndroid && checksForUpdates)
        (
          'Update checks',
          'When you open or return to Peel, it checks peelsticker.fun for '
              'updates and reuses a successful check for one hour. The site '
              'receives your IP address and app version.',
        ),
      if (Platform.isAndroid)
        (
          'Cut-outs on Android',
          'They use Google’s ML Kit on this phone. It may send Google technical '
              'details, like your phone model, to keep it working. Never your '
              'photos.',
        ),
    ],
  );

  static InfoPage soundHelp() => InfoPage(
    title: 'Stickers with sound.',
    sections: [
      (
        'How it works',
        'The sound goes into WhatsApp with the sticker, in the same tap. '
            'In a chat, tap the sticker to hear it.',
      ),
      (
        'Up to 10 seconds',
        'A sound can be up to 10 seconds. A moving sticker keeps looping '
            'while its sound plays once.',
      ),
      (
        'Needs an up-to-date WhatsApp',
        'Sounds play in WhatsApp $soundMinWhatsApp or later. Older versions '
            'add the sticker without its sound, so update WhatsApp if you '
            'don’t hear it.',
      ),
    ],
  );

  static InfoPage rulesHelp() => const InfoPage(
    title: 'WhatsApp’s sticker rules.',
    sections: [
      ('Size', 'Every sticker is a 512 × 512 square.'),
      (
        'File size',
        'Still stickers must be under 100 KB and moving ones under 500 KB. '
            'Peel squeezes stickers to fit automatically.',
      ),
      ('Length', 'Moving stickers can be up to 10 seconds.'),
      (
        'Packs',
        'WhatsApp takes stickers in packs of at least 3. Peel adds bonus '
            'stickers so you can send just one.',
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            PeelSpace.gutter,
            8,
            PeelSpace.gutter,
            32,
          ),
          children: [
            const PeelHeader(),
            const SizedBox(height: 16),
            Semantics(
              header: true,
              child: Text(title, style: PeelType.title(size: 34)),
            ),
            const SizedBox(height: 20),
            for (final (heading, body) in sections) ...[
              Semantics(
                header: true,
                child: Text(heading, style: PeelType.label()),
              ),
              const SizedBox(height: 6),
              Text(body, style: PeelType.body()),
              const SizedBox(height: 20),
            ],
          ],
        ),
      ),
    );
  }
}

/// One appearance choice, shown with little die-cut stickers: a sun for
/// Light, a moon for Dark, and both for Auto.
class _AppearanceOption extends StatelessWidget {
  const _AppearanceOption({
    required this.appearance,
    required this.selected,
    required this.onTap,
  });

  final Appearance appearance;
  final bool selected;
  final VoidCallback onTap;

  static Widget _sticker(IconData icon, InkPair pair, double tilt) =>
      Transform.rotate(
        angle: tilt,
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: pair.fill,
            shape: BoxShape.circle,
            border: Border.all(color: PeelColors.white, width: 3),
            boxShadow: const [
              BoxShadow(
                color: Color(0x26000000),
                blurRadius: 6,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Icon(icon, size: 20, color: pair.ink),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final sun = _sticker(Icons.wb_sunny_rounded, PeelPairs.butter, -0.12);
    final moon = _sticker(Icons.nightlight_round, PeelPairs.lilac, 0.12);
    final (String label, Widget art) = switch (appearance) {
      Appearance.system => (
        'Auto',
        SizedBox(
          width: 64,
          height: 44,
          child: Stack(
            children: [
              Positioned(left: 0, top: 2, child: sun),
              Positioned(right: 0, top: 2, child: moon),
            ],
          ),
        ),
      ),
      Appearance.light => ('Light', sun),
      Appearance.dark => ('Dark', moon),
    };
    return Semantics(
      button: true,
      selected: selected,
      label: appearance == Appearance.system
          ? 'Auto: match the phone'
          : '$label mode',
      inMutuallyExclusiveGroup: true,
      excludeSemantics: true,
      onTap: onTap,
      child: PeelPress(
        enabled: !selected,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 160),
            margin: const EdgeInsets.symmetric(horizontal: 4),
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: ShapeDecoration(
              color: selected ? PeelColors.paper : Colors.transparent,
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(
                  color: selected ? PeelColors.ink : PeelColors.hairline,
                  width: selected ? 2 : 1,
                ),
              ),
            ),
            child: Column(
              children: [
                SizedBox(
                  height: 48,
                  child: Center(
                    child: FittedBox(fit: BoxFit.scaleDown, child: art),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: PeelType.caption(color: PeelColors.ink).copyWith(
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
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
