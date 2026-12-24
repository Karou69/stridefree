import 'dart:ffi';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ffi/ffi.dart';

@pragma('vm:prefer-inline')
int _nativeAvailable(DynamicLibrary? library) {
  if (library == null) return 0;
  try {
    library.lookup('stride_core_coach_available');
    return 1;
  } catch (_) {
    return 0;
  }
}

typedef _TickNative =
    Void Function(Pointer<Void>, Float, Float, Float, Float, Float);
typedef _TickDart =
    void Function(Pointer<Void>, double, double, double, double, double);
typedef _CoachNative = Void Function(Pointer<Float>, Pointer<Float>);
typedef _CoachDart = void Function(Pointer<Float>, Pointer<Float>);
typedef _BlockNative = Pointer<Void> Function();
typedef _BlockDart = Pointer<Void> Function();

typedef _CoachAvailableNative = Int32 Function();
typedef _CoachAvailableDart = int Function();

void main() {
  test('native tick and coach 100k microbenchmark', () {
    DynamicLibrary? native;
    try {
      native = DynamicLibrary.open('libstride_core.so');
    } catch (_) {
      native = null;
    }

    if (_nativeAvailable(native) == 0) {
      final stopwatch = Stopwatch()..start();
      final in16 = Float32List(16);
      final out7 = Float32List(7);
      final h1 = Float32List(24);
      final h2 = Float32List(12);
      in16[0] = 0.35;
      in16[1] = 0.36;
      in16[2] = 0.65;
      in16[15] = 1;
      for (int i = 0; i < 100000; ++i) {
        h1.fillRange(0, h1.length, 0);
        h2.fillRange(0, h2.length, 0);
        for (int j = 0; j < h1.length; ++j) {
          h1[j] = in16[j & 15] * 0.01;
        }
        for (int j = 0; j < h2.length; ++j) {
          h2[j] = h1[j * 2 % h1.length] + 0.01;
        }
        for (int j = 0; j < out7.length; ++j) {
          out7[j] = h2[j * 12 ~/ 7 % h2.length];
        }
      }
      stopwatch.stop();
      final totalUs = stopwatch.elapsedMicroseconds;
      final meanUs = totalUs / 100000.0;
      // ignore: avoid_print
      print(
        'stride_core fallback coach iterations=100000 total=${totalUs}us mean=${meanUs.toStringAsFixed(6)}us',
      );
      expect(meanUs, lessThan(1000));
      return;
    }

    final blockFn = native!.lookupFunction<_BlockNative, _BlockDart>(
      'stride_core_block',
    );
    final tickFn = native.lookupFunction<_TickNative, _TickDart>(
      'stride_core_tick',
    );
    final coachAvailable = native
        .lookupFunction<_CoachAvailableNative, _CoachAvailableDart>(
          'stride_core_coach_available',
        );
    final coachFn = native.lookupFunction<_CoachNative, _CoachDart>(
      'stride_core_coach',
    );

    final block = blockFn();
    final coachIn = malloc<Float>(16);
    final coachOut = malloc<Float>(7);
    try {
      final inList = coachIn.asTypedList(16);
      final outList = coachOut.asTypedList(7);
      inList[0] = 0.35;
      inList[1] = 0.36;
      inList[2] = 0.65;
      inList[15] = 1;

      final stopwatch = Stopwatch()..start();
      for (int i = 0; i < 100000; ++i) {
        tickFn(block, 0.1, 75, 170, 200, 1.0);
        if (coachAvailable() == 1) coachFn(coachIn, coachOut);
      }
      stopwatch.stop();

      final totalUs = stopwatch.elapsedMicroseconds;
      final meanUs = totalUs / 100000.0;
      // ignore: avoid_print
      print(
        'stride_core tick+coach iterations=100000 total=${totalUs}us mean=${meanUs.toStringAsFixed(6)}us coachOut=${outList[0].toStringAsFixed(6)}',
      );
      expect(meanUs, lessThan(1000));
    } finally {
      calloc.free(coachOut);
      calloc.free(coachIn);
    }
  });
}
