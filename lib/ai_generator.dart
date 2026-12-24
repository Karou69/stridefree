// Generator paczek treningów (z makro-blokami: łuki/półkola, interwały, piramidy, fale),
// analiza pojedynczego biegu i okresów (30 dni / rok) oraz nadzór trenera AI na żywo z poleceniami tekstowymi.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;

import 'l10n.dart';
import 'models.dart';
import 'tflite_coach.dart';

const kDefaultGeminiModel = 'gemini-3.5-flash-lite';
const kSuggestedGeminiModels = ['gemini-3.5-flash-lite', 'gemini-3.5-flash'];
const _geminiFallbacks = ['gemini-3.5-flash', 'gemini-3.0-flash'];
const minAiSupervisionCheckSec = 30;
const maxAiSupervisionCheckSec = 300;
const defaultAiSupervisionCheckSec = 180;

@visibleForTesting
int aiSupervisionNextCheckSeconds(Map<String, dynamic> response) {
  final suggested = response['nextCheckInSeconds'] ?? response['nextSec'];
  final seconds = suggested is num
      ? suggested.toInt()
      : defaultAiSupervisionCheckSec;
  return seconds.clamp(minAiSupervisionCheckSec, maxAiSupervisionCheckSec);
}

/// Buduje zwięzły (~130-170 tokenów) opis profilu i historii dla AI.
String buildCompactAiContext(
  List<WorkoutSession> sessions, {
  required double weightKg,
  required double heightCm,
  required int age,
  required double speedLimit,
  required bool manualInclineEnabled,
  required double manualInclinePct,
  required int streakDays,
}) {
  final now = DateTime.now();
  final d7 = now.subtract(const Duration(days: 7));
  final d30 = now.subtract(const Duration(days: 30));
  var c7 = 0, s7 = 0, c30 = 0;
  var km7 = 0.0, km30 = 0.0, kmAll = 0.0;

  for (final s in sessions) {
    kmAll += s.distanceKm;
    if (!s.start.isBefore(d30)) {
      c30++;
      km30 += s.distanceKm;
    }
    if (!s.start.isBefore(d7)) {
      c7++;
      km7 += s.distanceKm;
      s7 += s.durationSec;
    }
  }
  final avg7 = s7 > 0 ? (km7 / (s7 / 3600)).toStringAsFixed(1) : '0';
  final recentBuffer = StringBuffer();
  final recentCount = sessions.length < 5 ? sessions.length : 5;
  for (int i = 0; i < recentCount; ++i) {
    if (i > 0) recentBuffer.write('; ');
    final session = sessions[i];
    final hr = session.avgHr != null ? ' hr${session.avgHr}' : '';
    recentBuffer
      ..write(session.start.month)
      ..write('/')
      ..write(session.start.day)
      ..write(' ')
      ..write(session.distanceKm.toStringAsFixed(1))
      ..write('km ')
      ..write((session.durationSec / 60).round())
      ..write('m avg')
      ..write(session.avgSpeed.toStringAsFixed(1))
      ..write(hr);
  }
  final recent = recentBuffer.toString();

  return 'Profile:${heightCm.round()}cm,${weightKg.round()}kg,${age}y,HRmax${220 - age},lim${speedLimit.toStringAsFixed(0)}km/h'
      '${manualInclineEnabled ? ',manInc${manualInclinePct.toStringAsFixed(1)}%' : ''}\n'
      'Load:7d=${c7}x/${km7.toStringAsFixed(1)}km(avg$avg7);30d=${c30}x/${km30.toStringAsFixed(1)}km;all=${sessions.length}x/${kmAll.toStringAsFixed(0)}km;streak=${streakDays}d\n'
      'Recent5:${recent.isEmpty ? 'none' : recent}';
}

@pragma('vm:align-loops')
String _concatTextParts(List? parts) {
  if (parts == null || parts.isEmpty) return '';
  final out = StringBuffer();
  final len = parts.length;
  for (int i = 0; i < len; ++i) {
    final part = parts[i];
    if (part is Map) out.write(part['text'] as String? ?? '');
  }
  return out.toString();
}

Future<String> readHttpUtf8(HttpClientResponse res) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in res) {
    bytes.add(chunk);
  }
  return utf8.decode(bytes.takeBytes(), allowMalformed: true);
}

