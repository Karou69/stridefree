// Maszynowy most FFI do natywnego rdzenia C++20 (libstride_core.so).
// Jeden wyrównany do 64 B blok pamięci, widziany w Dart jako bezpośrednie
// widoki Float32List/Int32List na Pointer<Float>/Pointer<Int32>:
// ZERO kopii i ZERO alokacji GC na ścieżce treningu.
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart' show calloc, malloc;
import 'package:flutter/foundation.dart';

// Kontrakt offsetów slotów z android/app/src/main/cpp/stride_core.cpp.
abstract final class FSlot {
  static const int elapsed = 0;
  static const int distance = 1;
  static const int speed = 2;
  static const int incline = 3;
  static const int kcal = 4;
  static const int elevation = 5;
  static const int steps = 6;
  static const int maxSpeed = 7;
  static const int targetSpeed = 8;
  static const int targetIncline = 9;
  static const int hr = 10;
  static const int hrFiltered = 11;
  static const int avgHr = 12;
  static const int pace = 13;
  static const int hrTrend = 14;
  static const int coachSpeed = 15;
  static const int raceDistance = 16;
  static const int raceSpeed = 17;
  static const int userPlace = 18;
  static const int totalRunners = 19;
  static const int kcalPerSec = 20;
  static const int strideLength = 21;
  static const int mlpHrPred = 22;
  static const int mlpCoachSpeed = 23;
  static const int bytecodeSpeed = 24;
  static const int bytecodeIncline = 25;
  static const int hrZone = 26;
  static const int progress = 27;
  static const int param0 = 28;
  static const int param1 = 29;
  static const int param2 = 30;
  static const int param3 = 31;
  static const int runnerDist = 32;
  static const int runnerSpeed = 82;
  static const int runnerBase = 132;
  static const int runnerPhase = 182;
  static const int runnerAmp = 232;
  static const int hrRing = 282;
}

abstract final class ISlot {
  static const int revision = 0;
  static const int state = 1;
  static const int flags = 2;
  static const int hrZone = 3;
  static const int userPlace = 4;
  static const int totalRunners = 5;
  static const int bytecodeResult = 6;
  static const int justOvertook = 7;
  static const int ticks = 8;
  static const int magic = 9;
  static const int bytecodeHalt = 10;
  static const int runnerIsGhost = 16;
  static const int runnerPlace = 66;
}

abstract final class RunFlags {
  static const int running = 1 << 0;
  static const int paused = 1 << 1;
  static const int countdown = 1 << 2;
  static const int safetyStop = 1 << 3;
  static const int disconnect = 1 << 4;
  static const int raceActive = 1 << 5;
}

/// Widok bezpośrednio na wyrównany blok C++ — bez kopiowania, bez alokacji.
class SharedTelemetry {
  SharedTelemetry(this.fPtr, this.iPtr)
    : f = fPtr.asTypedList(320),
      i = iPtr.asTypedList(128);

  final Pointer<Float> fPtr;
  final Pointer<Int32> iPtr;

  /// Widoki na surową pamięć natywną (nie tworzą kopii, nie podlegają GC).
  final Float32List f;
  final Int32List i;

  double get elapsed => f[FSlot.elapsed];
  double get distanceM => f[FSlot.distance];
  double get speedKmh => f[FSlot.speed];
  double get inclinePct => f[FSlot.incline];
  double get kcal => f[FSlot.kcal];
  double get elevationM => f[FSlot.elevation];
  double get steps => f[FSlot.steps];
  double get maxSpeed => f[FSlot.maxSpeed];
  double get targetSpeed => f[FSlot.targetSpeed];
  double get targetIncline => f[FSlot.targetIncline];
  double get hr => f[FSlot.hr];
  double get hrFiltered => f[FSlot.hrFiltered];
  double get avgHr => f[FSlot.avgHr];
  double get paceMinPerKm => f[FSlot.pace];
  double get hrTrend => f[FSlot.hrTrend];
  double get coachSpeed => f[FSlot.coachSpeed];
  double get kcalPerSec => f[FSlot.kcalPerSec];
  double get strideLengthM => f[FSlot.strideLength];
  double get mlpHrPred => f[FSlot.mlpHrPred];
  double get mlpCoachSpeed => f[FSlot.mlpCoachSpeed];
  double get bytecodeSpeed => f[FSlot.bytecodeSpeed];
  double get bytecodeIncline => f[FSlot.bytecodeIncline];
  int get hrZone => i[ISlot.hrZone];
  int get revision => i[ISlot.revision];
  int get state => i[ISlot.state];
  int get flags => i[ISlot.flags];
  int get userPlace => i[ISlot.userPlace];
  int get totalRunners => i[ISlot.totalRunners];

