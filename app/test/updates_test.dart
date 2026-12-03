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

  test('store builds never check', () {
    expect(checksForUpdates, isFalse);
  });
}
