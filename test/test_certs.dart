import 'dart:convert';
import 'dart:io';

const testCert1Fingerprint =
    'a89b11099379a0470d67736a3cc871cf3e7ba80266cbaca66254587b90d9a44c';

const testCert1Pem = '''
-----BEGIN CERTIFICATE-----
MIIBpjCCAUugAwIBAgIUPqcswnVJhBWqHrChcBMDJ4sp2kswCgYIKoZIzj0EAwIw
GjEYMBYGA1UEAwwPZHJvcGxpbmstdGVzdC0xMB4XDTI2MTIwMjE3NDIwN1oXDTM2
MTEyOTE3NDIwN1owGjEYMBYGA1UEAwwPZHJvcGxpbmstdGVzdC0xMFkwEwYHKoZI
zj0CAQYIKoZIzj0DAQcDQgAEua3VknDi7nLsyw1XhsRQMZDC7pyxe8pdd5HQqK5B
2xlLgENu2Fqqdo5a59ynC6/rzLwa3qPNfEy8HY9o6gDdlKNvMG0wHQYDVR0OBBYE
FIo4BIqC36Umca+ynXXRrhJoPIfvMB8GA1UdIwQYMBaAFIo4BIqC36Umca+ynXXR
rhJoPIfvMA8GA1UdEwEB/wQFMAMBAf8wGgYDVR0RBBMwEYcEfwAAAYIJbG9jYWxo
b3N0MAoGCCqGSM49BAMCA0kAMEYCIQCExk4xTTTDZrEWX7IkXWzh9lDfBKfB3hLF
F9MoOwjhtwIhANcCh/Hn3aTbPZKvid4ArONVRF8pqycRzURsjgtQHkV+
-----END CERTIFICATE-----
''';

const testKey1Pem = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgqdaMfW0bcJsR8uz8
2/dPelcm69DXy4aG3VLXAGkS35GhRANCAAS5rdWScOLucuzLDVeGxFAxkMLunLF7
yl13kdCorkHbGUuAQ27YWqp2jlrn3KcLr+vMvBreo818TLwdj2jqAN2U
-----END PRIVATE KEY-----
''';

const testCert2Fingerprint =
    '3776ecfdde9a61d805acdc669fbaa5f7c97b0bbfba141124fc36c0129f1b149c';

SecurityContext createTestServerSecurityContext() {
  return SecurityContext()
    ..useCertificateChainBytes(utf8.encode(testCert1Pem))
    ..usePrivateKeyBytes(utf8.encode(testKey1Pem));
}
