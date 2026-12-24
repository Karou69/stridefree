// Lekka synchronizacja historii treningów i programów z prywatnym repozytorium GitHub (.json.gz).
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'ai_generator.dart' show readHttpUtf8;
import 'l10n.dart';
import 'models.dart';
import 'state.dart' show prefs;

List<int> _encodeCompressedPayload(Map<String, dynamic> payload) =>
    gzip.encode(utf8.encode(jsonEncode(payload)));

class GitHubSyncResult {
  final int pulledSessions;
  final int pulledPrograms;
  final int pushedSessions;
  final int compressedBytes;

  const GitHubSyncResult({
    required this.pulledSessions,
    required this.pulledPrograms,
    required this.pushedSessions,
    required this.compressedBytes,
  });
}

String _normalizeRepo(String raw) {
  var r = raw.trim();
  r = r.replaceFirst(RegExp(r'^https?://github\.com/'), '');
  r = r.replaceFirst(RegExp(r'\.git$'), '');
  r = r.replaceAll(RegExp(r'^/+|/+$'), '');
  return r;
}

Future<GitHubSyncResult> syncWithGitHub({
  required String repo,
  required String token,
  required List<WorkoutSession> localSessions,
  required List<WorkoutProgram> localPrograms,
  required Map<String, dynamic> localSettings,
  required void Function(List<WorkoutSession> mergedSessions) onMergeSessions,
  required void Function(List<WorkoutProgram> mergedPrograms) onMergePrograms,
  bool push = true,
}) async {
  if (kIsWeb) {
    throw Exception(
      tx(
        'Synchronizacja GitHub działa w aplikacji mobilnej/desktopowej.',
        'GitHub sync requires mobile or desktop app.',
      ),
    );
  }
  final cleanRepo = _normalizeRepo(repo);
  final cleanToken = token.trim();
  if (!cleanRepo.contains('/') || cleanToken.isEmpty) {
    throw Exception(
      tx(
        'Uzupełnij repozytorium (użytkownik/nazwa) i token GitHub w Profil → Chmura GitHub.',
        'Set repository (owner/name) and GitHub token in Profile → GitHub Cloud.',
      ),
    );
  }

  const filePath = 'stridefree-history.json.gz';
  final uri = Uri.parse(
    'https://api.github.com/repos/$cleanRepo/contents/$filePath',
  );

  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    String? remoteSha;
    final remoteSessions = <WorkoutSession>[];
    final remotePrograms = <WorkoutProgram>[];

    final getReq = await client.getUrl(uri);
    _setHeaders(getReq, cleanToken);
    final getRes = await getReq.close().timeout(const Duration(seconds: 25));
    final getBody = await readHttpUtf8(getRes);

    if (getRes.statusCode == 200) {
      final meta = jsonDecode(getBody) as Map;
      remoteSha = meta['sha'] as String?;
      List<int>? gzBytes;
      final b64 = meta['content'] as String?;
      if (b64 != null && b64.trim().isNotEmpty) {
        gzBytes = base64Decode(b64.replaceAll(RegExp(r'\s'), ''));
      } else {
        // Dla plików > 1 MB GitHub pomija 'content' w JSON – pobieramy surową zawartość
        final rawReq = await client.getUrl(uri);
        _setHeaders(
          rawReq,
          cleanToken,
          accept: 'application/vnd.github.raw+json',
        );
        final rawRes = await rawReq.close().timeout(
          const Duration(seconds: 25),
        );
        if (rawRes.statusCode == 200) {
          final bytes = <int>[];
          await for (final chunk in rawRes) {
            bytes.addAll(chunk);
          }
          gzBytes = bytes;
        }
      }
      if (gzBytes != null && gzBytes.isNotEmpty) {
        final String jsonStr;
        try {
          jsonStr = utf8.decode(gzip.decode(gzBytes), allowMalformed: true);
        } catch (e) {
          throw FormatException(
            tx(
              'Uszkodzony plik kopii w chmurze GitHub ($e).',
              'Corrupted GitHub cloud backup file ($e).',
            ),
          );
        }
        final j = jsonDecode(jsonStr) as Map;
        for (final e in (j['sessions'] as List?) ?? const []) {
          remoteSessions.add(
            WorkoutSession.fromJson(Map<String, dynamic>.from(e as Map)),
          );
        }
        for (final e in (j['programs'] as List?) ?? const []) {
          remotePrograms.add(
            WorkoutProgram.fromJson(Map<String, dynamic>.from(e as Map)),
          );
        }
        if (j['tfliteWeights'] is Map) {
          final remoteW = Map<String, dynamic>.from(j['tfliteWeights'] as Map);
          final remoteSamples = (remoteW['samples'] as num?)?.toInt() ?? 0;
          int localSamples = 0;
          try {
            final rawLocal = prefs.getString('tflite_coach_weights');
            if (rawLocal != null && rawLocal.isNotEmpty) {
              localSamples =
                  ((jsonDecode(rawLocal) as Map)['samples'] as num?)?.toInt() ??
                  0;
            }
          } catch (_) {}
          if (remoteSamples > localSamples) {
            await prefs.setString('tflite_coach_weights', jsonEncode(remoteW));
          }
        }
      }
    } else if (getRes.statusCode != 404) {
      throw Exception('GitHub GET (${getRes.statusCode}): ${_ghErr(getBody)}');
    }

    final mergedSessions = _mergeSessions(localSessions, remoteSessions);
    final mergedPrograms = _mergePrograms(localPrograms, remotePrograms);
    final pulledS = mergedSessions.length - localSessions.length;
    final pulledP = mergedPrograms.length - localPrograms.length;

    if (remoteSessions.isNotEmpty) onMergeSessions(remoteSessions);
    if (pulledP > 0) onMergePrograms(remotePrograms);

    var compressedBytes = 0;
    if (push) {
      Map<String, dynamic>? localTfliteWeights;
      try {
        final rawW = prefs.getString('tflite_coach_weights');
        if (rawW != null && rawW.isNotEmpty) {
          localTfliteWeights = Map<String, dynamic>.from(
            jsonDecode(rawW) as Map,
          );
        }
      } catch (_) {}

      final programCount = mergedPrograms.length;
      final programJson = List<Map<String, dynamic>>.filled(
        programCount,
        const <String, dynamic>{},
        growable: false,
      );
      for (int i = 0; i < programCount; ++i) {
        programJson[i] = mergedPrograms[i].toJson();
      }
      final sessionCount = mergedSessions.length;
      final sessionJson = List<Map<String, dynamic>>.filled(
        sessionCount,
        const <String, dynamic>{},
        growable: false,
      );
      for (int i = 0; i < sessionCount; ++i) {
        sessionJson[i] = mergedSessions[i].toJson();
      }
      final payloadData = <String, dynamic>{
        'app': 'StrideFree',
        'v': 2,
        'updated': DateTime.now().toUtc().toIso8601String(),
        'settings': localSettings,
        'programs': programJson,
        'sessions': sessionJson,
        'tfliteWeights': ?localTfliteWeights,
      };
      final gz = await Isolate.run(() => _encodeCompressedPayload(payloadData));
      compressedBytes = gz.length;

      final putReq = await client.putUrl(uri);
      _setHeaders(putReq, cleanToken);
      putReq.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      putReq.add(
        utf8.encode(
          jsonEncode({
            'message':
                'StrideFree sync (${mergedSessions.length} runs, ${(compressedBytes / 1024).toStringAsFixed(1)} KB)',
            'content': base64Encode(gz),
            'sha': ?remoteSha,
          }),
        ),
      );
      final putRes = await putReq.close().timeout(const Duration(seconds: 30));
      final putBody = await readHttpUtf8(putRes);
      if (putRes.statusCode == 409) {
        throw Exception(
          tx(
            'Konflikt wersji na GitHub (równoczesny zapis). Spróbuj ponownie za chwilę.',
            'GitHub version conflict (concurrent write). Please retry in a moment.',
          ),
        );
      }
      if (putRes.statusCode < 200 || putRes.statusCode >= 300) {
        throw Exception(
          'GitHub PUT (${putRes.statusCode}): ${_ghErr(putBody)}',
        );
      }
    }

    return GitHubSyncResult(
      pulledSessions: pulledS,
      pulledPrograms: pulledP,
      pushedSessions: push ? mergedSessions.length : 0,
      compressedBytes: compressedBytes,
    );
  } finally {
    client.close(force: true);
  }
}

