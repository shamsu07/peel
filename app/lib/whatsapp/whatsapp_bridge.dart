import 'dart:io';

import 'package:flutter/services.dart';

import '../sticker_engine/whatsapp_rules.dart';
import 'pack_models.dart';
import 'pack_store.dart';

/// Which WhatsApp apps are on the phone, and whether a pack is in each.
class WhatsAppStatus {
  const WhatsAppStatus({
    required this.consumerInstalled,
    required this.businessInstalled,
    this.consumerHasPack,
    this.businessHasPack,
    this.consumerVersion,
    this.businessVersion,
  });

  factory WhatsAppStatus.fromMap(Map<Object?, Object?> map) => WhatsAppStatus(
    consumerInstalled: map['consumerInstalled'] == true,
    businessInstalled: map['businessInstalled'] == true,
    consumerHasPack: map['consumerHasPack'] as bool?,
    businessHasPack: map['businessHasPack'] as bool?,
    consumerVersion: map['consumerVersion'] as String?,
    businessVersion: map['businessVersion'] as String?,
  );

  final bool consumerInstalled;
  final bool businessInstalled;

  /// Null when unknown (app missing, or iOS, which can't tell us).
  final bool? consumerHasPack;
  final bool? businessHasPack;

  /// Installed versions, e.g. "2.26.48.10". Android only: iOS doesn't let
  /// apps read another app's version.
  final String? consumerVersion;
  final String? businessVersion;

  bool get anyInstalled => consumerInstalled || businessInstalled;

  /// Either app can own the pack. Never turn an unavailable provider
  /// into a negative answer.
  bool? get hasPack {
    final answers = [
      if (consumerInstalled) consumerHasPack,
      if (businessInstalled) businessHasPack,
    ];
    if (answers.contains(true)) return true;
    if (answers.isEmpty || answers.contains(null)) return null;
    return false;
  }

  /// The installed WhatsApp version that is too old to play sticker sounds,
  /// or null when it's new enough or the version can't be read.
  String? tooOldForSound({
    String minimum = WhatsAppStickerRules.soundMinAndroidVersion,
  }) {
    for (final v in [consumerVersion, businessVersion]) {
      if (v != null && compareVersions(v, minimum) < 0) return v;
    }
    return null;
  }
}

/// Compares dotted versions number by number ("2.26.47.82" < "2.26.48.10").
/// Missing or non-numeric parts count as 0.
int compareVersions(String a, String b) {
  List<int> parts(String v) =>
      v.split('.').map((p) => int.tryParse(p.trim()) ?? 0).toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d.sign;
  }
  return 0;
}

enum AddPackOutcome {
  /// Android: WhatsApp confirmed the pack was added.
  added,

  /// iOS: handed over; WhatsApp shows its own preview and never reports back.
  sentToWhatsApp,

  /// The user backed out of WhatsApp's dialog.
  cancelled,

  /// WhatsApp refused the pack; [AddPackResult.message] says why.
  rejected,

  notInstalled,

  /// We caught a problem before sending; see [AddPackResult.problems].
  invalid,
}

class AddPackResult {
  const AddPackResult(this.outcome, {this.message, this.problems = const []});

  final AddPackOutcome outcome;
  final String? message;
  final List<PackProblem> problems;

  @override
  String toString() =>
      '${outcome.name}${message == null ? '' : ': $message'}'
      '${problems.isEmpty ? '' : ' $problems'}';
}

/// Talks to the native WhatsApp bridge (MainActivity.kt / AppDelegate.swift).
class WhatsAppBridge {
  WhatsAppBridge({MethodChannel? channel, bool? isIOS})
    : _channel = channel ?? const MethodChannel('peel/whatsapp'),
      _isIOS = isIOS ?? Platform.isIOS;

  final MethodChannel _channel;
  final bool _isIOS;

  Future<WhatsAppStatus> status({String? identifier}) async {
    final map = await _channel.invokeMapMethod<Object?, Object?>('status', {
      'identifier': identifier,
    });
    return WhatsAppStatus.fromMap(map ?? const {});
  }

  /// Opens WhatsApp (or WhatsApp Business). False if neither is installed.
  Future<bool> open() async =>
      (await _channel.invokeMethod<bool>('openWhatsApp')) ?? false;

  /// Opens WhatsApp's page in the Play Store or App Store, to update it.
  Future<bool> openStore({bool? business}) async =>
      (await _channel.invokeMethod<bool>('openStore', {
        'business': ?business,
      })) ??
      false;

  /// Validates [pack], then asks WhatsApp to add (or refresh) it.
  Future<AddPackResult> addPack(PackStore store, PackEntry pack) async {
    final problems = await store.validate(pack);
    if (problems.isNotEmpty) {
      return AddPackResult(AddPackOutcome.invalid, problems: problems);
    }

    final Map<Object?, Object?>? reply;
    if (_isIOS) {
      reply = await _channel.invokeMapMethod('sendPack', {
        'payload': await store.iosPayload(pack),
      });
    } else {
      reply = await _channel.invokeMapMethod('addPack', {
        'identifier': pack.identifier,
        'name': pack.name,
      });
    }
    return _parse(reply);
  }

  static AddPackResult _parse(Map<Object?, Object?>? reply) {
    final outcome = AddPackOutcome.values.firstWhere(
      (o) => o.name == reply?['outcome'],
      orElse: () => AddPackOutcome.rejected,
    );
    return AddPackResult(outcome, message: reply?['message'] as String?);
  }
}
