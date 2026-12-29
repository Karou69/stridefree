import 'package:flutter_test/flutter_test.dart';
import 'package:stride_free/devices.dart';
import 'package:stride_free/ftms_translator.dart';
import 'package:stride_free/models.dart';

void main() {
  group('FtmsProtocolTranslator — dialekt HS-950WP TREIL', () {
    test('odrzuca 5-bajtowy pakiet producenta (bit 13 flag)', () {
      expect(
        FtmsProtocolTranslator.isTreadmillDataPacket([0x01, 0x20, 0x00, 0x00, 0x00]),
        isFalse,
      );
      expect(
        FtmsProtocolTranslator.isTreadmillDataPacket([
          0x8C, 0x05, 0x12, 0x02, 0x1E, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
          0x02, 0x00, 0xFF, 0xFF, 0xFF, 0x00, 0x30, 0x00,
        ]),
        isTrue,
      );
    });

    test('tłumaczy 2ADA z rozszerzeniem producenta', () {
      final running = FtmsProtocolTranslator.translateStatus([0x04]);
      expect(running.state, FtmsMachineState.running);
      expect(running.data.hardwarePaused, isFalse);
      expect(running.data.safetyStop, isFalse);

      final paused = FtmsProtocolTranslator.translateStatus([0x02, 0x02]);
      expect(paused.state, FtmsMachineState.pausedByUser);
      expect(paused.vendorReason, 0x02);
      expect(paused.data.hardwarePaused, isTrue);
      expect(paused.data.safetyStop, isFalse);

      final stopped = FtmsProtocolTranslator.translateStatus([0x02, 0x01]);
      expect(stopped.state, FtmsMachineState.stopped);
      expect(stopped.data.hardwarePaused, isTrue);

      final safety = FtmsProtocolTranslator.translateStatus([0x03]);
      expect(safety.state, FtmsMachineState.safetyStop);
      expect(safety.data.safetyStop, isTrue);

      expect(
        FtmsProtocolTranslator.translateStatus([0x99]).state,
        FtmsMachineState.unknown,
      );
    });

    test('parsuje ramkę 2ACD z logu (5.3 km/h, 30 m)', () {
      final d = parseTreadmillData([
        0x8C, 0x05, 0x12, 0x02, 0x1E, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x02, 0x00, 0xFF, 0xFF, 0xFF, 0x00, 0x30, 0x00,
      ]);
      expect(d.speedKmh, 5.3);
      expect(d.totalDistanceM, 30);
    });
  });

  group('FtmsStateInterpreter — intencja apki vs stan bieżni', () {
    FtmsAppEvent translate(
      List<int> status, {
      bool appEcho = false,
      bool appStopInFlight = false,
      bool appStartInFlight = false,
      bool startedOnce = true,
      double? reportedSpeedKmh,
    }) {
      return FtmsStateInterpreter().translate(
        FtmsProtocolTranslator.translateStatus(status),
        appEcho: appEcho,
        appStopInFlight: appStopInFlight,
        appStartInFlight: appStartInFlight,
        startedOnce: startedOnce,
        reportedSpeedKmh: reportedSpeedKmh,
      );
    }

    test('0x04 podczas stopu z apki lub przy 0.0 km/h nie wznawia', () {
      expect(
        translate([0x04], appStopInFlight: true, reportedSpeedKmh: 0.0),
        FtmsAppEvent.none,
      );
      expect(
        translate([0x04], reportedSpeedKmh: 0.0),
        FtmsAppEvent.none,
      );
      expect(
        translate([0x04], reportedSpeedKmh: 1.0),
        FtmsAppEvent.hardwareResumed,
      );
    });

    test('pauza z panelu jest rozpoznawana, echo apki jest ignorowane', () {
      expect(
        translate([0x02, 0x02]),
        FtmsAppEvent.hardwarePaused,
      );
      expect(
        translate([0x02, 0x01], appStopInFlight: true),
        FtmsAppEvent.appEcho,
      );
      expect(
        translate([0x02, 0x01], appStartInFlight: true),
        FtmsAppEvent.appEcho,
      );
      expect(
        translate([0x03]),
        FtmsAppEvent.safetyStop,
      );
    });
  });

  group('HardwareResumeDetector — scenariusze z logu BLE', () {
    test('hamowanie po pauzie z panelu nigdy nie jest wznowieniem', () {
      final detector = HardwareResumeDetector()
        ..reset(baselineSpeedKmh: 5.3);
      for (final speed in [4.3, 3.3, 1.8, 0.3, 0.0, 0.0]) {
        expect(
          detector.add(TreadmillData(speedKmh: speed, hardwarePaused: true)),
          isFalse,
          reason: 'prędkość $speed to hamowanie, nie wznowienie',
        );
      }
    });

    test('0x04 przy 0.0 km/h nie wznawia, 0x04 przy 1.0 km/h wznawia', () {
      final detector = HardwareResumeDetector()
        ..reset(baselineSpeedKmh: 0.0);
      expect(
        detector.add(const TreadmillData(speedKmh: 0.0, hardwarePaused: false)),
        isFalse,
      );
      expect(
        detector.add(const TreadmillData(speedKmh: 1.0, hardwarePaused: false)),
        isTrue,
      );
    });

    test('rosnąca prędkość po zatrzymaniu wznawia trening', () {
      final detector = HardwareResumeDetector()
        ..reset(baselineSpeedKmh: 0.0);
      expect(
        detector.add(const TreadmillData(speedKmh: 0.0, hardwarePaused: true)),
        isFalse,
      );
      expect(
        detector.add(const TreadmillData(speedKmh: 1.0, hardwarePaused: true)),
        isFalse,
      );
      expect(
        detector.add(const TreadmillData(speedKmh: 1.6, hardwarePaused: true)),
        isTrue,
      );
    });
  });

  group('Oszczędzanie baterii i niezawodność startu', () {
    test('identyczne komendy 0x02 są wysyłane tylko raz', () {
      final dedup = FtmsCommandDeduplicator();
      expect(dedup.shouldWriteSpeed(530), isTrue);
      expect(dedup.shouldWriteSpeed(530), isFalse);
      expect(dedup.shouldWriteSpeed(480), isTrue);
      dedup.reset();
      expect(dedup.shouldWriteSpeed(480), isTrue);
    });

    test('oddech telemetrii zapobiega fałszywemu brakowi danych', () {
      final gate = FtmsHeartbeatGate();
      expect(gate.shouldEmit(hasNewValues: true, nowMs: 1000), isTrue);
      expect(gate.shouldEmit(hasNewValues: false, nowMs: 1500), isFalse);
      expect(gate.shouldEmit(hasNewValues: false, nowMs: 2200), isTrue);
    });

    test('nadzór startu pozwala jednokrotnie odzyskać zablokowaną taśmę', () {
      final supervisor = FtmsStartSupervisor();
      supervisor.start(7);
      expect(supervisor.isPending, isTrue);
      expect(supervisor.shouldRecoverStart(7), isTrue);
      expect(supervisor.shouldRecoverStart(7), isFalse);
      supervisor.start(8);
      expect(supervisor.shouldRecoverStart(8), isTrue);
      supervisor.confirmRunning(seq: 8);
      expect(supervisor.isPending, isFalse);
      supervisor.start(9);
      supervisor.confirmRunning(seq: 99);
      expect(supervisor.isPending, isTrue);
      supervisor.cancel();
      expect(supervisor.isPending, isFalse);
    });
  });
}
