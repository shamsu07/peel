import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:peel_native/peel_native.dart';

import '../app_state.dart';
import '../core/design/tokens.dart';
import '../core/error_log.dart';
import '../core/routing/routes.dart';
import '../core/storage.dart';
import '../core/widgets/common.dart';
import '../core/widgets/pill_buttons.dart';
import '../library/sticker_record.dart';
import '../sticker_engine/caption.dart';
import 'drafts.dart';
import 'recipe.dart';

final draftDirectoryProvider = Provider<Future<Directory> Function()>((ref) {
  return () async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/draft');
  };
});

/// Keep listening when Home is offstage and when the editor opens another
/// route (text, sound, or the video encoder).
final draftArchiveProvider = Provider((ref) {
  final archive = DraftArchive(ref.read(draftDirectoryProvider));
  ref.listen(
    photoDraftProvider,
    (_, next) => archive.changed<PhotoDraft>(next),
  );
  ref.listen(
    videoDraftProvider,
    (_, next) => archive.changed<VideoDraft>(next),
  );
  ref.onDispose(archive.dispose);
  return archive;
});

/// One private, temporary snapshot. Only the small manifest is rewritten
/// during a gesture. Old media stays valid until the new manifest is in place.
class DraftArchive {
  DraftArchive(this._open);

  final Future<Directory> Function() _open;
  Directory? _root;
  Future<void> _writes = Future.value();
  Timer? _timer;
  Object? _current;
  bool _offered = false;
  bool _dirty = false;
  bool _warned = false;
  bool _needsSweep = true;
  VoidCallback? onSaveFailed;
  final _files = <String, (Object, String)>{};

  static final _assetName = RegExp(
    r'^(original|cutout|video|sound)_[0-9]+_[0-9]+\.[a-zA-Z0-9]{1,12}$',
  );

  void changed<T extends Object>(T? next) {
    if (next == null && _current is! T) return;
    final immediate = _current is! T || next == null;
    _current = next;
    _dirty = true;
    _timer?.cancel();
    if (immediate) {
      flush();
    } else {
      _timer = Timer(const Duration(milliseconds: 250), flush);
    }
  }

  /// The text editor keeps unconfirmed typing private until Done. Include
  /// that text in the snapshot without changing the underlying editor.
  void previewCaption(Caption? caption) {
    switch (_current) {
      case PhotoDraft draft:
        changed(
          draft.copyWith(
            composition: draft.composition.copyWith(
              caption: caption,
              clearCaption: caption == null,
            ),
          ),
        );
      case VideoDraft draft:
        changed(
          draft.copyWith(caption: caption, clearCaption: caption == null),
        );
    }
  }

  void dispose() {
    _timer?.cancel();
    _current = null;
    _files.clear();
  }

  Future<Directory> _directory() async => _root ??= await _open();

  Future<void> flush() {
    if (!_dirty) return _writes;
    _timer?.cancel();
    _dirty = false;
    final draft = _current;
    return _writes = _writes
        .then((_) async {
          final dir = await _directory();
          if (draft == null) {
            _files.clear();
            if (await dir.exists()) await dir.delete(recursive: true);
          } else if (identical(draft, _current)) {
            await _save(dir, draft);
          }
          _warned = false;
        })
        .catchError((Object error, StackTrace stack) async {
          if (identical(draft, _current)) {
            _dirty = true;
            if (draft != null && !_warned) {
              _warned = true;
              onSaveFailed?.call();
            }
          }
          await ErrorLog.record('save draft', error.runtimeType, stack);
        });
  }

  Future<void> discard() {
    _current = null;
    _dirty = true;
    return flush();
  }

