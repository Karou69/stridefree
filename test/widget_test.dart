import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stride_free/ai_generator.dart';
import 'package:stride_free/devices.dart';
import 'package:stride_free/models.dart';
import 'package:stride_free/ranking.dart';

void main() {
  test('AI voice transcription wraps PCM16 as a valid WAV', () {
    final wav = pcm16MonoToWav(
      Uint8List.fromList([0x10, 0x20, 0x30, 0x40]),
      sampleRate: 16000,
    );
    final data = ByteData.sublistView(wav);

    expect(String.fromCharCodes(wav.take(4)), 'RIFF');
    expect(data.getUint32(4, Endian.little), wav.length - 8);
    expect(String.fromCharCodes(wav.skip(8).take(4)), 'WAVE');
    expect(data.getUint16(22, Endian.little), 1);
    expect(data.getUint32(24, Endian.little), 16000);
    expect(data.getUint32(40, Endian.little), 4);
    expect(wav.sublist(44), [0x10, 0x20, 0x30, 0x40]);
    expect(
      () => pcm16MonoToWav(Uint8List.fromList([0x10])),
      throwsArgumentError,
    );
  });

  test('FTMS treadmill data: hız + mesafe + eğim', () {
    // flags = 0x000C (bit2 mesafe, bit3 eğim), hız 850 => 8.50 km/s,
    // mesafe 1234 m (u24), eğim 25 => %2.5, rampa 0
    final d = parseTreadmillData([
      0x0C,
      0x00,
      0x52,
      0x03,
      0xD2,
      0x04,
      0x00,
      0x19,
      0x00,
      0x00,
      0x00,
    ]);
    expect(d.speedKmh, 8.5);
    expect(d.totalDistanceM, 1234);
    expect(d.inclinePct, 2.5);
  });

  test('FTMS: bit0=1 iken hız alanı yok, nabız okunur', () {
    // flags = 0x0101 (more data + heart rate), HR=142
    final d = parseTreadmillData([0x01, 0x01, 142]);
    expect(d.speedKmh, isNull);
    expect(d.heartRate, 142);
  });

  test('FTMS: bölünmüş paketler birleşince hız kaybolmaz', () {
    // 1. paket: hız 3.00 km/s (flags 0x0000)
    // 2. paket: more data + mesafe 60 m (flags 0x0005), hız alanı yok
    var d = const TreadmillData();
    d = d.merge(parseTreadmillData([0x00, 0x00, 0x2C, 0x01]));
    d = d.merge(parseTreadmillData([0x05, 0x00, 0x3C, 0x00, 0x00]));
    expect(d.speedKmh, 3.0);
    expect(d.totalDistanceM, 60);
  });

  test('FTMS machine status 0x01 and 0x02 are not safety-key errors', () {
    expect(
      parseFtmsMachineStatus(0x01),
      const TreadmillData(hardwarePaused: true, safetyStop: false),
    );
    expect(
      parseFtmsMachineStatus(0x02),
      const TreadmillData(hardwarePaused: true, safetyStop: false),
    );
    expect(
      parseFtmsMachineStatus(0x03),
      const TreadmillData(hardwarePaused: true, safetyStop: true),
    );
    expect(
      parseFtmsMachineStatus(0x04),
      const TreadmillData(hardwarePaused: false, safetyStop: false),
    );
  });

  test('speed correction compensates the target by 6%', () {
    expect(
      calibratedTreadmillCommandSpeed(
        10,
        speedCalibration: defaultTreadmillSpeedCalibration,
        minSpeed: 1,
        maxSpeed: 16,
      ),
      10.6,
    );
  });

  test('speed correction respects treadmill limits', () {
    expect(
      calibratedTreadmillCommandSpeed(
        16,
        speedCalibration: 0.8,
        minSpeed: 1,
        maxSpeed: 16,
      ),
      16,
    );
  });

  test('AI check intervals are adaptive but remain within safe bounds', () {
    expect(aiSupervisionNextCheckSeconds({'nextCheckInSeconds': 10}), 30);
    expect(aiSupervisionNextCheckSeconds({'nextCheckInSeconds': 75}), 75);
    expect(aiSupervisionNextCheckSeconds({'nextCheckInSeconds': 600}), 300);
    expect(aiSupervisionNextCheckSeconds({'nextSec': 45}), 45);
    expect(aiSupervisionNextCheckSeconds({}), 180);
  });

  test('average runner ranks mid-pack and faster runner can lead', () {
    final race = LiveRaceEngine();
    race.start(
      userName: 'Runner',
      difficulty: RaceDifficulty.moderate,
      packSize: 20,
      history: const [],
      initialSpeedKmh: 8.5,
      includeGhosts: false,
      seed: 12,
    );
    expect(race.percentile, inInclusiveRange(30, 60));
    race.tick(
      600,
      userDistanceM: 8.5 / 3.6 * 600,
      userSpeedKmh: 8.5,
      elapsedSec: 600,
    );
    expect(race.percentile, inInclusiveRange(30, 60));

    race.start(
      userName: 'Fast Runner',
      difficulty: RaceDifficulty.moderate,
      packSize: 20,
      history: const [],
      initialSpeedKmh: 12.5,
      includeGhosts: false,
      seed: 12,
    );
    race.tick(
      600,
      userDistanceM: 12.5 / 3.6 * 600,
      userSpeedKmh: 12.5,
      elapsedSec: 600,
    );
    expect(race.userPlace, lessThanOrEqualTo(2));
  });

  test('hardware resume signal ignores still-paused and safety-stop data', () {
    final detector = HardwareResumeDetector()..reset(baselineSpeedKmh: 3.0);
    expect(
      detector.add(const TreadmillData(speedKmh: 2.0, hardwarePaused: true)),
      isFalse,
    );
    expect(
      detector.add(const TreadmillData(speedKmh: 0.0, hardwarePaused: true)),
      isFalse,
    );
    expect(
      detector.add(const TreadmillData(speedKmh: 0.5, hardwarePaused: true)),
      isFalse,
    );
    expect(
      detector.add(const TreadmillData(speedKmh: 1.0, hardwarePaused: true)),
      isTrue,
    );

    detector.reset();
    expect(detector.add(const TreadmillData(hardwarePaused: false)), isTrue);
    expect(
      detector.add(
        const TreadmillData(hardwarePaused: false, safetyStop: true),
      ),
      isFalse,
    );
  });

  test('app status echoes are matched once and expire', () {
    final guard = TreadmillAppStatusEchoGuard();
    guard.expect([0x02, 0x04], lifetime: const Duration(seconds: 1));

    expect(guard.consume(0x01), isFalse);
    expect(guard.consume(0x02), isTrue);
    expect(guard.consume(0x02), isFalse);
    expect(guard.consume(0x04), isTrue);

    guard.expect([0x04], lifetime: Duration.zero);
    expect(guard.consume(0x04), isFalse);
  });

  test('Adım: boy ve hıza göre adım uzunluğu, kayıt ve biçim', () {
    // 170 cm, 5 km/s yürüyüş → ~0,70 m adım → 1 km ≈ 1435 adım
    expect(strideLengthM(170, 5), closeTo(0.697, 0.001));
    expect((1000 / strideLengthM(170, 5)).round(), 1435);
    // Koşuda adım uzar
    expect(strideLengthM(170, 10), greaterThan(strideLengthM(170, 5)));

    final s = WorkoutSession(
      id: '1',
      start: DateTime(2026, 11, 20),
      title: 'x',
      durationSec: 600,
      distanceKm: 1,
      kcal: 50,
      maxSpeed: 6,
      steps: 1417,
      stepsEstimated: true,
    );
    final back = WorkoutSession.fromJson(s.toJson());
    expect(back.steps, 1417);
    expect(back.stepsEstimated, true);
    expect(fmtSteps(4512), '4 512');
    expect(fmtSteps(4512, estimated: true), '≈4 512');
    // Eski kayıtlarda adım yok
    final old = Map<String, dynamic>.from(s.toJson())
      ..remove('steps')
      ..remove('stEst');
    expect(WorkoutSession.fromJson(old).steps, isNull);
  });

  test('Nabız ölçümü 8 ve 16 bit', () {
    expect(parseHeartRate([0x00, 75]), 75);
    expect(parseHeartRate([0x01, 0x2C, 0x01]), 300);
  });

  test('Biçimlendirme', () {
    expect(fmtDuration(65), '01:05');
    expect(fmtDuration(3725), '1:02:05');
    expect(fmtPace(6.0), '6:00');
  });
}
