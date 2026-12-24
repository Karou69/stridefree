// Statystyki okresowe: tydzień / miesiąc / rok / wszystko.
import 'l10n.dart';
import 'models.dart';

enum Period { week, month, year, all }

enum Metric { distance, time, calories, count }

const List<String> _enMonthShort = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
const List<String> _plMonthShort = [
  'Sty',
  'Lut',
  'Mar',
  'Kwi',
  'Maj',
  'Cze',
  'Lip',
  'Sie',
  'Wrz',
  'Paź',
  'Lis',
  'Gru',
];

const List<String> _enMonthLong = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];
const List<String> _plMonthLong = [
  'Styczeń',
  'Luty',
  'Marzec',
  'Kwiecień',
  'Maj',
  'Czerwiec',
  'Lipiec',
  'Sierpień',
  'Wrzesień',
  'Październik',
  'Listopad',
  'Grudzień',
];

const List<String> _enDayShort = ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'];
const List<String> _plDayShort = ['Pn', 'Wt', 'Śr', 'Cz', 'Pt', 'So', 'Nd'];

List<String> get monthShort => isEn ? _enMonthShort : _plMonthShort;
List<String> get monthLong => isEn ? _enMonthLong : _plMonthLong;
List<String> get dayShort => isEn ? _enDayShort : _plDayShort;

class PeriodStats {
  final Period period;
  final DateTime start;
  final DateTime end;
  final String title;
  final List<String> labels;
  final List<List<WorkoutSession>> buckets;
  final List<WorkoutSession> sessions;
  final int todayIndex;

  bool _summaryComputed = false;
  double _km = 0;
  int _sec = 0;
  double _kcal = 0;
  int _activeDays = 0;
  WorkoutSession? _best;

  PeriodStats({
    required this.period,
    required this.start,
    required this.end,
    required this.title,
    required this.labels,
    required this.buckets,
    required this.sessions,
    required this.todayIndex,
  });

  @pragma('vm:align-loops')
  void _ensureSummary() {
    if (_summaryComputed) return;
    _summaryComputed = true;
    var k = 0.0;
    var s = 0;
    var kc = 0.0;
    final days = <int>{};
    WorkoutSession? top;
    final len = sessions.length;
    for (int i = 0; i < len; ++i) {
      final item = sessions[i];
      k += item.distanceKm;
      s += item.durationSec;
      kc += item.kcal;
      days.add(
        (item.start.year << 9) | (item.start.month << 5) | item.start.day,
      );
      if (top == null || item.distanceKm > top.distanceKm) top = item;
    }
    _km = k;
    _sec = s;
    _kcal = kc;
    _activeDays = days.length;
    _best = top;
  }

  double km() {
    _ensureSummary();
    return _km;
  }

  int sec() {
    _ensureSummary();
    return _sec;
  }

  double kcal() {
    _ensureSummary();
    return _kcal;
  }

  int get count => sessions.length;

  double total(Metric m) => switch (m) {
    Metric.distance => km(),
    Metric.time => sec() / 60.0,
    Metric.calories => kcal(),
    Metric.count => count.toDouble(),
  };

  @pragma('vm:align-loops')
  double totalWithin(Metric m, Duration span) {
    var result = 0.0;
    final len = sessions.length;
    for (int i = 0; i < len; ++i) {
      final item = sessions[i];
      if (item.start.difference(start) >= span) continue;
      switch (m) {
        case Metric.distance:
          result += item.distanceKm;
        case Metric.time:
          result += item.durationSec / 60.0;
        case Metric.calories:
          result += item.kcal;
        case Metric.count:
          result += 1.0;
      }
    }
    return result;
  }

  @pragma('vm:align-loops')
  List<double> values(Metric m) {
    final len = buckets.length;
    final out = List<double>.filled(len, 0.0, growable: false);
    for (int i = 0; i < len; ++i) {
      out[i] = _value(buckets[i], m);
    }
    return out;
  }

  WorkoutSession? get best {
    _ensureSummary();
    return _best;
  }

  double? get avgPace {
    final k = km();
    return k < 0.01 ? null : sec() / 60.0 / k;
  }

  int get activeDays {
    _ensureSummary();
    return _activeDays;
  }
}

