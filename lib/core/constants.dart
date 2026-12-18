/// Application-wide constants for AmrolDrop mobile.
abstract final class DropLinkConstants {
  static const String appName = 'AmrolDrop';
  static const String fallbackAppVersion = '0.4.1';
  static const String githubMobileLatestReleaseApi =
      'https://api.github.com/repos/amroldrop/mobile/releases/latest';
  static const String githubMobileReleasesUrl =
      'https://github.com/amroldrop/mobile/releases';
  static const int protocolVersion = 1;
  static const int transferChunkSizeBytes = 256 * 1024;
  static const int safWriteCoalesceBytes = 512 * 1024;
  static const int progressEmitIntervalMs = 200;
  static const int maxQrPayloadLength = 8192;
  static const String safMethodChannelName = 'com.droplink.droplink/saf';
  static const Duration apiTimeout = Duration(seconds: 15);
  static const Duration wsReconnectBaseDelay = Duration(seconds: 2);
  static const Duration wsReconnectMaxDelay = Duration(seconds: 20);
}
