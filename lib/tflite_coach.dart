import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

import 'native_core.dart';
import 'state.dart' show prefs;

/// Wbudowana wielowarstwowa sieć neuronowa (MLP 16 -> 32 -> 16 -> 7)
/// z uczeniem wsteczną propagacją (backpropagation) w czasie rzeczywistym.
/// Jeśli dostępny jest zewnętrzny plik `coach_model.tflite`, łączy jego wynik z MLP.
class TfLiteCoach {
  static const int _inputLen = 16;
  static const int _h1Len = 32;
  static const int _h2Len = 16;
  static const int _outputLen = 7; // speedDelta(0) + 6 mode logits(1..6)
  static const String _prefsKey = 'tflite_coach_weights';

  static const List<String> _modes = [
    'warmup',
    'build',
    'steady',
    'push',
    'recover',
    'cooldown',
  ];

  final Interpreter? _interpreter;

  // Warstwy MLP: W1 (16x32), b1 (32), W2 (32x16), b2 (16), W3 (16x7), b3 (7)
  late List<List<double>> _w1;
  late List<double> _b1;
  late List<List<double>> _w2;
  late List<double> _b2;
  late List<List<double>> _w3;
  late List<double> _b3;
  final List<double> _features = List<double>.filled(_inputLen, 0.0);
  final List<double> _h1Scratch = List<double>.filled(_h1Len, 0.0);
  final List<double> _h2Scratch = List<double>.filled(_h2Len, 0.0);
  final List<double> _outScratch = List<double>.filled(_outputLen, 0.0);
  final List<double> _dh1Scratch = List<double>.filled(_h1Len, 0.0);
  final List<double> _dh2Scratch = List<double>.filled(_h2Len, 0.0);
  final Float32List _nativeInput = Float32List(_inputLen);
  final Float32List _nativeOutput = Float32List(_outputLen);
  late final List<List<double>> _tfliteInput = [_features];
  late final List<List<double>> _tfliteOutput = [
    List<double>.filled(_outputLen, 0.0),
  ];
  int _samplesCount = 0;

  static Future<TfLiteCoach> load() async {
    Interpreter? interpreter;
    try {
      interpreter = await Interpreter.fromAsset(
        'assets/models/coach_model.tflite',
      );
      debugPrint('TFLite Coach: model .tflite załadowany.');
    } catch (_) {
      debugPrint('TFLite Coach: używam wbudowanej sieci MLP (16->32->16->7).');
    }

    final coach = TfLiteCoach._(interpreter);
    coach._loadWeights();
    return coach;
  }

  TfLiteCoach._(this._interpreter) {
    _initMlp();
  }

  void _initMlp() {
    final rnd = math.Random(42);
    List<List<double>> xavier(int rows, int cols) {
      final scale = math.sqrt(2.0 / (rows + cols));
      return List.generate(
        rows,
        (_) => List.generate(cols, (_) => (rnd.nextDouble() * 2 - 1) * scale),
      );
    }

    _w1 = xavier(_inputLen, _h1Len);
    _b1 = List<double>.filled(_h1Len, 0.0);
    _w2 = xavier(_h1Len, _h2Len);
    _b2 = List<double>.filled(_h2Len, 0.0);
    _w3 = xavier(_h2Len, _outputLen);
    _b3 = List<double>.filled(_outputLen, 0.0);
  }

  /// Wbudowana sieć MLP jest zawsze gotowa do pracy.
  bool get isLoaded => true;
  int get samplesCount => _samplesCount;

