import 'package:droplink/core/formatters.dart';
import 'package:droplink/models/transfer_item.dart';
import 'package:droplink/models/ws_event.dart';
import 'package:droplink/transfer/transfer_metrics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TransferSpeedCalculator', () {
    test('computes speed and ETA monotonically with injected clock', () {
      var now = DateTime.utc(2026, 12, 2, 12, 0, 0);
      final calc = TransferSpeedCalculator(clock: () => now);

      final first = calc.update(bytesTransferred: 0, totalBytes: 10 * 1024 * 1024);
      expect(first.speedBytesPerSec, 0.0);
      expect(first.etaSeconds, isNull);

      // +1 second, 2 MB transferred
      now = now.add(const Duration(seconds: 1));
      final second = calc.update(
        bytesTransferred: 2 * 1024 * 1024,
        totalBytes: 10 * 1024 * 1024,
      );
      expect(second.speedBytesPerSec, closeTo(2 * 1024 * 1024, 1));
      expect(second.etaSeconds, 4);

      // +1 second, 4 MB transferred total
      now = now.add(const Duration(seconds: 1));
      final third = calc.update(
        bytesTransferred: 4 * 1024 * 1024,
        totalBytes: 10 * 1024 * 1024,
      );
      expect(third.speedBytesPerSec, closeTo(2 * 1024 * 1024, 1));
      expect(third.etaSeconds, 3);

      // Completed
      now = now.add(const Duration(seconds: 3));
      final done = calc.update(
        bytesTransferred: 10 * 1024 * 1024,
        totalBytes: 10 * 1024 * 1024,
      );
      expect(done.etaSeconds, isNull);
    });
  });

  group('TransferItem & formatters', () {
    test('parses TransferItem JSON and computes progress/state flags', () {
      final item = TransferItem.fromJson({
        'transfer_id': 'tr_1',
        'file_name': 'video.mp4',
        'file_size': 1000,
        'bytes_transferred': 250,
        'mime_type': 'video/mp4',
        'direction': 'upload',
        'status': 'transferring',
        'sha256': null,
        'sha256_verified': false,
        'speed_bytes_per_sec': 500.0,
        'eta_seconds': 2,
        'supports_range': true,
        'error_message': null,
        'created_at': 100,
        'updated_at': 101,
      });

      expect(item.transferId, 'tr_1');
      expect(item.direction, TransferDirection.upload);
      expect(item.status, TransferStatus.transferring);
      expect(item.progress, closeTo(0.25, 0.0001));
      expect(item.isActive, isTrue);
      expect(item.canCancel, isTrue);
      expect(item.canRetry, isFalse);

      final failed = item.copyWith(
        status: TransferStatus.failed,
        errorMessage: 'Network dropped',
      );
      expect(failed.isTerminal, isTrue);
      expect(failed.canRetry, isTrue);
      expect(failed.canCancel, isFalse);
    });

    test('parses WebSocket transfer and device events', () {
      final evt = DropLinkWsEvent.fromJson({
        'event': 'transfer_completed',
        'timestamp': 1700000000,
        'data': {
          'transfer_id': 'tr_9',
          'file_name': 'report.pdf',
          'file_size': 2048,
          'bytes_transferred': 2048,
          'direction': 'download',
          'status': 'completed',
          'sha256': 'a' * 64,
          'sha256_verified': true,
          'speed_bytes_per_sec': 1024,
          'supports_range': true,
          'created_at': 1,
          'updated_at': 2,
        },
      });
      expect(evt.type, DropLinkEventType.transferCompleted);
      expect(evt.transferItem?.transferId, 'tr_9');
      expect(evt.transferItem?.sha256Verified, isTrue);

      final pausedEvt = DropLinkWsEvent.fromJson({
        'event': 'transfer_paused',
        'timestamp': 1700000001,
        'data': {
          'transfer_id': 'tr_10',
          'file_name': 'archive.zip',
          'file_size': 4096,
          'bytes_transferred': 1024,
          'direction': 'download',
          'status': 'paused',
          'sha256_verified': false,
          'speed_bytes_per_sec': 0,
          'supports_range': true,
          'created_at': 1,
          'updated_at': 2,
        },
      });
      expect(pausedEvt.type, DropLinkEventType.transferPaused);
      final pausedItem = pausedEvt.transferItem!;
      expect(pausedItem.status, TransferStatus.paused);
      expect(pausedItem.isActive, isTrue);
      expect(pausedItem.isTerminal, isFalse);
      expect(pausedItem.canPause, isFalse);
      expect(pausedItem.canResume, isTrue);
      expect(pausedItem.canCancel, isTrue);

      final resumedEvt = DropLinkWsEvent.fromJson({
        'event': 'transfer_resumed',
        'timestamp': 1700000002,
        'data': {
          'transfer_id': 'tr_10',
          'file_name': 'archive.zip',
          'file_size': 4096,
          'bytes_transferred': 1024,
          'direction': 'download',
          'status': 'transferring',
          'sha256_verified': false,
          'speed_bytes_per_sec': 512,
          'supports_range': true,
          'created_at': 1,
          'updated_at': 3,
        },
      });
      expect(resumedEvt.type, DropLinkEventType.transferResumed);
      expect(resumedEvt.transferItem?.status, TransferStatus.transferring);
      expect(resumedEvt.transferItem?.canPause, isTrue);

      final clipboardEvt = DropLinkWsEvent.fromJson({
        'event': 'clipboard_updated',
        'timestamp': 1700000003,
        'data': {'text': 'hello from desktop', 'source_device': 'win'},
      });
      expect(clipboardEvt.type, DropLinkEventType.clipboardUpdated);
      expect(clipboardEvt.transferItem, isNull);
      expect(clipboardEvt.data['text'], 'hello from desktop');

      final linkEvt = DropLinkWsEvent.fromJson({
        'event': 'link_shared',
        'timestamp': 1700000004,
        'data': {'url': 'https://amroldrop.github.io/web-ui/', 'title': 'AmrolDrop'},
      });
      expect(linkEvt.type, DropLinkEventType.linkShared);
      expect(linkEvt.transferItem, isNull);
      expect(linkEvt.data['url'], 'https://amroldrop.github.io/web-ui/');
    });

    test('formatters and filename sanitization', () {
      expect(formatBytes(0), '0 B');
      expect(formatBytes(1536), '1.5 KB');
      expect(formatSpeed(2 * 1024 * 1024), '2.00 MB/s');
      expect(formatEta(75), '1m 15s');
      expect(sanitizeFileName('../../etc/passwd'), 'passwd');
      expect(sanitizeFileName('C:\\temp\\my<file>.txt'), 'my_file_.txt');
    });
  });
}
