// Import treningów z innych aplikacji (Strava / Apple Health, TCX, GPX, CSV)
// oraz eksport kopii zapasowej StrideFree / plików TCX.
import 'dart:convert';
import 'dart:math';

import 'package:xml/xml.dart';

import 'l10n.dart';
import 'models.dart';

class ImportResult {
  final String format;
  final List<WorkoutSession> sessions;
  final List<WorkoutProgram> programs;
  final Map<String, dynamic>? settings;

  /// Dla Apple Health: liczba treningów według aplikacji źródłowej
  final Map<String, int> sources;

  ImportResult(
    this.format,
    this.sessions, {
    this.programs = const [],
    this.settings,
    this.sources = const {},
  });
}

/// Rozpoznaje format na podstawie nazwy pliku oraz nagłówka zawartości i parsuje dane.
ImportResult parseImportFile(String fileName, List<int> bytes) {
  var text = utf8.decode(bytes, allowMalformed: true);
  if (text.startsWith('\uFEFF')) text = text.substring(1);
  final lower = fileName.toLowerCase();
  final head = text.length > 4000 ? text.substring(0, 4000) : text;

  if (lower.endsWith('.json') || head.trimLeft().startsWith('{')) {
    return parseBackup(text);
  }
  if (head.contains('<HealthData') || head.contains('HKWorkoutActivityType')) {
    return parseAppleHealth(text);
  }
  if (lower.endsWith('.tcx') || head.contains('TrainingCenterDatabase')) {
    return ImportResult('TCX', parseTcx(text));
  }
  if (lower.endsWith('.gpx') || head.contains('<gpx')) {
    return ImportResult('GPX', parseGpx(text));
  }
  if (lower.endsWith('.csv') || head.contains(',') || head.contains(';')) {
    return parseCsv(text);
  }
  throw FormatException(
    tx('Nierozpoznany format pliku.', 'Unrecognized file format.'),
  );
}

String _id(DateTime t, int seq) => 'imp_${t.millisecondsSinceEpoch}_$seq';

bool _isRunWalk(String type) {
  final t = type.toLowerCase();
  return t.contains('run') ||
      t.contains('walk') ||
      t.contains('treadmill') ||
      t.contains('hike') ||
      t.contains('bieg') ||
      t.contains('marsz') ||
      t.contains('spacer') ||
      t.contains('bieżn') ||
      t.contains('koşu') ||
      t.contains('yürü');
}

// ---------------------------------------------------------------------------
// CSV (Strava "activities.csv" lub własny arkusz)
// ---------------------------------------------------------------------------

bool _rowHasNonEmptyCell(List<String> row) {
  final len = row.length;
  for (int i = 0; i < len; ++i) {
    if (row[i].trim().isNotEmpty) return true;
  }
  return false;
}

@pragma('vm:prefer-inline')
int _colonDuration(String value) {
  var total = 0;
  var start = 0;
  final len = value.length;
  for (int i = 0; i <= len; ++i) {
    if (i == len || value.codeUnitAt(i) == 58) {
      total =
          total * 60 + (int.tryParse(value.substring(start, i).trim()) ?? 0);
      start = i + 1;
    }
  }
  return total;
}

List<List<String>> _csvRows(String text) {
  final nl = text.indexOf(RegExp(r'[\r\n]'));
  final firstLine = nl == -1 ? text : text.substring(0, nl);
  final delim =
      ';'.allMatches(firstLine).length > ','.allMatches(firstLine).length
      ? ';'
      : ',';
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (inQuotes) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        cell.write(c);
      }
    } else if (c == '"') {
      inQuotes = true;
    } else if (c == delim) {
      row.add(cell.toString());
      cell.clear();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      if (_rowHasNonEmptyCell(row)) rows.add(row);
      row = <String>[];
    } else {
      cell.write(c);
    }
  }
  row.add(cell.toString());
  if (_rowHasNonEmptyCell(row)) rows.add(row);
  return rows;
}

double? _num(String? s) {
  if (s == null) return null;
  var v = s.trim();
  if (v.isEmpty) return null;
  if (v.contains(',') && v.contains('.')) {
    v = v.replaceAll(',', '');
  } else if (v.contains(',')) {
    v = v.replaceAll(',', '.');
  }
  return double.tryParse(v);
}

