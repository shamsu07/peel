import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../core/design/tokens.dart';
import '../core/design/typography.dart';
import '../core/error_log.dart';
import '../core/routing/routes.dart';
import '../core/widgets/common.dart';
import '../core/widgets/pill_buttons.dart';
import '../features/create/editor_scaffold.dart';
import '../features/export/sticker_image.dart';
import '../features/sound/sound_play_button.dart';
import '../features/sound/sound_sheet.dart';
import '../library/library_store.dart';
import '../library/sticker_record.dart';
import 'drafts.dart';
import 'maker.dart';
import 'recipe.dart';

/// Reopen source artwork, never a flattened preview. If the original
/// source is unavailable the finished sticker can still be copied.
Future<void> editSticker(
  BuildContext context,
  WidgetRef ref,
  StickerRecord record,
) async {
  final library = await ref.read(libraryStoreProvider.future);
  if (!context.mounted) return;
  final settings = record.recipe;
  final sound = _keptSound(library, record);
  if (settings != null) {
    try {
      if (record.hasSound && sound == null) {
        throw const FormatException('Missing sticker sound');
      }
      final files = record.recipeFiles;
      if (record.source == StickerSource.photo) {
        final draft = await restorePhoto(
          settings: settings,
          original: library.file(files.first),
          cutout: files.length > 1 ? library.file(files[1]) : null,
          editing: record,
          sound: sound,
        );
        if (!context.mounted || ModalRoute.isCurrentOf(context) == false) {
          disposeDraftImages(draft);
          return;
        }
        ref.read(photoDraftProvider.notifier).start(draft);
        context.push(Routes.photo);
        return;
      }
      final path = library.file(files.single).path;
      final info = await ref.read(nativeProvider).videoInfo(path);
      if (!context.mounted || ModalRoute.isCurrentOf(context) == false) return;
      final draft = restoreVideo(
        settings: settings,
        path: path,
        info: info,
        editing: record,
        sound: sound?.origin == SoundOrigin.original ? null : sound,
      );
      ref.read(videoDraftProvider.notifier).start(draft);
      context.push(Routes.video);
      return;
    } catch (e, s) {
      await ErrorLog.record('open sticker source', e, s);
    }
  }
  if (!context.mounted || ModalRoute.isCurrentOf(context) == false) return;
  final saved = await showPeelSheet<StickerRecord>(
    context,
    (_) => _ChangeSound(record: record, sound: sound, library: library),
  );
  if (saved != null && context.mounted) context.push(Routes.ready(saved.id));
}

/// Rebase the stored sound path after iOS moves the library. When the
/// sticker cuts a longer replacement sound to the video, restore the
/// user's full audio selection in the editor.
StickerSound? _keptSound(LibraryStore library, StickerRecord record) {
  final sound = record.sound;
  if (sound == null || sound.origin == SoundOrigin.original) return sound;
  final source = library.soundSource(record);
  if (source == null || !File(source.path).existsSync()) return null;
  return StickerSound(
    path: source.path,
    origin: sound.origin,
    label: sound.label,
    startMs: source.startMs,
    durationMs: switch (record.recipe?['soundLength']) {
      int ms when ms > 0 && ms <= VideoDraft.maxClipMs => ms,
      _ => source.durationMs,
    },
  );
}

class _ChangeSound extends ConsumerStatefulWidget {
  const _ChangeSound({
    required this.record,
    required this.sound,
    required this.library,
  });

  final StickerRecord record;
  final StickerSound? sound;
  final LibraryStore library;

  @override
  ConsumerState<_ChangeSound> createState() => _ChangeSoundState();
}

class _ChangeSoundState extends ConsumerState<_ChangeSound> {
  late StickerSound? _sound = widget.sound;
  EditorSave? _saving;

  bool get _changed =>
      !identical(_sound, widget.sound) ||
      (_sound == null && widget.record.hasSound);

  Future<void> _choose({bool trim = false}) async {
    final sound = await showSoundSheet(context, current: trim ? _sound : null);
    if (mounted && sound != null) setState(() => _sound = sound);
  }

