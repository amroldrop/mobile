/// Formatting and validation utilities used across DropLink mobile.
String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  double value = bytes.toDouble();
  int unitIndex = 0;
  while (value >= 1024 && unitIndex < units.length - 1) {
    value /= 1024;
    unitIndex++;
  }
  final decimals = unitIndex == 0 ? 0 : (value >= 100 ? 0 : 1);
  return '${value.toStringAsFixed(decimals)} ${units[unitIndex]}';
}

String formatSpeed(double bytesPerSec) {
  if (bytesPerSec <= 0 || bytesPerSec.isNaN || bytesPerSec.isInfinite) {
    return '0 B/s';
  }
  final mbPerSec = bytesPerSec / (1024 * 1024);
  if (mbPerSec >= 0.1) {
    return '${mbPerSec.toStringAsFixed(mbPerSec >= 10 ? 1 : 2)} MB/s';
  }
  final kbPerSec = bytesPerSec / 1024;
  if (kbPerSec >= 1) {
    return '${kbPerSec.toStringAsFixed(0)} KB/s';
  }
  return '${bytesPerSec.toStringAsFixed(0)} B/s';
}

String formatEta(int? etaSeconds) {
  if (etaSeconds == null || etaSeconds < 0) return '--';
  if (etaSeconds < 60) return '${etaSeconds}s';
  final minutes = etaSeconds ~/ 60;
  final seconds = etaSeconds % 60;
  if (minutes < 60) {
    return seconds > 0 ? '${minutes}m ${seconds}s' : '${minutes}m';
  }
  final hours = minutes ~/ 60;
  final remMinutes = minutes % 60;
  return remMinutes > 0 ? '${hours}h ${remMinutes}m' : '${hours}h';
}

String shortFingerprint(String fingerprint) {
  if (fingerprint.length <= 16) return fingerprint;
  return '${fingerprint.substring(0, 8)}...${fingerprint.substring(fingerprint.length - 8)}';
}

bool isValidSha256Hex(String value) {
  return RegExp(r'^[0-9a-f]{64}$').hasMatch(value);
}

String sanitizeFileName(String rawName) {
  final lastSegment = rawName.replaceAll('\\', '/').split('/').last;
  final cleaned = lastSegment
      .replaceAll(RegExp(r'[\x00-\x1F<>:"|?*]'), '_')
      .trim();
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
    return 'droplink_file';
  }
  return cleaned;
}