/// "12:34" / "1:02:03" lub liczba sekund
int? _duration(String? s) {
  if (s == null || s.trim().isEmpty) return null;
  final v = s.trim();
  if (v.contains(':')) return _colonDuration(v);
  return _num(v)?.round();
}

const _monthNames = {
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
  'sty': 1,
  'lut': 2,
  'kwi': 4,
  'maj': 5,
  'cze': 6,
  'lip': 7,
  'sie': 8,
  'wrz': 9,
  'paź': 10,
  'lis': 11,
  'gru': 12,
  'oca': 1,
  'şub': 2,
  'nis': 4,
  'haz': 6,
  'tem': 7,
  'ağu': 8,
  'eyl': 9,
  'eki': 10,
  'kas': 11,
  'ara': 12,
};

final _dmyRegex = RegExp(
  r'^(\d{1,2})[./](\d{1,2})[./](\d{4})(?:[ T,]+(\d{1,2}):(\d{2})(?::(\d{2}))?)?',
);

final _stravaDateRegex = RegExp(
  r'^([A-Za-zçğıöşüÇĞİÖŞÜąćęłńóśźżĄĆĘŁŃÓŚŹŻ]{3})[a-zçğıöşüąćęłńóśźż]*\.? (\d{1,2}), (\d{4}),? (\d{1,2}):(\d{2}):?(\d{2})? ?([AP]M)?',
  caseSensitive: false,
);

/// ISO, "2023-11-05 07:45:12", "05.11.2023 07:45", "Nov 5, 2023, 7:45:12 AM"
DateTime? parseFlexibleDate(String s) {
  final v = s.trim();
  final iso = DateTime.tryParse(v.replaceFirst(' ', 'T'));
  if (iso != null) return iso;

  final dmy = _dmyRegex.firstMatch(v);
  if (dmy != null) {
    final a = int.parse(dmy[1]!);
    final b = int.parse(dmy[2]!);
    final y = int.parse(dmy[3]!);
    final hh = int.tryParse(dmy[4] ?? '') ?? 0;
    final mm = int.tryParse(dmy[5] ?? '') ?? 0;
    final ss = int.tryParse(dmy[6] ?? '') ?? 0;
    if (b >= 1 && b <= 12 && a >= 1 && a <= 31) {
      return DateTime(y, b, a, hh, mm, ss);
    }
    if (a >= 1 && a <= 12 && b >= 1 && b <= 31) {
      return DateTime(y, a, b, hh, mm, ss);
    }
    return null;
  }

  final strava = _stravaDateRegex.firstMatch(v);
  if (strava != null) {
    final m = _monthNames[strava[1]!.toLowerCase()];
    if (m == null) return null;
    var h = int.parse(strava[4]!);
    final ampm = strava[7]?.toUpperCase();
    if (ampm == 'PM' && h < 12) h += 12;
    if (ampm == 'AM' && h == 12) h = 0;
    return DateTime.utc(
      int.parse(strava[3]!),
      m,
      int.parse(strava[2]!),
      h,
      int.parse(strava[5]!),
      int.tryParse(strava[6] ?? '') ?? 0,
    ).toLocal();
  }
  return null;
}