  void setF(int slot, double v) => f[slot] = v;
  void setI(int slot, int v) => i[slot] = v;

  /// Kopiuje pozycje rywali do prealokowanego bufora (zero alokacji).
  void readRunnerDistances(Float32List out, int count) {
    final n = count > 50 ? 50 : count;
    for (var k = 0; k < n; k++) {
      out[k] = f[FSlot.runnerDist + k];
    }
  }

  void readRunnerSpeeds(Float32List out, int count) {
    final n = count > 50 ? 50 : count;
    for (var k = 0; k < n; k++) {
      out[k] = f[FSlot.runnerSpeed + k];
    }
  }
}

// Native signatures (Dart 3.14 typed FFI) and Dart signatures.
typedef _NSize = Int32 Function();
typedef _DSize = int Function();
typedef _NBlock = Pointer<Void> Function();
typedef _DBlock = Pointer<Void> Function();
typedef _NVoidPtr = Void Function(Pointer<Void>);
typedef _DVoidPtr = void Function(Pointer<Void>);
typedef _NCommit = Void Function(Pointer<Void>, Int32);
typedef _DCommit = void Function(Pointer<Void>, int);
typedef _NKcal = Float Function(Float, Float, Float);
typedef _DKcal = double Function(double, double, double);
typedef _NStride = Float Function(Float, Float, Float);
typedef _DStride = double Function(double, double, double);
typedef _NHrFilter = Float Function(Pointer<Void>, Int32);
typedef _DHrFilter = double Function(Pointer<Void>, int);
typedef _NMlp = Void Function(Pointer<Void>, Pointer<Float>, Pointer<Float>);
typedef _DMlp = void Function(Pointer<Void>, Pointer<Float>, Pointer<Float>);
typedef _NCoachAvailable = Int32 Function();
typedef _DCoachAvailable = int Function();
typedef _NCoach = Void Function(Pointer<Float>, Pointer<Float>);
typedef _DCoach = void Function(Pointer<Float>, Pointer<Float>);
typedef _NBytecode = Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32);
typedef _DBytecode = int Function(Pointer<Void>, Pointer<Uint8>, int);
typedef _NRaceSet =
    Void Function(Pointer<Void>, Int32, Float, Float, Float, Int32);
typedef _DRaceSet =
    void Function(Pointer<Void>, int, double, double, double, int);
typedef _NRaceStep =
    Void Function(Pointer<Void>, Float, Int32, Int32, Float, Float);
typedef _DRaceStep =
    void Function(Pointer<Void>, double, int, int, double, double);
typedef _NTick =
    Void Function(Pointer<Void>, Float, Float, Float, Float, Float);
typedef _DTick =
    void Function(Pointer<Void>, double, double, double, double, double);

final class _Bindings {
  _Bindings(DynamicLibrary lib)
    : size = lib.lookupFunction<_NSize, _DSize>('stride_core_size'),
      block = lib.lookupFunction<_NBlock, _DBlock>('stride_core_block'),
      init = lib.lookupFunction<_NVoidPtr, _DVoidPtr>('stride_core_init'),
      commit = lib.lookupFunction<_NCommit, _DCommit>('stride_core_commit'),
      kcalPerSec = lib.lookupFunction<_NKcal, _DKcal>(
        'stride_core_kcal_per_sec',
      ),
      strideLength = lib.lookupFunction<_NStride, _DStride>(
        'stride_core_stride_length',
      ),
      hrFilter = lib.lookupFunction<_NHrFilter, _DHrFilter>(
        'stride_core_hr_filter',
      ),
      mlp = lib.lookupFunction<_NMlp, _DMlp>('stride_core_mlp'),
      coachAvailable = lib.lookupFunction<_NCoachAvailable, _DCoachAvailable>(
        'stride_core_coach_available',
      ),
      coach = lib.lookupFunction<_NCoach, _DCoach>('stride_core_coach'),
      bytecode = lib.lookupFunction<_NBytecode, _DBytecode>(
        'stride_core_bytecode',
      ),
      raceSetRunner = lib.lookupFunction<_NRaceSet, _DRaceSet>(
        'stride_core_race_set_runner',
      ),
      raceStep = lib.lookupFunction<_NRaceStep, _DRaceStep>(
        'stride_core_race_step',
      ),
      tick = lib.lookupFunction<_NTick, _DTick>('stride_core_tick');