  Future<void> _save(Directory dir, Object draft) async {
    await dir.create(recursive: true);
    if (!identical(draft, _current)) return;
    final photo = draft is PhotoDraft ? draft : null;
    final video = draft is VideoDraft ? draft : null;
    final editing = photo?.editing ?? video?.editing;
    final sound = photo?.sound ?? video?.newSound;
    final sources = <String, Object>{
      'original': ?photo?.composition.original,
      'cutout': ?photo?.composition.cutout,
      'video': ?video?.path,
      'sound': ?sound?.path,
    };
    final assets = <String, String>{};
    final stamp = uniqueSuffix();
    final created = <File>[];
    try {
      await Future.wait(
        sources.entries.map((entry) async {
          final role = entry.key, source = entry.value;
          final previous = _files[role];
          if (previous != null && source == previous.$1) {
            assets[role] = previous.$2;
            return;
          }
          final suffix = source is String
              ? RegExp(r'\.([a-zA-Z0-9]{1,12})$')
                        .firstMatch(source)
                        ?.group(1) ??
                    (role == 'sound' ? 'm4a' : 'mp4')
              : 'png';
          final name = '${role}_$stamp.$suffix';
          final file = File('${dir.path}/$name');
          created.add(file);
          if (source is ui.Image) {
            // The editor can close while PNG encoding is still in progress.
            final image = source.clone();
            try {
              final data = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              if (data == null) throw StateError('No draft image');
              await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
            } finally {
              image.dispose();
            }
          } else {
            await File(source as String).copy(file.path);
            if (await file.length() == 0) {
              throw const FormatException('Empty draft media');
            }
          }
          assets[role] = name;
        }),
      );
      final manifest = {
        'version': 1,
        'assets': assets,
        'editing': ?editing?.id,
        'editingFile': ?editing?.webpFile,
        if (sound != null) 'sound': sound.toJson()..remove('path'),
        'settings': photo != null
            ? photoSettings(photo)
            : videoSettings(video!),
        if (video != null)
          'video': {
            'durationMs': video.info.durationMs,
            'width': video.info.width,
            'height': video.info.height,
            'hasAudio': video.info.hasAudio,
          },
      };
      await atomicWrite(File('${dir.path}/draft.json'), jsonEncode(manifest));
    } catch (_) {
      // A failed audio copy or full disk must not accumulate partial videos.
      for (final file in created) {
        if (await file.exists()) await file.delete();
      }
      rethrow;
    }
    final changed =
        _files.length != assets.length ||
        assets.keys.any((key) => _files[key]?.$2 != assets[key]);
    _files
      ..clear()
      ..addAll({
        for (final key in assets.keys) key: (sources[key]!, assets[key]!),
      });
    // A previous process may have died between copying a large asset and
    // publishing its manifest. Sweep once even if we reused every asset.
    if (changed || _needsSweep) {
      await for (final file in dir.list(followLinks: false)) {
        final name = file.uri.pathSegments.last;
        if ((_assetName.hasMatch(name) && !assets.containsValue(name)) ||
            (name.startsWith('draft.json.') && name.endsWith('.tmp'))) {
          await file.delete();
        }
      }
      _needsSweep = false;
    }
  }

  /// Don't show this again when navigating back to Home after a save.
  Future<bool> shouldOffer() async {
    if (_offered || _current != null) return false;
    _offered = true;
    final dir = await _directory();
    if (_current != null || !await dir.exists()) return false;
    if (await File('${dir.path}/draft.json').exists()) return _current == null;
    // An interruption during the first media copy left no usable snapshot.
    if (_current == null) await discard();
    return false;
  }