ImportResult parseCsv(String text) {
  final rows = _csvRows(text);
  if (rows.length < 2) return ImportResult('CSV', []);
  final rawHeader = rows[0];
  final header = <String>[];
  final headerLen = rawHeader.length;
  for (int i = 0; i < headerLen; ++i) {
    header.add(rawHeader[i].trim().toLowerCase());
  }
  final isStrava =
      header.contains('activity date') && header.contains('activity type');

  List<int> cols(List<String> names) {
    final found = <int>[];
    final nameCount = names.length;
    for (int i = 0; i < headerLen; ++i) {
      final value = header[i];
      for (int j = 0; j < nameCount; ++j) {
        final name = names[j];
        if (value == name || value.startsWith('$name ')) {
          found.add(i);
          break;
        }
      }
    }
    return found;
  }

  int? col(List<String> names) {
    final c = cols(names);
    return c.isEmpty ? null : c.first;
  }

  final cDate = col([
    'activity date',
    'date',
    'data',
    'tarih',
    'start time',
    'start',
    'başlangıç',
  ]);
  final cType = col(['activity type', 'type', 'typ', 'tür', 'sport']);
  final cName = col(['activity name', 'name', 'nazwa', 'ad', 'title']);
  final cTime = col([
    'elapsed time',
    'moving time',
    'duration',
    'czas',
    'czas trwania',
    'süre',
    'time',
  ]);
  final distCols = cols([
    'distance',
    'dystans',
    'mesafe',
    'distance (km)',
    'km',
  ]);
  final cKcal = col(['calories', 'kalorie', 'kalori', 'kcal']);
  final cAvgHr = col([
    'average heart rate',
    'avg hr',
    'średnie tętno',
    'ortalama nabız',
  ]);
  final cMaxHr = col(['max heart rate', 'max hr', 'maks. tętno', 'maks nabız']);
  final cMaxSpeed = col(['max speed', 'maks. prędkość']);
  final cElev = col(['elevation gain', 'wznios', 'przewyższenie', 'tırmanış']);

  if (cDate == null || cTime == null) {
    throw FormatException(
      tx(
        'Nierozpoznane nagłówki CSV. Wymagane są co najmniej kolumny "date" i "duration" (lub "data", "czas").',
        'CSV headers not recognized. At least "date" and "duration" (or "data", "czas") columns are required.',
      ),
    );
  }

  final out = <WorkoutSession>[];
  var seq = 0;
  for (final r in rows.skip(1)) {
    String? at(int? i) => (i != null && i < r.length) ? r[i] : null;
    final type = at(cType) ?? 'Run';
    if (cType != null && !_isRunWalk(type)) continue;
    final start = parseFlexibleDate(at(cDate) ?? '');
    final dur = _duration(at(cTime));
    if (start == null || dur == null || dur <= 0) continue;

    double km = 0;
    if (isStrava && distCols.length >= 2) {
      km = (_num(at(distCols.last)) ?? 0) / 1000;
    } else if (distCols.isNotEmpty) {
      final v = _num(at(distCols.first)) ?? 0;
      km = v > 200 ? v / 1000 : v;
    }
    double maxSpeed = _num(at(cMaxSpeed)) ?? 0;
    if (isStrava) maxSpeed *= 3.6;

    out.add(
      WorkoutSession(
        id: _id(start, seq++),
        start: start,
        title: (at(cName)?.trim().isNotEmpty ?? false)
            ? at(cName)!.trim()
            : tx('Zaimportowany bieg', 'Imported run'),
        durationSec: dur,
        distanceKm: km,
        kcal: _num(at(cKcal)) ?? _estimateKcal(km, dur),
        maxSpeed: maxSpeed,
        avgHr: _num(at(cAvgHr))?.round(),
        maxHr: _num(at(cMaxHr))?.round(),
        elevationM: _num(at(cElev)) ?? 0,
        source: isStrava ? 'Strava' : 'CSV',
      ),
    );
  }
  return ImportResult(isStrava ? 'Strava' : 'CSV', out);
}

double _estimateKcal(double km, int sec) {
  if (km <= 0 || sec <= 0) return 0;
  return km * 70 * (km / (sec / 3600) > 7.5 ? 1.0 : 0.75);
}

// ---------------------------------------------------------------------------
// Apple Health (export.xml) – wersja buforowa i strumieniowa O(1) RAM
// ---------------------------------------------------------------------------

final _attrRegex = RegExp(r'(\w+)="([^"]*)"');
final _appleDateRegex = RegExp(
  r'^(\d{4}-\d{2}-\d{2}) (\d{2}:\d{2}:\d{2}) ([+-]\d{2})(\d{2})$',
);
final _workoutTagRegex = RegExp(
  r'<Workout\s([^>]*?)(/>|>([\s\S]*?)</Workout>)',
);
final _workoutStatsRegex = RegExp(r'<WorkoutStatistics\s([^>]*)/?>');