  final _DSize size;
  final _DBlock block;
  final _DVoidPtr init;
  final _DCommit commit;
  final _DKcal kcalPerSec;
  final _DStride strideLength;
  final _DHrFilter hrFilter;
  final _DMlp mlp;
  final _DCoachAvailable coachAvailable;
  final _DCoach coach;
  final _DBytecode bytecode;
  final _DRaceSet raceSetRunner;
  final _DRaceStep raceStep;
  final _DTick tick;
}

/// Jedyny punkt sterowania rdzeniem natywnym.
/// [pulse] powiadamia drzewo widoku wyłącznie przy zmianie rewizji telemetrycznej.
class NativeCore {
  NativeCore._() {
    _bindings = _tryLoad();
    if (_bindings != null) {
      _ptr = _bindings!.block();
      _bindings!.init(_ptr);
      final addr = _ptr.address;
      _telemetry = SharedTelemetry(
        Pointer<Float>.fromAddress(addr),
        Pointer<Int32>.fromAddress(addr + 320 * 4),
      );
    } else {
      // Host / test fallback: identyczny blok w pamięci natywnej (brak .so na PC).
      final floats = calloc<Float>(320);
      final ints = calloc<Int32>(128);
      _ptr = floats.cast<Void>();
      _telemetry = SharedTelemetry(floats, ints);
      ints[ISlot.magic] = 0x53545244;
    }
    _codeBuf = malloc<Uint8>(256);
    _codeView = _codeBuf.asTypedList(256);
    _codeData = ByteData.sublistView(_codeView);
    _inBuf = malloc<Float>(6);
    _outBuf = malloc<Float>(2);
    _coachInBuf = malloc<Float>(16);
    _coachOutBuf = malloc<Float>(7);
    _coachIn = _coachInBuf.asTypedList(16);
    _coachOut = _coachOutBuf.asTypedList(7);
    _hrRing.setAll(0, [0, 0, 0, 0]);
  }

  static final NativeCore instance = NativeCore._();

  _Bindings? _bindings;
  late final Pointer<Void> _ptr;
  late final SharedTelemetry _telemetry;
  late final Pointer<Uint8> _codeBuf;
  late final Uint8List _codeView;
  late final ByteData _codeData;
  late final Pointer<Float> _inBuf;
  late final Pointer<Float> _outBuf;
  late final Pointer<Float> _coachInBuf;
  late final Pointer<Float> _coachOutBuf;
  late final Float32List _coachIn;
  late final Float32List _coachOut;
  final Float32List _hrRing = Float32List(4);
  int _revision = 0;
  int _lastSlowPulseMs = -1000000;
  static final Stopwatch _clock = Stopwatch()..start();

  /// Pojedynczy sygnał rewizji dla krytycznych elementów ekranu treningu.
  final ValueNotifier<int> pulse = ValueNotifier<int>(0);

  /// Sygnał zmian statystyk tekstowych (1-2 Hz, odseparowany od Hero).
  final ValueNotifier<int> slowPulse = ValueNotifier<int>(0);

  bool get available => _bindings != null;
  SharedTelemetry get telemetry => _telemetry;
  int get revision => _revision;

