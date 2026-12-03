/// Computes smoothed transfer speed (bytes/sec) and ETA (seconds).
class TransferSpeedCalculator {
  TransferSpeedCalculator({DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  DateTime? _startTime;
  DateTime? _lastSampleTime;
  int _lastSampleBytes = 0;
  double _emaSpeed = 0.0;

  double get currentSpeedBytesPerSec => _emaSpeed;

  void reset() {
    _startTime = null;
    _lastSampleTime = null;
    _lastSampleBytes = 0;
    _emaSpeed = 0.0;
  }

  /// Updates the calculator with the total [bytesTransferred] so far and returns
  /// `(speedBytesPerSec, etaSeconds)`.
  ({double speedBytesPerSec, int? etaSeconds}) update({
    required int bytesTransferred,
    required int totalBytes,
  }) {
    final now = _clock();
    if (_startTime == null) {
      _startTime = now;
      _lastSampleTime = now;
      _lastSampleBytes = bytesTransferred;
      return (speedBytesPerSec: 0.0, etaSeconds: null);
    }

    final deltaMs = now.difference(_lastSampleTime!).inMilliseconds;
    if (deltaMs >= 200) {
      final deltaBytes = bytesTransferred - _lastSampleBytes;
      if (deltaBytes >= 0) {
        final instantSpeed = (deltaBytes * 1000.0) / deltaMs;
        if (_emaSpeed <= 0) {
          _emaSpeed = instantSpeed;
        } else {
          // Smooth exponential moving average to avoid jumpy UI readouts.
          _emaSpeed = (_emaSpeed * 0.65) + (instantSpeed * 0.35);
        }
      }
      _lastSampleTime = now;
      _lastSampleBytes = bytesTransferred;
    } else if (_emaSpeed <= 0) {
      final totalElapsedMs = now.difference(_startTime!).inMilliseconds;
      if (totalElapsedMs > 0 && bytesTransferred > 0) {
        _emaSpeed = (bytesTransferred * 1000.0) / totalElapsedMs;
      }
    }

    final eta = computeEtaSeconds(
      totalBytes: totalBytes,
      bytesTransferred: bytesTransferred,
      speedBytesPerSec: _emaSpeed,
    );
    return (speedBytesPerSec: _emaSpeed, etaSeconds: eta);
  }

  static int? computeEtaSeconds({
    required int totalBytes,
    required int bytesTransferred,
    required double speedBytesPerSec,
  }) {
    if (totalBytes <= 0 ||
        bytesTransferred >= totalBytes ||
        speedBytesPerSec <= 0 ||
        speedBytesPerSec.isNaN ||
        speedBytesPerSec.isInfinite) {
      return null;
    }
    final remaining = totalBytes - bytesTransferred;
    return (remaining / speedBytesPerSec).ceil();
  }
}
