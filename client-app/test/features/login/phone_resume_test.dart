import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ohpp_client/core/device/device_registration_service.dart';
import 'package:ohpp_client/features/login/phone_activation.dart';
import 'package:ohpp_client/features/pending/attestation_builder.dart';
import 'package:ohpp_client/shared/providers/auth_provider.dart';

class _FailingStorage extends Fake implements FlutterSecureStorage {
  final deleted = <String>[];

  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName != #delete) return super.noSuchMethod(call);
    final key = call.namedArguments[#key] as String;
    deleted.add(key);
    if (key == DeviceRegistrationService.keyDeviceId) throw StateError('ID');
    return Future<void>.value();
  }
}

void main() {
  test(
    'return consent precedes resume and a mismatch needs separate setup',
    () async {
      var checks = 0;
      var activations = 0;
      final auth = AuthNotifier(
        resume: (token, current) async {
          checks++;
          return PhoneResume.changed;
        },
        activate: (token) async {
          activations++;
          return true;
        },
      );
      void login() => auth.login(
        userId: 'user',
        email: 'u@north.org',
        accessToken: 'a',
        confirmReturn: true,
      );
      login();
      await auth.logout();
      expect(checks, 0);
      login();
      expect(auth.state.state, AuthState.confirmReturn);
      await auth.activate();
      expect(checks, 1);
      expect(auth.state.state, AuthState.changed);
      expect(activations, 0);
      await auth.activate();
      expect(activations, 1);
    },
  );

  test(
    'ID deletion failure still attempts bearer deletion and propagates',
    () async {
      final storage = _FailingStorage();
      final device = DeviceRegistrationService(
        storage: storage,
        resolverBaseUrl: 'https://example.invalid',
      );
      await expectLater(device.clearRegistration(), throwsStateError);
      expect(
        storage.deleted,
        contains(DeviceRegistrationService.keyDeviceToken),
      );
    },
  );

  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Only a confirmed match stores credentials, without enrolling',
    () async {
      const id = '11111111-1111-4111-8111-111111111111';
      const storage = FlutterSecureStorage();
      FlutterSecureStorage.setMockInitialValues({
        DeviceRegistrationService.keyDeviceToken: 'old',
      });
      final device = DeviceRegistrationService(
        storage: storage,
        resolverBaseUrl: 'https://example.invalid',
      );
      final dio = Dio();
      var current = true;
      var calls = 0;
      var status = 200;
      Object body = {};
      dio.httpClientAdapter = _ResumeAdapter((r) {
        calls++;
        if (status == 201) {
          current = false;
          status = 200;
        }
        expect(r.method, 'POST');
        expect(r.uri, Uri.parse('https://example.invalid/api/devices/resume'));
        expect(r.receiveTimeout, const Duration(seconds: 10));
        expect(r.headers['Authorization'], 'Bearer identity');
        expect(r.data, {
          'deviceIdentifier': id,
          'publicKey': 'pem',
          'algorithm': 'ES256',
        });
        return ResponseBody.fromString(
          jsonEncode(body),
          status,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      });
      var keys = 0;
      Future<PhoneResume> check() => resumePhone(
        device: device,
        identityToken: 'identity',
        current: () => current,
        dio: dio,
        publicKey: () async {
          keys++;
          return const DevicePublicKey(publicKeyPem: 'pem', algorithm: 'ES256');
        },
      );
      expect(await check(), PhoneResume.setup);
      expect(keys, 0);
      expect(calls, 0);
      expect(await device.getDeviceToken(), isNull);
      await storage.write(
        key: DeviceRegistrationService.keyInstallId,
        value: id,
      );
      expect(
        await resumePhone(
          device: device,
          identityToken: 'identity',
          current: () => true,
          dio: dio,
          publicKey: () async => null,
        ),
        PhoneResume.missingKey,
      );
      expect(PhoneResume.missingKey.recognizesInstallation, isFalse);
      expect(PhoneResume.setup.recognizesInstallation, isFalse);
      expect(PhoneResume.changed.recognizesInstallation, isTrue);
      expect(PhoneResume.revoked.recognizesInstallation, isTrue);
      // An unreadable or incompatible key is different from a missing
      // credential. Never silently relink or reuse a previous bearer.
      await expectLater(
        resumePhone(
          device: device,
          identityToken: 'identity',
          current: () => true,
          dio: dio,
          publicKey: () async => throw StateError('unavailable'),
        ),
        throwsStateError,
      );
      expect(await device.getDeviceToken(), isNull);
      expect(calls, 0);
      for (final entry
          in {
            'new': PhoneResume.setup,
            'changed': PhoneResume.changed,
            'revoked': PhoneResume.revoked,
          }.entries) {
        body = {'status': entry.key};
        expect(await check(), entry.value);
      }
      for (status in [404, 405]) {
        expect(await check(), PhoneResume.setup);
      }
      status = 200;
      for (body in [
        {'status': 'ready', 'id': 'bad', 'deviceToken': 'token'},
        {'status': 'ready', 'id': id, 'deviceToken': ' '},
        {'status': 'unknown'},
        {'status': 'new', 'deviceToken': 'token'},
      ]) {
        await expectLater(check(), throwsA(isA<Exception>()));
      }
      body = {'status': 'ready', 'id': id, 'deviceToken': 'fresh'};
      status = 500;
      await expectLater(check(), throwsA(isA<Exception>()));
      expect(await device.getDeviceToken(), isNull);
      status = 201;
      await expectLater(check(), throwsA(isA<Exception>()));
      expect(await device.getDeviceToken(), isNull);
      current = true;
      status = 200;
      expect(await check(), PhoneResume.ready);
      expect(await device.getDeviceId(), id);
      expect(await device.getDeviceToken(), 'fresh');
    },
  );
  test(
    'Check failure permits only retry and late success cannot undo logout',
    () async {
      final pending = Completer<PhoneResume>();
      var attempts = 0;
      final session = AuthNotifier(
        resume: (token, current) async {
          if (++attempts == 1) throw Exception();
          return pending.future;
        },
      );
      session.login(userId: 'u', email: 'e', accessToken: 't');
      expect(session.state.state, AuthState.checking);
      await pumpEventQueue();
      expect(session.state.state, AuthState.checkFailed);
      await session.activate();
      expect(session.state.state, AuthState.checkFailed);
      final retry = session.retryCheck();
      await pumpEventQueue();
      await session.logout();
      pending.complete(PhoneResume.ready);
      await retry;
      expect(session.state.state, AuthState.unauthenticated);
    },
  );

  test(
    'Rejection rechecks consent and failed relink cannot repeat enrollment',
    () async {
      var checks = 0;
      var enrollments = 0;
      final session = AuthNotifier(
        resume:
            (_, __) async =>
                ++checks == 1 ? PhoneResume.ready : PhoneResume.revoked,
        activate: (_) async {
          enrollments++;
          return false;
        },
      );
      session.login(userId: 'u', email: 'e', accessToken: 't');
      await pumpEventQueue();
      expect(session.isAuthenticated, isTrue);
      session.requireRepair();
      await session.activate();
      await pumpEventQueue();
      expect(session.state.state, AuthState.revoked);
      expect(enrollments, 0);
      await session.activate();
      expect(session.state.state, AuthState.activationFailed);
      await session.activate();
      expect(checks, 2);
      await session.retryCheck();
      expect(session.state.state, AuthState.revoked);
      expect(enrollments, 1);
    },
  );

  test('Logout cleanup and new account wait for pending writes', () async {
    final queue = DeviceSessionQueue();
    final writing = Completer<void>();
    String? bearer;
    final old = queue.run(() async {
      await writing.future;
      bearer = 'old';
    });
    final cleanup = queue.run(() async {
      expect(bearer, 'old');
      bearer = null;
    });
    final next = queue.run(() async {
      expect(bearer, isNull);
      bearer = 'new';
    });
    await pumpEventQueue();
    expect(bearer, isNull);
    writing.complete();
    await Future.wait([old, cleanup, next]);
    expect(bearer, 'new');
  });
}

class _ResumeAdapter implements HttpClientAdapter {
  _ResumeAdapter(this.respond);

  final ResponseBody Function(RequestOptions) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => respond(options);

  @override
  void close({bool force = false}) {}
}
