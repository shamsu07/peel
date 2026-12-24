import 'dart:io';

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
import '../../core/widgets/peel_segmented.dart';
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

    // The native shortcut opens WhatsApp first and Business only if it's
    // the only one installed. Keep a separate shortcut when an update is due.
    final opensBusiness =
        status?.consumerInstalled == false && status?.businessInstalled == true;
    final offerOpen = status?.anyInstalled == true;
    final needsUpdate =
        _tooOld(
          opensBusiness ? status?.businessVersion : status?.consumerVersion,
        ) !=
        null;

    Widget appRow({required bool business}) {
      final name = business ? 'WhatsApp Business' : 'WhatsApp';
      final installed = business
          ? status?.businessInstalled
          : status?.consumerInstalled;
      final old = _tooOld(
        business ? status?.businessVersion : status?.consumerVersion,
      );
      final offerStore = installed == false || old != null;
      final canOpen = offerOpen && business == opensBusiness && !offerStore;
      return SettingsRow(
        icon: business
            ? Icons.storefront_outlined
            : Icons.chat_bubble_outline_rounded,
        title: name,
        subtitle: old != null ? 'Update to play sticker sounds.' : null,
        value: switch (installed) {
          null => check.isLoading ? 'Checking…' : 'Check again',
          true =>
            old != null
                ? 'Update'
                : canOpen
                ? 'Open'
                : 'Installed',
          false => 'Get app',
        },
        external: offerStore || canOpen,
        onTap: canOpen
            ? () => openWhatsApp(context, ref)
            : offerStore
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
            const _SectionTitle('Appearance'),
            PeelSegmented<Appearance>(
              selected: appearance,
              semanticLabel: 'Colour mode',
              options: const [
                SegmentOption(Appearance.system, 'Auto'),
                SegmentOption(Appearance.light, 'Light'),
                SegmentOption(Appearance.dark, 'Dark'),
              ],
              onChanged: ref.read(appearanceProvider.notifier).set,
            ),
            const SizedBox(height: 26),
            SettingsGroup(
              title: 'Apps',
              children: [
                appRow(business: false),
                if (Platform.isAndroid) appRow(business: true),
                if (offerOpen && needsUpdate)
                  SettingsRow(
                    icon: Icons.open_in_new_rounded,
                    title: opensBusiness
                        ? 'Open WhatsApp Business'
                        : 'Open WhatsApp',
                    onTap: () => openWhatsApp(context, ref),
                  ),
              ],
            ),
            SettingsGroup(
              title: 'Your library',
              children: [
                SettingsRow(
                  icon: Icons.lock_outline_rounded,
                  title: 'Privacy',
                  onTap: () => context.push(Routes.privacy),
                ),
                SettingsRow(
                  icon: Icons.storage_rounded,
                  title: 'Stickers and packs',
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
                  icon: Icons.volume_up_outlined,
                  title: 'Stickers with sound',
                  onTap: () => context.push(Routes.soundHelp),
                ),
                SettingsRow(
                  icon: Icons.rule_rounded,
                  title: 'WhatsApp’s sticker rules',
                  onTap: () => context.push(Routes.rulesHelp),
                ),
              ],
            ),
            SettingsGroup(
              title: 'About',
              children: [
                const SettingsRow(
                  icon: Icons.info_outline_rounded,
                  title: 'Version',
                  value: appVersion,
                ),
                SettingsRow(
                  icon: Icons.description_outlined,
                  title: 'Licences',
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: 'Peel',
                    applicationVersion: appVersion,
                  ),
                ),
                if (showTestLab)
                  SettingsRow(
                    icon: Icons.science_outlined,
                    title: 'Test lab',
                    subtitle: 'For testing only',
                    onTap: () => context.push(Routes.lab),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 10),
    child: Semantics(
      container: true,
      header: true,
      child: Text(
        title,
        style: PeelType.label().copyWith(
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}

/// A titled group of rows with inset dividers.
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
          _SectionTitle(title),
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
                        padding: const EdgeInsets.only(left: 52),
                        child: Divider(
                          height: 1,
                          thickness: 0.5,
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

/// Stack the value below the label on narrow screens and at large text sizes.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.icon,
    this.external = false,
    required this.title,
    this.subtitle,
    this.value,
    this.onTap,
  });

  final IconData icon;
  final bool external;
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
      style:
          PeelType.body(
            color: onTap == null ? PeelColors.muted : PeelColors.ink,
          ).copyWith(
            fontSize: 16,
            fontWeight: onTap == null ? FontWeight.w400 : FontWeight.w600,
          ),
    );
    return Semantics(
      container: true,
      button: onTap != null,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Row(
              children: [
                Icon(icon, size: 22, color: PeelColors.muted),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: PeelType.body(color: PeelColors.ink).copyWith(
                          fontSize: 17,
                          fontWeight: FontWeight.w500,
                          height: 1.25,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          subtitle!,
                          style: PeelType.body().copyWith(fontSize: 16),
                        ),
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
                      external
                          ? Icons.north_east_rounded
                          : Icons.chevron_right_rounded,
                      size: external ? 18 : 22,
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
    title: 'Privacy',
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
    title: 'Stickers with sound',
    sections: [
      (
        'How it works',
        'Use sounds you’re allowed to share. WhatsApp gets the sound '
            'with your sticker. Tap the sticker in a chat to hear it.',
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
    title: 'WhatsApp’s sticker rules',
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
              child: Text(
                title,
                textScaler: MediaQuery.textScalerOf(context)
                    .clamp(maxScaleFactor: 1.4),
                style: PeelType.title(size: 34),
              ),
            ),
            const SizedBox(height: 28),
            for (final (heading, body) in sections) ...[
              Semantics(
                header: true,
                child: Text(
                  heading,
                  style: PeelType.label().copyWith(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(body, style: PeelType.body()),
              const SizedBox(height: 28),
            ],
          ],
        ),
      ),
    );
  }
}