Uint8List pcm16MonoToWav(Uint8List pcm, {int sampleRate = 16000}) {
  if (pcm.isEmpty || pcm.length.isOdd || sampleRate <= 0) {
    throw ArgumentError('Expected non-empty mono PCM16 audio.');
  }
  final header = ByteData(44)
    ..setUint32(0, 0x46464952, Endian.little)
    ..setUint32(4, 36 + pcm.length, Endian.little)
    ..setUint32(8, 0x45564157, Endian.little)
    ..setUint32(12, 0x20746d66, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, sampleRate, Endian.little)
    ..setUint32(28, sampleRate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(36, 0x61746164, Endian.little)
    ..setUint32(40, pcm.length, Endian.little);
  return Uint8List.fromList([...header.buffer.asUint8List(), ...pcm]);
}

Future<String> _callAi({
  required String provider,
  required String apiKey,
  required String model,
  required String baseUrl,
  required String systemPrompt,
  required String userPrompt,
  required bool jsonMode,
  int? maxTokens,
  Duration timeout = const Duration(seconds: 35),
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

  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    if (provider == 'gemini') {
      final userModel = model.trim();
      final candidates = userModel.isEmpty
          ? [kDefaultGeminiModel, ..._geminiFallbacks]
          : [userModel];

      Exception? lastErr;
      for (final m in candidates) {
        final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$m:generateContent',
        );
        final req = await client.postUrl(uri);
        req.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/json; charset=utf-8',
        );
        req.headers.set('x-goog-api-key', key);
        req.add(
          utf8.encode(
            jsonEncode({
              'systemInstruction': {
                'parts': [
                  {'text': systemPrompt},
                ],
              },
              'contents': [
                {
                  'role': 'user',
                  'parts': [
                    {'text': userPrompt},
                  ],
                },
              ],
              'generationConfig': {
                if (jsonMode) 'responseMimeType': 'application/json',
                'maxOutputTokens': ?maxTokens,
                'temperature': 0.6,
              },
            }),
          ),
        );
        final res = await req.close().timeout(timeout);
        final body = await readHttpUtf8(res);
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final decoded = jsonDecode(body) as Map;
          final cands = decoded['candidates'] as List?;
          final parts = cands?.firstOrNull?['content']?['parts'] as List?;
          final text = _concatTextParts(parts);
          if (text.trim().isEmpty) {
            throw Exception(
              tx(
                'AI zwróciło pustą odpowiedź.',
                'AI returned an empty response.',
              ),
            );
          }
          return text;
        }
        final errMsg = _extractErr(body);
        lastErr = Exception('Gemini API (${res.statusCode}): $errMsg');
        final canFallback =
            userModel.isEmpty &&
            (res.statusCode == 404 ||
                res.statusCode == 503 ||
                (res.statusCode == 400 &&
                    errMsg.toLowerCase().contains('not found')));
        if (!canFallback) {
          throw lastErr;
        }
      }
      throw lastErr!;
    } else {
      final m = model.trim().isEmpty ? 'gpt-4o-mini' : model.trim();
      var url = baseUrl.trim().isEmpty
          ? 'https://api.openai.com/v1/chat/completions'
          : baseUrl.trim();
      if (!url.endsWith('/chat/completions')) {
        url = '${url.replaceFirst(RegExp(r'/+$'), '')}/chat/completions';
      }

      Future<(int, String)> sendOpenAi(bool useJsonFormat) async {
        final req = await client.postUrl(Uri.parse(url));
        req.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/json; charset=utf-8',
        );
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
        req.add(
          utf8.encode(
            jsonEncode({
              'model': m,
              'messages': [
                {'role': 'system', 'content': systemPrompt},
                {'role': 'user', 'content': userPrompt},
              ],
              if (useJsonFormat) 'response_format': {'type': 'json_object'},
              'max_tokens': ?maxTokens,
              'temperature': 0.6,
            }),
          ),
        );
        final res = await req.close().timeout(timeout);
        return (res.statusCode, await readHttpUtf8(res));
      }

      var (status, body) = await sendOpenAi(jsonMode);
      if (status == 400 &&
          jsonMode &&
          body.toLowerCase().contains('response_format')) {
        (status, body) = await sendOpenAi(false);
      }
      if (status < 200 || status >= 300) {
        throw Exception('AI API ($status): ${_extractErr(body)}');
      }
      final decoded = jsonDecode(body) as Map;
      final choices = decoded['choices'] as List?;
      return (choices?.firstOrNull?['message']?['content'] as String?) ?? '';
    }
  } finally {
    client.close(force: true);
  }
}

