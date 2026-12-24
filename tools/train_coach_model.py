"""Train the 16 -> 24 -> 12 -> 7 treadmill coach and export TFLite + ARM NEON weights.

Usage:
    python tools/train_coach_model.py
    python tools/train_coach_model.py --samples 50000 --epochs 30

The trainer's feature layout is kept byte-for-byte compatible with
lib/tflite_coach.dart::_buildFeatures. The generated C++ block is consumed by
stride_core.cpp::stride_core_coach and uses row-major, 16-byte-aligned arrays.
"""

from __future__ import annotations

import argparse
import math
from pathlib import Path
import tempfile

import numpy as np
import tensorflow as tf
from tensorflow import keras
from tensorflow.keras import layers

INPUT_LEN = 16
HIDDEN1 = 24
HIDDEN2 = 12
OUTPUT_LEN = 7
MODES = ('warmup', 'build', 'steady', 'push', 'recover', 'cooldown')
CPP_START = '// BEGIN GENERATED COACH WEIGHTS'
CPP_END = '// END GENERATED COACH WEIGHTS'


def _clamp(value: float, low: float, high: float) -> float:
    return min(high, max(low, value))


def _rand_feature(rng: np.random.Generator) -> np.ndarray:
    """Produce features in exactly the order used by Dart's _buildFeatures."""
    speed = rng.uniform(0.0, 25.0)
    cruise = rng.uniform(3.0, 16.0)
    hr = rng.uniform(70.0, 210.0)
    hr_trend = rng.uniform(-10.0, 10.0)
    max_hr = rng.uniform(110.0, 210.0)
    ceiling = rng.uniform(110.0, max(110.0, min(210.0, max_hr)))
    elapsed = rng.uniform(0.0, 7200.0)
    duration = rng.uniform(0.0, 7200.0)
    preset_index = int(rng.integers(0, 5))
    supports_incline = float(rng.integers(0, 2))
    manual_incline = float(rng.integers(0, 2))
    return np.asarray(
        (
            _clamp(speed / 20.0, 0.0, 1.5),
            _clamp(cruise / 20.0, 0.0, 1.5),
            _clamp(hr / 220.0, 0.0, 1.2),
            _clamp(hr_trend / 10.0, -1.0, 1.0),
            _clamp(max_hr / 220.0, 0.4, 1.2),
            _clamp(ceiling / 220.0, 0.4, 1.2),
            _clamp(elapsed / 3600.0, 0.0, 2.0),
            _clamp(duration / 3600.0, 0.0, 2.0),
            _clamp(preset_index / 5.0, 0.0, 1.0),
            supports_incline,
            manual_incline,
            _clamp(hr / max(max_hr, 100.0), 0.0, 1.2),
            _clamp((ceiling - hr) / 50.0, -1.0, 1.0),
            _clamp((speed - cruise) / 5.0, -1.0, 1.0),
            _clamp(elapsed / duration if duration > 0 else 0.0, 0.0, 1.5),
            1.0,
        ),
        dtype=np.float32,
    )