String _unescapeXml(String s) {
  if (!s.contains('&')) return s;
  return s
      .replaceAll('&amp;', '&')
      .replaceAll('&apos;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');
}

Map<String, String> _attrs(String s) => {
  for (final m in _attrRegex.allMatches(s)) m[1]!: _unescapeXml(m[2]!),
};

DateTime? _appleDate(String? s) {
  if (s == null) return null;
  final m = _appleDateRegex.firstMatch(s.trim());
  if (m != null) {
    return DateTime.tryParse('${m[1]}T${m[2]}${m[3]}:${m[4]}')?.toLocal();
  }
  return DateTime.tryParse(s);
}

WorkoutSession? _parseAppleWorkout(
  String attrsRaw,
  String body,
  int seq,
  Map<String, int> sources,
) {
  final a = _attrs(attrsRaw);
  final type = a['workoutActivityType'] ?? '';
  if (!_isRunWalk(type)) return null;
  final start = _appleDate(a['startDate']);
  if (start == null) return null;
  final durRaw = double.tryParse(a['duration'] ?? '') ?? 0;
  final durSec = switch (a['durationUnit']) {
    'min' => durRaw * 60,
    'hr' || 'h' => durRaw * 3600,
    _ => durRaw,
  }.round();
  if (durSec <= 0) return null;

  double km = 0, kcal = 0;
  int? avgHr, maxHr;
  double toKm(double v, String? unit) => switch (unit) {
    'mi' => v * 1.60934,
    'm' => v / 1000,
    _ => v,
  };
  if (a['totalDistance'] != null) {
    km = toKm(
      double.tryParse(a['totalDistance']!) ?? 0,
      a['totalDistanceUnit'],
    );
  }
  if (a['totalEnergyBurned'] != null) {
    kcal = double.tryParse(a['totalEnergyBurned']!) ?? 0;
    if (a['totalEnergyBurnedUnit'] == 'kJ') kcal /= 4.184;
  }
  if (body.isNotEmpty) {
    for (final st in _workoutStatsRegex.allMatches(body)) {
      final s = _attrs(st[1]!);
      final t = s['type'] ?? '';
      if (t.contains('DistanceWalkingRunning') && km == 0) {
        km = toKm(double.tryParse(s['sum'] ?? '') ?? 0, s['unit']);
      } else if (t.contains('ActiveEnergyBurned') && kcal == 0) {
        kcal = double.tryParse(s['sum'] ?? '') ?? 0;
        if (s['unit'] == 'kJ') kcal /= 4.184;
      } else if (t.contains('HeartRate')) {
        avgHr = double.tryParse(s['average'] ?? '')?.round();
        maxHr = double.tryParse(s['maximum'] ?? '')?.round();
      }
    }
  }
  final src = a['sourceName'] ?? tx('Apple Zdrowie', 'Apple Health');
  sources[src] = (sources[src] ?? 0) + 1;
  return WorkoutSession(
    id: _id(start, seq),
    start: start,
    title: type.contains('Walking')
        ? tx('Marsz ($src)', 'Walk ($src)')
        : tx('Bieg ($src)', 'Run ($src)'),
    durationSec: durSec,
    distanceKm: km,
    kcal: kcal > 0 ? kcal : _estimateKcal(km, durSec),
    maxSpeed: 0,
    avgHr: avgHr,
    maxHr: maxHr,
    source: src,
  );
}

ImportResult parseAppleHealth(String text) {
  final out = <WorkoutSession>[];
  final sources = <String, int>{};
  var seq = 0;
  for (final m in _workoutTagRegex.allMatches(text)) {
    final s = _parseAppleWorkout(m[1]!, m[3] ?? '', seq, sources);
    if (s != null) {
      out.add(s);
      seq++;
    }
  }
  return ImportResult(
    tx('Apple Zdrowie', 'Apple Health'),
    out,
    sources: sources,
  );
}