Future<String> transcribeWorkoutSpeech({
  required String provider,
  required String apiKey,
  required String model,
  required String baseUrl,
  required Uint8List wavAudio,
  Duration timeout = const Duration(seconds: 45),
}) async {
  if (kIsWeb) {
    throw Exception(
      tx(
        'Transkrypcja AI wymaga aplikacji mobilnej lub desktopowej.',
        'AI transcription requires the mobile or desktop app.',
      ),
    );
  }
  final key = apiKey.trim();
  if (key.isEmpty) {
    throw Exception(
      tx(
        'Dodaj klucz API w Profil → Generator AI, aby użyć transkrypcji AI.',
        'Add an API key in Profile → AI Generator to use AI transcription.',
      ),
    );
  }
  if (wavAudio.length <= 44) {
    throw ArgumentError('The audio recording is empty.');
  }

  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    if (provider == 'gemini') {
      final selectedModel = model.trim();
      final candidates = selectedModel.isEmpty
          ? [kDefaultGeminiModel, ..._geminiFallbacks]
          : [selectedModel];
      Exception? lastError;
      for (final candidate in candidates) {
        final request = await client.postUrl(
          Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/$candidate:generateContent',
          ),
        );
        request.headers
          ..set(
            HttpHeaders.contentTypeHeader,
            'application/json; charset=utf-8',
          )
          ..set('x-goog-api-key', key);
        request.add(
          utf8.encode(
            jsonEncode({
              'contents': [
                {
                  'role': 'user',
                  'parts': [
                    {
                      'text':
                          'Transcribe all spoken words in this audio exactly. Preserve the original language. Return only the transcription, without quotes or commentary.',
                    },
                    {
                      'inlineData': {
                        'mimeType': 'audio/wav',
                        'data': base64Encode(wavAudio),
                      },
                    },
                  ],
                },
              ],
              'generationConfig': {'maxOutputTokens': 512, 'temperature': 0},
            }),
          ),
        );
        final response = await request.close().timeout(timeout);
        final body = await readHttpUtf8(response);
        if (response.statusCode >= 200 && response.statusCode < 300) {
          final decoded = jsonDecode(body) as Map;
          final candidates = decoded['candidates'] as List?;
          final parts = candidates?.firstOrNull?['content']?['parts'] as List?;
          final transcript = _concatTextParts(parts).trim();
          if (transcript.isEmpty) {
            throw Exception(
              tx(
                'AI nie rozpoznało mowy. Spróbuj nagrać wiadomość ponownie.',
                'AI could not recognize the speech. Please record again.',
              ),
            );
          }
          return transcript;
        }
        final message = _extractErr(body);
        lastError = Exception('Gemini API (${response.statusCode}): $message');
        final canFallback =
            selectedModel.isEmpty &&
            (response.statusCode == 404 ||
                response.statusCode == 503 ||
                (response.statusCode == 400 &&
                    message.toLowerCase().contains('not found')));
        if (!canFallback) throw lastError;
      }
      throw lastError!;
    }

    final trimmedBaseUrl = baseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    final endpoint = trimmedBaseUrl.isEmpty
        ? 'https://api.openai.com/v1/audio/transcriptions'
        : trimmedBaseUrl.endsWith('/chat/completions')
        ? '${trimmedBaseUrl.substring(0, trimmedBaseUrl.length - '/chat/completions'.length)}/audio/transcriptions'
        : '$trimmedBaseUrl/audio/transcriptions';
    final boundary = 'StrideAudio${DateTime.now().microsecondsSinceEpoch}';
    final payload = BytesBuilder(copy: false)
      ..add(
        utf8.encode(
          '--$boundary\r\n'
          'Content-Disposition: form-data; name="model"\r\n\r\n'
          'whisper-1\r\n'
          '--$boundary\r\n'
          'Content-Disposition: form-data; name="response_format"\r\n\r\n'
          'json\r\n'
          '--$boundary\r\n'
          'Content-Disposition: form-data; name="file"; filename="voice.wav"\r\n'
          'Content-Type: audio/wav\r\n\r\n',
        ),
      )
      ..add(wavAudio)
      ..add(utf8.encode('\r\n--$boundary--\r\n'));
    final request = await client.postUrl(Uri.parse(endpoint));
    request.headers
      ..set(
        HttpHeaders.contentTypeHeader,
        'multipart/form-data; boundary=$boundary',
      )
      ..set(HttpHeaders.authorizationHeader, 'Bearer $key');
    final requestBody = payload.takeBytes();
    request.contentLength = requestBody.length;
    request.add(requestBody);
    final response = await request.close().timeout(timeout);
    final body = await readHttpUtf8(response);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'AI transcription (${response.statusCode}): ${_extractErr(body)}',
      );
    }
    final transcript = ((jsonDecode(body) as Map)['text'] as String?)?.trim();
    if (transcript == null || transcript.isEmpty) {
      throw Exception(
        tx(
          'AI nie zwróciło transkrypcji. Spróbuj nagrać wiadomość ponownie.',
          'AI returned no transcription. Please record again.',
        ),
      );
    }
    return transcript;
  } finally {
    client.close(force: true);
  }
}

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
  required String compactHistoryContext,
}) async {
  final langInstruction = isEn
      ? 'Write names and short descriptions in English.'
      : 'Nazwy i krótkie opisy napisz po polsku.';
  final inclineInfo = manualIncline
      ? 'Fixed manual incline ${manualInclinePct.toStringAsFixed(1)}%, set incline=0.'
      : 'Motorized incline 0..12%.';

  final systemPrompt =
      'Running coach. Return ONLY JSON for $count varied progressive treadmill workouts tailored to user history.\n'
      '$langInstruction\n'
      'Speed bounds: 2.0..${speedLimit.toStringAsFixed(1)} km/h. $inclineInfo\n'
      'Inside "segments", you may mix any of these compact blocks (all auto-expand cleanly):\n'
      '1) Flat/ramp: {"durationSec":300,"speed":4.5,"endSpeed":6.0,"incline":0}\n'
      '2) Curved arch/dome (smooth sine rise to peak & fall): {"type":"arch","durationSec":900,"minSpeed":5.5,"peakSpeed":10.5,"incline":1,"peakIncline":5}\n'
      '3) Interval cycles: {"type":"intervals","reps":8,"fastSec":30,"fastSpeed":12.0,"fastIncline":2,"slowSec":90,"slowSpeed":5.5,"slowIncline":0}\n'
      '4) Pyramid (up & down steps): {"type":"pyramid","steps":4,"stepSec":120,"startSpeed":6.0,"peakSpeed":11.0,"incline":0,"peakIncline":4}\n'
      '5) Progression (stepped build): {"type":"progression","steps":4,"stepSec":180,"startSpeed":6.0,"endSpeed":10.0,"incline":0,"endIncline":3}\n'
      '6) Waves (repeated sine surges): {"type":"wave","reps":3,"cycleSec":240,"lowSpeed":6.0,"highSpeed":9.5,"incline":1,"peakIncline":4}\n'
      'Root schema:{"programs":[{"name":"...","description":"...","segments":[...]}]}';

  final userGoal = prompt.trim().isEmpty
      ? tx(
          'Zróżnicowana paczka treningów (łuki, interwały, piramida, progresja) pod moją historię',
          'Diverse pack (arches, intervals, pyramid, progression) tailored to my history',
        )
      : prompt.trim();

  final rawJson = await _callAi(
    provider: provider,
    apiKey: apiKey,
    model: model,
    baseUrl: baseUrl,
    systemPrompt: systemPrompt,
    userPrompt: '$compactHistoryContext\nGoal:$userGoal',
    jsonMode: true,
    maxTokens: (count * 480).clamp(1600, 3600),
  );

  return _parseAiProgramsJson(rawJson, speedLimit, manualIncline);
}

Future<String> analyzeWorkoutWithAi({
  required String provider,
  required String apiKey,
  required String model,
  required String baseUrl,
  required WorkoutSession s,
  required String compactHistoryContext,
}) async {
  final lang = isEn
      ? 'Answer in clear, well-spaced English.'
      : 'Odpowiedz po polsku, z poprawnymi spacjami i interpunkcją.';
  final systemPrompt =
      'Running coach. $lang Max 130 words in 3 concise bullet points:\n'
      '• **Ocena treningu:** tempo, tętno i wysiłek\n'
      '• **Regeneracja i technika:** praktyczna wskazówka\n'
      '• **Kolejny trening:** konkretna propozycja\n'
      'Always leave a space after colons and asterisks. No fluff.';

  final hrPart = s.avgHr != null
      ? 'avgHR=${s.avgHr},maxHR=${s.maxHr ?? s.avgHr}'
      : 'noHR';
  final userPrompt =
      '$compactHistoryContext\n'
      'ThisRun:${s.title},dur=${(s.durationSec / 60).round()}m,dist=${s.distanceKm.toStringAsFixed(2)}km,'
      'avg=${s.avgSpeed.toStringAsFixed(1)}km/h,max=${s.maxSpeed.toStringAsFixed(1)},'
      'kcal=${s.kcal.round()},elev=${s.elevationM.round()}m,$hrPart';

  final text = await _callAi(
    provider: provider,
    apiKey: apiKey,
    model: model,
    baseUrl: baseUrl,
    systemPrompt: systemPrompt,
    userPrompt: userPrompt,
    jsonMode: false,
    maxTokens: 450,
  );
  return text.trim();
}