  @pragma('vm:prefer-inline')
  List<double> _buildFeatures({
    required double currentSpeed,
    required double defaultCruise,
    required int? hr,
    required double hrTrendBpmPerMin,
    required int maxHr,
    required int targetHrCeiling,
    required int elapsedSec,
    required int targetDurationSec,
    required int presetIndex,
    required bool supportsIncline,
    required bool manualIncline,
  }) {
    final curHr = (hr ?? 120).toDouble();
    final features = _features;
    features[0] = (currentSpeed / 20.0).clamp(0.0, 1.5);
    features[1] = (defaultCruise / 20.0).clamp(0.0, 1.5);
    features[2] = (curHr / 220.0).clamp(0.0, 1.2);
    features[3] = (hrTrendBpmPerMin / 10.0).clamp(-1.0, 1.0);
    features[4] = (maxHr / 220.0).clamp(0.4, 1.2);
    features[5] = (targetHrCeiling / 220.0).clamp(0.4, 1.2);
    features[6] = (elapsedSec / 3600.0).clamp(0.0, 2.0);
    features[7] = (targetDurationSec / 3600.0).clamp(0.0, 2.0);
    features[8] = (presetIndex / 5.0).clamp(0.0, 1.0);
    features[9] = supportsIncline ? 1.0 : 0.0;
    features[10] = manualIncline ? 1.0 : 0.0;
    features[11] = (curHr / math.max(100, maxHr)).clamp(0.0, 1.2);
    features[12] = ((targetHrCeiling - curHr) / 50.0).clamp(-1.0, 1.0);
    features[13] = ((currentSpeed - defaultCruise) / 5.0).clamp(-1.0, 1.0);
    features[14] = targetDurationSec > 0
        ? (elapsedSec / targetDurationSec).clamp(0.0, 1.5)
        : 0.0;
    features[15] = 1.0;
    return features;
  }

  @pragma('vm:align-loops')
  (List<double>, List<double>, List<double>) _forward(List<double> x) {
    final h1 = _h1Scratch;
    for (int j = 0; j < _h1Len; j++) {
      double s = _b1[j];
      for (int i = 0; i < _inputLen; i++) {
        s += x[i] * _w1[i][j];
      }
      h1[j] = s > 0 ? s : 0.0; // ReLU
    }

    final h2 = _h2Scratch;
    for (int j = 0; j < _h2Len; j++) {
      double s = _b2[j];
      for (int i = 0; i < _h1Len; i++) {
        s += h1[i] * _w2[i][j];
      }
      h2[j] = s > 0 ? s : 0.0; // ReLU
    }

    final out = _outScratch;
    for (int j = 0; j < _outputLen; j++) {
      double s = _b3[j];
      for (int i = 0; i < _h2Len; i++) {
        s += h2[i] * _w3[i][j];
      }
      out[j] = s;
    }
    return (h1, h2, out);
  }

  /// Zwraca `(speedDelta, modeIndex)`.
  (double, int)? predict({
    required double currentSpeed,
    required double defaultCruise,
    required int? hr,
    required double hrTrendBpmPerMin,
    required int maxHr,
    required int targetHrCeiling,
    required int elapsedSec,
    required int targetDurationSec,
    required int presetIndex,
    required bool supportsIncline,
    required bool manualIncline,
  }) {
    final features = _buildFeatures(
      currentSpeed: currentSpeed,
      defaultCruise: defaultCruise,
      hr: hr,
      hrTrendBpmPerMin: hrTrendBpmPerMin,
      maxHr: maxHr,
      targetHrCeiling: targetHrCeiling,
      elapsedSec: elapsedSec,
      targetDurationSec: targetDurationSec,
      presetIndex: presetIndex,
      supportsIncline: supportsIncline,
      manualIncline: manualIncline,
    );

    final nativeCore = NativeCore.instance;
    late final List<double> out;
    var usedNative = false;
    if (nativeCore.hasTrainedCoach) {
      for (int i = 0; i < _inputLen; ++i) {
        _nativeInput[i] = features[i];
      }
      if (nativeCore.coach(_nativeInput, _nativeOutput)) {
        out = _nativeOutput;
        usedNative = true;
      } else {
        out = _forward(features).$3;
      }
    } else {
      out = _forward(features).$3;
    }
    double delta = out[0].clamp(-2.0, 2.0);

    if (!usedNative && _interpreter != null) {
      try {
        _interpreter.run(_tfliteInput, _tfliteOutput);
        delta = ((delta + _tfliteOutput[0][0]) * 0.5).clamp(-2.0, 2.0);
      } catch (_) {}
    }

    int bestMode = 0;
    double bestLogit = out[1];
    for (int i = 2; i < _outputLen; i++) {
      if (out[i] > bestLogit) {
        bestLogit = out[i];
        bestMode = i - 1;
      }
    }
    return (delta, bestMode);
  }

