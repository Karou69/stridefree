import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _BlockNative = Pointer<Void> Function();
typedef _BlockDart = Pointer<Void> Function();
typedef _MlpNative = Void Function(
  Pointer<Void>,
  Pointer<Float>,
  Pointer<Float>,
);
typedef _MlpDart = void Function(
  Pointer<Void>,
  Pointer<Float>,
  Pointer<Float>,
);

const _w1 = <List<double>>[
  [0.18, -0.22, 0.31, 0.09, -0.14, 0.27],
  [-0.11, 0.34, -0.18, 0.25, 0.12, -0.09],
  [0.29, 0.06, -0.31, 0.17, -0.24, 0.08],
  [-0.26, 0.15, 0.22, -0.12, 0.33, -0.17],
  [0.07, -0.29, 0.14, 0.36, -0.08, 0.21],
  [0.24, 0.19, -0.07, -0.23, 0.16, -0.32],
  [-0.15, 0.28, 0.11, -0.19, 0.25, 0.06],
  [0.12, -0.16, 0.26, 0.08, -0.21, 0.30],
];

const _b1 = [-0.05, 0.02, -0.03, 0.04, -0.02, 0.01, -0.04, 0.03];

const _w2 = <List<double>>[
  [0.21, -0.17, 0.28, 0.11, -0.23, 0.19, -0.14, 0.25],
  [-0.12, 0.31, -0.19, 0.24, 0.16, -0.27, 0.22, -0.09],
];

const _b2 = [0.0, 8.5];

List<double> _referenceMlp(List<double> input) {
  final hidden = List<double>.generate(8, (j) {
    var value = _b1[j];
    for (var k = 0; k < 6; ++k) {
      value += input[k] * _w1[j][k];
    }
    return value > 0.0 ? value : 0.0;
  });

  return List<double>.generate(2, (o) {
    var value = _b2[o];
    for (var j = 0; j < 8; ++j) {
      value += hidden[j] * _w2[o][j];
    }
    return value;
  });
}

void main() {
  DynamicLibrary? native;
  try {
    native = DynamicLibrary.open('libstride_core.so');
  } catch (_) {
    native = null;
  }

  test(
    'ARM64 native MLP matches the scalar 6->8->2 reference',
    () {
      final lib = native!;
      final blockFn = lib.lookupFunction<_BlockNative, _BlockDart>(
        'stride_core_block',
      );
      final mlpFn = lib.lookupFunction<_MlpNative, _MlpDart>(
        'stride_core_mlp',
      );

      final inputPtr = calloc<Float>(6);
      final outputPtr = calloc<Float>(2);
      try {
        final inputView = inputPtr.asTypedList(6);
        final outputView = outputPtr.asTypedList(2);
        final block = blockFn();

        const cases = <List<double>>[
          [0, 0, 0, 0, 0, 0],
          [8.5, 2.0, 130, 0.1, 7.5, 1.0],
          [3.2, 0, 90, 0.5, 4.0, 0.98],
          [14.0, 12.0, 175, 0.2, 11.5, 1.03],
          [-2.0, -1.0, -80, 1.0, -3.0, -0.5],
        ];

        for (final values in cases) {
          for (var i = 0; i < 6; ++i) {
            inputView[i] = values[i];
          }

          // Use the exact float32 values passed across FFI as reference input.
          final roundedInput = List<double>.generate(6, (i) => inputView[i]);
          final expected = _referenceMlp(roundedInput);

          mlpFn(block, inputPtr, outputPtr);

          expect(outputView[0], closeTo(expected[0], 1e-4));
          expect(outputView[1], closeTo(expected[1], 1e-4));
        }
      } finally {
        calloc.free(outputPtr);
        calloc.free(inputPtr);
      }
    },
    skip: native == null
        ? 'libstride_core.so is not available on this host'
        : Abi.current() != Abi.androidArm64
            ? 'NEON parity test requires Android ARM64'
            : false,
  );
}