  Future<void> _save({required bool asCopy}) async {
    if (_saving != null) return;
    setState(() => _saving = asCopy ? EditorSave.copy : EditorSave.sticker);
    try {
      final notifier = ref.read(libraryProvider.notifier);
      final result = await saveLegacySticker(
        original: widget.record,
        library: widget.library,
        native: ref.read(nativeProvider),
        sound: _sound,
        soundChanged: _changed,
        asCopy: asCopy,
      );
      await notifier.showSaved(result);
      if (mounted) Navigator.of(context).pop(result);
    } catch (e, s) {
      await ErrorLog.record('change sound', e, s);
      if (mounted) {
        setState(() => _saving = null);
        showPeelSnack(context, 'Couldn’t save the sticker. Please try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sound = _sound;
    final copyOnly = widget.record.recipe != null;
    final preview = sound?.origin == SoundOrigin.original
        ? widget.library.soundSource(widget.record)?.path
        : sound?.path;
    return PopScope<StickerRecord>(
      canPop: _saving == null,
      child: AbsorbPointer(
        absorbing: _saving != null,
        child: PeelSheet(
          title: 'Change sound',
          subtitle: copyOnly
              ? 'Original files unavailable. Save a copy to keep this sticker.'
              : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: StickerImage(widget.record, size: 156, animate: true),
              ),
              const SizedBox(height: 12),
              if (sound != null) ...[
                Row(
                  children: [
                    if (preview != null &&
                        _saving == null &&
                        ModalRoute.isCurrentOf(context) == true)
                      SoundPlayButton(
                        key: ValueKey(sound),
                        path: preview,
                        startMs: sound.origin == SoundOrigin.original
                            ? 0
                            : sound.startMs,
                        durationMs: sound.durationMs,
                      )
                    else if (preview != null)
                      const SizedBox.square(dimension: PeelSpace.minTouch),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        sound.label ?? 'Your sound',
                        style: PeelType.label(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                if (sound.origin != SoundOrigin.original && sound.path != null)
                  ListTile(
                    leading: const Icon(Icons.content_cut_rounded),
                    title: Text(
                      'Trim sound',
                      style: PeelType.button(color: PeelColors.ink),
                    ),
                    onTap: () => _choose(trim: true),
                  ),
              ] else if (widget.record.hasSound && widget.sound == null)
                const PeelNote(
                  text: 'Saved sound missing. Choose another or save without sound.',
                ),
              ListTile(
                leading: const Icon(Icons.music_note_rounded),
                title: Text(
                  sound == null ? 'Add sound' : 'Replace sound',
                  style: PeelType.button(color: PeelColors.ink),
                ),
                onTap: _choose,
              ),
              if (sound != null)
                ListTile(
                  leading: Icon(
                    Icons.volume_off_rounded,
                    color: PeelColors.danger,
                  ),
                  title: Text(
                    'Remove sound',
                    style: PeelType.button(color: PeelColors.danger),
                  ),
                  onTap: () => setState(() => _sound = null),
                ),
              const SizedBox(height: 12),
              if (!copyOnly && _changed) ...[
                SecondaryPillButton(
                  label: 'Save as a copy',
                  progress: _saving == EditorSave.copy ? 'Saving a copy' : null,
                  background: PeelColors.paper,
                  onPressed: _saving != null ? null : () => _save(asCopy: true),
                ),
                const SizedBox(height: 8),
                PrimaryPillButton(
                  label: 'Save changes',
                  progress: _saving == EditorSave.sticker
                      ? 'Saving sticker'
                      : null,
                  onPressed: _saving != null
                      ? null
                      : () => _save(asCopy: false),
                ),
              ] else
                PrimaryPillButton(
                  label: 'Save as a copy',
                  progress: _saving == EditorSave.copy ? 'Saving a copy' : null,
                  onPressed: _saving != null ? null : () => _save(asCopy: true),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
