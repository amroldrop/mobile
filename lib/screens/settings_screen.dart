import 'package:flutter/material.dart';

import '../core/formatters.dart';
import '../models/paired_credentials.dart';
import '../services/droplink_app_controller.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.controller});

  final DropLinkAppController controller;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _deviceNameController;

  @override
  void initState() {
    super.initState();
    _deviceNameController = TextEditingController(
      text: widget.controller.settings.deviceName,
    );
  }

  @override
  void dispose() {
    _deviceNameController.dispose();
    super.dispose();
  }

  Future<void> _confirmRevoke(PairedCredentials creds) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Trusted Laptop?'),
        content: Text(
          'Forget "${creds.laptopName}" and revoke its stored credentials? You will need to scan a QR code to pair again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.controller.pairing.revokeLaptop(creds);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final settings = widget.controller.settings;
        final trusted = widget.controller.pairing.trustedLaptops;
        final activeKey = widget.controller.pairing.activeCredentials?.idKey;
        final scheme = Theme.of(context).colorScheme;

        return Scaffold(
          appBar: AppBar(title: const Text('Settings')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'Device Identity',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _deviceNameController,
                        decoration: const InputDecoration(
                          labelText: 'Phone Name',
                          helperText: 'Shown on Windows AmrolDrop Desktop',
                        ),
                        onSubmitted: widget.controller.updateDeviceName,
                      ),
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () {
                            widget.controller
                                .updateDeviceName(_deviceNameController.text);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Device name saved'),
                              ),
                            );
                          },
                          child: const Text('Save Name'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Receive Folder (SAF)',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 8),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(
                    settings.hasReceiveFolder
                        ? (settings.safFolderName ?? 'Selected Folder')
                        : 'No folder selected',
                  ),
                  subtitle: Text(
                    widget.controller.availableStorageBytes != null
                        ? '${formatBytes(widget.controller.availableStorageBytes!)} free'
                        : 'Uses Android Storage Access Framework',
                  ),
                  trailing: FilledButton.tonal(
                    onPressed: widget.controller.pickReceiveFolder,
                    child: Text(
                      settings.hasReceiveFolder ? 'Change' : 'Choose',
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Appearance & Connection',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 8),
              Card(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Theme',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<ThemeMode>(
                              segments: const [
                                ButtonSegment(
                                  value: ThemeMode.system,
                                  label: Text('System'),
                                ),
                                ButtonSegment(
                                  value: ThemeMode.light,
                                  label: Text('Light'),
                                ),
                                ButtonSegment(
                                  value: ThemeMode.dark,
                                  label: Text('Dark'),
                                ),
                              ],
                              selected: {settings.themeMode},
                              onSelectionChanged: (modes) {
                                widget.controller.updateThemeMode(modes.first);
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      title: const Text('Auto-reconnect on launch'),
                      subtitle: const Text(
                        'Reconnect automatically to the last trusted PC',
                      ),
                      value: settings.autoReconnect,
                      onChanged: widget.controller.updateAutoReconnect,
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      title: const Text('Clipboard Sync (explicit opt-in)'),
                      subtitle: const Text(
                        'Allow manual text clipboard sharing with paired Windows PC',
                      ),
                      value: settings.clipboardSyncEnabled,
                      onChanged: widget.controller.updateClipboardSync,
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      title: const Text('Image Clipboard Sync'),
                      subtitle: const Text(
                        'Allow syncing copied images/screenshots (up to 10 MiB)',
                      ),
                      value: settings.clipboardImageSyncEnabled,
                      onChanged: settings.clipboardSyncEnabled
                          ? widget.controller.updateClipboardImageSync
                          : null,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.system_update_rounded),
                      title: const Text('App Updates'),
                      subtitle: Text(
                        widget.controller.availableUpdate != null
                            ? 'v${widget.controller.availableUpdate!.latestVersion} available (current: v${widget.controller.appVersion})'
                            : 'Current version: v${widget.controller.appVersion}',
                      ),
                      trailing: widget.controller.checkingUpdate
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : TextButton(
                              onPressed: widget.controller.availableUpdate != null
                                  ? widget.controller.openUpdateDownload
                                  : () async {
                                      final upd = await widget.controller
                                          .checkForUpdates();
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            upd != null
                                                ? 'Update v${upd.latestVersion} available!'
                                                : 'You are on the latest version.',
                                          ),
                                        ),
                                      );
                                    },
                              child: Text(
                                widget.controller.availableUpdate != null
                                    ? 'Download'
                                    : 'Check',
                              ),
                            ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Automated Folder Sync',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      try {
                        await widget.controller.addFolderSyncRule();
                      } catch (e) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(e.toString())),
                        );
                      }
                    },
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Add Folder'),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              if (widget.controller.syncRules.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'No folder sync rules configured. Pick an Android folder to back up to Windows over local Wi-Fi.',
                    ),
                  ),
                )
              else
                ...widget.controller.syncRules.map(
                  (rule) => Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      leading: Icon(
                        Icons.folder_copy_rounded,
                        color: rule.paused
                            ? scheme.onSurfaceVariant
                            : scheme.primary,
                      ),
                      title: Text(rule.remoteLabel),
                      subtitle: Text(
                        '${rule.paused ? "Paused" : "Active"} • ${rule.filesSynced} synced\n→ ${rule.localDir}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      isThreeLine: true,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!rule.paused)
                            IconButton(
                              tooltip: 'Sync now',
                              onPressed: () =>
                                  widget.controller.runSyncRule(rule),
                              icon: const Icon(Icons.sync_rounded),
                            ),
                          IconButton(
                            tooltip: rule.paused ? 'Resume' : 'Pause',
                            onPressed: () => widget.controller
                                .toggleSyncRule(rule.ruleId, !rule.paused),
                            icon: Icon(
                              rule.paused
                                  ? Icons.play_arrow_rounded
                                  : Icons.pause_rounded,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Remove rule',
                            onPressed: () =>
                                widget.controller.removeSyncRule(rule.ruleId),
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              color: scheme.error,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 20),
              Text(
                'Trusted Laptops',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 8),
              if (trusted.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('No paired Windows PCs stored yet.'),
                  ),
                )
              else
                ...trusted.map(
                  (creds) => Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      leading: Icon(
                        Icons.laptop_windows_rounded,
                        color: creds.idKey == activeKey
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                      title: Text(creds.laptopName),
                      subtitle: Text(
                        '${creds.host}:${creds.port}\nPin: ${shortFingerprint(creds.fingerprint)}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      isThreeLine: true,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (creds.idKey != activeKey)
                            IconButton(
                              tooltip: 'Connect to this laptop',
                              onPressed: () =>
                                  widget.controller.reconnect(target: creds),
                              icon: const Icon(Icons.login_rounded),
                            ),
                          IconButton(
                            tooltip: 'Forget & revoke',
                            onPressed: () => _confirmRevoke(creds),
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              color: scheme.error,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
