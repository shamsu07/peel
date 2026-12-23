import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:peel_native/peel_native.dart';

import 'core/error_log.dart';
import 'create/sticker_sound_maker.dart';
import 'library/library_store.dart';
import 'library/sticker_record.dart';
import 'whatsapp/bonus_stickers.dart';
import 'whatsapp/exporter.dart';
import 'whatsapp/pack_models.dart';
import 'whatsapp/pack_store.dart';
import 'whatsapp/whatsapp_bridge.dart';

/// App-wide services, created once.

final nativeProvider = Provider<PeelNativeApi>((ref) => PeelNativeApi());

final bridgeProvider = Provider<WhatsAppBridge>((ref) => WhatsAppBridge());

final bonusProvider = Provider<BonusSource>((ref) => DrawnBonusSource());

// Local index recovery runs during open. Repeating it on a backoff delays
// Home's error state, so let the user retry explicitly after a failure.
Duration? _manualRetry(int attempt, Object error) => null;

final packStoreProvider = FutureProvider<PackStore>(
  (ref) => PackStore.open(bonus: ref.watch(bonusProvider)),
  retry: _manualRetry,
);

final libraryStoreProvider = FutureProvider<LibraryStore>(
  (ref) async => LibraryStore.open(await ref.watch(packStoreProvider.future)),
  retry: _manualRetry,
);

final exporterProvider = FutureProvider<WhatsAppExporter>(
  (ref) async => WhatsAppExporter(
    library: await ref.watch(libraryStoreProvider.future),
    packs: await ref.watch(packStoreProvider.future),
    bridge: ref.watch(bridgeProvider),
    prepareSound: (r) async => ensureStickerSound(
      r,
      library: await ref.read(libraryStoreProvider.future),
      native: ref.read(nativeProvider),
    ),
  ),
);

/// The user's stickers, newest first.
class LibraryNotifier extends AsyncNotifier<List<StickerRecord>> {
  @override
  Future<List<StickerRecord>> build() async =>
      (await ref.watch(libraryStoreProvider.future)).load();

  /// The save has committed. If a subsequent index read fails, still
  /// show the result and never prompt a duplicate save.
  Future<void> showSaved(StickerRecord saved) async {
    try {
      await reload();
    } catch (error, stack) {
      if (!ref.mounted) return;
      final current = state.value ?? const <StickerRecord>[];
      state = AsyncData([
        if (!current.any((r) => r.id == saved.id)) saved,
        for (final r in current) r.id == saved.id ? saved : r,
      ]);
      await ErrorLog.record('reload after save', error.runtimeType, stack);
    }
  }

  Future<void> reload() async {
    final store = await ref.read(libraryStoreProvider.future);
    state = AsyncData(await store.load());
  }
}

final stickerPackProvider = FutureProvider.autoDispose
    .family<PackEntry?, String>((ref, id) async {
      ref.watch(libraryProvider);
      final store = await ref.watch(packStoreProvider.future);
      return (await store.load()).packs
          .where((pack) => pack.identifier == id)
          .firstOrNull;
    }, retry: _manualRetry);

final libraryProvider =
    AsyncNotifierProvider<LibraryNotifier, List<StickerRecord>>(
      LibraryNotifier.new,
      retry: _manualRetry,
    );

StickerRecord? findSticker(WidgetRef ref, String id) =>
    ref.read(libraryProvider).value?.where((r) => r.id == id).firstOrNull;