/// Strumieniowy parser dużych plików Apple Health (stałe zużycie pamięci ~1-2 MB).
Future<ImportResult> parseAppleHealthStream(Stream<String> chunks) async {
  final out = <WorkoutSession>[];
  final sources = <String, int>{};
  var seq = 0;
  var buf = '';

  await for (final chunk in chunks) {
    buf += chunk;
    while (true) {
      final start = buf.indexOf('<Workout');
      if (start == -1) {
        if (buf.length > 8) {
          buf = buf.substring(buf.length - 8);
        }
        break;
      }
      if (start > 0) {
        buf = buf.substring(start);
      }
      if (buf.length <= 8) break;
      final nextChar = buf.codeUnitAt(8);
      final isWs =
          nextChar == 0x20 ||
          nextChar == 0x09 ||
          nextChar == 0x0A ||
          nextChar == 0x0D;
      if (!isWs) {
        buf = buf.substring(8);
        continue;
      }

      final gt = buf.indexOf('>', 8);
      if (gt == -1) break;

      final attrsRaw = buf.substring(9, gt);
      if (gt > 0 && buf.codeUnitAt(gt - 1) == 0x2F) {
        final cleanAttrs = attrsRaw.endsWith('/')
            ? attrsRaw.substring(0, attrsRaw.length - 1)
            : attrsRaw;
        final session = _parseAppleWorkout(cleanAttrs, '', seq, sources);
        if (session != null) {
          out.add(session);
          seq++;
        }
        buf = buf.substring(gt + 1);
        continue;
      }

      final end = buf.indexOf('</Workout>', gt + 1);
      if (end == -1) {
        if (buf.length > 2 * 1024 * 1024) {
          buf = buf.substring(gt + 1);
        }
        break;
      }
      final body = buf.substring(gt + 1, end);
      final session = _parseAppleWorkout(attrsRaw, body, seq, sources);
      if (session != null) {
        out.add(session);
        seq++;
      }
      buf = buf.substring(end + 10);
    }
  }

  return ImportResult(
    tx('Apple Zdrowie', 'Apple Health'),
    out,
    sources: sources,
  );
}

// ---------------------------------------------------------------------------
// TCX / GPX
// ---------------------------------------------------------------------------

@pragma('vm:prefer-inline')
Iterable<XmlElement> _all(XmlNode n, String local) sync* {
  for (final node in n.descendants) {
    if (node is XmlElement && node.name.local == local) yield node;
  }
}

String? _text(XmlElement e, String local) =>
    _all(e, local).firstOrNull?.innerText.trim();