void _setHeaders(
  HttpClientRequest req,
  String token, {
  String accept = 'application/vnd.github+json',
}) {
  req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
  req.headers.set(HttpHeaders.acceptHeader, accept);
  req.headers.set(HttpHeaders.userAgentHeader, 'StrideFree-App');
  req.headers.set('X-GitHub-Api-Version', '2022-11-28');
}

String _ghErr(String body) {
  try {
    final j = jsonDecode(body);
    if (j is Map && j['message'] is String) return j['message'] as String;
  } catch (_) {}
  return body.length > 140 ? body.substring(0, 140) : body;
}

List<WorkoutSession> _mergeSessions(
  List<WorkoutSession> local,
  List<WorkoutSession> remote,
) {
  final out = List<WorkoutSession>.of(local);
  for (final r in remote) {
    final idx = out.indexWhere(
      (e) =>
          e.start.difference(r.start).inSeconds.abs() < 120 &&
          (e.durationSec - r.durationSec).abs() < 120,
    );
    if (idx == -1) {
      out.add(r);
    } else {
      final cur = out[idx];
      if ((cur.aiSummary == null && r.aiSummary != null) ||
          (cur.rankPlace == null && r.rankPlace != null) ||
          (!cur.aiCoached && r.aiCoached)) {
        out[idx] = cur.copyWith(
          aiSummary: cur.aiSummary ?? r.aiSummary,
          rankPlace: cur.rankPlace ?? r.rankPlace,
          rankTotal: cur.rankTotal ?? r.rankTotal,
          aiCoached: cur.aiCoached || r.aiCoached,
        );
      }
    }
  }
  out.sort((a, b) => b.start.compareTo(a.start));
  return out;
}

List<WorkoutProgram> _mergePrograms(
  List<WorkoutProgram> local,
  List<WorkoutProgram> remote,
) {
  final out = List<WorkoutProgram>.of(local);
  final ids = {for (final p in out) p.id};
  for (final r in remote) {
    if (ids.add(r.id)) out.add(r);
  }
  return out;
}