@pragma('vm:prefer-inline')
@pragma('vm:align-loops')
double _value(List<WorkoutSession> list, Metric m) {
  if (m == Metric.count) return list.length.toDouble();
  var sum = 0.0;
  final len = list.length;
  for (int i = 0; i < len; ++i) {
    final item = list[i];
    switch (m) {
      case Metric.distance:
        sum += item.distanceKm;
      case Metric.time:
        sum += item.durationSec / 60.0;
      case Metric.calories:
        sum += item.kcal;
      case Metric.count:
        break;
    }
  }
  return sum;
}

@pragma('vm:prefer-inline')
DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

@pragma('vm:align-loops')
PeriodStats computePeriod(
  List<WorkoutSession> all,
  Period p,
  int offset, {
  DateTime? now,
}) {
  final today = _day(now ?? DateTime.now());
  late DateTime start, end;
  late String title;
  late List<String> labels;
  late int bucketCount;
  var todayIdx = -1;

  switch (p) {
    case Period.week:
      final monday = today.subtract(Duration(days: today.weekday - 1));
      start = DateTime(monday.year, monday.month, monday.day + 7 * offset);
      end = DateTime(start.year, start.month, start.day + 7);
      bucketCount = 7;
      labels = dayShort;
      final last = DateTime(end.year, end.month, end.day - 1);
      title = offset == 0
          ? tx('Ten tydzień', 'This week')
          : offset == -1
          ? tx('Poprzedni tydzień', 'Last week')
          : '${start.day} ${monthShort[start.month - 1]} – ${last.day} ${monthShort[last.month - 1]}'
                '${last.year != today.year ? ' ${last.year}' : ''}';
      if (!today.isBefore(start) && today.isBefore(end)) {
        todayIdx = today.weekday - 1;
      }
    case Period.month:
      start = DateTime(today.year, today.month + offset, 1);
      end = DateTime(start.year, start.month + 1, 1);
      bucketCount = end.difference(start).inDays;
      labels = [for (var i = 1; i <= bucketCount; i++) '$i'];
      title = offset == 0
          ? tx('Ten miesiąc', 'This month')
          : '${monthLong[start.month - 1]}${start.year != today.year ? ' ${start.year}' : ''}';
      if (!today.isBefore(start) && today.isBefore(end)) {
        todayIdx = today.day - 1;
      }
    case Period.year:
      start = DateTime(today.year + offset, 1, 1);
      end = DateTime(start.year + 1, 1, 1);
      bucketCount = 12;
      labels = monthShort;
      title = offset == 0 ? tx('Ten rok', 'This year') : '${start.year}';
      if (!today.isBefore(start) && today.isBefore(end)) {
        todayIdx = today.month - 1;
      }
    case Period.all:
      var firstYear = today.year;
      final allLen = all.length;
      for (int i = 0; i < allLen; ++i) {
        final year = all[i].start.year;
        if (year < firstYear) firstYear = year;
      }
      start = DateTime(firstYear, 1, 1);
      end = DateTime(today.year + 1, 1, 1);
      bucketCount = today.year - firstYear + 1;
      labels = [for (var y = firstYear; y <= today.year; y++) '$y'];
      title = tx('Cały czas', 'All time');
      todayIdx = bucketCount - 1;
  }

  final inRange = <WorkoutSession>[];
  final allLen = all.length;
  for (int i = 0; i < allLen; ++i) {
    final session = all[i];
    if (!session.start.isBefore(start) && session.start.isBefore(end)) {
      inRange.add(session);
    }
  }
  inRange.sort((a, b) => b.start.compareTo(a.start));

  final buckets = List<List<WorkoutSession>>.generate(
    bucketCount,
    (_) => <WorkoutSession>[],
    growable: false,
  );
  final inRangeLen = inRange.length;
  for (int i = 0; i < inRangeLen; ++i) {
    final s = inRange[i];
    final idx = switch (p) {
      Period.week => s.start.weekday - 1,
      Period.month => s.start.day - 1,
      Period.year => s.start.month - 1,
      Period.all => s.start.year - start.year,
    };
    if (idx >= 0 && idx < bucketCount) {
      buckets[idx].add(s);
    }
  }

  return PeriodStats(
    period: p,
    start: start,
    end: end,
    title: title,
    labels: labels,
    buckets: buckets,
    sessions: inRange,
    todayIndex: todayIdx,
  );
}
