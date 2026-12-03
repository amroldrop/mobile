import 'package:flutter/material.dart';

import '../core/formatters.dart';
import '../core/lifecycle_state.dart';
import '../models/paired_credentials.dart';

class ConnectedLaptopCard extends StatelessWidget {
  const ConnectedLaptopCard({
    super.key,
    required this.state,
    required this.credentials,
    required this.onScanQr,
    required this.onReconnect,
    required this.onDisconnect,
    required this.onEditEndpoint,
  });

  final ConnectionLifecycleState state;
  final PairedCredentials? credentials;
  final VoidCallback onScanQr;
  final VoidCallback onReconnect;
  final VoidCallback onDisconnect;
  final VoidCallback onEditEndpoint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final creds = credentials;

    if (creds == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.laptop_windows_rounded,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Pair with Windows PC',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        Text(
                          'Offline direct transfer over Mobile Hotspot or LAN',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: state.isBusy ? null : onScanQr,
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                  label: const Text('Scan Pairing QR Code'),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final isReady = state.isReadyForTransfer;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: isReady
                        ? const Color(0xFF10B981).withValues(alpha: 0.14)
                        : scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.laptop_windows_rounded,
                    color: isReady
                        ? const Color(0xFF059669)
                        : scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        creds.laptopName,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${creds.host}:${creds.port}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontFamily: 'monospace',
                            ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Update host IP / port',
                  onPressed: state.isBusy ? null : onEditEndpoint,
                  icon: const Icon(Icons.edit_location_alt_outlined),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.shield_outlined, size: 15, color: scheme.primary),
                  const SizedBox(width: 6),
                  Text(
                    'TLS Pin: ${shortFingerprint(creds.fingerprint)}',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          fontFamily: 'monospace',
                        ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                if (isReady)
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onDisconnect,
                      icon: const Icon(Icons.link_off_rounded, size: 18),
                      label: const Text('Disconnect'),
                    ),
                  )
                else ...[
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: state.isBusy ? null : onReconnect,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Reconnect'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: state.isBusy ? null : onScanQr,
                    icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                    label: const Text('New QR'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