List<WorkoutSession> parseTcx(String text) {
  final doc = XmlDocument.parse(text);
  final out = <WorkoutSession>[];
  var seq = 0;
  for (final act in _all(doc, 'Activity')) {
    final sport = act.getAttribute('Sport') ?? 'Running';
    if (sport.toLowerCase() == 'biking') continue;
    final laps = <XmlElement>[];
    for (final lap in _all(act, 'Lap')) {
      laps.add(lap);
    }
    if (laps.isEmpty) continue;
    final start = DateTime.tryParse(
      laps.first.getAttribute('StartTime') ?? _text(act, 'Id') ?? '',
    )?.toLocal();
    if (start == null) continue;
    double sec = 0, m = 0, kcal = 0, maxMs = 0;
    int maxHr = 0;
    final hrAvgs = <int>[];
    for (final l in laps) {
      sec += double.tryParse(_text(l, 'TotalTimeSeconds') ?? '') ?? 0;
      m += double.tryParse(_text(l, 'DistanceMeters') ?? '') ?? 0;
      kcal += double.tryParse(_text(l, 'Calories') ?? '') ?? 0;
      maxMs = max(maxMs, double.tryParse(_text(l, 'MaximumSpeed') ?? '') ?? 0);
      final avg = _all(l, 'AverageHeartRateBpm').firstOrNull;
      if (avg != null) hrAvgs.add(int.tryParse(_text(avg, 'Value') ?? '') ?? 0);
      final mx = _all(l, 'MaximumHeartRateBpm').firstOrNull;
      if (mx != null) {
        maxHr = max(maxHr, int.tryParse(_text(mx, 'Value') ?? '') ?? 0);
      }
    }
    final speeds = <double>[];
    final hrs = <int>[];
    DateTime? lastT;
    double? lastD;
    var nextSample = 0.0;
    for (final tp in _all(act, 'Trackpoint')) {
      final t = DateTime.tryParse(_text(tp, 'Time') ?? '');
      if (t == null) continue;
      final rel = t.difference(start.toUtc()).inMilliseconds / 1000;
      final d = double.tryParse(_text(tp, 'DistanceMeters') ?? '');
      final sp = double.tryParse(
        _all(tp, 'Speed').firstOrNull?.innerText ?? '',
      );
      double kmh = 0;
      if (sp != null) {
        kmh = (sp * 3.6).clamp(0.0, 35.0);
      } else if (d != null && lastD != null && lastT != null) {
        final dt = t.difference(lastT).inMilliseconds / 1000;
        if (dt > 0) kmh = ((d - lastD) / dt * 3.6).clamp(0.0, 35.0);
      }
      if (d != null) lastD = d;
      lastT = t;
      if (rel >= nextSample) {
        speeds.add(double.parse(kmh.toStringAsFixed(2)));
        final hrEl = _all(tp, 'HeartRateBpm').firstOrNull;
        hrs.add(
          hrEl == null ? 0 : int.tryParse(_text(hrEl, 'Value') ?? '') ?? 0,
        );
        nextSample += 5;
      }
    }
    var lapHrSum = 0;
    var lapHrCount = 0;
    for (int i = 0; i < hrAvgs.length; ++i) {
      final value = hrAvgs[i];
      if (value > 0) {
        lapHrSum += value;
        lapHrCount++;
      }
    }
    var trackHrSum = 0;
    var trackHrCount = 0;
    var trackHrMax = 0;
    for (int i = 0; i < hrs.length; ++i) {
      final value = hrs[i];
      if (value > 0) {
        trackHrSum += value;
        trackHrCount++;
        if (value > trackHrMax) trackHrMax = value;
      }
    }
    final avgHrVal = lapHrCount > 0
        ? (lapHrSum / lapHrCount).round()
        : (trackHrCount > 0 ? (trackHrSum / trackHrCount).round() : null);
    final maxHrVal = maxHr > 0 ? maxHr : (trackHrCount > 0 ? trackHrMax : null);
    var sampledMaxSpeed = 0.0;
    for (int i = 0; i < speeds.length; ++i) {
      if (speeds[i] > sampledMaxSpeed) sampledMaxSpeed = speeds[i];
    }

    final km = m / 1000;
    final durSec = sec.round();
    if (durSec <= 0) continue;
    out.add(
      WorkoutSession(
        id: _id(start, seq++),
        start: start,
        title: tx('Zaimportowany bieg', 'Imported run'),
        durationSec: durSec,
        distanceKm: km,
        kcal: kcal > 0 ? kcal : _estimateKcal(km, durSec),
        maxSpeed: maxMs > 0 ? (maxMs * 3.6).clamp(0.0, 35.0) : sampledMaxSpeed,
        avgHr: avgHrVal,
        maxHr: maxHrVal,
        speedSamples: speeds,
        hrSamples: hrs,
        source: 'TCX',
      ),
    );
  }
  return out;
}

double _haversine(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  double rad(double d) => d * pi / 180;
  final dLat = rad(lat2 - lat1), dLon = rad(lon2 - lon1);
  final a =
      sin(dLat / 2) * sin(dLat / 2) +
      cos(rad(lat1)) * cos(rad(lat2)) * sin(dLon / 2) * sin(dLon / 2);
  return 2 * r * asin(sqrt(a.clamp(0.0, 1.0)));
}

