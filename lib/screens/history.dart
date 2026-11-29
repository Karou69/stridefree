// Historia i statystyki treningów.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n.dart';
import '../models.dart';
import '../state.dart';
import '../stats.dart';
import '../widgets.dart';
import 'import.dart';

String _plWorkoutsCount(int n) {
  if (n == 1) return '1 trening';
  final mod10 = n % 10;
  final mod100 = n % 100;
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
    return '$n treningi';
  }
  return '$n treningów';
}

String _plDaysCount(int n) => n == 1 ? '1 dzień' : '$n dni';

String fmtDate(DateTime d) {
  final month = monthShort[d.month - 1];
  return '${d.day} $month ${d.year} · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String _fmtMetric(Metric m, double v) => switch (m) {
  Metric.distance => '${v.toStringAsFixed(v >= 100 ? 0 : 1)} km',
  Metric.time =>
    v >= 120
        ? '${(v / 60).toStringAsFixed(1)} ${tx('godz.', 'h')}'
        : '${v.round()} min',
  Metric.calories => '${v.round()} kcal',
  Metric.count => isEn
      ? '${v.round()} ${v.round() == 1 ? 'workout' : 'workouts'}'
      : _plWorkoutsCount(v.round()),
};

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  Period period = Period.week;
  Metric metric = Metric.distance;
  int offset = 0;

  Period? _lastPeriod;
  int? _lastOffset;
  int? _lastSessionCount;
  String? _lastFirstId;
  bool? _lastIsEn;
  PeriodStats? _cachedSt;
  PeriodStats? _cachedPrev;

  void _ensureStats(List<WorkoutSession> sessions) {
    final count = sessions.length;
    final firstId = count > 0 ? sessions.first.id : null;
    if (_cachedSt != null &&
        _lastPeriod == period
