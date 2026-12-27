import 'package:ohpp_client/core/crypto/crypto_service.dart';
import 'package:ohpp_client/features/pending/attestation_builder.dart';
import 'package:ohpp_client/shared/models/enums.dart';

/// Device signer. Only explicit enrolment can request a new signing key.
class RealCryptoService implements FaceIdSigner, DeviceKeyStore {
  final CryptoService _platform;

  RealCryptoService({CryptoService? platform})
    : _platform = platform ?? CryptoService();

  @override
  Future<DevicePublicKey?> existingPublicKey() async {
    final pem = await _platform.existingPublicKey();
    if (pem == null) return null;
    if (pem.isEmpty) throw const FormatException();
    return DevicePublicKey(publicKeyPem: pem, algorithm: 'ES256');
  }

  @override
  Future<DevicePublicKey> ensurePublicKey() async {
    // Generating is idempotent-enough for our needs: the native side returns
    // the existing key's public part when one already exists, or creates one.
    final pair = await _platform.generateKeyPair();
    if (pair.storageLevel == KeyStorageLevel.software ||
        pair.publicKey.isEmpty) {
      throw CryptoException(
        code: 'KEY_UNAVAILABLE',
        message: 'A supported device key is required.',
      );
    }
    return DevicePublicKey(publicKeyPem: pair.publicKey, algorithm: 'ES256');
  }

  @override
  Future<String> signWithFaceId(String payload) async {
    try {
      return await _platform.signWithFaceId(payload);
    } on BiometricCancelledException {
      throw CryptoSigningError(
        'Face ID cancelled. The request is still pending.',
      );
    } on CryptoException catch (e) {
      throw CryptoSigningError(e.message);
    }
  }

  @override
  Future<String> sign(String payload) async {
    try {
      return await _platform.sign(payload);
    } on BiometricCancelledException {
      throw CryptoSigningError('Authentication cancelled');
    } on CryptoException catch (e) {
      // A new key would no longer match the enrolment or a bound question.
      if (e.code == 'KEY_NOT_FOUND') {
        throw CryptoSigningError(
          'Signing key missing. Sign out and relink this phone.',
        );
      }
      rethrow;
    }
  }
}
