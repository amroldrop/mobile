import 'package:flutter/material.dart';

import '../core/formatters.dart';
import '../models/transfer_item.dart';

class TransferTile extends StatelessWidget {
  const TransferTile({
    super.key,
    required this.item,
    required this.onCancel,
    required this.onRetry,
    required this.onRemove,
    this.onPause,
    this.onResume,
  });

  final TransferItem item;
  final VoidCallback onCancel;
  final VoidCallback onRetry;
  final VoidCallback onRemove;
  final VoidCallback? onPause;
  final VoidCallback? onResume;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isUpload = item.direction == TransferDirection.upload;
    final percent = (item.progress * 100).round();

    final Color accentColor = switch (item.status) {
      TransferStatus.completed => const Color(0xFF059669),
      TransferStatus.failed => scheme.error,
      TransferStatus.cancelled => scheme.outline,
      TransferStatus.paused => const Color(0xFFD97706),
      TransferStatus.transferring => scheme.primary,
      TransferStatus.pending => scheme.secondary,
    };

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    isUpload
                        ? Icons.upload_rounded
                        : Icons.download_rounded,
                    color: accentColor,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${isUpload ? "Sending to PC" : "Receiving from PC"} • ${formatBytes(item.fileSize)}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
                if (item.canCancel) ...[
                  if (item.canPause && onPause != null)
                    IconButton(
                      tooltip: 'Pause transfer',
                      onPressed: onPause,
                      icon: const Icon(Icons.pause_rounded),
                    ),
                  if (item.canResume && onResume != null)
                    IconButton(
                      tooltip: 'Resume transfer',
                      onPressed: onResume,
                      icon: const Icon(Icons.play_arrow_rounded),
                    ),
                  IconButton(
                    tooltip: 'Cancel transfer',
                    onPressed: onCancel,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ] else if (item.canRetry) ...[
                  IconButton(
                    tooltip: 'Retry transfer',
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                  IconButton(
                    tooltip: 'Remove',
                    onPressed: onRemove,
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
                ] else
                  IconButton(
                    tooltip: 'Remove',
                    onPressed: onRemove,
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
              ],
            ),
            if (item.status == TransferStatus.transferring ||
                item.status == TransferStatus.pending) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: item.fileSize > 0 ? item.progress : null,
                  minHeight: 6,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${formatBytes(item.bytesTransferred)} / ${formatBytes(item.fileSize)} ($percent%)',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                  Text(
                    '${formatSpeed(item.speedBytesPerSec)} • ETA ${formatEta(item.etaSeconds)}',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ],
              ),
            ] else if (item.status == TransferStatus.completed) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    item.sha256Verified
                        ? Icons.verified_rounded
                        : Icons.check_circle_outline_rounded,
                    size: 16,
                    color: const Color(0xFF059669),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    item.sha256Verified
                        ? 'Completed • SHA-256 verified'
                        : 'Completed',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: const Color(0xFF059669),
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ],
              ),
            ] else if (item.status == TransferStatus.failed) ...[
              const SizedBox(height: 8),
              Text(
                item.errorMessage ?? 'Transfer failed',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.error,
                    ),
              ),
            ] else if (item.status == TransferStatus.cancelled) ...[
              const SizedBox(height: 8),
              Text(
                'Cancelled',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
