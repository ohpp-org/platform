import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ohpp_client/features/pending/answer_journal.dart';
import 'package:ohpp_client/shared/providers/history_provider.dart';
import 'package:ohpp_client/shared/providers/pending_provider.dart';

class _Inbox implements PendingDataSource {
  final requests = <Completer<List<Map<String, dynamic>>>>[];
  @override
  List<Map<String, dynamic>> getCached() => [];
  @override
  Future<List<Map<String, dynamic>>> fetchPending() {
    final result = Completer<List<Map<String, dynamic>>>();
    requests.add(result);
    return result.future;
  }
}

class _History extends Fake implements HistoryDetailDataSource {
  final response = Completer<Map<String, dynamic>>();
  @override
  Future<Map<String, dynamic>> fetchDetail(String id) => response.future;
}

class _SlowDelete extends FlutterSecureStorage {
  final deleting = Completer<void>();
  final resume = Completer<void>();
  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    deleting.complete();
    await resume.future;
    await super.delete(key: key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'A late receipt cannot erase a new send after signing in again',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final storage = _SlowDelete();
      AnswerJournal open() => AnswerJournal(storage, 'north', 'sam');
      await open().mark('a', 'old.test');
      final old = open().remove(['a']);
      await storage.deleting.future;
      final newer = open().mark('b', 'new.test');
      await Future<void>.delayed(Duration.zero);
      storage.resume.complete();
      await Future.wait([old, newer]);
      expect(await open().read(), {'b': 'new.test'});
    },
  );

  test(
    'Restart checks fresh pending, scoped to this account and provider',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      const storage = FlutterSecureStorage();
      AnswerJournal session([
        String provider = 'north',
        String account = 'sam',
      ]) => AnswerJournal(storage, provider, account);
      const question = {
        'requestId': 'r1',
        'appId': 'shop.test',
        'type': 'text',
        'summary': 'private',
      };
      await session().mark('r1', 'shop.test');
      expect(await session('south').read(), isEmpty);
      expect(await session('north', 'bea').read(), isEmpty);
      expect(
        (await storage.readAll()).values.single,
        isNot(contains('private')),
      );
      final source = _Inbox();
      final notifier = PendingNotifier(dataSource: source, journal: session());
      await Future<void>.delayed(Duration.zero);
      source.requests.single.completeError(Exception('offline'));
      await Future<void>.delayed(Duration.zero);
      expect(notifier.state.awaiting, {'r1': 'shop.test'});
      final older = notifier.refresh();
      await Future<void>.delayed(Duration.zero);
      final later = notifier.refresh();
      await Future<void>.delayed(Duration.zero);
      source.requests.last.complete([]);
      await later;
      source.requests[1].complete([question]);
      await older;
      expect(notifier.state.requests, isEmpty);
      expect(notifier.state.awaiting, isNotEmpty);
      final fresh = notifier.refresh();
      await Future<void>.delayed(Duration.zero);
      source.requests.last.complete([question]);
      await fresh;
      expect(notifier.state.awaiting, isEmpty);
      expect(await session().read(), isEmpty);
      notifier.dispose();
    },
  );

  test(
    'A cancelled read cannot authorize a send from cached questions',
    () async {
      final source = _Inbox();
      final notifier = PendingNotifier(dataSource: source);
      source.requests.single.complete([
        {'requestId': 'a'},
        {'requestId': 'b'},
      ]);
      await Future<void>.delayed(Duration.zero);
      final preflight = notifier.revalidate();
      notifier.onEvent('request_cancelled', {'requestId': 'b'});
      source.requests[1].complete([]);
      expect(await preflight, isFalse);
      source.requests.last.completeError(Exception('offline'));
      await Future<void>.delayed(Duration.zero);
      notifier.removeById('b');
      expect(notifier.state.error, isNotNull);
      notifier.dispose();
    },
  );

  test(
    'Missing notification and protected SSE both require fresh provider data',
    () async {
      final source = _Inbox();
      final notifier = PendingNotifier(dataSource: source);
      source.requests.single.complete([]);
      await Future<void>.delayed(Duration.zero);
      notifier.onEvent('pending_changed', {'summary': 'not authoritative'});
      expect(notifier.state.requests, isEmpty);
      source.requests.last.complete([
        {'summary': 'checked'},
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(notifier.state.requests.single['summary'], 'checked');
      notifier.dispose();
    },
  );

  for (final scenario in [
    'changed id',
    'changed app',
    'signed out',
    'masked',
    'delegated',
    'protected',
    'exact',
  ]) {
    test('Only exact safe provider records survive $scenario', () async {
      final source = _History();
      final notifier = HistoryNotifier(dataSource: source);
      final opening = notifier.record('full-id', 'shop.test');
      if (scenario == 'signed out') notifier.dispose();
      source.response.complete({
        'requestId': scenario == 'changed id' ? 'other' : 'full-id',
        'appId': scenario == 'changed app' ? 'other.test' : 'shop.test',
        'status': 'Resolved',
        'type': 'Select',
        'masked': scenario == 'masked',
        'requiresDevice': scenario == 'protected',
        'resolutionMethod': scenario == 'delegated' ? 'Delegated' : 'Device',
        'answerSummary': 'Friday',
        'attestationPayload': 'proof',
        'decisionPayload': 'raw',
      });
      if (scenario.startsWith('changed') || scenario == 'signed out') {
        await expectLater(opening, throwsStateError);
      } else {
        final record = await opening;
        expect(record.containsKey('decisionPayload'), isFalse);
        expect(record['answerSummary'], scenario == 'exact' ? 'Friday' : null);
        expect(
          record['attestationPayload'],
          scenario == 'exact' ? 'proof' : null,
        );
      }
    });
  }
}
