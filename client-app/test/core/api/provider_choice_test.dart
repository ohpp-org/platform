import 'package:flutter_test/flutter_test.dart';
import 'package:ohpp_client/core/auth/provider_choice.dart';
import 'package:ohpp_client/features/pending/answer_journal.dart';

import '../../support/in_memory_secure_storage.dart';

void main() {
  const a = 'https://north.example.org';
  const b = 'https://north.example.org:7443';
  test('fixed app ignores stale selection and isolates earlier work', () async {
    final store = inMemorySecureStorage();
    await store.write(key: 'provider-origin', value: b);
    await store.write(key: 'provider-upgrade-source', value: b);
    await store.write(key: 'ohpp_install_id', value: 'old');
    final previous = AnswerJournal(store, b, '1');
    await previous.mark('previous', 'example.org');
    final active = AnswerJournal(store, a, '1');
    await active.mark('current', 'other.org');
    final before = await store.readAll();
    final choice = ProviderChoice(store, a, fixed: true);
    expect(await choice.current(), a);
    expect(await choice.mayCheckLegacy(b, accountScope(b, '1')), isFalse);
    expect(await choice.mayCheckLegacy(a, accountScope(a, '1')), isFalse);
    expect(await store.readAll(), before);
    expect(await previous.read(), {'previous': 'example.org'});
    expect(await active.read(), {'current': 'other.org'});
  });

  test('fixed app refuses a direct switch even without pending work', () async {
    final store = inMemorySecureStorage();
    final choice = ProviderChoice(store, a, fixed: true);
    expect(await choice.select(b), isFalse);
    expect(await choice.current(), a);
  });

  test('a fixed upgrade needs explicit same-origin legacy authority', () async {
    final store = inMemorySecureStorage();
    await store.write(key: 'provider-origin', value: b);
    await store.write(key: 'ohpp_install_id', value: 'old');
    final choice = ProviderChoice(store, a, legacyOrigin: a, fixed: true);
    expect(await choice.current(), a);
    expect(await choice.mayCheckLegacy(a, accountScope(a, '1')), isTrue);
    expect(await choice.mayCheckLegacy(b, accountScope(b, '1')), isFalse);
    final unpinned = ProviderChoice(store, a, fixed: true);
    expect(await unpinned.mayCheckLegacy(a, accountScope(a, '1')), isFalse);
  });

  test('only the configurable debug client admits a local HTTP default', () {
    const local = 'http://localhost:5050';
    expect(configuredProvider(local, saysoh: true, debug: true), isNull);
    expect(configuredProvider(local, saysoh: false, debug: true), local);
    expect(configuredProvider(a, saysoh: true, legacy: b), isNull);
    expect(configuredProvider(a, saysoh: true), a);
    expect(configuredProvider(' $a', saysoh: true), isNull);
    expect(configuredProvider('$a ', saysoh: true), isNull);
    expect(configuredProvider(a, saysoh: true, legacy: ' $a'), isNull);
  });

  test(
    'only an explicit HTTPS authority, never a URL supplied by a service',
    () {
      expect(providerAddress('HTTPS://North.Example.org:443/'), a);
      expect(providerAddress(b), b);
      for (final value in [
        '',
        'http://north.example.org',
        'https://north.example.org/#',
        '$a?',
        '$a/path',
        '$a/..',
        '$a//',
        'https://x@north.example.org',
        'https://@north.example.org',
        'https://n%6Frth.example',
        'https://north.example.org\\@south.example',
        'https://north.example.org:',
        '$a:65536',
        'https://north.example.org.',
        'https://127.0.0.1:440',
        'https://localhost',
        'https://lab.test',
      ]) {
        expect(providerAddress(value), isNull, reason: value);
      }
    },
  );

  test(
    'an upgrade never guesses the owner of an old unscoped installation',
    () async {
      final store = inMemorySecureStorage();
      await store.write(key: 'ohpp_install_id', value: 'original');
      final first = ProviderChoice(store, a);
      expect(await first.current(), a);
      expect(await first.mayCheckLegacy(a, accountScope(a, '1')), isFalse);
      final changedDefault = ProviderChoice(store, b);
      expect(await changedDefault.current(), a);
      expect(
        await changedDefault.mayCheckLegacy(b, accountScope(b, '1')),
        isFalse,
      );
      expect(await store.read(key: 'ohpp_install_id'), 'original');
    },
  );

  test(
    'only an operator-pinned legacy source and one confirmed subject can resume',
    () async {
      final store = inMemorySecureStorage();
      await store.write(key: 'ohpp_install_id', value: 'original');
      await AnswerJournal(store, a, '1').mark('work', 'issuer');
      final choice = ProviderChoice(store, b, legacyOrigin: a);
      expect(await choice.current(), a);
      final owner = accountScope(a, '1');
      expect(await choice.mayCheckLegacy(a, owner), isTrue);
      expect(await choice.mayCheckLegacy(b, owner), isFalse);
      await choice.bindLegacy(owner);
      expect(await choice.mayCheckLegacy(a, accountScope(a, '2')), isFalse);
      expect(
        await ProviderChoice(
          store,
          b,
          legacyOrigin: b,
        ).mayCheckLegacy(b, owner),
        isFalse,
      );
      expect(await choice.select(b), isFalse);
    },
  );

  test(
    'pinned upgrades require the original account’s online status',
    () async {
      final store = inMemorySecureStorage();
      await store.write(key: 'ohpp_install_id', value: 'original');
      final choice = ProviderChoice(store, b, legacyOrigin: a);
      expect(await choice.current(), a);
      expect(await choice.select(b), isFalse);
      final other = accountScope(a, '2');
      await choice.begin(other);
      await choice.finish(
        other,
        AnswerJournal(store, a, '2'),
        () async => true,
      );
      expect(await choice.select(b), isFalse);
      final original = accountScope(a, '1');
      await choice.begin(original);
      await choice.bindLegacy(original);
      final journal = AnswerJournal(store, a, '1');
      await choice.finish(original, journal, () async => false);
      expect(await choice.select(b), isFalse);
      await choice.finish(original, journal, () async => true);
      expect(await choice.select(b), isTrue);
    },
  );

  test('return consent is specific to the account and origin', () async {
    final store = inMemorySecureStorage();
    final choice = ProviderChoice(store, a);
    final first = accountScope(a, '1');
    final second = accountScope(a, '2');
    expect(await choice.select(b), isTrue);
    expect(await choice.select(a), isTrue);
    expect(await choice.needsConsent(first), isTrue);
    expect(await choice.needsConsent(second), isTrue);
    await choice.confirmed(second);
    expect(await choice.needsConsent(second), isFalse);
    expect(await choice.needsConsent(first), isTrue);
    await choice.confirmed(first);
    expect(await choice.needsConsent(first), isFalse);
    expect(await choice.select(b), isTrue);
    expect(await choice.select(a), isTrue);
    expect(await choice.needsConsent(first), isTrue);
  });

  test('provider, port and subject isolate enrolment and signing keys', () {
    expect(accountScope(a, '1'), isNot(accountScope(b, '1')));
    expect(accountScope(a, '1'), isNot(accountScope(a, '2')));
    expect(accountScope(a, '1'), matches(RegExp(r'^[0-9a-f]{64}$')));
  });

  test(
    'sign-out and restart cannot bypass unfinished work, even by logging into another account',
    () async {
      final store = inMemorySecureStorage();
      final choice = ProviderChoice(store, a);
      final first = accountScope(a, '1');
      final other = accountScope(a, '2');
      final journal = AnswerJournal(store, a, '1');
      await choice.begin(first);
      await choice.finish(
        first,
        journal,
        () async => throw StateError('offline'),
      );
      expect(await ProviderChoice(store, a).select(b), isFalse);
      await choice.begin(other);
      await choice.finish(
        other,
        AnswerJournal(store, a, '2'),
        () async => true,
      );
      expect(await choice.select(b), isFalse);
      await choice.finish(first, journal, () async => false);
      expect(await choice.select(b), isFalse);
      await journal.mark('pending', 'service');
      await choice.finish(first, journal, () async => true);
      expect(await choice.select(b), isFalse);
      await journal.remove(['pending']);
      await choice.finish(first, journal, () async => true);
      expect(await choice.select(b), isTrue);
      expect(await ProviderChoice(store, a).current(), b);
    },
  );
}
