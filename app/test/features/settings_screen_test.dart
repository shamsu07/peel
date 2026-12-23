import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/app_state.dart';
import 'package:peel/core/design/theme.dart';
import 'package:peel/core/design/typography.dart';
import 'package:peel/features/settings/settings_screen.dart';
import 'package:peel/features/export/sound_note.dart';
import 'package:peel/library/library_store.dart';
import 'package:peel/whatsapp/whatsapp_bridge.dart';

class _Library extends Fake implements LibraryStore {
  _Library(this.bytes);
  final int? bytes;
  int calls = 0;

  @override
  Future<int> storageBytes() async {
    calls++;
    return bytes ?? (throw StateError('Cannot read library.'));
  }
}

void main() {
  setUpAll(() => PeelType.useBrandFonts = false);

  Future<void> pump(WidgetTester tester, _Library library) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          libraryStoreProvider.overrideWith((_) async => library),
          whatsAppStatusProvider.overrideWith(
            (_) async => const WhatsAppStatus(
              consumerInstalled: true,
              businessInstalled: false,
            ),
          ),
        ],
        child: MaterialApp(
          theme: buildPeelTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text('Stickers and packs'),
      find.byType(ListView),
      const Offset(0, -190),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('storage and help are read as separate rows at 2x text', (
    tester,
  ) async {
    final store = _Library(15400000);
    await pump(tester, store);
    expect(find.text('15.4 MB'), findsOneWidget);
    expect(store.calls, 1);
    expect(tester.takeException(), isNull);
    await tester.dragUntilVisible(
      find.text('WhatsApp’s sticker rules'),
      find.byType(ListView),
      const Offset(0, -150),
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('HELP'), findsOneWidget);
    expect(
      find.bySemanticsLabel('How stickers with sound work'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('WhatsApp’s sticker rules'), findsOneWidget);
  });

  testWidgets('unreadable storage does not report zero or loop', (
    tester,
  ) async {
    final store = _Library(null);
    await pump(tester, store);
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('Unavailable'), findsOneWidget);
    expect(store.calls, 1);
    expect(tester.takeException(), isNull);
  });
}
