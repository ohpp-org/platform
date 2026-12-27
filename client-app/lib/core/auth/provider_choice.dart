import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:ohpp_client/features/pending/answer_journal.dart';

import 'provider_address.dart';
export 'provider_address.dart';

String accountScope(String origin, String subject) =>
    sha256.convert(utf8.encode(jsonEncode([origin, subject]))).toString();

/// Selection is allowed only while signed out. A crash, another account or
/// a failed status check cannot erase the original account's outstanding work.
class ProviderChoice {
  final FlutterSecureStorage storage;
  final String initial;
  final bool fixed;
  final String? legacyOrigin;
  static const _source = 'provider-upgrade-source';
  static const _selected = 'provider-origin';
  static const _blocked = 'provider-open-accounts';
  static const _legacy = 'provider-legacy-owner';
  static const _confirm = 'provider-relink';

  ProviderChoice(
    this.storage,
    this.initial, {
    this.legacyOrigin,
    this.fixed = false,
  });

  Future<String> current() async {
    // Older versions could save a different origin. Leave that account,
    // its keys and its unfinished work intact without connecting to it.
    if (fixed && legacyOrigin != initial) return initial;
    var previous = await storage.read(key: _source);
    // Only a build explicitly pinned to the prior operator can establish
    // where a pre-upgrade installation came from. Never infer it at login.
    if (previous == null &&
        legacyOrigin != null &&
        await storage.containsKey(key: 'ohpp_install_id')) {
      previous = legacyOrigin;
      await storage.write(key: _source, value: previous);
    }
    if (fixed) return initial;
    final selected = await storage.read(key: _selected);
    if (selected != null) return selected;
    final first = previous ?? initial;
    await storage.write(key: _selected, value: first);
    return first;
  }

  Future<bool> hasUnboundInstallation() async =>
      await storage.read(key: _source) == null &&
      await storage.containsKey(key: 'ohpp_install_id');

  Future<Set<String>> _accounts() async {
    final value = await storage.read(key: _blocked);
    return value == null ? {} : Set<String>.from(jsonDecode(value));
  }

  Future<void> begin(String scope) async {
    // A first launch at the pinned origin may check the prior installation.
    // Every subsequent account change needs its own return decision.
    if (await storage.read(key: _confirm) == null) {
      await storage.write(key: _confirm, value: scope);
    }
    final accounts =
        await _accounts()
          ..add(scope);
    await storage.write(key: _blocked, value: jsonEncode(accounts.toList()));
  }

  Future<void> finish(
    String scope,
    AnswerJournal journal,
    Future<bool> Function() empty,
  ) async {
    try {
      if (!await empty() || (await journal.read()).isNotEmpty) return;
      final accounts =
          await _accounts()
            ..remove(scope);
      await storage.write(key: _blocked, value: jsonEncode(accounts.toList()));
    } catch (_) {
      // Sign out locally even if the provider or keychain cannot confirm.
    }
  }

  Future<bool> select(String address, {bool debug = false}) async {
    if (fixed || providerAddress(address, debug: debug) != address) {
      return false;
    }
    if (await current() == address) return true;
    if ((await _accounts()).isNotEmpty) return false;
    final source = await storage.read(key: _source);
    // A pre-upgrade account has no open-session marker until first login.
    // Only its provider can identify the original installation.
    if (source != null &&
        address != source &&
        await storage.read(key: _legacy) == null) {
      return false;
    }
    // Include unresolved sends from installations predating provider choice.
    if ((await storage.readAll()).keys.any(
          (key) => key.startsWith('answer-status-'),
        ) &&
        address != source) {
      return false;
    }
    await storage.write(key: _confirm, value: 'reconnect');
    await storage.write(key: _selected, value: address);
    return true;
  }

  Future<bool> needsConsent(String scope) async =>
      await storage.read(key: _confirm) != scope;
  Future<void> confirmed(String scope) =>
      storage.write(key: _confirm, value: scope);

  Future<bool> mayCheckLegacy(String origin, String scope) async {
    if (fixed && (origin != initial || legacyOrigin != initial)) return false;
    if (origin != await storage.read(key: _source)) return false;
    final owner = await storage.read(key: _legacy);
    return owner == null || owner == scope;
  }

  Future<void> bindLegacy(String scope) =>
      storage.write(key: _legacy, value: scope);
}