List<WorkoutSession> parseGpx(String text) {
  final doc = XmlDocument.parse(text);
  final out = <WorkoutSession>[];
  var seq = 0;
  for (final trk in _all(doc, 'trk')) {
    final pts = <XmlElement>[];
    for (final point in _all(trk, 'trkpt')) {
      pts.add(point);
    }
    if (pts.length < 2) continue;
    DateTime? first, last, prevT;
    double dist = 0;
    double? pLat, pLon;
    final hr = <int>[];
    final speeds = <double>[];
    final hrSamples = <int>[];
    var nextSample = 0.0;
    double maxSpd = 0;

    for (final p in pts) {
      final t = DateTime.tryParse(_text(p, 'time') ?? '');
      if (t != null) {
        first ??= t;
        last = t;
      }
      final lat = double.tryParse(p.getAttribute('lat') ?? '');
      final lon = double.tryParse(p.getAttribute('lon') ?? '');
      var segDist = 0.0;
      if (lat != null && lon != null) {
        if (pLat != null && pLon != null) {
          segDist = _haversine(pLat, pLon, lat, lon);
          dist += segDist;
        }
        pLat = lat;
        pLon = lon;
      }
      final h = int.tryParse(_all(p, 'hr').firstOrNull?.innerText ?? '');
      if (h != null && h > 0) hr.add(h);

      if (t != null && first != null) {
        var kmh = 0.0;
        if (prevT != null) {
          final dt = t.difference(prevT).inMilliseconds / 1000;
          if (dt > 0) kmh = (segDist / dt * 3.6).clamp(0.0, 35.0);
        }
        if (kmh > maxSpd) maxSpd = kmh;
        final rel = t.difference(first).inMilliseconds / 1000;
        if (rel >= nextSample) {
          speeds.add(double.parse(kmh.toStringAsFixed(2)));
          hrSamples.add(h ?? 0);
          nextSample += 5;
        }
        prevT = t;
      }
    }
    if (first == null || last == null) continue;
    final sec = last.difference(first).inSeconds;
    if (sec <= 0) continue;
    var hrSum = 0;
    var hrMax = 0;
    final hrLen = hr.length;
    for (int i = 0; i < hrLen; ++i) {
      final value = hr[i];
      hrSum += value;
      if (value > hrMax) hrMax = value;
    }
    final km = dist / 1000;
    out.add(
      WorkoutSession(
        id: _id(first, seq++),
        start: first.toLocal(),
        title: _text(trk, 'name') ?? tx('Zaimportowany bieg', 'Imported run'),
        durationSec: sec,
        distanceKm: km,
        kcal: _estimateKcal(km, sec),
        maxSpeed: maxSpd,
        avgHr: hrLen == 0 ? null : (hrSum / hrLen).round(),
        maxHr: hrLen == 0 ? null : hrMax,
        speedSamples: speeds,
        hrSamples: hrSamples,
        source: 'GPX',
      ),
    );
  }
  return out;
}

// ---------------------------------------------------------------------------
// Kopia zapasowa StrideFree
// ---------------------------------------------------------------------------

String buildBackup({
  required List<WorkoutSession> sessions,
  required List<WorkoutProgram> programs,
  required Map<String, dynamic> settings,
}) {
  final programCount = programs.length;
  final programJson = List<Map<String, dynamic>>.filled(
    programCount,
    const <String, dynamic>{},
    growable: false,
  );
  for (int i = 0; i < programCount; ++i) {
    programJson[i] = programs[i].toJson();
  }
  final sessionCount = sessions.length;
  final sessionJson = List<Map<String, dynamic>>.filled(
    sessionCount,
    const <String, dynamic>{},
    growable: false,
  );
  for (int i = 0; i < sessionCount; ++i) {
    sessionJson[i] = sessions[i].toJson();
  }
  return const JsonEncoder.withIndent(' ').convert({
    'app': 'StrideFree',
    'version': 1,
    'exported': DateTime.now().toIso8601String(),
    'settings': settings,
    'programs': programJson,
    'sessions': sessionJson,
  });
}

ImportResult parseBackup(String text) {
  final j = jsonDecode(text);
  if (j is! Map || j['app'] != 'StrideFree') {
    throw FormatException(
      tx(
        'To nie jest plik kopii zapasowej StrideFree.',
        'This is not a StrideFree backup file.',
      ),
    );
  }
  final rawSessions = (j['sessions'] as List?) ?? const [];
  final sessions = <WorkoutSession>[];
  for (int i = 0; i < rawSessions.length; ++i) {
    final entry = rawSessions[i];
    sessions.add(
      WorkoutSession.fromJson(Map<String, dynamic>.from(entry as Map)),
    );
  }
  final rawPrograms = (j['programs'] as List?) ?? const [];
  final programs = <WorkoutProgram>[];
  for (int i = 0; i < rawPrograms.length; ++i) {
    final entry = rawPrograms[i];
    programs.add(
      WorkoutProgram.fromJson(Map<String, dynamic>.from(entry as Map)),
    );
  }
  final rawSettings = j['settings'];
  return ImportResult(
    tx('Kopia StrideFree', 'StrideFree backup'),
    sessions,
    programs: programs,
    settings: rawSettings is Map && rawSettings.isNotEmpty
        ? rawSettings.cast<String, dynamic>()
        : null,
  );
}

