import 'dart:convert';
import 'dart:io';
import 'package:ohpp_client/core/auth/provider_address.dart';

// Xcode and Gradle receive the same comma-separated base64 definitions.
// Refuse unexpected app settings before they can enter a release artifact.
bool validRelease(String input, {String? iosName, String? iosIcon}) {
  final flags = <String, String>{};
  for (final encoded in input.split(',')) {
    final entry = utf8.decode(base64Decode(encoded));
    final separator = entry.indexOf('=');
    if (separator < 1) return false;
    final name = entry.substring(0, separator);
    if (name.startsWith('FLUTTER_')) continue;
    if (!{
          'APP_BRAND',
          'PROVIDER_NAME',
          'RESOLVER_URL',
          'LEGACY_PROVIDER_ORIGIN',
          'OHPP_ANTI_AGENT_MODE',
        }.contains(name) ||
        flags.containsKey(name)) {
      return false;
    }
    flags[name] = entry.substring(separator + 1);
  }
  final saysoh = flags['APP_BRAND'] == 'saysoh';
  if ((iosName != null && (iosName == 'Saysoh') != saysoh) ||
      (iosIcon != null && (iosIcon == 'SaysohIcon') != saysoh)) {
    return false;
  }
  return configuredProvider(
            flags['RESOLVER_URL'] ?? '',
            saysoh: saysoh,
            name: flags['PROVIDER_NAME'],
            legacy: flags['LEGACY_PROVIDER_ORIGIN'],
          ) !=
          null &&
      (!flags.containsKey('LEGACY_PROVIDER_ORIGIN') ||
          providerAddress(flags['LEGACY_PROVIDER_ORIGIN']!) != null) &&
      (flags['OHPP_ANTI_AGENT_MODE'] ?? 'real') == 'real';
}

void main() {
  try {
    if (validRelease(
      Platform.environment['DART_DEFINES'] ?? '',
      iosName: Platform.environment['CLIENT_NAME'],
      iosIcon: Platform.environment['CLIENT_ICON'],
    )) {
      return;
    }
  } on FormatException {
    /* Never print a rejected value. */
  }
  stderr.writeln(
    'Release configuration refused. Check the provider and public build settings.',
  );
  exitCode = 1;
}
