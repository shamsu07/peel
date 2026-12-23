import '../core/storage.dart';
import '../sticker_engine/sticker_check.dart';

enum StickerSource { photo, video }

/// Where a sticker's sound came from.
/// Where a sound came from: the mic, an audio file, the sound of another
/// video, or the sticker's own video.
enum SoundOrigin { recording, file, video, original }

/// The sound attached to a sticker (spec P0-3).
class StickerSound {
  const StickerSound({
    required this.origin,
    required this.startMs,
    required this.durationMs,
    this.path,
    this.label,
  });

  factory StickerSound.fromJson(Map<String, Object?> json) => StickerSound(
    origin: SoundOrigin.values.byName(json['origin']! as String),
    startMs: json['startMs']! as int,
    durationMs: json['durationMs']! as int,
    path: json['path'] as String?,
    label: json['label'] as String?,
  );

  final SoundOrigin origin;

  /// Recording or audio file path; null for a video's original sound.
  final String? path;
  final int startMs;
  final int durationMs;

  /// What to show the user, e.g. "laugh-track.m4a" or "Your voice".
  final String? label;

  Map<String, Object?> toJson() => {
    'origin': origin.name,
    'startMs': startMs,
    'durationMs': durationMs,
    'path': path,
    'label': label,
  };
}

/// One sticker the user made. Users think in stickers, never packs.
class StickerRecord {
  const StickerRecord({
    required this.id,
    required this.kind,
    required this.source,
    required this.createdAt,
    required this.webpFile,
    required this.previewFile,
    this.recipe,
    this.recipeFiles = const [],
    this.sound,
    this.handoffVideo,
    this.soundFile,
    this.packIdentifier,
    this.packFile,
    this.sentToWhatsApp = false,
    this.emojis = const ['😀'],
    this.accessibilityText = '',
  });

  factory StickerRecord.fromJson(Map<String, Object?> json) => StickerRecord(
    id: localName(json['id']! as String),
    kind: StickerKind.values.byName(json['kind']! as String),
    source: StickerSource.values.byName(json['source']! as String),
    createdAt: DateTime.parse(json['createdAt']! as String),
    webpFile: localName(json['webpFile']! as String),
    previewFile: localName(json['previewFile']! as String),
    recipe: (json['recipe'] as Map?)?.cast<String, Object?>(),
    recipeFiles: [
      for (final f in (json['recipeFiles'] as List? ?? const []))
        localName(f as String),
    ],
    sound: json['sound'] == null
        ? null
        : StickerSound.fromJson((json['sound']! as Map).cast()),
    handoffVideo: json['handoffVideo'] == null
        ? null
        : localName(json['handoffVideo']! as String),
    soundFile: json['soundFile'] == null
        ? null
        : localName(json['soundFile']! as String),
    packIdentifier: json['packIdentifier'] == null
        ? null
        : localName(json['packIdentifier']! as String),
    packFile: json['packFile'] == null
        ? null
        : localName(json['packFile']! as String),
    sentToWhatsApp: (json['sentToWhatsApp'] as bool?) ?? false,
    emojis: ((json['emojis'] as List?) ?? const ['😀']).cast<String>().toList(),
    accessibilityText: (json['accessibilityText'] as String?) ?? '',
  );

  final String id;
  final StickerKind kind;
  final StickerSource source;
  final DateTime createdAt;

  /// File names inside the library folder.
  final String webpFile;

  /// A PNG of the sticker (first frame for moving ones), for sharing,
  /// copying and the sound-sticker video.
  final String previewFile;

  final Map<String, Object?>? recipe;
  final List<String> recipeFiles;
  final StickerSound? sound;

  /// The MP4 made for WhatsApp's "Create sticker" (stickers with sound).
  final String? handoffVideo;

  /// The sound as WhatsApp takes it in a pack: an Ogg Opus file in the
  /// library folder. Null when it has no sound, or this phone can't make
  /// one (Android 9 and older).
  final String? soundFile;

  /// Which hidden pack holds it, and its file name there.
  final String? packIdentifier;
  final String? packFile;

  /// True once WhatsApp has received it.
  final bool sentToWhatsApp;

  final List<String> emojis;
  final String accessibilityText;

  bool get hasSound => sound != null;

  StickerRecord copyWith({
    String? id,
    DateTime? createdAt,
    StickerSound? sound,
    bool clearSound = false,
    bool clearHandoffVideo = false,
    bool clearSoundFile = false,
    bool clearPack = false,
    String? handoffVideo,
    String? soundFile,
    String? packIdentifier,
    String? packFile,
    bool? sentToWhatsApp,
  }) => StickerRecord(
    id: id ?? this.id,
    kind: kind,
    source: source,
    recipe: recipe,
    recipeFiles: recipeFiles,
    createdAt: createdAt ?? this.createdAt,
    webpFile: webpFile,
    previewFile: previewFile,
    sound: clearSound ? null : sound ?? this.sound,
    handoffVideo: clearHandoffVideo ? null : handoffVideo ?? this.handoffVideo,
    soundFile: clearSoundFile ? null : soundFile ?? this.soundFile,
    packIdentifier: clearPack ? null : packIdentifier ?? this.packIdentifier,
    packFile: clearPack ? null : packFile ?? this.packFile,
    sentToWhatsApp: clearPack ? false : sentToWhatsApp ?? this.sentToWhatsApp,
    emojis: emojis,
    accessibilityText: accessibilityText,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'source': source.name,
    if (recipe != null) 'recipe': recipe,
    if (recipeFiles.isNotEmpty) 'recipeFiles': recipeFiles,
    'createdAt': createdAt.toIso8601String(),
    'webpFile': webpFile,
    'previewFile': previewFile,
    'sound': sound?.toJson(),
    'handoffVideo': handoffVideo,
    'soundFile': soundFile,
    'packIdentifier': packIdentifier,
    'packFile': packFile,
    'sentToWhatsApp': sentToWhatsApp,
    'emojis': emojis,
    'accessibilityText': accessibilityText,
  };
}
