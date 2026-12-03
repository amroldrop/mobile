import 'dart:io';

import 'package:crypto/crypto.dart';

import '../core/constants.dart';
import '../core/formatters.dart';

/// Computes the lowercase 64-character SHA-256 hex digest of [cert.der].
String computeCertSha256Hex(X509Certificate cert) {
  return sha256.convert(cert.der).toString();
}

/// Strictly compares [cert]'s DER SHA-256 fingerprint against [expectedFingerprintHex].
///
/// Never accepts malformed fingerprints or mismatched certificates.
bool verifyPinnedCertificate(
  X509Certificate cert,
  String expectedFingerprintHex,
) {
  if (!isValidSha256Hex(expectedFingerprintHex)) {
    return false;
  }
  final actual = computeCertSha256Hex(cert);
  if (actual.length != expectedFingerprintHex.length) {
    return false;
  }
  var diff = 0;
  for (var i = 0; i < actual.length; i++) {
    diff |= actual.codeUnitAt(i) ^ expectedFingerprintHex.codeUnitAt(i);
  }
  return diff == 0;
}

/// Creates a [dart:io] [HttpClient] configured with strict TLS certificate pinning.
///
/// Uses an empty [SecurityContext] (`withTrustedRoots: false`) so that self-signed
/// certificates always pass through `badCertificateCallback` and system CAs cannot
/// bypass pinning.
HttpClient createPinnedHttpClient({
  required String expectedFingerprintHex,
  Duration connectionTimeout = DropLinkConstants.apiTimeout,
}) {
  final context = SecurityContext(withTrustedRoots: false);
  final client = HttpClient(context: context);
  client.connectionTimeout = connectionTimeout;
  client.badCertificateCallback =
      (X509Certificate cert, String host, int port) {
    return verifyPinnedCertificate(cert, expectedFingerprintHex);
  };
  return client;
}
