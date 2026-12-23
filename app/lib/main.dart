import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import 'app.dart';
import 'app_state.dart';
import 'core/appearance.dart';
import 'core/error_log.dart';
import 'features/export/sound_note.dart';
import 'features/launch/peel_launch.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    ErrorLog.record('Flutter', details.exception.runtimeType, details.stack);
  };
  WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
    ErrorLog.record('Unhandled', error.runtimeType, stack);
    return true;
  };
  // A sticker app shows many small images: keep the cache modest so the
  // app stays light on 2–3 GB phones.
  PaintingBinding.instance.imageCache
    ..maximumSize = 60
    ..maximumSizeBytes = 32 << 20;
  // Fonts ship inside the app (assets/google_fonts): no download, they
  // work offline, and stickers never get a stand-in font.
  GoogleFonts.config.allowRuntimeFetching = false;
  LicenseRegistry.addLicense(_fontLicenses);
  await loadAppearance();
  await loadWhatsAppUpToDate();
  // The launch peel sits above the app so the app loads underneath it and
  // it plays once, on a cold start.
  runApp(
    ProviderScope(
      child: PeelLaunch(
        // Home shows the library: load it while the wordmark holds.
        waitFor: (context) => ProviderScope.containerOf(
          context,
          listen: false,
        ).read(libraryProvider.future),
        child: const PeelApp(),
      ),
    ),
  );
}

Stream<LicenseEntry> _fontLicenses() async* {
  const files = {
    'Inter Tight': 'OFL-InterTight.txt',
    'Titan One': 'OFL-TitanOne.txt',
    'Luckiest Guy': 'LICENSE-LuckiestGuy.txt',
    'Baloo 2': 'OFL-Baloo2.txt',
    'Instrument Serif': 'OFL-InstrumentSerif.txt',
  };
  for (final e in files.entries) {
    final text = await rootBundle.loadString('assets/google_fonts/${e.value}');
    yield LicenseEntryWithLineBreaks([e.key], text);
  }
}