  static _Bindings? _tryLoad() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      return _Bindings(DynamicLibrary.open('libstride_core.so'));
    } catch (_) {
      return null;
    }
  }

  void commit({int flags = 0, int state = 0, bool slow = false}) {
    _revision++;
    _telemetry.setI(ISlot.revision, _revision);
    _telemetry.setI(ISlot.flags, flags);
    _telemetry.setI(ISlot.state, state);
    _bindings?.commit(_ptr, _revision);
    if (pulse.value != _revision) pulse.value = _revision;
    if (slow) {
      final nowMs = _clock.elapsedMilliseconds;
      if (nowMs - _lastSlowPulseMs >= 500) {
        _lastSlowPulseMs = nowMs;
        if (slowPulse.value != _revision) slowPulse.value = _revision;
      }
    }
  }

  double hrFilter(int bpm) {
    final b = _bindings;
    if (b != null) return b.hrFilter(_ptr, bpm);
    _hrRing[0] = _hrRing[1];
    _hrRing[1] = _hrRing[2];
    _hrRing[2] = _hrRing[3];
    _hrRing[3] = bpm.toDouble();
    final out =
        _hrRing[0] * .15 +
        _hrRing[1] * .22 +
        _hrRing[2] * .28 +
        _hrRing[3] * .35;
    _telemetry.setF(FSlot.hr, bpm.toDouble());
    _telemetry.setF(FSlot.hrFiltered, out);
    return out;
  }

  int runBytecode(Uint8List code) {
    final n = code.length > 256 ? 256 : code.length;
    _codeView.setRange(0, n, code);
    final b = _bindings;
    if (b != null) return b.bytecode(_ptr, _codeBuf, n);
    return _runBytecodeFallback(n);
  }

  int _runBytecodeFallback(int len) {
    final f = _telemetry.f;
    final stack = Float32List(32);
    var sp = 0;
    var pc = 0;
    var ops = 0;
    double pop() => sp > 0 ? stack[--sp] : 0.0;
    void push(double v) {
      if (sp < 32) stack[sp++] = v;
    }

    while (pc < len && ops < 256) {
      ops++;
      final op = _codeBuf[pc++];
      switch (op) {
        case 0: // HALT
          pc = len;
          break;
        case 1: // PUSH
          if (pc + 4 > len) {
            pc = len;
            break;
          }
          push(_codeData.getFloat32(pc, Endian.little));
          pc += 4;
          break;
        case 2: // LOAD
          if (pc >= len) {
            pc = len;
            break;
          }
          push(f[_codeBuf[pc++]]);
          break;
        case 3: // STORE
          if (pc >= len) {
            pc = len;
            break;
          }
          f[_codeBuf[pc++]] = pop();
          break;
        case 4:
          {
            final y = pop(), x = pop();
            push(x + y);
            break;
          }
        case 5:
          {
            final y = pop(), x = pop();
            push(x - y);
            break;
          }
        case 6:
          {
            final y = pop(), x = pop();
            push(x * y);
            break;
          }
        case 7:
          {
            final y = pop(), x = pop();
            push(y != 0 ? x / y : 0);
            break;
          }
        case 8:
          {
            final y = pop(), x = pop();
            push(x < y ? x : y);
            break;
          }
        case 9:
          {
            final y = pop(), x = pop();
            push(x > y ? x : y);
            break;
          }
        case 10:
          {
            final hi = pop(), lo = pop(), v = pop();
            push(
              v < lo
                  ? lo
                  : v > hi
                  ? hi
                  : v,
            );
            break;
          }
        case 11:
          {
            final y = pop(), x = pop();
            push(x < y ? 1.0 : 0.0);
            break;
          }
        case 12:
          {
            final y = pop(), x = pop();
            push(x > y ? 1.0 : 0.0);
            break;
          }
        case 13:
          if (pc >= len) {
            pc = len;
            break;
          }
          pc = _codeBuf[pc];
          break;
        case 14:
          if (pc >= len) {
            pc = len;
            break;
          }
          final target = _codeBuf[pc++];
          if (pop() == 0.0) pc = target;
          break;
        case 15:
          push(sp > 0 ? stack[sp - 1] : 0.0);
          break;
        case 16:
          push(pop().abs());
          break;
        case 17:
          push(-pop());
          break;
        default:
          pc = len;
      }
    }
    final top = sp > 0 ? stack[sp - 1] : 0.0;
    _telemetry.setI(ISlot.bytecodeResult, top.round());
    return top.round();
  }

  void mlp(Float32List input6, Float32List output2) {
    for (var k = 0; k < 6; k++) {
      _inBuf[k] = input6[k];
    }
    final b = _bindings;
    if (b != null) {
      b.mlp(_ptr, _inBuf, _outBuf);
      output2[0] = _outBuf[0];
      output2[1] = _outBuf[1];
      return;
    }
    final h = Float32List(8);
    const w1 = [
      [0.18, -0.22, 0.31, 0.09, -0.14, 0.27],
      [-0.11, 0.34, -0.18, 0.25, 0.12, -0.09],
      [0.29, 0.06, -0.31, 0.17, -0.24, 0.08],
      [-0.26, 0.15, 0.22, -0.12, 0.33, -0.17],
      [0.07, -0.29, 0.14, 0.36, -0.08, 0.21],
      [0.24, 0.19, -0.07, -0.23, 0.16, -0.32],
      [-0.15, 0.28, 0.11, -0.19, 0.25, 0.06],
      [0.12, -0.16, 0.26, 0.08, -0.21, 0.30],
    ];
    const b1 = [-0.05, 0.02, -0.03, 0.04, -0.02, 0.01, -0.04, 0.03];
    for (var j = 0; j < 8; j++) {
      var acc = b1[j];
      for (var k = 0; k < 6; k++) {
        acc += input6[k] * w1[j][k];
      }
      h[j] = acc > 0 ? acc : 0;
    }
    const w2 = [
      [0.21, -0.17, 0.28, 0.11, -0.23, 0.19, -0.14, 0.25],
      [-0.12, 0.31, -0.19, 0.24, 0.16, -0.27, 0.22, -0.09],
    ];
    const b2 = [0.0, 8.5];
    for (var o = 0; o < 2; o++) {
      var acc = b2[o];
      for (var j = 0; j < 8; j++) {
        acc += h[j] * w2[o][j];
      }
      output2[o] = acc;
    }
    _telemetry.setF(FSlot.mlpHrPred, output2[0]);
    _telemetry.setF(FSlot.mlpCoachSpeed, output2[1]);
  }

  bool get hasTrainedCoach =>
      _bindings != null && _bindings!.coachAvailable() == 1;

  @pragma('vm:align-loops')
  bool coach(Float32List input16, Float32List output7) {
    final bindings = _bindings;
    if (bindings == null ||
        bindings.coachAvailable() != 1 ||
        input16.length < 16 ||
        output7.length < 7) {
      return false;
    }
    for (int i = 0; i < 16; ++i) {
      _coachIn[i] = input16[i];
    }
    bindings.coach(_coachInBuf, _coachOutBuf);
    for (int i = 0; i < 7; ++i) {
      output7[i] = _coachOut[i];
    }
    return true;
  }

  void raceSetRunner(
    int idx,
    double base,
    double phase,
    double amp,
    bool isGhost,
  ) {
    final b = _bindings;
    if (b != null) {
      b.raceSetRunner(_ptr, idx, base, phase, amp, isGhost ? 1 : 0);
      return;
    }
    final f = _telemetry.f;
    f[FSlot.runnerBase + idx] = base;
    f[FSlot.runnerPhase + idx] = phase;
    f[FSlot.runnerAmp + idx] = amp;
    f[FSlot.runnerDist + idx] = 0;
    f[FSlot.runnerSpeed + idx] = base;
    _telemetry.setI(ISlot.runnerIsGhost + idx, isGhost ? 1 : 0);
  }

  void raceStep(
    double dt,
    int elapsedSec,
    int count,
    double userDistanceM,
    double userSpeedKmh,
  ) {
    final b = _bindings;
    if (b != null) {
      b.raceStep(_ptr, dt, elapsedSec, count, userDistanceM, userSpeedKmh);
      return;
    }
    final f = _telemetry.f;
    final t = elapsedSec * 0.045;
    for (var j = 0; j < count; j++) {
      final s =
          (f[FSlot.runnerBase + j] +
                  _sin(t + f[FSlot.runnerPhase + j]) * f[FSlot.runnerAmp + j])
              .clamp(2.5, 24.0);
      f[FSlot.runnerSpeed + j] = s;
      f[FSlot.runnerDist + j] += s / 3.6 * dt;
    }
    for (var j = 0; j < count; j++) {
      var ahead = 0;
      for (var k = 0; k < count; k++) {
        if (f[FSlot.runnerDist + k] > f[FSlot.runnerDist + j]) ahead++;
      }
      _telemetry.setI(ISlot.runnerPlace + j, ahead + 1);
    }
    _telemetry.setF(FSlot.raceDistance, userDistanceM);
    _telemetry.setF(FSlot.raceSpeed, userSpeedKmh);
  }

  double kcalPerSec(double kmh, double inclinePct, double weightKg) {
    final b = _bindings;
    if (b != null) return b.kcalPerSec(kmh, inclinePct, weightKg);
    if (kmh < 0.5) return 0;
    final v = kmh * 1000 / 60;
    final g = inclinePct / 100;
    final vo2 = kmh < 8
        ? 0.1 * v + 1.8 * v * g + 3.5
        : 0.2 * v + 0.9 * v * g + 3.5;
    return vo2 * weightKg / 1000 * 5 / 60;
  }

  double strideLength(double heightCm, double kmh, double inclinePct) {
    final b = _bindings;
    if (b != null) return b.strideLength(heightCm, kmh, inclinePct);
    final h = heightCm / 100;
    final double factor = kmh < 6.5
        ? (0.21 + kmh * 0.04).clamp(0.28, 0.47)
        : kmh < 7.5
        ? 0.47 - (kmh - 6.5) * 0.02
        : (0.45 + (kmh - 7.5) * 0.042).clamp(0.45, 0.78);
    final slopeAdj = 1.0 - inclinePct.clamp(0.0, 15.0) * 0.008;
    return h * factor * slopeAdj;
  }

  void tick(
    double dt,
    double weightKg,
    double heightCm,
    double maxHr,
    double speedCalibration,
  ) {
    final b = _bindings;
    if (b != null) {
      b.tick(_ptr, dt, weightKg, heightCm, maxHr, speedCalibration);
      return;
    }
    final f = _telemetry.f;
    final v = f[FSlot.speed];
    final inc = f[FSlot.incline];
    final rate = kcalPerSec(v, inc, weightKg);
    f[FSlot.kcalPerSec] = rate;
    f[FSlot.kcal] += rate * dt;
    f[FSlot.strideLength] = strideLength(heightCm, v, inc);
    f[FSlot.pace] = v >= 0.5 ? 60 / v : 0;
    final hr = f[FSlot.hrFiltered] > 0 ? f[FSlot.hrFiltered] : f[FSlot.hr];
    final ratio = maxHr > 0 ? hr / maxHr : 0;
    final z = hr <= 0
        ? 0
        : ratio < 0.6
        ? 1
        : ratio < 0.7
        ? 2
        : ratio < 0.8
        ? 3
        : ratio < 0.9
        ? 4
        : 5;
    f[FSlot.hrZone] = z.toDouble();
    _telemetry.setI(ISlot.hrZone, z);
    final in6 = Float32List.fromList([
      v,
      inc,
      hr,
      dt,
      f[FSlot.targetSpeed],
      speedCalibration,
    ]);
    final out2 = Float32List(2);
    mlp(in6, out2);
    f[FSlot.coachSpeed] = (out2[1] + f[FSlot.targetSpeed] * 0.85).clamp(1, 20);
  }

  void reset() {
    final f = _telemetry.f;
    final i = _telemetry.i;
    for (var k = 0; k < 320; k++) {
      f[k] = 0;
    }
    for (var k = 0; k < 128; k++) {
      i[k] = 0;
    }
    i[ISlot.magic] = 0x53545244;
    _hrRing.setAll(0, [0, 0, 0, 0]);
    _revision = 0;
    pulse.value = 0;
    slowPulse.value = 0;
  }
}