def _labels_from_batch(features: np.ndarray) -> np.ndarray:
    """Vectorized form of the local AI rules; output 0 is km/h delta, 1..6 are modes."""
    speed = features[:, 0] * 20.0
    cruise = features[:, 1] * 20.0
    hr = features[:, 2] * 220.0
    max_hr = features[:, 4] * 220.0
    ceiling = features[:, 5] * 220.0
    elapsed_s = features[:, 6] * 3600.0
    duration_s = features[:, 7] * 3600.0
    remaining_s = duration_s - elapsed_s
    preset = np.rint(features[:, 8] * 5.0).astype(np.int32)

    count = features.shape[0]
    delta = np.zeros(count, dtype=np.float32)
    mode_idx = np.full(count, MODES.index('steady'), dtype=np.int32)

    warmup = (elapsed_s < 180.0) & (duration_s >= 480.0)
    cooldown = (~warmup) & (duration_s > 0.0) & (remaining_s <= 180.0) & (duration_s >= 600.0)
    high_hr = (~warmup) & (~cooldown) & (hr > ceiling)
    intervals = (~warmup) & (~cooldown) & (~high_hr) & (preset == 2)
    ordinary = ~(warmup | cooldown | high_hr | intervals)

    mode_idx[warmup] = MODES.index('warmup')
    delta[warmup] = -1.0
    mode_idx[cooldown] = MODES.index('cooldown')
    delta[cooldown] = -1.5
    mode_idx[high_hr] = MODES.index('recover')
    delta[high_hr] = -0.8

    interval_cycle = np.floor((elapsed_s - 180.0) / 120.0)
    interval_push = intervals & (np.mod(interval_cycle, 2) == 0) & (hr < max_hr * 0.85)
    interval_recover = intervals & ~interval_push
    mode_idx[interval_push] = MODES.index('push')
    delta[interval_push] = 1.8
    mode_idx[interval_recover] = MODES.index('recover')
    delta[interval_recover] = -1.8

    pct = hr / np.maximum(max_hr, 1.0)
    build = ordinary & (pct < 0.65)
    recover = ordinary & (pct > 0.82)
    mode_idx[build] = MODES.index('build')
    delta[build] = 0.3
    mode_idx[recover] = MODES.index('recover')
    delta[recover] = -0.4
    steady_slow = ordinary & ~build & ~recover & (speed < 4.5)
    delta[steady_slow] = (cruise[steady_slow] - speed[steady_slow]) * 0.3

    output = np.zeros((count, OUTPUT_LEN), dtype=np.float32)
    output[:, 0] = delta
    output[np.arange(count), mode_idx + 1] = 1.0
    return output


def generate_dataset(n_samples: int = 30000, seed: int = 42) -> tuple[np.ndarray, np.ndarray]:
    rng = np.random.default_rng(seed)
    x = np.empty((n_samples, INPUT_LEN), dtype=np.float32)
    for i in range(n_samples):
        x[i] = _rand_feature(rng)
    return x, _labels_from_batch(x)


def build_model() -> keras.Model:
    model = keras.Sequential(
        [
            layers.Input(shape=(INPUT_LEN,)),
            layers.Dense(HIDDEN1, activation='relu'),
            layers.Dense(HIDDEN2, activation='relu'),
            layers.Dense(OUTPUT_LEN, activation='linear'),
        ]
    )
    model.compile(
        optimizer=keras.optimizers.Adam(learning_rate=0.001),
        loss='mse',
        metrics=['mae'],
    )
    return model


def convert_to_tflite(model: keras.Model, output_path: Path, seed: int) -> None:
    converter = tf.lite.TFLiteConverter.from_keras_model(model)
    converter.optimizations = [tf.lite.Optimize.DEFAULT]
    converter.target_spec.supported_types = [tf.int8]
    x_sample, _ = generate_dataset(n_samples=256, seed=seed + 1)

    def representative_dataset():
        for i in range(x_sample.shape[0]):
            yield [x_sample[i : i + 1]]

    converter.representative_dataset = representative_dataset
    # Quantize internal weights while keeping the Dart FFI-friendly float I/O contract.
    converter.inference_input_type = tf.float32
    converter.inference_output_type = tf.float32
    output_path.parent.mkdir(parents=True, exist_ok=True)
    model_bytes = converter.convert()
    output_path.write_bytes(model_bytes)
    print(f'Saved TFLite model: {output_path} ({len(model_bytes)} bytes)')


def _cpp_float(value: float) -> str:
    if not math.isfinite(float(value)):
        raise ValueError('Refusing to export a non-finite coach weight')
    if abs(float(value)) < 5e-10:
        value = 0.0
    literal = format(float(value), '.9g')
    if '.' not in literal and 'e' not in literal.lower():
        literal += '.0'
    return literal + 'f'


