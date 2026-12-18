import 'package:droplink/models/sync_rule.dart';
import 'package:droplink/models/ws_event.dart';
import 'package:droplink/services/app_update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Android Share Intent parsing', () {
    test('parses single and multiple shared file URIs', () {
      final payload = SharedIntentPayload.fromPlatformMap({
        'type': 'files',
        'files': [
          {
            'uri': 'content://media/external/images/1',
            'fileName': 'IMG_001.jpg',
            'fileSize': 123456,
            'mimeType': 'image/jpeg',
          },
          {
            'uri': 'content://media/external/video/2',
            'fileName': 'VID_002.mp4',
            'fileSize': 987654,
            'mimeType': 'video/mp4',
          },
        ],
      });

      expect(payload, isNotNull);
      expect(payload!.kind, SharedIntentKind.files);
      expect(payload.files.length, 2);
      expect(payload.files[0].fileName, 'IMG_001.jpg');
      expect(payload.files[1].fileSize, 987654);
    });

    test('distinguishes shared URLs from plain text', () {
      final urlPayload = SharedIntentPayload.fromPlatformMap({
        'type': 'text',
        'text': 'https://amroldrop.github.io/web-ui/',
        'subject': 'AmrolDrop',
      });
      expect(urlPayload, isNotNull);
      expect(urlPayload!.kind, SharedIntentKind.url);
      expect(urlPayload.subject, 'AmrolDrop');

      final textPayload = SharedIntentPayload.fromPlatformMap({
        'type': 'text',
        'text': 'Meeting notes for tomorrow',
      });
      expect(textPayload, isNotNull);
      expect(textPayload!.kind, SharedIntentKind.text);
      expect(textPayload.text, 'Meeting notes for tomorrow');

      expect(SharedIntentPayload.fromPlatformMap(null), isNull);
      expect(SharedIntentPayload.fromPlatformMap({'type': 'text', 'text': '   '}), isNull);
    });
  });

  group('FolderSyncRule & WS sync events', () {
    test('parses FolderSyncRule, SyncManifestEntry, and sync WS events', () {
      final rule = FolderSyncRule.fromJson({
        'ruleId': 'rule_1',
        'localDir': r'C:\Users\Test\Sync\Camera',
        'remoteLabel': 'DCIM/Camera',
        'remoteUri': 'content://com.android.externalstorage.documents/tree/primary%3ADCIM',
        'direction': 'android_to_windows',
        'enabled': true,
        'paused': false,
        'filesSynced': 14,
      });
      expect(rule.ruleId, 'rule_1');
      expect(rule.remoteLabel, 'DCIM/Camera');
      expect(rule.filesSynced, 14);
      expect(rule.paused, isFalse);

      final entry = SyncManifestEntry.fromJson({
        'relativePath': '2026/IMG_01.jpg',
        'fileSize': 2048,
        'modifiedAt': 1764700000,
      });
      expect(entry.relativePath, '2026/IMG_01.jpg');
      expect(entry.fileSize, 2048);

      final updatedEvt = DropLinkWsEvent.fromJson({
        'event': 'sync_rules_updated',
        'timestamp': 1764700001,
        'data': {'rules': []},
      });
      expect(updatedEvt.type, DropLinkEventType.syncRulesUpdated);

      final triggeredEvt = DropLinkWsEvent.fromJson({
        'event': 'sync_triggered',
        'timestamp': 1764700002,
        'data': {'ruleId': 'rule_1', 'remoteLabel': 'DCIM/Camera'},
      });
      expect(triggeredEvt.type, DropLinkEventType.syncTriggered);
    });
  });

  group('AppUpdateService', () {
    test('compares semver versions and selects matching ABI APK asset', () {
      expect(AppUpdateService.isNewerVersion('v0.4.2', '0.4.1+5'), isTrue);
      expect(AppUpdateService.isNewerVersion('v0.5.0', '0.4.9'), isTrue);
      expect(AppUpdateService.isNewerVersion('v0.4.1', '0.4.1'), isFalse);
      expect(AppUpdateService.isNewerVersion('v0.4.0', '0.4.1'), isFalse);

      final assets = [
        {
          'name': 'app-armeabi-v7a-release.apk',
          'browser_download_url': 'https://example.com/v7a.apk',
        },
        {
          'name': 'app-arm64-v8a-release.apk',
          'browser_download_url': 'https://example.com/arm64.apk',
        },
      ];
      expect(
        AppUpdateService.selectBestApkUrl(assets, ['arm64-v8a', 'armeabi-v7a']),
        'https://example.com/arm64.apk',
      );
      expect(
        AppUpdateService.selectBestApkUrl(assets, ['armeabi-v7a']),
        'https://example.com/v7a.apk',
      );
    });
  });
}
