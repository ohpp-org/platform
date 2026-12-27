import 'package:flutter_test/flutter_test.dart';
import 'package:ohpp_client/core/device/device_registration_service.dart';
import 'package:ohpp_client/features/login/phone_activation.dart';
import 'package:ohpp_client/features/pending/attestation_builder.dart';

class _Device extends Fake implements DeviceRegistrationService {
  final calls = <String>[];
  String? id;
  bool published = false;

  @override
  Future<void> clearRegistration() async {
    calls.add('clear old bearer');
  }

  @override
  Future<String?> ensureRegistered({required String identityToken}) async {
    calls.add('register $identityToken');
    return id;
  }

  @override
  Future<bool> registerPublicKey({
    required String publicKeyPem,
    String algorithm = 'ES256',
  }) async {
    calls.add('publish $publicKeyPem $algorithm');
    return published;
  }
}

void main() {
  test('An unavailable key cannot rotate a previous device token', () async {
    final device = _Device()..id = 'previous';
    await expectLater(
      activatePhone(
        device: device,
        identityToken: 'account',
        publicKey: () async => throw StateError('unsupported'),
      ),
      throwsStateError,
    );
    expect(device.calls, ['clear old bearer']);
  });

  test(
    'Activation binds a fresh account before key publication and requires both successes',
    () async {
      final device = _Device();
      Future<bool> attempt() => activatePhone(
        identityToken: 'account',
        device: device,
        publicKey: () async {
          device.calls.add('get public key');
          return const DevicePublicKey(publicKeyPem: 'pem', algorithm: 'ES256');
        },
      );
      expect(await attempt(), isFalse);
      expect(device.calls, [
        'clear old bearer',
        'get public key',
        'register account',
      ]);
      device.id = 'device';
      device.calls.clear();
      expect(await attempt(), isFalse);
      expect(device.calls, [
        'clear old bearer',
        'get public key',
        'register account',
        'publish pem ES256',
      ]);
      device.published = true;
      expect(await attempt(), isTrue);
    },
  );
}
