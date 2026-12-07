"""Trenuje mały lokalny model TFLite dla trenera bieżni StrideFree.

Wymagania:
    pip install tensorflow

Uruchomienie:
    python tools/train_coach_model.py

Wynik: assets/models/coach_model.tflite (int8 quantyzowany, ~kilka KB)
"""

import numpy as np
import tensorflow as tf
from tensorflow import keras
from tensorflow.keras import layers

# ---------------------------------------------------------------------------
# Konfiguracja modelu
# ---------------------------------------------------------------------------
INPUT_LEN = 16
OUTPUT_LEN = 7  # speedDelta(0..1) + 6 mode logits
MODES = ['warmup', 'build', 'steady', 'push', 'recover', 'cooldown']
PRESETS = ['fatBurn', 'endurance', 'intervals', 'recovery', 'custom']

# ---------------------------------------------------------------------------
# Generowanie syntetycznych danych treningowych
# ---------------------------------------------------------------------------
def _rand_feature(rng):
    """Losowy wektor cech (16 wymiarów, znormalizowany [0,1])."""
    return np.array([
        rng.uniform(0, 1),          # currentSpeed / 20
        rng.uniform(0, 1),          # defaultCruise / 20
        rng.uniform(0, 1),          # hr / 220
        rng.uniform(0, 1),          # hrTrend
        rng.uniform(0.6, 1.0),      # maxHr / 220 (wysokie)
        rng.uniform(0.7, 0.95),     # targetHrCeiling / 220
        rng.uniform(0, 1),          # progress elapsed/target
        rng.uniform(0, 1),          # remaining progress
        *keras.utils.to_categorical(rng.integers(0, 5), num_classes=5),  # preset
        float(rng.integers(0, 2)),  # supportsIncline
        float(rng.integers(0, 2)),  # manualIncline
        0.0,                        # rezerwa
    ], dtype=np.float32)


def _label_from_features(f):
    """Heuretyczna etykieta na podstawie cech — używana do nauki nadzorowanej."""
    currentSpeed = f[0] * 20.0
    defaultCruise = f[1] * 20.0
    hr = f[2] * 220.0
    hrTrend = f[3] * 20.0 - 10.0
    maxHr = f[4] * 220.0
    ceiling = f[5] * 220.0
    progress = f[6]
    remaining = f[7]
    preset = int(np.argmax(f[8:13]))

    # --- Reguły etykietowania (odzwierciedlają dotychczasową logikę regułową) ---
    mode = 'steady'
    speedDelta = 0.0

    if progress < 0.15 and remaining > 0.25:
        mode = 'warmup'
        speedDelta = -1.0
    elif remaining <= 0.15 and remaining > 0.0:
        mode = 'cooldown'
        speedDelta = -1.5
    elif hr > ceiling:
        mode = 'recover'
        speedDelta = -0.8
    elif preset == 2:  # intervals
        mode = 'push' if progress % 0.4 < 0.2 else 'recover'
        speedDelta = 1.8 if mode == 'push' else -1.8
    else:
        pct = hr / max(maxHr, 1)
        if pct < 0.65:
            mode = 'build'
            speedDelta = 0.3
        elif pct > 0.82:
            mode = 'recover'
            speedDelta = -0.4
        else:
            mode = 'steady'
            speedDelta = 0.0 if currentSpeed >= 4.5 else (defaultCruise - currentSpeed) * 0.3

    # Wyjście modelu: speedDelta skalowane do [0,1] + one-hot mode
    out = np.zeros(OUTPUT_LEN, dtype=np.float32)
    out[0] = (speedDelta + 3.0) / 6.0  # -3..3 -> 0..1
    modeIdx = MODES.index(mode)
    out[1 + modeIdx] = 1.0
    return out


def generate_dataset(n_samples=20000, seed=42):
    rng = np.random.RandomState(seed)
    X = np.zeros((n_samples, INPUT_LEN), dtype=np.float32)
    y = np.zeros((n_samples, OUTPUT_LEN), dtype=np.float32)
    for i in range(n_samples):
        f = _rand_feature(rng)
        X[i] = f
        y[i] = _label_from_features(f)
    return X, y


# ---------------------------------------------------------------------------
# Budowa modelu
# ---------------------------------------------------------------------------
def build_model():
    model = keras.Sequential([
        layers.Input(shape=(INPUT_LEN,)),
        layers.Dense(24, activation='relu'),
        layers.Dense(12, activation='relu'),
        layers.Dense(OUTPUT_LEN, activation='linear'),
    ])
    model.compile(
        optimizer=keras.optimizers.Adam(learning_rate=0.001),
        loss='mse',
        metrics=['mae'],
    )
    return model


# ---------------------------------------------------------------------------
# Konwersja do TFLite (int8 quantyzowany)
# ---------------------------------------------------------------------------
def convert_to_tflite(keras_model, output_path):
    converter = tf.lite.TFLiteConverter.from_keras_model(keras_model)
    converter.optimizations = [tf.lite.Optimize.DEFAULT]
    converter.target_spec.supported_types = [tf.int8]
    converter.inference_input_type = tf.int8
    converter.inference_output_type = tf.int8

    # Representative dataset dla quantyzacji
    X_sample, _ = generate_dataset(n_samples=200)

    def rep_dataset():
        for i in range(X_sample.shape[0]):
            yield [X_sample[i:i+1].astype(np.float32)]

    converter.representative_dataset = rep_dataset
    tflite_model = converter.convert()

    with open(output_path, 'wb') as f:
        f.write(tflite_model)
    print(f'Zapisano model TFLite: {output_path} ({len(tflite_model)} bajtów)')


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
if __name__ == '__main__':
    print('Generowanie danych treningowych...')
    X, y = generate_dataset(n_samples=30000)

    print('Trening sieci neuronowej...')
    model = build_model()
    model.fit(X, y, epochs=25, batch_size=128, validation_split=0.1, verbose=1)

    import os
    out_dir = os.path.join(os.path.dirname(__file__), '..', 'assets', 'models')
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, 'coach_model.tflite')

    print('Konwersja do TFLite...')
    convert_to_tflite(model, out_path)

    print('Gotowe. Teraz możesz użyć modelu w aplikacji Flutter.')
