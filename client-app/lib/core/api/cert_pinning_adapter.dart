import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'cert_pinner.dart';

/// Debug-only TLS customisation. Dio's optional leaf comparison runs on
/// the response. System trust always applies before sending a request.
///
/// [devRootCaPem], when provided, is added to the client's trust store so dev
/// builds trust the local step-ca root without a system-level install.
void applyCertPinning(Dio dio, CertPinner pinner, {String? devRootCaPem}) {
  // Nothing to do when pinning is off and there's no custom root to trust.
  if (!pinner.isEnabled && (devRootCaPem == null || devRootCaPem.isEmpty)) {
    return;
  }

  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () {
      SecurityContext? context;
      if (devRootCaPem != null && devRootCaPem.isNotEmpty) {
        context = SecurityContext(withTrustedRoots: true);
        try {
          context.setTrustedCertificatesBytes(devRootCaPem.codeUnits);
        } catch (_) {
          // Adding the dev root is best-effort; pinning still enforces identity.
        }
      }
      // Adding a debug root never permits an unrelated invalid chain.
      return HttpClient(context: context);
    },
    validateCertificate: (cert, host, port) {
      if (cert == null) return false;
      return pinner.isValidCert(cert.der);
    },
  );
}