Future<String> analyzePeriodWithAi({
  required String provider,
  required String apiKey,
  required String model,
  required String baseUrl,
  required String periodLabel,
  required int workoutsCount,
  required double totalKm,
  required int totalSec,
  required double totalKcal,
  required int activeDays,
  required double? avgPaceMinPerKm,
  required double? bestRunKm,
  required String? deltaText,
  required String compactHistoryContext,
}) async {
  final lang = isEn
      ? 'Answer in clear, well-spaced English.'
      : 'Odpowiedz po polsku, z poprawnymi spacjami i interpunkcją.';
  final systemPrompt =
      'Running coach. $lang Analyze this training period in max 140 words across 3 bullet points:\n'
      '• **Bilans i trend:** objętość, regularność i postęp\n'
      '• **Obciążenie i regeneracja:** czy widać progres lub ryzyko przemęczenia\n'
      '• **Plan na najbliższy czas:** 2 konkretne kroki treningowe\n'
      'Always put spaces properly around **bold** words and colons.';

  final paceStr = avgPaceMinPerKm != null ? fmtPace(avgPaceMinPerKm) : 'n/a';
  final userPrompt =
      '$compactHistoryContext\n'
      'SelectedPeriod($periodLabel):runs=$workoutsCount,km=${totalKm.toStringAsFixed(1)},'
      'hours=${(totalSec / 3600).toStringAsFixed(1)},kcal=${totalKcal.round()},'
      'activeDays=$activeDays,avgPace=$paceStr/km,'
      'bestRun=${bestRunKm?.toStringAsFixed(1) ?? '0'}km'
      '${deltaText != null && deltaText.isNotEmpty ? ',trend=$deltaText' : ''}';

  final text = await _callAi(
    provider: provider,
    apiKey: apiKey,
    model: model,
    baseUrl: baseUrl,
    systemPrompt: systemPrompt,
    userPrompt: userPrompt,
    jsonMode: false,
    maxTokens: 480,
  );
  return text.trim();
}

// ---------------------------------------------------------------------------
// Nadzór trenera AI na żywo podczas treningu
// ---------------------------------------------------------------------------

class AiSupervisionDecision {
  final double targetSpeed;
  final double? targetIncline;
  final String mode;
  final int nextCheckSec;
  final String message;
  final bool fromAi;

  const AiSupervisionDecision({
    required this.targetSpeed,
    this.targetIncline,
    required this.mode,
    required this.nextCheckSec,
    required this.message,
    required this.fromAi,
  });
}

String aiCoachModeLabel(String mode) => switch (mode) {
  'warmup' => tx('Rozgrzewka', 'Warm-up'),
  'build' => tx('Budowanie', 'Building'),
  'steady' => tx('Stabilnie', 'Steady'),
  'push' => tx('Mocniej', 'Push'),
  'recover' => tx('Regeneracja', 'Recovery'),
  'cooldown' => tx('Schłodzenie', 'Cool-down'),
  _ => tx('Nadzór AI', 'AI Coach'),
};

