import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import '../../../tool/release.dart';

void main() {
  const valid = [
    'RESOLVER_URL=https://participate.operator.org',
    'APP_BRAND=saysoh',
    'FLUTTER_VERSION=3.47.0',
  ];
  String encoded(List<String> flags) =>
      flags.map((flag) => base64Encode(utf8.encode(flag))).join(',');
  test('iOS icon and displayed edition must match the client', () {
    final reference = encoded([valid.first]);
    expect(validRelease(reference, iosName: 'Saysoh'), isFalse);
    expect(validRelease(reference, iosIcon: 'SaysohIcon'), isFalse);
    expect(validRelease(encoded(valid), iosName: 'Participation'), isFalse);
    expect(
      validRelease(encoded(valid), iosName: 'Saysoh', iosIcon: 'SaysohIcon'),
      isTrue,
    );
  });

  test('Saysoh rejects a different legacy backend or provider label', () {
    const alternate = 'LEGACY_PROVIDER_ORIGIN=https://other.operator.org';
    expect(validRelease(encoded([...valid, alternate])), isFalse);
    expect(validRelease(encoded([...valid, 'PROVIDER_NAME=Other'])), isFalse);
    expect(validRelease(encoded([...valid, 'PROVIDER_NAME=Saysoh'])), isTrue);
    expect(
      validRelease(
        encoded([
          ...valid,
          'LEGACY_PROVIDER_ORIGIN=https://participate.operator.org',
        ]),
      ),
      isTrue,
    );
    expect(
      validRelease(encoded([valid.first, alternate, 'PROVIDER_NAME=Other'])),
      isTrue,
    );
  });
  test(
    'production accepts a public operator and excludes development settings',
    () {
      expect(validRelease(encoded(valid)), isTrue);
      expect(
        validRelease(encoded(['RESOLVER_URL=https://operator.org'])),
        isTrue,
      );
      for (final flag in [
        'DEV_ROOT_CA_PEM=certificate',
        'RESOLVER_CERT_PIN=unverified',
        'OHPP_STRICT_REVIEW=true',
        'OHPP_ANTI_AGENT_MODE=test',
        'BIOMETRIC_AUTO_APPROVE=true',
        'SAMPLE_ACCOUNT=test',
        'ANALYTICS_KEY=dev',
        'CRASH_DSN=dev',
        'OTEL_ENDPOINT=http://localhost',
        'LEGACY_PROVIDER_ORIGIN=https://localhost',
      ]) {
        expect(validRelease(encoded([...valid, flag])), isFalse, reason: flag);
      }
      for (final value in [
        '',
        'http://app.org',
        'https://localhost',
        'https://lab.test',
        'https://provider.example',
      ]) {
        expect(
          validRelease(encoded(['RESOLVER_URL=$value'])),
          isFalse,
          reason: value,
        );
      }
    },
  );
}