  /// Uczy sieć MLP metodą wstecznej propagacji (backpropagation).
  @pragma('vm:align-loops')
  void learn({
    required double currentSpeed,
    required double defaultCruise,
    required int? hr,
    required double hrTrendBpmPerMin,
    required int maxHr,
    required int targetHrCeiling,
    required int elapsedSec,
    required int targetDurationSec,
    required int presetIndex,
    required bool supportsIncline,
    required bool manualIncline,
    required double targetSpeedDelta,
  }) {
    if (NativeCore.instance.hasTrainedCoach) return;
    final x = _buildFeatures(
      currentSpeed: currentSpeed,
      defaultCruise: defaultCruise,
      hr: hr,
      hrTrendBpmPerMin: hrTrendBpmPerMin,
      maxHr: maxHr,
      targetHrCeiling: targetHrCeiling,
      elapsedSec: elapsedSec,
      targetDurationSec: targetDurationSec,
      presetIndex: presetIndex,
      supportsIncline: supportsIncline,
      manualIncline: manualIncline,
    );

    final (h1, h2, out) = _forward(x);
    final errOut = (out[0] - targetSpeedDelta).clamp(-2.0, 2.0);
    const lr = 0.005;

    // Gradient warstwy wyjściowej (tylko wyjście 0: speedDelta)
    final dh2 = _dh2Scratch;
    _b3[0] = (_b3[0] - lr * errOut).clamp(-5.0, 5.0);
    for (int i = 0; i < _h2Len; i++) {
      dh2[i] = errOut * _w3[i][0];
      _w3[i][0] = (_w3[i][0] - lr * errOut * h2[i]).clamp(-5.0, 5.0);
    }

    // Gradient warstwy ukrytej 2 (ReLU)
    final dh1 = _dh1Scratch;
    dh1.fillRange(0, _h1Len, 0.0);
    for (int j = 0; j < _h2Len; j++) {
      if (h2[j] <= 0) continue;
      final g = dh2[j];
      _b2[j] = (_b2[j] - lr * g).clamp(-5.0, 5.0);
      for (int i = 0; i < _h1Len; i++) {
        dh1[i] += g * _w2[i][j];
        _w2[i][j] = (_w2[i][j] - lr * g * h1[i]).clamp(-5.0, 5.0);
      }
    }

    // Gradient warstwy ukrytej 1 (ReLU)
    for (int j = 0; j < _h1Len; j++) {
      if (h1[j] <= 0) continue;
      final g = dh1[j];
      _b1[j] = (_b1[j] - lr * g).clamp(-5.0, 5.0);
      for (int i = 0; i < _inputLen; i++) {
        _w1[i][j] = (_w1[i][j] - lr * g * x[i]).clamp(-5.0, 5.0);
      }
    }

    _samplesCount++;
    _saveWeights();
  }

  Map<String, dynamic> toJson() => {
    'w1': _w1,
    'b1': _b1,
    'w2': _w2,
    'b2': _b2,
    'w3': _w3,
    'b3': _b3,
    'samples': _samplesCount,
  };

  void importJson(Map<String, dynamic> json) {
    List<List<double>>? parseMat(dynamic raw, int r, int c) {
      if (raw is! List || raw.length != r) return null;
      return List.generate(r, (i) {
        final row = raw[i] as List;
        return List.generate(c, (j) => (row[j] as num).toDouble());
      });
    }

    List<double>? parseVec(dynamic raw, int len) {
      if (raw is! List || raw.length != len) return null;
      return List.generate(len, (i) => (raw[i] as num).toDouble());
    }

    try {
      _w1 = parseMat(json['w1'], _inputLen, _h1Len) ?? _w1;
      _b1 = parseVec(json['b1'], _h1Len) ?? _b1;
      _w2 = parseMat(json['w2'], _h1Len, _h2Len) ?? _w2;
      _b2 = parseVec(json['b2'], _h2Len) ?? _b2;
      _w3 = parseMat(json['w3'], _h2Len, _outputLen) ?? _w3;
      _b3 = parseVec(json['b3'], _outputLen) ?? _b3;
      if (json['samples'] is num) {
        _samplesCount = (json['samples'] as num).toInt();
      }
      _saveWeights();
    } catch (_) {}
  }

  void _loadWeights() {
    try {
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final map = jsonDecode(raw);
      if (map is Map<String, dynamic>) {
        importJson(map);
      }
    } catch (_) {}
  }

  void _saveWeights() {
    try {
      prefs.setString(_prefsKey, jsonEncode(toJson()));
    } catch (_) {}
  }

  List<String> get modes => _modes;

  void close() {
    _interpreter?.close();
  }
}
