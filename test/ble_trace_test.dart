import 'package:flutter_test/flutter_test.dart';
import 'package:stride_free/ble_trace.dart';

void main() {
  group('BleTrace formatting', () {
    test('formats hex, separated bytes and safe ASCII', () {
      expect(BleTrace.hexBytes([0x02, 0x53, 0x01, 0xFF]), '02 53 01 FF');
      expect(BleTrace.compactHex([0x02, 0x53, 0x01, 0xFF]), '025301FF');
      expect(BleTrace.asciiBytes([0x02, 0x53, 0x01, 0xFF]), '.S..');
      expect(BleTrace.hexBytes(const []), '');
    });

    test('line contains monotonic time, wall time, direction and payload', () {
      final line = BleTrace.formatLine(
        seq: 7,
        monoUs: 1234567,
        wall: DateTime.utc(2026, 12, 29, 13, 41, 34, 123),
        direction: 'RX',
        protocol: 'FitShow',
        event: 'rx_notify_raw',
        serviceUuid: 'fff0',
        characteristicUuid: 'fff1',
        bytes: const [0x02, 0x51, 0x03, 0x50, 0x03],
        detail: 'state=3',
      );

      expect(line, contains('seq=7'));
      expect(line, contains('mono_ms=1234.567'));
      expect(line, contains('mono_us=1234567'));
      expect(line, contains('wall=2026-12-29T13:41:34.123Z'));
      expect(line, contains('dir=RX proto=FitShow event=rx_notify_raw'));
      expect(line, contains('svc=fff0 char=fff1 len=5'));
      expect(line, contains('hex=0251035003'));
      expect(line, contains('bytes="02 51 03 50 03"'));
      expect(line, contains('detail="state=3"'));
    });

    test('session file name is sortable and dated', () {
      expect(
        BleTrace.sessionFileName(DateTime(2026, 12, 29, 13, 41, 34)),
        'ble-trace-20261229-134134.log',
      );
    });
  });

  group('BleTrace queue', () {
    setUp(() => BleTrace.instance.resetForTest());
    tearDown(() => BleTrace.instance.resetForTest());

    test('marker and packets share one ordered queue', () {
      BleTrace.marker('workout_start_requested', detail: 'elapsed=0');
      BleTrace.tx(
        'FTMS',
        'write_start',
        serviceUuid: '1826',
        characteristicUuid: '2ad9',
        bytes: const [0x07],
      );
      BleTrace.rx(
        'FTMS',
        'machine_status_notify',
        serviceUuid: '1826',
        characteristicUuid: '2ada',
        bytes: const [0x04],
      );

      final queued = BleTrace.instance.queuedForTest;
      expect(queued, hasLength(3));
      expect(queued[0], contains('event=marker:workout_start_requested'));
      expect(queued[1], contains('dir=TX'));
      expect(queued[1], contains('hex=07'));
      expect(queued[2], contains('dir=RX'));
      expect(queued[2], contains('hex=04'));
    });

    test('switch really stops and restarts collection', () async {
      final trace = BleTrace.instance;

      await trace.setEnabled(false);
      expect(trace.enabled, isFalse);
      expect(trace.sessionActive, isFalse);
      BleTrace.marker('must_not_be_logged_while_off');
      expect(trace.queuedForTest, isEmpty);

      await trace.setEnabled(true);
      expect(trace.enabled, isTrue);
      expect(trace.sessionActive, isTrue);
      BleTrace.marker('logged_after_switch_on');
      await trace.flush();
      final file = await trace.latestFile();
      expect(file, isNotNull);
      expect(
        await file!.readAsString(),
        contains('event=marker:logged_after_switch_on'),
      );

      await trace.setEnabled(false);
      BleTrace.marker('must_not_be_logged_after_switch_off');
      expect(trace.queuedForTest, isEmpty);
    });
  });
}
