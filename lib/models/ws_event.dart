import 'transfer_item.dart';

enum DropLinkEventType {
  deviceConnected,
  deviceDisconnected,
  transferStarted,
  transferProgress,
  transferPaused,
  transferResumed,
  transferCompleted,
  transferFailed,
  transferCancelled,
  clipboardUpdated,
  linkShared,
  syncRulesUpdated,
  syncTriggered,
  unknown,
}

DropLinkEventType parseEventType(String? name) {
  switch (name) {
    case 'device_connected':
      return DropLinkEventType.deviceConnected;
    case 'device_disconnected':
      return DropLinkEventType.deviceDisconnected;
    case 'transfer_started':
      return DropLinkEventType.transferStarted;
    case 'transfer_progress':
      return DropLinkEventType.transferProgress;
    case 'transfer_paused':
      return DropLinkEventType.transferPaused;
    case 'transfer_resumed':
      return DropLinkEventType.transferResumed;
    case 'transfer_completed':
      return DropLinkEventType.transferCompleted;
    case 'transfer_failed':
      return DropLinkEventType.transferFailed;
    case 'transfer_cancelled':
      return DropLinkEventType.transferCancelled;
    case 'clipboard_updated':
      return DropLinkEventType.clipboardUpdated;
    case 'link_shared':
      return DropLinkEventType.linkShared;
    case 'sync_rules_updated':
      return DropLinkEventType.syncRulesUpdated;
    case 'sync_triggered':
      return DropLinkEventType.syncTriggered;
    default:
      return DropLinkEventType.unknown;
  }
}

/// WebSocket `/api/v1/events` envelope.
class DropLinkWsEvent {
  const DropLinkWsEvent({
    required this.type,
    required this.rawEvent,
    required this.timestamp,
    required this.data,
  });

  final DropLinkEventType type;
  final String rawEvent;
  final int timestamp;
  final Map<String, dynamic> data;

  factory DropLinkWsEvent.fromJson(Map<String, dynamic> json) {
    final rawEvent = json['event'] as String? ?? '';
    final rawData = json['data'];
    return DropLinkWsEvent(
      type: parseEventType(rawEvent),
      rawEvent: rawEvent,
      timestamp: (json['timestamp'] as num?)?.toInt() ?? 0,
      data: rawData is Map<String, dynamic> ? rawData : <String, dynamic>{},
    );
  }

  TransferItem? get transferItem {
    if (type == DropLinkEventType.transferStarted ||
        type == DropLinkEventType.transferProgress ||
        type == DropLinkEventType.transferPaused ||
        type == DropLinkEventType.transferResumed ||
        type == DropLinkEventType.transferCompleted ||
        type == DropLinkEventType.transferFailed ||
        type == DropLinkEventType.transferCancelled) {
      return TransferItem.fromJson(data);
    }
    return null;
  }
}
