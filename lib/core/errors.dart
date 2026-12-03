/// Structured domain and protocol exceptions for DropLink.
class DropLinkException implements Exception {
  const DropLinkException({
    required this.code,
    required this.message,
    this.details,
    this.statusCode,
  });

  final String code;
  final String message;
  final Object? details;
  final int? statusCode;

  bool get isAuthFailure =>
      statusCode == 401 ||
      statusCode == 403 ||
      code == 'unauthorized' ||
      code == 'session_expired' ||
      code == 'device_revoked' ||
      code == 'token_expired' ||
      code == 'invalid_token';

  @override
  String toString() => 'DropLinkException($code, status=$statusCode): $message';
}

class QrValidationException extends DropLinkException {
  const QrValidationException(String message, {super.code = 'invalid_qr'})
      : super(message: message);
}

class CertificatePinningException extends DropLinkException {
  const CertificatePinningException(String message)
      : super(code: 'tls_pin_mismatch', message: message);
}

class TransferCancelledException extends DropLinkException {
  const TransferCancelledException([String message = 'Transfer cancelled'])
      : super(code: 'transfer_cancelled', message: message);
}

class ChecksumMismatchException extends DropLinkException {
  const ChecksumMismatchException({
    required this.expected,
    required this.actual,
  }) : super(
          code: 'checksum_mismatch',
          message:
              'SHA-256 verification failed (expected $expected, got $actual)',
        );

  final String expected;
  final String actual;
}

class InsufficientStorageException extends DropLinkException {
  const InsufficientStorageException({
    required this.requiredBytes,
    required this.availableBytes,
  }) : super(
          code: 'insufficient_storage',
          message: 'Not enough free storage space for incoming file',
        );

  final int requiredBytes;
  final int availableBytes;
}
