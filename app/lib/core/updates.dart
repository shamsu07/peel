/// Update checks for the Android app downloaded from peelsticker.fun.
///
/// Store builds never check: Google Play and the App Store update apps
/// themselves, and Play doesn't allow apps to update any other way. The
/// website's APK is built with `--dart-define=PEEL_UPDATES=website`, which
/// turns this on. Other builds leave the check out entirely.
///
/// The check fetches one small file, /version.json, at most once an hour. It
/// sends nothing about the person or their stickers.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'build_info.dart';

/// True only in the website's APK.
const checksForUpdates = String.fromEnvironment('PEEL_UPDATES') == 'website';

final _feed = Uri.parse('https://www.peelsticker.fun/version.json');

/// How long a saved answer is trusted. Short, because a saved "nothing new"
/// hides a new release until it runs out: at 20 h, phones that checked just
/// before 1.2.0 came out didn't offer it all day.
const checkEvery = Duration(hours: 1);

/// A newer version than this one, and where to download it.
class AvailableUpdate {
  const AvailableUpdate({required this.version, required this.url});

  final String version;
  final Uri url;
}

/// Whether [latest] is a newer x.y.z version than [current].
bool isNewerVersion(String latest, String current) {
  List<int>? parts(String v) {
    final m = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)$').firstMatch(v.trim());
    return m == null ? null : [for (var i = 1; i <= 3; i++) int.parse(m[i]!)];
  }

  final a = parts(latest), b = parts(current);
  if (a == null || b == null) return false;
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}

/// Reads version.json. Only https links on peelsticker.fun or GitHub count,
/// so a broken or tampered file can't send people somewhere else.
AvailableUpdate? parseFeed(String body, {String current = appVersion}) {
  try {
    final json = jsonDecode(body);
    if (json is! Map) return null;
    final version = json['version'];
    final url = Uri.tryParse('${json['url']}');
    if (version is! String || url == null) return null;
    const hosts = {'www.peelsticker.fun', 'peelsticker.fun', 'github.com'};
    if (url.scheme != 'https' || !hosts.contains(url.host)) return null;
    if (!isNewerVersion(version, current)) return null;
    return AvailableUpdate(version: version, url: url);
  } on FormatException {
    return null;
  }
}

/// The newest version, if it's newer than this one. Null when there's none,
/// when this build doesn't check, or when the phone is offline and has never
/// checked.
final updateProvider = FutureProvider<AvailableUpdate?>((ref) async {
  if (!checksForUpdates || !Platform.isAndroid) return null;
  try {
    final dir = await getApplicationSupportDirectory();
    final body = await readFeed(
      saved: File('${dir.path}/update_check.json'),
      fetch: _fetch,
    );
    return body == null ? null : parseFeed(body);
  } catch (_) {
    return null;
  }
});

/// The contents of version.json: the [saved] copy if it was saved less than
/// [checkEvery] ago, otherwise a fresh one from [fetch], which is then saved.
/// When the fetch fails (offline), the saved copy of any age. Null if there
/// is neither. A saved copy dated in the future (the clock was moved back)
/// counts as old.
Future<String?> readFeed({
  required File saved,
  required Future<String?> Function() fetch,
  DateTime? now,
}) async {
  final hasSaved = await saved.exists();
  if (hasSaved) {
    final age = (now ?? DateTime.now()).difference(await saved.lastModified());
    if (!age.isNegative && age < checkEvery) return saved.readAsString();
  }
  final fresh = await fetch();
  if (fresh != null) {
    await saved.writeAsString(fresh, flush: true);
    return fresh;
  }
  return hasSaved ? saved.readAsString() : null;
}

Future<String?> _fetch() async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = 'Peel/$appVersion';
  try {
    final request = await client.getUrl(_feed);
    final response = await request.close().timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) return null;
    final body = await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 8));
    return body.length > 4096 ? null : body;
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

const _system = MethodChannel('peel/system');

/// Opens [url] in the phone's browser, which downloads the new APK.
/// Android then offers to update Peel in place, keeping every sticker.
Future<bool> openUpdate(AvailableUpdate update) async {
  try {
    return await _system.invokeMethod<bool>('openUrl', {
          'url': update.url.toString(),
        }) ??
        false;
  } on PlatformException {
    return false;
  }
}
