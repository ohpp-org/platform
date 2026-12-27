import 'dart:io';

/// Restrict input before URI normalisation can hide userinfo or path segments.
/// Local test endpoints are accepted only in explicitly debug compositions.
String? providerAddress(
  String input, {
  bool debug = false,
  bool configured = false,
}) {
  final raw = input.trim();
  final authority = RegExp(
    r'^(https?)://([a-z0-9.-]+|\[[0-9a-f:]+\])(?::([0-9]{1,5}))?/?$',
    caseSensitive: false,
  ).firstMatch(raw);
  if (authority == null) return null;
  final url = Uri.tryParse(raw);
  if (url == null ||
      url.port < 1 ||
      url.port > 65535 ||
      (url.scheme != 'https' && !(debug && configured))) {
    return null;
  }
  final host = url.host;
  if (InternetAddress.tryParse(host) != null) return debug ? url.origin : null;
  final labels = host.split('.');
  if (host.length > 253 ||
      labels.any(
        (label) =>
            !RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$').hasMatch(label),
      )) {
    return null;
  }
  if (!debug &&
      (labels.length < 2 ||
          !RegExp(r'^[a-z]').hasMatch(labels.last) ||
          {
            'localhost',
            'test',
            'local',
            'invalid',
            'example',
            'onion',
            'internal',
            'lan',
          }.contains(labels.last))) {
    return null;
  }
  return url.origin;
}

/// Saysoh binds one HTTPS origin at build time. A declared upgrade source
/// may only attest that same origin. Never infer it from saved preferences.
String? configuredProvider(
  String url, {
  required bool saysoh,
  String? name,
  String? legacy,
  bool debug = false,
}) {
  final origin = providerAddress(url, debug: debug, configured: !saysoh);
  if (saysoh &&
      (url != url.trim() ||
          (name != null && name != 'Saysoh') ||
          (legacy != null &&
              (legacy != legacy.trim() ||
                  providerAddress(legacy, debug: debug) != origin)))) {
    return null;
  }
  return origin;
}