def _cpp_array(name: str, values: np.ndarray, dims: tuple[int, ...]) -> str:
    flat = np.asarray(values, dtype=np.float32).reshape(-1)
    expected = math.prod(dims)
    if flat.size != expected:
        raise ValueError(f'{name}: expected {expected} floats, received {flat.size}')
    shape = ''.join(f'[{dim}]' for dim in dims)
    lines = [f'alignas(16) constexpr float {name}{shape} = {{']
    cursor = 0
    if len(dims) == 1:
        lines.append('    ' + ', '.join(_cpp_float(v) for v in flat) + '};')
    else:
        row_len = dims[-1]
        for _ in range(expected // row_len):
            row = ', '.join(_cpp_float(v) for v in flat[cursor : cursor + row_len])
            lines.append(f'    {{{row}}},')
            cursor += row_len
        lines.append('};')
    return '\n'.join(lines)


def export_cpp_weights(model: keras.Model, cpp_path: Path) -> None:
    dense = [layer for layer in model.layers if isinstance(layer, layers.Dense)]
    expected = ((INPUT_LEN, HIDDEN1), (HIDDEN1, HIDDEN2), (HIDDEN2, OUTPUT_LEN))
    if len(dense) != 3:
        raise ValueError(f'Expected exactly three Dense layers, found {len(dense)}')

    arrays: list[str] = ['constexpr int kCoachWeightsReady = 1;']
    names = (('kCoachW1', 'kCoachB1'), ('kCoachW2', 'kCoachB2'), ('kCoachW3', 'kCoachB3'))
    for layer, shape, (weight_name, bias_name) in zip(dense, expected, names, strict=True):
        weights, bias = layer.get_weights()
        if weights.shape != shape or bias.shape != (shape[1],):
            raise ValueError(
                f'{layer.name}: expected kernel {shape} and bias {(shape[1],)}, '
                f'found {weights.shape} and {bias.shape}'
            )
        arrays.append(_cpp_array(weight_name, weights.T, (shape[1], shape[0])))
        arrays.append(_cpp_array(bias_name, bias, (shape[1],)))

    generated = '\n'.join(arrays)
    source = cpp_path.read_text(encoding='utf-8')
    start = source.find(CPP_START)
    end = source.find(CPP_END)
    if start < 0 or end < 0 or end <= start:
        raise ValueError(f'Could not locate generated-weight markers in {cpp_path}')
    start_content = start + len(CPP_START)
    updated = source[:start_content] + '\n' + generated + '\n' + source[end:]
    cpp_path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(
        'w', encoding='utf-8', newline='\n', dir=cpp_path.parent, delete=False
    ) as temp:
        temp.write(updated)
        temp_path = Path(temp.name)
    temp_path.replace(cpp_path)
    print(f'Exported aligned ARM NEON weights: {cpp_path}')


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--samples', type=int, default=30000)
    parser.add_argument('--epochs', type=int, default=25)
    parser.add_argument('--seed', type=int, default=42)
    parser.add_argument(
        '--tflite-output',
        type=Path,
        default=Path(__file__).resolve().parents[1] / 'assets/models/coach_model.tflite',
    )
    parser.add_argument(
        '--cpp-output',
        type=Path,
        default=Path(__file__).resolve().parents[1]
        / 'android/app/src/main/cpp/stride_core.cpp',
    )
    args = parser.parse_args()

    keras.utils.set_random_seed(args.seed)
    x, y = generate_dataset(args.samples, args.seed)
    model = build_model()
    model.fit(
        x,
        y,
        epochs=args.epochs,
        batch_size=128,
        validation_split=0.1,
        verbose=1,
    )
    convert_to_tflite(model, args.tflite_output, args.seed)
    export_cpp_weights(model, args.cpp_output)


if __name__ == '__main__':
    main()
