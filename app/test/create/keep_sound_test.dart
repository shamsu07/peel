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

  setUp(() async => tmp = await Directory.systemTemp.createTemp('peel_keep_'));
  tearDown(() => tmp.delete(recursive: true));

  test('the first sticker on a phone keeps its sound file', () async {
    // A fresh install: the library folder doesn't exist yet.
    final library = LibraryStore(
      Directory('${tmp.path}/library'),
      PackStore(
        Directory('${tmp.path}/sticker_packs'),
        bonus: FakeBonus(Uint8List(0), Uint8List(0)),
      ),
    );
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
