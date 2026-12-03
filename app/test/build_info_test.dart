import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:peel/core/build_info.dart';

void main() {
  test('Settings shows the version in pubspec.yaml', () {
    final line = File('pubspec.yaml')
        .readAsLinesSync()
        .firstWhere((l) => l.startsWith('version:'));
    expect(line.split(' ').last.split('+').first, appVersion);
  });

  // Android installs a new APK over the app, keeping its stickers, only if
  // the version code isn't lower. Deriving it from the version keeps it
  // rising: 1.2.3 is 10203.
  test('the build number follows the version', () {
    final line = File('pubspec.yaml')
        .readAsLinesSync()
        .firstWhere((l) => l.startsWith('version:'));
    final [name, code] = line.split(' ').last.split('+');
    final [major, minor, patch] = name.split('.').map(int.parse).toList();
    expect(minor, lessThan(100));
    expect(patch, lessThan(100));
    expect(int.parse(code), major * 10000 + minor * 100 + patch);
  });

  test('store builds leave the test lab out', () {
    expect(showTestLab, isFalse);
  });
}
