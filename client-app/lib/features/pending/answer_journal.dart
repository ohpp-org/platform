import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// A send may already have reached the provider when the app closes.
/// Store only lookup references. Neither answers nor reusable signatures
/// belong here. A new send always requires another explicit review.
class AnswerJournal {
  final FlutterSecureStorage storage;
  final String _key;
  AnswerJournal(this.storage, String provider, String account)
    : _key =
          'answer-status-${sha256.convert(utf8.encode(jsonEncode([provider, account])))}';

  // Even across sign-out and back in, a delayed read-modify-write must
  // finish before the next one starts.
  static Future<void> _writes = Future.value();
  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _writes.then((_) => action());
    _writes = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Map<String, String>> read() => _writes.then((_) => _load());

  Future<Map<String, String>> _load() async {
    final value = await storage.read(key: _key);
    return value == null ? {} : Map<String, String>.from(jsonDecode(value));
  }

  Future<Map<String, String>> mark(String id, String service) =>
      _serialize(() async {
        final entries = await _load();
        entries[id] = service;
        await storage.write(key: _key, value: jsonEncode(entries));
        return entries;
      });

  Future<void> remove(Iterable<String> ids) => _serialize(() async {
    final entries = await _load();
    for (final id in ids) {
      entries.remove(id);
    }
    if (entries.isEmpty) {
      await storage.delete(key: _key);
    } else {
      await storage.write(key: _key, value: jsonEncode(entries));
    }
  });
}
