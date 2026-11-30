// Generator całych paczek treningów przez tanie / darmowe API AI (Gemini lub OpenAI-compatible).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'l10n.dart';
import 'models.dart';

Future<List<WorkoutProgram>> generateWorkoutPack({
  required String provider,
  required String apiKey,
  required String model,
  required String baseUrl,
  required String prompt,
  required int count,
  required double speedLimit,
  required bool manualIncline,
  required double manualInclinePct,
}) async {
  if (kIsWeb) {
    throw Exception(
      tx(
        'Generator API AI wymaga aplikacji mobilnej/desktopowej.',
        'AI API generator requires mobile or desktop app.',
      ),
    );
  }
  final key = apiKey.trim();
  if (key.isEmpty) {
    throw Exception(
      tx(
        'Brak klucza API. Wpisz swój klucz w Profil → Generator AI.',
        'Missing API key. Set your key in Profile → AI Generator.',
      ),
    );
  }

  final langInstruction = isEn
      ? 'Write workout names and short descriptions in English.'
      : 'Nazwy treningów i krótkie opisy napisz po polsku.';
  final inclineInfo = manualIncline
      ? 'The treadmill has fixed manual incline at ${manualInclinePct.toStringAsFixed(1)}%, so set "incline": 0 in every segment.'
      : 'You may use motorized incline from 0 to 12%.';

  final systemPrompt =
      'You are an expert running coach. Generate exactly $count diverse treadmill workouts as pure JSON.\n'
      '$langInstruction\n'
      'Hard treadmill speed limit: min 2.0 km/h, max ${speedLimit.toStringAsFixed(1)} km/h.\n'
      '$inclineInfo\n'
      'Use optional "endSpeed" for gradual progressive ramps (e.g. warm-up 4.0 -> 6.0, cool-down 6.0 -> 3.5, or progressive runs).\n'
      'Return ONLY JSON matching:\n'
      '{"programs":[{"name":"...","description":"...","segments":[{"durationSec":300,"speed":4.5,"endSpeed":6.0,"incline":0}]}]}';

  final userPrompt = prompt.trim().isEmpty
      ? tx(
          'Zróżnicowana paczka treningów na poprawę kondycji i spalanie tłuszczu',
          'Diverse pack of workouts for endurance and fat burning',
        )
      : prompt.trim();

  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final String rawJson;
    if (provider == 'gemini') {
      final m = model.trim().isEmpty ? 'gemini-2.5-flash' : model.trim();
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$m:generateContent',
      );
      final req = await client.postUrl(uri);
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      req.headers.set('x-goog-api-key', key);
      req.add(
        utf8.encode(
          jsonEncode({
            'contents': [
              {
                'parts': [
                  {'text': '$systemPrompt\n\nUser request: $userPrompt'},
                ],
              },
            ],
            'generationConfig': {
              'responseMimeType': 'application/json',
              'temperature': 0.7,
            },
          }),
        ),
      );
      final res = await req.close().timeout(const Duration(seconds: 40));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('Gemini API (${res.statusCode}): ${_extractErr(body)}');
      }
      final decoded = jsonDecode(body) as Map;
      final candidates = decoded['candidates'] as List?;
      final parts = candidates?.firstOrNull?['content']?['parts'] as List?;
      rawJson = (parts?.firstOrNull?['text'] as String?) ?? '';
    } else {
      final m = model.trim().isEmpty ? 'gpt-4o-mini' : model.trim();
      var url = baseUrl.trim().isEmpty
          ? 'https://api.openai.com/v1/chat/completions'
          : baseUrl.trim();
      if (!url.endsWith('/chat/completions')) {
        url = '${url.replaceFirst(RegExp(r'/+$'), '')}/chat/completions';
      }
      final req = await client.postUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      req.add(
        utf8.encode(
          jsonEncode({
            'model': m,
            'messages': [
              {'role': 'system', 'content': systemPrompt},
              {'role': 'user', 'content': userPrompt},
            ],
            'response_format': {'type': 'json_object'},
            'temperature': 0.7,
          }),
        ),
      );
      final res = await req.close().timeout(const Duration(seconds: 40));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('AI API (${res.statusCode}): ${_extractErr(body)}');
      }
      final decoded = jsonDecode(body) as Map;
      final choices = decoded['choices'] as List?;
      rawJson = (choices?.firstOrNull?['message']?['content'] as String?) ?? '';
    }

    return _parseAiProgramsJson(rawJson, speedLimit, manualIncline);
  } finally {
    client.close(force: true);
  }
}

String _extractErr(String body) {
  try {
    final j = jsonDecode(body);
    if (j is Map && j['error'] is Map && j['error']['message'] is String) {
      return j['error']['message'] as String;
    }
  } catch (_) {}
  return body.length > 160 ? body.substring(0, 160) : body;
}

List<WorkoutProgram> _parseAiProgramsJson(
  String raw,
  double speedLimit,
  bool manualIncline,
) {
  var clean = raw.trim();
  if (clean.startsWith('\u0060\u0060\u0060')) {
    clean = clean
        .replaceFirst(RegExp(r'^\u0060{3}[a-zA-Z]*\s*'), '')
        .replaceFirst(RegExp(r'\u0060{3}\s*$'), '')
        .trim();
  }
  final decoded = jsonDecode(clean);
  final List rawList;
  if (decoded is Map && decoded['programs'] is List) {
    rawList = decoded['programs'] as List;
  } else if (decoded is List) {
    rawList = decoded;
  } else {
    throw FormatException(
      tx('Nieprawidłowa odpowiedź JSON z AI.', 'Invalid JSON response from AI.'),
    );
  }

  final maxSpd = speedLimit.clamp(3.0, 25.0);
  final baseTs = DateTime.now().microsecondsSinceEpoch;
  final out = <WorkoutProgram>[];

  for (var i = 0; i < rawList.length; i++) {
    final item = rawList[i];
    if (item is! Map) continue;
    final rawSegs = item['segments'];
    if (rawSegs is! List || rawSegs.isEmpty) continue;

    final segs = <Segment>[];
    for (final rs in rawSegs) {
      if (rs is! Map) continue;
      final dur = ((rs['durationSec'] as num?)?.toInt() ?? 0).clamp(15, 7200);
      final spd = ((rs['speed'] as num?)?.toDouble() ?? 5.0).clamp(1.0, maxSpd);
      final rawEnd = (rs['endSpeed'] as num?)?.toDouble();
      final endSpd = rawEnd == null
          ? null
          : double.parse(rawEnd.clamp(1.0, maxSpd).toStringAsFixed(1));
      final inc = manualIncline
          ? 0.0
          : ((rs['incline'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 15.0);
      segs.add(
        Segment(
          durationSec: dur,
          speed: double.parse(spd.toStringAsFixed(1)),
          endSpeed: endSpd == spd ? null : endSpd,
          incline: inc,
        ),
      );
    }
    if (segs.isEmpty) continue;

    final name = (item['name'] as String?)?.trim();
    final desc = (item['description'] as String?)?.trim() ?? '';
    out.add(
      WorkoutProgram(
        id: 'ai_${baseTs}_$i',
        name: (name == null || name.isEmpty)
            ? tx('Trening AI ${i + 1}', 'AI Workout ${i + 1}')
            : name,
        description: desc,
        segments: segs,
      ),
    );
  }

  if (out.isEmpty) {
    throw FormatException(
      tx('AI nie wygenerowało poprawnych treningów.', 'AI returned no valid workouts.'),
    );
  }
  return out;
}