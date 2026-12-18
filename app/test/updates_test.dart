import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:peel/core/updates.dart';

void main() {
  group('isNewerVersion', () {
    test('compares each part as a number', () {
      expect(isNewerVersion('1.0.1', '1.0.0'), isTrue);
      expect(isNewerVersion('1.10.0', '1.9.9'), isTrue);
      expect(isNewerVersion('2.0.0', '1.99.99'), isTrue);
      expect(isNewerVersion('v1.1.0', '1.0.0'), isTrue);
    });
    test('same or older is not newer', () {
      expect(isNewerVersion('1.0.0', '1.0.0'), isFalse);
      expect(isNewerVersion('0.9.0', '1.0.0'), isFalse);
    });
    test('ignores anything that is not x.y.z', () {
      expect(isNewerVersion('latest', '1.0.0'), isFalse);
      expect(isNewerVersion('1.1', '1.0.0'), isFalse);
    });
  });

  group('parseFeed', () {
    const apk = 'https://www.peelsticker.fun/download/peel.apk';

    test('offers a newer version', () {
      final u = parseFeed('{"version":"1.1.0","url":"$apk"}', current: '1.0.0');
      expect(u?.version, '1.1.0');
      expect(u?.url.toString(), apk);
    });
    test('stays quiet when up to date', () {
      expect(
        parseFeed('{"version":"1.0.0","url":"$apk"}', current: '1.0.0'),
        isNull,
      );
    });
    test('only trusts https links on our site or GitHub', () {
      expect(
        parseFeed(
          '{"version":"9.0.0","url":"http://www.peelsticker.fun/x.apk"}',
          current: '1.0.0',
        ),
        isNull,
      );
      expect(
        parseFeed(
          '{"version":"9.0.0","url":"https://evil.example/x.apk"}',
          current: '1.0.0',
        ),
        isNull,
      );
      expect(
        parseFeed(
          '{"version":"9.0.0","url":"https://github.com/shamsu07/peel/releases/latest/download/peel.apk"}',
          current: '1.0.0',
        ),
        isNotNull,
      );
    });
    test('survives a broken file', () {
      expect(parseFeed('<html>', current: '1.0.0'), isNull);
      expect(parseFeed('[]', current: '1.0.0'), isNull);
      expect(parseFeed('{"version":1}', current: '1.0.0'), isNull);
    });
  });

  group('readFeed', () {
    const old =
        '{"version":"1.1.1","url":"https://www.peelsticker.fun/download/peel.apk"}';
    const latest =
        '{"version":"1.2.1","url":"https://www.peelsticker.fun/download/peel.apk"}';
    final now = DateTime(2026, 12, 18, 20, 30);
    late Directory dir;
    late File saved;
    var fetches = 0;
    Future<String?> online() async {
      fetches++;
      return latest;
    }

    Future<String?> offline() async {
      fetches++;
      return null;
    }

    Future<void> save(String body, Duration ago) async {
      await saved.writeAsString(body);
      await saved.setLastModified(now.subtract(ago));
    }

    setUp(() {
      dir = Directory.systemTemp.createTempSync('peel_updates');
      saved = File('${dir.path}/update_check.json');
      fetches = 0;
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test(
      'a saved "nothing new" from hours ago does not hide a release',
      () async {
        // The phone checked at 13:42, before 1.2.0 and 1.2.1 came out.
        await save(old, const Duration(hours: 6, minutes: 48));
        final body = await readFeed(saved: saved, fetch: online, now: now);
        expect(fetches, 1);
        expect(parseFeed(body!, current: '1.1.1')?.version, '1.2.1');
        expect(saved.readAsStringSync(), latest);
      },
    );

    test('a recent answer is used without asking again', () async {
      await save(latest, const Duration(minutes: 20));
      expect(await readFeed(saved: saved, fetch: online, now: now), latest);
      expect(fetches, 0);
    });

    test('offline, the saved answer is used however old', () async {
      await save(latest, const Duration(days: 3));
      expect(await readFeed(saved: saved, fetch: offline, now: now), latest);
      expect(fetches, 1);
    });

    test('offline and never checked, there is nothing', () async {
      expect(await readFeed(saved: saved, fetch: offline, now: now), isNull);
      expect(saved.existsSync(), isFalse);
    });

    test('a saved answer dated in the future counts as old', () async {
      await save(old, const Duration(hours: -5));
      expect(await readFeed(saved: saved, fetch: online, now: now), latest);
      expect(fetches, 1);
    });

    test('trusts a saved answer for an hour at most', () {
      expect(checkEvery, lessThanOrEqualTo(const Duration(hours: 1)));
    });
  });

  test('store builds never check', () {
    expect(checksForUpdates, isFalse);
  });
}