Future<AiSupervisionDecision> superviseWorkoutWithAi({
  required String provider,
  required String apiKey,
  required String model,
  required String baseUrl,
  required AiCoachPreset preset,
  required String customGoal,
  required int targetDurationSec,
  required int elapsedSec,
  required double currentSpeed,
  required double currentIncline,
  required double minSpeed,
  required double maxSpeed,
  required bool supportsIncline,
  required double maxIncline,
  required bool manualIncline,
  required int? hr,
  required int? avgHr,
  required int hrTrendBpmPerMin,
  required int maxHr,
  required int? targetHrCeiling,
  required String? userRequest,
  required String? coachPreference,
  required String lastDecisionSummary,
  required String compactHistoryContext,
}) async {
  final lang = isEn ? 'msg in English' : 'msg po polsku';
  final incRule = (!supportsIncline || manualIncline)
      ? 'Set "incline":0.'
      : 'Optional incline 0..${maxIncline.toStringAsFixed(0)}.';

  final systemPrompt =
      'Live treadmill coach. Return ONLY JSON. $lang, max 14 words in "msg".\n'
      'Allowed modes: warmup|build|steady|push|recover|cooldown.\n'
      'Speed bounds: ${minSpeed.toStringAsFixed(1)}..${maxSpeed.toStringAsFixed(1)} km/h. $incRule\n'
      'CRITICAL: Do NOT keep increasing speed every check-in! Once past 3m warm-up, hold a steady sustainable pace matching user history and preset (usually 5.5..8.5 km/h unless user is faster), changing by max ±1.0 km/h only when HR or user request calls for it.\n'
      'ALWAYS obey UserRequest immediately (e.g. if user asks to slow down, reduce speed!). Respect HR ceiling and cool down in last 3m.\n'
      'Choose nextCheckInSeconds dynamically: 30-60 during intervals, rapidly rising HR, or near the HR ceiling; 60-120 during warm-up or phase changes; 180-300 during stable running. '
      'Never go below 30 or above 300 seconds.\n'
      'Schema:{"speed":6.5,"incline":0,"mode":"steady","nextCheckInSeconds":180,"msg":"..."}';

  final remMin = ((targetDurationSec - elapsedSec) / 60)
      .clamp(0, 180)
      .toStringAsFixed(1);
  final hrInfo = hr != null
      ? 'HR=$hr(avg=${avgHr ?? hr},trend=${hrTrendBpmPerMin >= 0 ? '+' : ''}$hrTrendBpmPerMin/m,maxHR=$maxHr${targetHrCeiling != null ? ',ceil=$targetHrCeiling' : ''})'
      : 'noHR';
  final goalStr = customGoal.trim().isNotEmpty
      ? customGoal.trim()
      : preset.name;

  final userPrompt =
      '$compactHistoryContext\n'
      'Goal:$goalStr(${(targetDurationSec / 60).round()}m);Elapsed=${(elapsedSec / 60).toStringAsFixed(1)}m;Left=${remMin}m\n'
      'Now:spd=${currentSpeed.toStringAsFixed(1)},inc=${currentIncline.toStringAsFixed(1)}%,$hrInfo\n'
      'Prev:$lastDecisionSummary'
      '${coachPreference != null && coachPreference.isNotEmpty ? ';Pref:$coachPreference' : ''}'
      '${userRequest != null && userRequest.isNotEmpty ? '\nUserRequest:$userRequest' : ''}';

  final raw = await _callAi(
    provider: provider,
    apiKey: apiKey,
    model: model,
    baseUrl: baseUrl,
    systemPrompt: systemPrompt,
    userPrompt: userPrompt,
    jsonMode: true,
    maxTokens: 260,
    timeout: const Duration(seconds: 15),
  );

  final j = jsonDecode(_stripJsonObject(raw)) as Map<String, dynamic>;
  final rawSpd = (j['speed'] as num?)?.toDouble() ?? currentSpeed;
  final maxDelta = (userRequest != null && userRequest.isNotEmpty) ? 3.5 : 1.5;
  final lowSafe = (currentSpeed - maxDelta).clamp(minSpeed, maxSpeed);
  final highSafe = (currentSpeed + maxDelta).clamp(minSpeed, maxSpeed);
  final spd = double.parse(
    rawSpd
        .clamp(lowSafe, highSafe)
        .clamp(minSpeed, maxSpeed)
        .toStringAsFixed(1),
  );
  final double? inc = (!supportsIncline || manualIncline)
      ? null
      : ((j['incline'] as num?)?.toDouble() ?? currentIncline)
            .clamp(0.0, maxIncline)
            .roundToDouble();
  final mode = switch ((j['mode'] as String?)?.trim().toLowerCase()) {
    'warmup' ||
    'build' ||
    'steady' ||
    'push' ||
    'recover' ||
    'cooldown' => (j['mode'] as String).trim().toLowerCase(),
    _ => 'steady',
  };
  final nextSec = aiSupervisionNextCheckSeconds(j);
  final msg = (j['msg'] as String?)?.trim();

  return AiSupervisionDecision(
    targetSpeed: spd,
    targetIncline: inc,
    mode: mode,
    nextCheckSec: nextSec,
    message: (msg == null || msg.isEmpty)
        ? tx(
            'Utrzymuj równe, komfortowe tempo.',
            'Hold a steady, comfortable pace.',
          )
        : msg,
    fromAi: true,
  );
}