  Future<Object> restore(List<StickerRecord> library) async {
    final dir = await _directory();
    final raw = await File('${dir.path}/draft.json').readAsString();
    final json = jsonDecode(raw) as Map<String, Object?>;
    if (json['version'] != 1) {
      throw const FormatException('Unknown draft version');
    }
    final assets = (json['assets'] as Map).cast<String, String>();
    final paths = <String, String>{};
    for (final entry in assets.entries) {
      final name = entry.value;
      if (!_assetName.hasMatch(name) || !name.startsWith('${entry.key}_')) {
        throw const FormatException('Invalid asset name');
      }
      final path = '${dir.path}/$name';
      if (await FileSystemEntity.type(path, followLinks: false) !=
              FileSystemEntityType.file ||
          await File(path).length() == 0) {
        throw const FormatException('Missing draft media');
      }
      paths[entry.key] = path;
    }
    // Don't replace a newer edit if the process died just after saving it.
    final editing = library
        .where(
          (r) => r.id == json['editing'] && r.webpFile == json['editingFile'],
        )
        .firstOrNull;
    final sound = json['sound'] == null
        ? null
        : StickerSound.fromJson({
            ...(json['sound'] as Map).cast<String, Object?>(),
            'path': paths['sound']!,
          });
    final settings = json['settings'] as Map<String, Object?>;
    final video = json['video'] as Map<String, Object?>?;
    final Object draft;
    if (video != null) {
      final info = VideoInfo(
        durationMs: video['durationMs'] as int,
        width: video['width'] as int,
        height: video['height'] as int,
        hasAudio: video['hasAudio'] as bool,
      );
      draft = restoreVideo(
        settings: settings,
        path: paths['video']!,
        info: info,
        editing: editing,
        sound: sound,
      ).copyWith(recovered: true);
    } else {
      draft = (await restorePhoto(
        settings: settings,
        original: File(paths['original']!),
        cutout: paths['cutout'] == null ? null : File(paths['cutout']!),
        editing: editing,
        sound: sound,
      )).copyWith(recovered: true);
    }
    // Reuse the files the restored editor is reading, including on iOS
    // where the app's absolute support directory may change between launches.
    if (_current == null) {
      for (final role in ['video', 'sound']) {
        if (paths.containsKey(role)) {
          _files[role] = (paths[role]!, assets[role]!);
        }
      }
      if (draft is PhotoDraft) {
        _files['original'] = (draft.composition.original, assets['original']!);
        final cutout = draft.composition.cutout;
        if (cutout != null) _files['cutout'] = (cutout, assets['cutout']!);
      }
    }
    return draft;
  }
}

class DraftRecovery extends ConsumerStatefulWidget {
  const DraftRecovery({required this.child, super.key});
  final Widget child;

  @override
  ConsumerState<DraftRecovery> createState() => _DraftRecoveryState();
}

class _DraftRecoveryState extends ConsumerState<DraftRecovery>
    with WidgetsBindingObserver {
  late final DraftArchive _archive;

  @override
  void initState() {
    super.initState();
    _archive = ref.read(draftArchiveProvider);
    _archive.onSaveFailed = _warn;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _offer());
  }

  void _warn() {
    if (mounted) {
      showPeelSnack(
        context,
        'Couldn’t back up these edits. Save your sticker before leaving Peel.',
      );
    }
  }

  @override
  void dispose() {
    if (_archive.onSaveFailed == _warn) _archive.onSaveFailed = null;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _archive.flush();
  }

  bool get _atHome =>
      ModalRoute.isCurrentOf(context) == true &&
      ref.read(photoDraftProvider) == null &&
      ref.read(videoDraftProvider) == null;

  Future<void> _offer() async {
    if (!mounted) return;
    try {
      if (!await _archive.shouldOffer() || !mounted || !_atHome) return;
      final resume = await showPeelSheet<bool>(
        context,
        (sheet) => PeelSheet(
          title: 'Resume your sticker?',
          subtitle:
              'Your unfinished edits are on this phone. '
              'Starting another sticker replaces this draft.',
          child: Column(
            children: [
              PrimaryPillButton(
                label: 'Resume editing',
                onPressed: () => Navigator.of(sheet).pop(true),
              ),
              const SizedBox(height: 10),
              SecondaryPillButton(
                label: 'Discard draft',
                foreground: Theme.of(sheet).colorScheme.error,
                background: PeelColors.closeFill,
                onPressed: () => Navigator.of(sheet).pop(false),
              ),
            ],
          ),
        ),
      );
      if (resume == null || !mounted || !_atHome) return;
      if (!resume) {
        await _archive.discard();
        return;
      }
      final draft = await _archive.restore(
        await ref.read(libraryProvider.future),
      );
      if (!mounted || !_atHome) {
        if (draft is PhotoDraft) disposeDraftImages(draft);
        return;
      }
      if (draft is PhotoDraft) {
        ref.read(photoDraftProvider.notifier).start(draft);
        context.push(Routes.photo);
      } else {
        ref.read(videoDraftProvider.notifier).start(draft as VideoDraft);
        context.push(Routes.video);
      }
    } on MissingPluginException {
      // Storage is unavailable in widget tests.
    } catch (e, s) {
      await ErrorLog.record('resume draft', e.runtimeType, s);
      if (mounted) showPeelSnack(context, 'Couldn’t reopen your draft.');
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
