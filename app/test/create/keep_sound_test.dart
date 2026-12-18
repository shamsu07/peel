import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:peel/create/maker.dart';
import 'package:peel/library/library_store.dart';
import 'package:peel/library/sticker_record.dart';
import 'package:peel/whatsapp/pack_store.dart';

import '../whatsapp/pack_store_test.dart' show FakeBonus;

void main() {
  late Directory tmp;
  late LibraryStore library;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('peel_keep_');
    library = LibraryStore(
      Directory('${tmp.path}/library'),
      PackStore(
        Directory('${tmp.path}/sticker_packs'),
        bonus: FakeBonus(Uint8List(0), Uint8List(0)),
      ),
    );
  });
  tearDown(() => tmp.delete(recursive: true));

  test('only the picked filename supplies the extension', () async {
    final cache = Directory('${tmp.path}/app.peel.peel/cache')
      ..createSync(recursive: true);
    for (final (name, extension) in [
      ('sound', 'm4a'),
      ('sound.', 'm4a'),
      ('.hidden', 'm4a'),
      ('sound.final.mp3', 'mp3'),
    ]) {
      final picked = File('${cache.path}/$name')..writeAsBytesSync([4, 5]);
      final kept = await keepSound(
        StickerSound(
          origin: SoundOrigin.file,
          path: picked.path,
          startMs: 25,
          durationMs: 2500,
        ),
        library,
      );
      final file = File(kept!.path!);
      expect(file.parent.path, library.root.path);
      expect(file.path, endsWith('.$extension'));
      expect(await file.readAsBytes(), [4, 5]);
      expect(kept.startMs, 25);
    }
  });

  test('the first sticker on a phone keeps its sound file', () async {
    // A fresh install: the library folder doesn't exist yet.
    final picked = File('${tmp.path}/voice_video_1.m4a')
      ..writeAsBytesSync([1, 2, 3]);

    final kept = await keepSound(
      StickerSound(
        origin: SoundOrigin.video,
        path: picked.path,
        startMs: 0,
        durationMs: 3000,
      ),
      library,
    );

    expect(kept!.path, startsWith(library.root.path));
    expect(File(kept.path!).readAsBytesSync(), [1, 2, 3]);
  });
}