// ---------------------------------------------------------------------------
// Eksport TCX
// ---------------------------------------------------------------------------

String buildTcx(WorkoutSession s) {
  final startUtc = s.start.toUtc();
  String iso(DateTime t) => '${t.toUtc().toIso8601String().split('.').first}Z';
  final b = XmlBuilder();
  b.processing('xml', 'version="1.0" encoding="UTF-8"');
  b.element(
    'TrainingCenterDatabase',
    nest: () {
      b.attribute(
        'xmlns',
        'http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2',
      );
      b.attribute(
        'xmlns:ns3',
        'http://www.garmin.com/xmlschemas/ActivityExtension/v2',
      );
      b.element(
        'Activities',
        nest: () {
          b.element(
            'Activity',
            nest: () {
              b.attribute('Sport', 'Running');
              b.element('Id', nest: iso(startUtc));
              b.element(
                'Lap',
                nest: () {
                  b.attribute('StartTime', iso(startUtc));
                  b.element('TotalTimeSeconds', nest: s.durationSec.toString());
                  b.element(
                    'DistanceMeters',
                    nest: (s.distanceKm * 1000).toStringAsFixed(1),
                  );
                  if (s.maxSpeed > 0) {
                    b.element(
                      'MaximumSpeed',
                      nest: (s.maxSpeed / 3.6).toStringAsFixed(3),
                    );
                  }
                  b.element('Calories', nest: s.kcal.round().toString());
                  if (s.avgHr != null) {
                    b.element(
                      'AverageHeartRateBpm',
                      nest: () => b.element('Value', nest: '${s.avgHr}'),
                    );
                  }
                  if (s.maxHr != null) {
                    b.element(
                      'MaximumHeartRateBpm',
                      nest: () => b.element('Value', nest: '${s.maxHr}'),
                    );
                  }
                  b.element('Intensity', nest: 'Active');
                  b.element('TriggerMethod', nest: 'Manual');
                  if (s.speedSamples.isNotEmpty) {
                    b.element(
                      'Track',
                      nest: () {
                        final raw = <double>[0];
                        for (final v in s.speedSamples) {
                          raw.add(raw.last + v / 3.6 * 5);
                        }
                        final scale = raw.last > 0
                            ? s.distanceKm * 1000 / raw.last
                            : 1.0;
                        for (var i = 0; i < s.speedSamples.length; i++) {
                          b.element(
                            'Trackpoint',
                            nest: () {
                              b.element(
                                'Time',
                                nest: iso(
                                  startUtc.add(Duration(seconds: (i + 1) * 5)),
                                ),
                              );
                              b.element(
                                'DistanceMeters',
                                nest: (raw[i + 1] * scale).toStringAsFixed(1),
                              );
                              final h = i < s.hrSamples.length
                                  ? s.hrSamples[i]
                                  : 0;
                              if (h > 0) {
                                b.element(
                                  'HeartRateBpm',
                                  nest: () => b.element('Value', nest: '$h'),
                                );
                              }
                              b.element(
                                'Extensions',
                                nest: () {
                                  b.element(
                                    'ns3:TPX',
                                    nest: () {
                                      b.element(
                                        'ns3:Speed',
                                        nest: (s.speedSamples[i] / 3.6)
                                            .toStringAsFixed(3),
                                      );
                                    },
                                  );
                                },
                              );
                            },
                          );
                        }
                      },
                    );
                  }
                },
              );
              b.element('Notes', nest: '${s.title} — StrideFree');
            },
          );
        },
      );
    },
  );
  return b.buildDocument().toXmlString(pretty: true);
}