/// Niezawodny lokalny silnik adaptacyjny (działa bez internetu, reaguje też na polecenia tekstowe).
/// Gdy [useTfLiteCoach] jest true i model TFLite został załadowany, sugerowane tempo i tryb
/// pochodzą z lekkiej sieci neuronowej zamiast sztywnych reguł.
AiSupervisionDecision localCoachDecision({
  required AiCoachPreset preset,
  required int targetDurationSec,
  required int elapsedSec,
  required double currentSpeed,
  required double minSpeed,
  required double maxSpeed,
  required bool supportsIncline,
  required double maxIncline,
  required bool manualIncline,
  required int? hr,
  required int maxHr,
  required int? targetHrCeiling,
  required bool isApiOffline,
  String? userRequest,
  TfLiteCoach? tfliteCoach,
  bool useTfLiteCoach = false,
}) {
  double clampSpd(double v) =>
      double.parse(v.clamp(minSpeed, maxSpeed).toStringAsFixed(1));

  // Obsługa bezpośredniej prośby tekstowej w trybie offline
  final req = (userRequest ?? '').trim().toLowerCase();
  if (req.isNotEmpty) {
    final numMatch = RegExp(r'(\d+(?:[.,]\d+)?)').firstMatch(req);
    final askedNum = numMatch != null
        ? double.tryParse(numMatch[1]!.replaceAll(',', '.'))
        : null;

    if (req.contains('woln') ||
        req.contains('zwoln') ||
        req.contains('lżej') ||
        req.contains('lzej') ||
        req.contains('zmęcz') ||
        req.contains('cięż') ||
        req.contains('slow') ||
        req.contains('eas')) {
      final spd = clampSpd(
        (askedNum != null && askedNum >= 2.0 && askedNum <= maxSpeed)
            ? askedNum
            : currentSpeed - 1.0,
      );
      return AiSupervisionDecision(
        targetSpeed: spd,
        targetIncline: (!supportsIncline || manualIncline) ? null : 0.0,
        mode: 'recover',
        nextCheckSec: 90,
        message: tx(
          'Zwalniam zgodnie z prośbą do ${spd.toStringAsFixed(1)} km/h.',
          'Slowing down as requested to ${spd.toStringAsFixed(1)} km/h.',
        ),
        fromAi: false,
      );
    }
    if (req.contains('marsz') ||
        req.contains('walk') ||
        req.contains('odpocz') ||
        req.contains('schłodz') ||
        req.contains('rest')) {
      final spd = clampSpd(4.5);
      return AiSupervisionDecision(
        targetSpeed: spd,
        targetIncline: (!supportsIncline || manualIncline) ? null : 0.0,
        mode: 'recover',
        nextCheckSec: 90,
        message: tx(
          'Przechodzimy w spokojny marsz ${spd.toStringAsFixed(1)} km/h.',
          'Switching to an easy walk at ${spd.toStringAsFixed(1)} km/h.',
        ),
        fromAi: false,
      );
    }
    if (req.contains('szybc') ||
        req.contains('przysp') ||
        req.contains('mocn') ||
        req.contains('fast') ||
        req.contains('push')) {
      final spd = clampSpd(
        (askedNum != null && askedNum >= 2.0 && askedNum <= maxSpeed)
            ? askedNum
            : currentSpeed + 1.0,
      );
      return AiSupervisionDecision(
        targetSpeed: spd,
        mode: 'push',
        nextCheckSec: 60,
        message: tx(
          'Przyspieszam zgodnie z prośbą do ${spd.toStringAsFixed(1)} km/h!',
          'Picking up the pace to ${spd.toStringAsFixed(1)} km/h!',
        ),
        fromAi: false,
      );
    }
    final spd = clampSpd(
      (askedNum != null && askedNum >= 2.0 && askedNum <= maxSpeed)
          ? askedNum
          : currentSpeed,
    );
    return AiSupervisionDecision(
      targetSpeed: spd,
      mode: 'steady',
      nextCheckSec: 90,
      message: tx(
        'Przyjęto — utrzymuję tempo ${spd.toStringAsFixed(1)} km/h.',
        'Got it — holding ${spd.toStringAsFixed(1)} km/h.',
      ),
      fromAi: false,
    );
  }

  final remaining = targetDurationSec - elapsedSec;
  final double? baseInc = (!supportsIncline || manualIncline)
      ? null
      : (preset == AiCoachPreset.fatBurn ? 2.0 : 1.0).clamp(0.0, maxIncline);

  if (elapsedSec < 180 && targetDurationSec >= 480) {
    final spd = clampSpd(elapsedSec < 60 ? 4.2 : 5.0);
    return AiSupervisionDecision(
      targetSpeed: spd,
      targetIncline: (!supportsIncline || manualIncline) ? null : 0.0,
      mode: 'warmup',
      nextCheckSec: 90,
      message: tx(
        'Rozgrzewka: spokojne tempo ${spd.toStringAsFixed(1)} km/h.',
        'Warm-up: easy ${spd.toStringAsFixed(1)} km/h.',
      ),
      fromAi: false,
    );
  }

  if (targetDurationSec > 0 && remaining <= 180 && targetDurationSec >= 600) {
    final spd = clampSpd(remaining <= 60 ? 3.5 : 4.5);
    return AiSupervisionDecision(
      targetSpeed: spd,
      targetIncline: (!supportsIncline || manualIncline) ? null : 0.0,
      mode: 'cooldown',
      nextCheckSec: 60,
      message: tx(
        'Schłodzenie: spokojny marsz ${spd.toStringAsFixed(1)} km/h.',
        'Cool-down: easy ${spd.toStringAsFixed(1)} km/h.',
      ),
      fromAi: false,
    );
  }

  final ceiling = targetHrCeiling ?? (maxHr * 0.90).round();
  if (hr != null && hr > ceiling) {
    final spd = clampSpd(currentSpeed - 0.6);
    return AiSupervisionDecision(
      targetSpeed: spd,
      targetIncline: (!supportsIncline || manualIncline) ? null : 0.0,
      mode: 'recover',
      nextCheckSec: 45,
      message: tx(
        'Tętno $hr bpm powyżej limitu — zwalniam do ${spd.toStringAsFixed(1)} km/h.',
        'HR $hr bpm above ceiling — easing to ${spd.toStringAsFixed(1)} km/h.',
      ),
      fromAi: false,
    );
  }

  final (targetZLow, targetZHigh, defaultCruise) = switch (preset) {
    AiCoachPreset.fatBurn => (0.60, 0.72, 5.8),
    AiCoachPreset.endurance => (0.68, 0.80, 7.2),
    AiCoachPreset.intervals => (0.72, 0.86, 8.0),
    AiCoachPreset.recovery => (0.52, 0.64, 5.0),
    AiCoachPreset.custom => (0.65, 0.78, 6.8),
  };

  if (preset == AiCoachPreset.intervals) {
    final cycle = (elapsedSec - 180) ~/ 120;
    final wantPush = cycle.isEven && (hr == null || hr < (maxHr * 0.85));
    final spd = clampSpd(wantPush ? defaultCruise + 1.8 : defaultCruise - 1.8);
    return AiSupervisionDecision(
      targetSpeed: spd,
      targetIncline: baseInc,
      mode: wantPush ? 'push' : 'recover',
      nextCheckSec: 60,
      message: wantPush
          ? tx(
              'Interwał: przyspieszam do ${spd.toStringAsFixed(1)} km/h!',
              'Interval surge: ${spd.toStringAsFixed(1)} km/h!',
            )
          : tx(
              'Odpoczynek: ${spd.toStringAsFixed(1)} km/h, wyrównaj oddech.',
              'Recovery at ${spd.toStringAsFixed(1)} km/h.',
            ),
      fromAi: false,
    );
  }

  // Po rozgrzewce trzymamy równe tempo bez samoczynnego ciągłego przyspieszania
  var nextSpd = currentSpeed < 4.5 ? defaultCruise : currentSpeed;
  var mode = 'steady';
  if (hr != null && hr > 0) {
    final pct = hr / maxHr;
    if (pct < targetZLow) {
      nextSpd += 0.3;
      mode = 'build';
    } else if (pct > targetZHigh) {
      nextSpd -= 0.4;
      mode = 'recover';
    }
  }
  final spd = clampSpd(nextSpd);

  // Sugestia sieci neuronowej TFLite (jeśli włączona i załadowana)
  if (useTfLiteCoach && tfliteCoach != null && tfliteCoach.isLoaded) {
    final double defaultCruise = switch (preset) {
      AiCoachPreset.fatBurn => 5.8,
      AiCoachPreset.endurance => 7.2,
      AiCoachPreset.intervals => 8.0,
      AiCoachPreset.recovery => 5.0,
      AiCoachPreset.custom => 6.8,
    };
    final presetIndex = switch (preset) {
      AiCoachPreset.fatBurn => 0,
      AiCoachPreset.endurance => 1,
      AiCoachPreset.intervals => 2,
      AiCoachPreset.recovery => 3,
      AiCoachPreset.custom => 4,
    };

    final pred = tfliteCoach.predict(
      currentSpeed: currentSpeed,
      defaultCruise: defaultCruise,
      hr: hr,
      hrTrendBpmPerMin: 0,
      maxHr: maxHr,
      targetHrCeiling: targetHrCeiling ?? (maxHr * 0.90).round(),
      elapsedSec: elapsedSec,
      targetDurationSec: targetDurationSec,
      presetIndex: presetIndex,
      supportsIncline: supportsIncline,
      manualIncline: manualIncline,
    );

    if (pred != null) {
      final (speedDelta, modeIndex) = pred;
      final rawSpd = currentSpeed + speedDelta;
      final ceiling = targetHrCeiling ?? (maxHr * 0.90).round();
      final safeSpd = (hr != null && hr > ceiling)
          ? clampSpd(currentSpeed - 0.6)
          : clampSpd(rawSpd.clamp(minSpeed, maxSpeed));
      final tfliteMode = switch (modeIndex) {
        0 => 'warmup',
        1 => 'build',
        2 => 'steady',
        3 => 'push',
        4 => 'recover',
        5 => 'cooldown',
        _ => 'steady',
      };
      return AiSupervisionDecision(
        targetSpeed: safeSpd,
        targetIncline: (!supportsIncline || manualIncline)
            ? null
            : (baseInc ?? 0.0),
        mode: tfliteMode,
        nextCheckSec: tfliteMode == 'recover'
            ? 60
            : tfliteMode == 'build'
            ? 120
            : 180,
        message: tx(
          'Trening sieci: tempo ${safeSpd.toStringAsFixed(1)} km/h.',
          'Network coach: ${safeSpd.toStringAsFixed(1)} km/h.',
        ),
        fromAi: false,
      );
    }
  }

  return AiSupervisionDecision(
    targetSpeed: spd,
    targetIncline: baseInc,
    mode: mode,
    nextCheckSec: mode == 'recover'
        ? 60
        : mode == 'build'
        ? 120
        : 180,
    message: isApiOffline
        ? tx(
            'Asystent lokalny: równe tempo ${spd.toStringAsFixed(1)} km/h.',
            'Offline coach: steady ${spd.toStringAsFixed(1)} km/h.',
          )
        : tx(
            'Równe tempo ${spd.toStringAsFixed(1)} km/h — utrzymuj rytm.',
            'Steady ${spd.toStringAsFixed(1)} km/h — keep this rhythm.',
          ),
    fromAi: false,
  );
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

String _stripJsonObject(String raw) {
  var clean = raw.trim();
  if (clean.startsWith('\u0060\u0060\u0060')) {
    clean = clean
        .replaceFirst(RegExp(r'^\u0060{3}[a-zA-Z]*\s*'), '')
        .replaceFirst(RegExp(r'\u0060{3}\s*$'), '')
        .trim();
  }
  final objStart = clean.indexOf('{');
  final arrStart = clean.indexOf('[');
  if (objStart != -1 && (arrStart == -1 || objStart < arrStart)) {
    final objEnd = clean.lastIndexOf('}');
    if (objEnd > objStart) return clean.substring(objStart, objEnd + 1);
  } else if (arrStart != -1) {
    final arrEnd = clean.lastIndexOf(']');
    if (arrEnd > arrStart) return clean.substring(arrStart, arrEnd + 1);
  }
  return clean;
}

List<Segment> _expandAiSegmentBlock(Map rs, double maxSpd, bool manualIncline) {
  double spdClamp(num? v, double fallback) => double.parse(
    (v?.toDouble() ?? fallback).clamp(1.0, maxSpd).toStringAsFixed(1),
  );
  double incClamp(num? v, [double fallback = 0.0]) => manualIncline
      ? 0.0
      : double.parse(
          (v?.toDouble() ?? fallback).clamp(0.0, 15.0).toStringAsFixed(1),
        );

  final type = (rs['type'] as String?)?.trim().toLowerCase() ?? 'flat';

  if (type == 'arch' || type == 'bell' || type == 'dome') {
    final total = ((rs['durationSec'] as num?)?.toInt() ?? 600).clamp(60, 7200);
    final minS = spdClamp(rs['minSpeed'] as num? ?? rs['speed'] as num?, 5.0);
    final peakS = spdClamp(
      rs['peakSpeed'] as num? ??
          rs['maxSpeed'] as num? ??
          rs['endSpeed'] as num?,
      (minS + 3.5).clamp(1.0, maxSpd),
    );
    final baseI = incClamp(rs['incline'] as num?);
    final peakI = incClamp(rs['peakIncline'] as num?, baseI);
    const slices = 10;
    final sliceDur = (total / slices).round().clamp(15, 720);
    final out = <Segment>[];
    for (var k = 0; k < slices; k++) {
      final s0 = math.sin(math.pi * (k / slices));
      final s1 = math.sin(math.pi * ((k + 1) / slices));
      final sp0 = spdClamp(minS + (peakS - minS) * s0, minS);
      final sp1 = spdClamp(minS + (peakS - minS) * s1, minS);
      final inc = incClamp(baseI + (peakI - baseI) * ((s0 + s1) / 2), baseI);
      out.add(
        Segment(
          durationSec: sliceDur,
          speed: sp0,
          endSpeed: sp1 == sp0 ? null : sp1,
          incline: inc.roundToDouble(),
        ),
      );
    }
    return out;
  }

  if (type == 'intervals' || type == 'interval' || type == 'cycles') {
    final reps = ((rs['reps'] as num?)?.toInt() ?? 6).clamp(1, 30);
    final fastSec = ((rs['fastSec'] as num?)?.toInt() ?? 45).clamp(15, 1800);
    final slowSec = ((rs['slowSec'] as num?)?.toInt() ?? 75).clamp(15, 1800);
    final fastSpd = spdClamp(rs['fastSpeed'] as num?, 10.5);
    final slowSpd = spdClamp(rs['slowSpeed'] as num?, 5.5);
    final fastInc = incClamp(
      rs['fastIncline'] as num? ?? rs['incline'] as num?,
    );
    final slowInc = incClamp(rs['slowIncline'] as num?, 0.0);
    return [
      for (var r = 0; r < reps; r++) ...[
        Segment(durationSec: fastSec, speed: fastSpd, incline: fastInc),
        Segment(durationSec: slowSec, speed: slowSpd, incline: slowInc),
      ],
    ];
  }

  if (type == 'pyramid') {
    final steps = ((rs['steps'] as num?)?.toInt() ?? 4).clamp(2, 10);
    final stepSec = ((rs['stepSec'] as num?)?.toInt() ?? 120).clamp(15, 1800);
    final startS = spdClamp(
      rs['startSpeed'] as num? ?? rs['minSpeed'] as num?,
      6.0,
    );
    final peakS = spdClamp(
      rs['peakSpeed'] as num? ?? rs['maxSpeed'] as num?,
      11.0,
    );
    final baseI = incClamp(rs['incline'] as num?);
    final peakI = incClamp(rs['peakIncline'] as num?, baseI);
    final out = <Segment>[];
    for (var i = 0; i < steps; i++) {
      final f = steps == 1 ? 1.0 : i / (steps - 1);
      out.add(
        Segment(
          durationSec: stepSec,
          speed: spdClamp(startS + (peakS - startS) * f, startS),
          incline: incClamp(baseI + (peakI - baseI) * f, baseI).roundToDouble(),
        ),
      );
    }
    for (var i = steps - 2; i >= 0; i--) {
      final f = steps == 1 ? 0.0 : i / (steps - 1);
      out.add(
        Segment(
          durationSec: stepSec,
          speed: spdClamp(startS + (peakS - startS) * f, startS),
          incline: incClamp(baseI + (peakI - baseI) * f, baseI).roundToDouble(),
        ),
      );
    }
    return out;
  }

  if (type == 'progression' || type == 'build') {
    final steps = ((rs['steps'] as num?)?.toInt() ?? 4).clamp(2, 12);
    final stepSec = ((rs['stepSec'] as num?)?.toInt() ?? 180).clamp(15, 1800);
    final startS = spdClamp(
      rs['startSpeed'] as num? ?? rs['speed'] as num?,
      6.0,
    );
    final endS = spdClamp(rs['endSpeed'] as num?, 10.0);
    final startI = incClamp(
      rs['startIncline'] as num? ?? rs['incline'] as num?,
    );
    final endI = incClamp(rs['endIncline'] as num?, startI);
    return [
      for (var i = 0; i < steps; i++)
        Segment(
          durationSec: stepSec,
          speed: spdClamp(startS + (endS - startS) * (i / (steps - 1)), startS),
          incline: incClamp(
            startI + (endI - startI) * (i / (steps - 1)),
            startI,
          ).roundToDouble(),
        ),
    ];
  }

  if (type == 'wave' || type == 'waves') {
    final reps = ((rs['reps'] as num?)?.toInt() ?? 3).clamp(1, 10);
    final cycleSec = ((rs['cycleSec'] as num?)?.toInt() ?? 240).clamp(60, 1800);
    final lowS = spdClamp(
      rs['lowSpeed'] as num? ?? rs['minSpeed'] as num?,
      6.0,
    );
    final highS = spdClamp(
      rs['highSpeed'] as num? ?? rs['peakSpeed'] as num?,
      9.5,
    );
    final baseI = incClamp(rs['incline'] as num?);
    final peakI = incClamp(rs['peakIncline'] as num?, baseI);
    const slices = 6;
    final sliceDur = (cycleSec / slices).round().clamp(15, 600);
    final out = <Segment>[];
    for (var r = 0; r < reps; r++) {
      for (var k = 0; k < slices; k++) {
        final s0 = (1 - math.cos(2 * math.pi * (k / slices))) / 2;
        final s1 = (1 - math.cos(2 * math.pi * ((k + 1) / slices))) / 2;
        final sp0 = spdClamp(lowS + (highS - lowS) * s0, lowS);
        final sp1 = spdClamp(lowS + (highS - lowS) * s1, lowS);
        out.add(
          Segment(
            durationSec: sliceDur,
            speed: sp0,
            endSpeed: sp1 == sp0 ? null : sp1,
            incline: incClamp(
              baseI + (peakI - baseI) * ((s0 + s1) / 2),
              baseI,
            ).roundToDouble(),
          ),
        );
      }
    }
    return out;
  }

  final dur = ((rs['durationSec'] as num?)?.toInt() ?? 0).clamp(15, 7200);
  final spd = spdClamp(rs['speed'] as num?, 5.0);
  final rawEnd = (rs['endSpeed'] as num?);
  final endSpd = rawEnd == null ? null : spdClamp(rawEnd, spd);
  final inc = incClamp(rs['incline'] as num?);
  return [
    Segment(
      durationSec: dur,
      speed: spd,
      endSpeed: endSpd == spd ? null : endSpd,
      incline: inc,
    ),
  ];
}

List<WorkoutProgram> _parseAiProgramsJson(
  String raw,
  double speedLimit,
  bool manualIncline,
) {
  final clean = _stripJsonObject(raw);
  final decoded = jsonDecode(clean);
  final List rawList;
  if (decoded is Map && decoded['programs'] is List) {
    rawList = decoded['programs'] as List;
  } else if (decoded is List) {
    rawList = decoded;
  } else {
    throw FormatException(
      tx(
        'Nieprawidłowa odpowiedź JSON z AI.',
        'Invalid JSON response from AI.',
      ),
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
      segs.addAll(_expandAiSegmentBlock(rs, maxSpd, manualIncline));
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
      tx(
        'AI nie wygenerowało poprawnych treningów.',
        'AI returned no valid workouts.',
      ),
    );
  }
  return out;
}
