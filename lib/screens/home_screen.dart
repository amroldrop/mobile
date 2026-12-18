import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/errors.dart';
import '../core/formatters.dart';
import '../core/lifecycle_state.dart';
import '../networking/wifi_network_service.dart';
import '../services/droplink_app_controller.dart';
import '../widgets/connected_laptop_card.dart';
import '../widgets/lifecycle_banner.dart';
import '../widgets/transfer_tile.dart';
import 'qr_scanner_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.controller});

  final DropLinkAppController controller;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Future<void> _openScannerAndPair() async {
    final raw = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const QrScannerScreen()),
    );
    if (raw == null || !mounted) return;
    try {
      await widget.controller.pairWithQrPayload(raw);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Paired and connected securely')),
        );
      }
    } catch (e) {
      if (mounted) {
        final ssid = widget.controller.pairing.pendingHotspotSsid;
        final pass = widget.controller.pairing.pendingHotspotPassphrase;
        if (ssid != null && ssid.isNotEmpty) {
          await _showHotspotFallbackDialog(ssid, pass, raw);
        } else {
          final msg = e is DropLinkException ? e.message : e.toString();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(msg)),
          );
        }
      }
    }
  }

  Future<void> _showHotspotFallbackDialog(
    String ssid,
    String? passphrase,
    String rawQr,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Connect to PC Hotspot'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Android could not join the hotspot automatically. Connect to this Wi-Fi network and tap Retry:',
            ),
            const SizedBox(height: 12),
            SelectableText('Wi-Fi Name: $ssid',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            if (passphrase != null && passphrase.isNotEmpty) ...[
              const SizedBox(height: 4),
              SelectableText('Password: $passphrase',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ],
          ],
        ),
        actions: [
          if (passphrase != null && passphrase.isNotEmpty)
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: passphrase));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Hotspot password copied')),
                );
              },
              child: const Text('Copy Password'),
            ),
          TextButton(
            onPressed: () => WifiNetworkService().openWifiSettings(),
            child: const Text('Open Wi-Fi'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              try {
                await widget.controller.pairWithQrPayload(rawQr);
              } catch (err) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(err.toString())),
                  );
                }
              }
            },
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Future<void> _editEndpointAndReconnect() async {
    final creds = widget.controller.pairing.activeCredentials;
    if (creds == null) return;
    final hostController = TextEditingController(text: creds.host);
    final portController = TextEditingController(text: creds.port.toString());

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Update Host IP / Port'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'If Windows Mobile Hotspot assigned a new local IP, enter it here to reconnect using your pinned certificate.',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: hostController,
              decoration: const InputDecoration(labelText: 'Host IP'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: portController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Port'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Reconnect'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final host = hostController.text.trim();
      final port = int.tryParse(portController.text.trim());
      await widget.controller.reconnect(overrideHost: host, overridePort: port);
    }
  }

  Future<void> _sendFiles({bool mediaOnly = false}) async {
    try {
      final count = await widget.controller.pickAndSendFiles(mediaOnly: mediaOnly);
      if (count > 0 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              count == 1 ? 'Queued 1 file to send' : 'Queued $count files to send',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        final msg = e is DropLinkException ? e.message : e.toString();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg)),
        );
      }
    }
  }

  Future<void> _pushClipboard() async {
    try {
      await widget.controller.pushClipboardToHost();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Clipboard sent to Windows PC')),
        );
      }
    } catch (e) {
      if (mounted) {
        final msg = e is DropLinkException ? e.message : e.toString();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      }
    }
  }

  Future<void> _shareLinkDialog() async {
    final urlController = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Send Link to Windows'),
        content: TextField(
          controller: urlController,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'URL',
            hintText: 'https://...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(urlController.text.trim()),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    if (url == null || url.isEmpty || !mounted) return;
    try {
      await widget.controller.shareLinkToHost(url);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Link sent to Windows PC')),
        );
      }
    } catch (e) {
      if (mounted) {
        final msg = e is DropLinkException ? e.message : e.toString();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final pairing = widget.controller.pairing;
        final transfersCtrl = widget.controller.transfers;
        final settings = widget.controller.settings;
        final scheme = Theme.of(context).colorScheme;
        final isReady = pairing.state.isReadyForTransfer;

        final active = transfersCtrl.activeTransfers;
        final recent = transfersCtrl.recentTransfers;

        return Scaffold(
          appBar: AppBar(
            title: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(7),
                  child: Image.asset(
                    'assets/images/amroldrop_icon.png',
                    width: 28,
                    height: 28,
                    fit: BoxFit.contain,
                    excludeFromSemantics: true,
                  ),
                ),
                const SizedBox(width: 10),
                const Text('AmrolDrop'),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Scan QR Code',
                onPressed: _openScannerAndPair,
                icon: const Icon(Icons.qr_code_scanner_rounded),
              ),
              IconButton(
                tooltip: 'Settings',
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          SettingsScreen(controller: widget.controller),
                    ),
                  );
                },
                icon: const Icon(Icons.settings_outlined),
              ),
            ],
          ),
          body: RefreshIndicator(
            onRefresh: () async {
              if (isReady) {
                await transfersCtrl.syncFromServer();
              } else if (pairing.activeCredentials != null) {
                await widget.controller.reconnect();
              }
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                if (widget.controller.availableUpdate != null) ...[
                  Card(
                    color: scheme.primaryContainer,
                    margin: const EdgeInsets.only(bottom: 10),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.system_update_rounded,
                            color: scheme.onPrimaryContainer,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'AmrolDrop v${widget.controller.availableUpdate!.latestVersion} is available',
                              style: TextStyle(
                                color: scheme.onPrimaryContainer,
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: widget.controller.openUpdateDownload,
                            child: const Text('Update'),
                          ),
                          IconButton(
                            tooltip: 'Dismiss',
                            onPressed: widget.controller.dismissUpdate,
                            icon: Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: scheme.onPrimaryContainer,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                LifecycleBanner(
                  state: pairing.state,
                  laptopName: pairing.activeCredentials?.laptopName,
                  errorMessage: pairing.errorMessage,
                  onScanQr: _openScannerAndPair,
                  onReconnect: () => widget.controller.reconnect(),
                ),
                if (widget.controller.noticeMessage != null) ...[
                  const SizedBox(height: 10),
                  MaterialBanner(
                    content: Text(widget.controller.noticeMessage!),
                    actions: [
                      TextButton(
                        onPressed: widget.controller.pickReceiveFolder,
                        child: const Text('Choose Folder'),
                      ),
                      TextButton(
                        onPressed: widget.controller.clearNotice,
                        child: const Text('Dismiss'),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                ConnectedLaptopCard(
                  state: pairing.state,
                  credentials: pairing.activeCredentials,
                  onScanQr: _openScannerAndPair,
                  onReconnect: () => widget.controller.reconnect(),
                  onDisconnect: pairing.disconnect,
                  onEditEndpoint: _editEndpointAndReconnect,
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Card(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: isReady ? _sendFiles : null,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.upload_file_rounded,
                                  color: isReady
                                      ? scheme.primary
                                      : scheme.outline,
                                  size: 26,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  'Send Files',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  isReady
                                      ? 'Photos, videos, docs, any file'
                                      : 'Connect to PC first',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Card(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: widget.controller.pickReceiveFolder,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  settings.hasReceiveFolder &&
                                          widget.controller.safFolderValid
                                      ? Icons.folder_copy_rounded
                                      : Icons.create_new_folder_outlined,
                                  color: settings.hasReceiveFolder
                                      ? const Color(0xFF059669)
                                      : scheme.secondary,
                                  size: 26,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  'Receive Folder',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  settings.hasReceiveFolder
                                      ? '${settings.safFolderName ?? "Selected"} • ${widget.controller.availableStorageBytes != null ? formatBytes(widget.controller.availableStorageBytes!) : "Ready"}'
                                      : 'Tap to pick SAF folder',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed:
                            isReady ? () => _sendFiles(mediaOnly: true) : null,
                        icon: const Icon(Icons.photo_library_outlined, size: 18),
                        label: const Text('Photos & Videos'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: isReady ? _shareLinkDialog : null,
                        icon: const Icon(Icons.link_rounded, size: 18),
                        label: const Text('Send Link'),
                      ),
                    ),
                  ],
                ),
                if (settings.clipboardSyncEnabled && isReady) ...[
                  const SizedBox(height: 10),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.content_paste_rounded),
                      title: const Text('Clipboard Sync'),
                      subtitle: Text(
                        transfersCtrl.latestClipboardText != null
                            ? 'From ${transfersCtrl.latestClipboardSource}: ${transfersCtrl.latestClipboardText}'
                            : 'Tap Send to push Android clipboard to Windows',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Wrap(
                        spacing: 4,
                        children: [
                          if (transfersCtrl.latestClipboardText != null)
                            IconButton(
                              tooltip: 'Copy to Android',
                              onPressed: () async {
                                await widget.controller
                                    .copyHostClipboardToDevice();
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Copied to Android clipboard'),
                                    ),
                                  );
                                }
                              },
                              icon: const Icon(Icons.copy_rounded),
                            ),
                          TextButton(
                            onPressed: _pushClipboard,
                            child: const Text('Send'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Transfers',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    if (recent.isNotEmpty)
                      TextButton(
                        onPressed: transfersCtrl.clearCompleted,
                        child: const Text('Clear recent'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (active.isEmpty && recent.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 28,
                        horizontal: 20,
                      ),
                      child: Column(
                        children: [
                          Icon(
                            Icons.swap_horiz_rounded,
                            size: 36,
                            color: scheme.outline,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'No transfers yet',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Send files from this phone or drop files onto AmrolDrop Desktop on Windows.',
                            textAlign: TextAlign.center,
                            style:
                                Theme.of(context).textTheme.bodySmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  ...active.map(
                    (t) => TransferTile(
                      item: t,
                      onPause: () => transfersCtrl.pauseTransfer(t.transferId),
                      onResume: () => transfersCtrl.resumeTransfer(t.transferId),
                      onCancel: () => transfersCtrl.cancelTransfer(t.transferId),
                      onRetry: () => transfersCtrl.retryTransfer(t.transferId),
                      onRemove: () => transfersCtrl.removeTransfer(t.transferId),
                    ),
                  ),
                  ...recent.map(
                    (t) => TransferTile(
                      item: t,
                      onCancel: () => transfersCtrl.cancelTransfer(t.transferId),
                      onRetry: () => transfersCtrl.retryTransfer(t.transferId),
                      onRemove: () => transfersCtrl.removeTransfer(t.transferId),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