double _sin(double x) {
  //Szybka aproksymacja sinusoidy dla fallbacku bez NEON (bląd < 1e-3).
  var r = x % 6.283185307179586;
  if (r > 3.141592653589793) r -= 6.283185307179586;
  final r2 = r * r;
  return r *
      (1.0 + r2 * (-1.0 / 6.0 + r2 * (1.0 / 120.0 + r2 * (-1.0 / 5040.0))));
}

/// Kompilator bajtkodu uint8 dla reguł treningowych i celów użytkownika.
/// Kod jest budowany RAZ i wykonywany w locie przez stosowy interpreter C++.
abstract final class OpCode {
  static const int halt = 0;
  static const int push = 1;
  static const int load = 2;
  static const int store = 3;
  static const int add = 4;
  static const int sub = 5;
  static const int mul = 6;
  static const int div = 7;
  static const int min = 8;
  static const int max = 9;
  static const int clamp = 10;
  static const int lt = 11;
  static const int gt = 12;
  static const int jmp = 13;
  static const int jz = 14;
  static const int dup = 15;
  static const int abs = 16;
  static const int neg = 17;
}

final class BytecodeBuilder {
  final BytesBuilder _b = BytesBuilder(copy: false);

  Uint8List finish([bool halt = true]) {
    if (halt) _b.addByte(OpCode.halt);
    return _b.takeBytes();
  }

