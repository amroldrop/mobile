import 'package:flutter/material.dart';

import '../core/lifecycle_state.dart';

class LifecycleBanner extends StatelessWidget {
  const LifecycleBanner({
    super.key,
    required this.state,
    this.laptopName,
    this.errorMessage,
    this.onScanQr,
    this.onReconnect,
  });

  final ConnectionLifecycleState state;
  final String? laptopName;
  final String? errorMessage;
  final VoidCallback? onScanQr;
  final VoidCallback? onReconnect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (Color bg, Color fg, IconData icon) = switch (state) {
      ConnectionLifecycleState.connected => (
          const Color(0xFF10B981).withValues(alpha: 0.14),
          const Color(0xFF059669),
          Icons.verified_user_rounded,
        ),
      ConnectionLifecycleState.transferring => (
          scheme.primary.withValues(alpha: 0.14),
          scheme.primary,
          Icons.swap_vert_circle_rounded,
        ),
      ConnectionLifecycleState.pairing ||
      ConnectionLifecycleState.connecting ||
      ConnectionLifecycleState.reconnecting =>
        (
          scheme.secondary.withValues(alpha: 0.14),
          scheme.secondary,
          Icons.sync_rounded,
        ),
      ConnectionLifecycleState.connectionLost => (
          const Color(0xFFF59E0B).withValues(alpha: 0.16),
          const Color(0xFFD97706),
          Icons.wifi_off_rounded,
        ),
      ConnectionLifecycleState.sessionExpired => (
          scheme.error.withValues(alpha: 0.14),
          scheme.error,
          Icons.lock_clock_rounded,
        ),
      ConnectionLifecycleState.disconnected => (
          scheme.surfaceContainerHighest.withValues(alpha: 0.65),
          scheme.onSurfaceVariant,
          Icons.qr_code_scanner_rounded,
        ),
    };

    final subtitle = switch (state) {
      ConnectionLifecycleState.connected =>
        laptopName != null ? 'TLS-pinned link to $laptopName' : 'Encrypted local link active',
      ConnectionLifecycleState.transferring => 'Streaming encrypted files over local network',
      ConnectionLifecycleState.pairing => 'Verifying certificate fingerprint and pairing...',
      ConnectionLifecycleState.connecting ||
      ConnectionLifecycleState.reconnecting =>
        'Restoring session with ${laptopName ?? "Windows PC"}...',
      ConnectionLifecycleState.connectionLost =>
        errorMessage ?? 'Host unreachable. Check Windows Mobile Hotspot or Wi-Fi.',
      ConnectionLifecycleState.sessionExpired =>
        errorMessage ?? 'Session expired or revoked. Scan a fresh QR code.',
      ConnectionLifecycleState.disconnected =>
        'Scan the QR code on AmrolDrop Desktop to connect',
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: fg.withValues(alpha: 0.28)),
      ),
      child: Row(
        children: [
          if (state.isBusy)
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2.2, color: fg),
            )
          else
            Icon(icon, color: fg, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  state.label,
                  style: TextStyle(
                    color: fg,
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),
          if (state == ConnectionLifecycleState.connectionLost &&
              onReconnect != null)
            TextButton(
              onPressed: onReconnect,
              child: const Text('Retry'),
            )
          else if ((state == ConnectionLifecycleState.disconnected ||
                  state == ConnectionLifecycleState.sessionExpired) &&
              onScanQr != null)
            TextButton(
              onPressed: onScanQr,
              child: const Text('Scan QR'),
            ),
        ],
      ),
    );
  }
}