  void _f(double v) {
    final bd = ByteData(4)..setFloat32(0, v, Endian.little);
    _b.add(bd.buffer.asUint8List());
  }

  void push(double v) {
    _b.addByte(OpCode.push);
    _f(v);
  }

  void load(int slot) {
    _b.addByte(OpCode.load);
    _b.addByte(slot);
  }

  void store(int slot) {
    _b.addByte(OpCode.store);
    _b.addByte(slot);
  }

  void op(int code) => _b.addByte(code);
  void add() => op(OpCode.add);
  void sub() => op(OpCode.sub);
  void mul() => op(OpCode.mul);
  void div() => op(OpCode.div);
  void min() => op(OpCode.min);
  void max() => op(OpCode.max);
  void clamp() => op(OpCode.clamp);
  void lt() => op(OpCode.lt);
  void gt() => op(OpCode.gt);
  void dup() => op(OpCode.dup);
  void jmp(int target) {
    _b.addByte(OpCode.jmp);
    _b.addByte(target);
  }

  void jz(int target) {
    _b.addByte(OpCode.jz);
    _b.addByte(target);
  }
}

/// Reguły wykonywane natywnie bez alokacji w trakcie biegu.
abstract final class TrainingBytecode {
  /// HR-zona auto-pace (bez skoków, czysto stosowy przepływ):
  /// PARAM0=hrMin, PARAM1=hrMax, PARAM2=minS, PARAM3=maxS.
  /// delta = (0.2+0.2*[hrMin-hr>10])*[hr<hrMin] - (0.3+0.2*[hr-hrMax>8])*[hr>hrMax]
  /// Wynik w F_BYTECODE_SPEED.
  static final Uint8List hrZonePace = () {
    final b = BytecodeBuilder();
    b.load(FSlot.targetSpeed);
    b.push(0.2);
    b.load(FSlot.param0);
    b.load(FSlot.hrFiltered);
    b.sub();
    b.push(9.999);
    b.gt();
    b.push(0.2);
    b.mul();
    b.add();
    b.load(FSlot.hrFiltered);
    b.load(FSlot.param0);
    b.lt();
    b.mul();
    b.add();
    b.push(0.3);
    b.load(FSlot.hrFiltered);
    b.load(FSlot.param1);
    b.sub();
    b.push(7.999);
    b.gt();
    b.push(0.2);
    b.mul();
    b.add();
    b.load(FSlot.hrFiltered);
    b.load(FSlot.param1);
    b.gt();
    b.mul();
    b.sub();
    b.load(FSlot.param2);
    b.load(FSlot.param3);
    b.clamp();
    b.store(FSlot.bytecodeSpeed);
    return b.finish();
  }();

  /// Interpolacja prędkości etapu: PARAM0=start, PARAM1=end, PARAM2=frac, PARAM3=maxS.
  static final Uint8List segmentRamp = () {
    final b = BytecodeBuilder();
    b.load(FSlot.param0);
    b.load(FSlot.param1);
    b.load(FSlot.param0);
    b.sub();
    b.load(FSlot.param2);
    b.mul();
    b.add();
    b.push(1.0);
    b.load(FSlot.param3);
    b.clamp();
    b.store(FSlot.bytecodeSpeed);
    return b.finish();
  }();

  /// Strażnik tętna AI: PARAM0=ceiling, PARAM1=minS, PARAM2=maxS, PARAM3=delta.
  static final Uint8List aiHrGuard = () {
    final b = BytecodeBuilder();
    b.load(FSlot.targetSpeed);
    b.load(FSlot.hrFiltered);
    b.load(FSlot.param0);
    b.gt();
    b.load(FSlot.param3);
    b.mul();
    b.sub();
    b.load(FSlot.param1);
    b.load(FSlot.param2);
    b.clamp();
    b.store(FSlot.bytecodeSpeed);
    return b.finish();
  }();
}
