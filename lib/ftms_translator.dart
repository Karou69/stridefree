// Warstwa tłumacząca pomiędzy nieformalnymi rozszerzeniami protokołu FTMS
// bieżni HS-950WP TREIL / HS-650WP REVO a kanonicznymi zdarzeniami aplikacji.
//
// Obserwacje z logu BLE (ble-trace-20261229-145147.log):
//  * 2ACD wysyła co sekundę dwa pakiety: właściwy 19-bajtowy FTMS Treadmill
//    Data (flagi 0x058C) oraz 5-bajtowy pakiet producenta (01 20 00 00 00,
//    bit 13 flag → poza zakresem specyfikacji FTMS 0..12).
//  * 2ADA przyjmuje 0x04 = „praca”, 0x02 0x01 = zatrzymanie, 0x02 0x02 = pauza
//    z panelu (drugi bajt to rozszerzenie producenta). 0x03 (safety stop) nie
//    występuje: wyciągnięcie klucza bezpieczeństwa daje 0x02 0x01 z opóźnieniem
//    kilku sekund po spadku prędkości.
//  * 0x04 bywa wysyłane z prędkością 0.0 km/h (np. po stopie z aplikacji) oraz
//    z opóźnieniem ~28 s po potwierdzeniu 0x07 na CP. Samo 80 07 01 nie
//    oznacza, że taśma ruszyła.
//  * Po pauzie z panelu 2ACD zamraża prędkość i dystans, ale nadal wysyła
//    identyczne ramki co sekundę (z inkrementowanym czasem). Odrzucenie ich jako
//    „duplikatów” wywołuje fałszywy hardware_pause_detected po 4 s braku danych.
//  * Podczas hamowania taśmy (5.3 → 4.3 → 3.3 → 1.8 → 0.3 → 0.0 km/h, ok. 1
//    km/h/s) status pauzy pojawia się dopiero po ~4 s. Spadek prędkości nigdy
//    nie może być interpretowany jako wznowienie z bieżni.
//  * Identyczne komendy 0x02 (Set Target Speed) były wysyłane co sekundę przez
//    cały trening, mimo braku zmiany celu (~200 niepotrzebnych zapisów BLE).

import 'models.dart';

/// Kanoniczny stan maszyny po przetłumaczeniu rozszerzeń producenta.
enum FtmsMachineState {
  unknown,
  running,
  pausedByUser,
  stopped,
  safetyStop,
}

/// Kanoniczne zdarzenie przekazywane do sterownika bieżni / aplikacji.
enum FtmsAppEvent {
  none,
  appEcho,
  hardwarePaused,
  hardwareResumed,
  safetyStop,
}

class FtmsStatusEvent {
  final FtmsMachineState state;
  final int opcode;
  final int? vendorReason;

  const FtmsStatusEvent({
    required this.state,
    required this.opcode,
    this.vendorReason,
  });

  TreadmillData get data => switch (state) {
    FtmsMachineState.running =>
      const TreadmillData(hardwarePaused: false, safetyStop: false),
    FtmsMachineState.safetyStop =>
      const TreadmillData(hardwarePaused: true, safetyStop: true),
    FtmsMachineState.pausedByUser || FtmsMachineState.stopped =>
      const TreadmillData(hardwarePaused: true, safetyStop: false),
    FtmsMachineState.unknown => const TreadmillData(),
  };
}

abstract final class FtmsProtocolTranslator {
  /// Prawdziwy pakiet FTMS Treadmill Data używa bitów flag 0..12.
  /// Bieżnie HS dodają pakiet pomocniczy z bitem 13 (0x2001), który nie
  /// niesie prędkości ani dystansu i musi być ignorowany.
  static bool isTreadmillDataPacket(List<int> bytes) {
    if (bytes.length < 2) return false;
    final flags = bytes[0] | (bytes[1] << 8);
    return (flags & ~0x1FFF) == 0;
  }

  /// Tłumaczy 2ADA na kanoniczny stan maszyny, uwzględniając drugi bajt
  /// rozszerzenia producenta.
  static FtmsStatusEvent translateStatus(List<int> bytes) {
    if (bytes.isEmpty) {
      return const FtmsStatusEvent(state: FtmsMachineState.unknown, opcode: 0);
    }
    final op = bytes[0];
    final reason = bytes.length > 1 ? bytes[1] : null;
    final state = switch (op) {
      0x04 => FtmsMachineState.running,
      0x03 => FtmsMachineState.safetyStop,
      0x01 || 0x02 => reason == 0x02
          ? FtmsMachineState.pausedByUser
          : FtmsMachineState.stopped,
      _ => FtmsMachineState.unknown,
    };
    return FtmsStatusEvent(state: state, opcode: op, vendorReason: reason);
  }
}

/// Tłumaczy status 2ADA na zdarzenie dla aplikacji, z uwzględnieniem intencji
/// aplikacji (trwający stop/start) oraz rzeczywistej prędkości taśmy.
class FtmsStateInterpreter {
  FtmsMachineState _lastState = FtmsMachineState.unknown;

  void reset() => _lastState = FtmsMachineState.unknown;

  FtmsAppEvent translate(
    FtmsStatusEvent event, {
    required bool appEcho,
    required bool appStopInFlight,
    required bool appStartInFlight,
    required bool startedOnce,
    double? reportedSpeedKmh,
  }) {
    if (event.state == FtmsMachineState.unknown) return FtmsAppEvent.none;
    _lastState = event.state;
    if (appEcho) return FtmsAppEvent.appEcho;

    return switch (event.state) {
      // 0x04 pojawia się też podczas zatrzymywania z apki oraz przy 0.0 km/h,
      // zanim taśma rzeczywiście ruszy. Wtedy nie może wznowić treningu.
      FtmsMachineState.running => (appStopInFlight ||
              (reportedSpeedKmh != null && reportedSpeedKmh < 0.8))
          ? FtmsAppEvent.none
          : FtmsAppEvent.hardwareResumed,
      FtmsMachineState.pausedByUser || FtmsMachineState.stopped =>
        (appStopInFlight || appStartInFlight || !startedOnce)
            ? FtmsAppEvent.appEcho
            : FtmsAppEvent.hardwarePaused,
      FtmsMachineState.safetyStop => FtmsAppEvent.safetyStop,
      FtmsMachineState.unknown => FtmsAppEvent.none,
    };
  }

  FtmsMachineState get lastState => _lastState;
}

/// Gwarantuje „oddech” telemetrii: identyczne pakiety 2ACD są wciąż
/// przekazywane co [interval], żeby licznik braku danych w aplikacji nie
/// uznał działającego połączenia BLE za utracone.
class FtmsHeartbeatGate {
  final Duration interval;
  int _lastEmitMs = -1000000000;

  FtmsHeartbeatGate({this.interval = const Duration(milliseconds: 1200)});

  bool shouldEmit({required bool hasNewValues, required int nowMs}) {
    if (hasNewValues || nowMs - _lastEmitMs >= interval.inMilliseconds) {
      _lastEmitMs = nowMs;
      return true;
    }
    return false;
  }

  void reset() => _lastEmitMs = -1000000000;
}

/// Odfiltrowuje identyczne komendy 0x02 (Set Target Speed), które w logach
/// były wysyłane co sekundę przez cały trening mimo braku zmiany celu.
class FtmsCommandDeduplicator {
  int? _lastSpeedRaw;

  void reset() => _lastSpeedRaw = null;

  bool shouldWriteSpeed(int raw) {
    if (_lastSpeedRaw == raw) return false;
    _lastSpeedRaw = raw;
    return true;
  }
}

/// Nadzoruje start z aplikacji bez blokowania UI: po 0x07 oczekuje na potwier-
/// dzenie pracy (0x04 / ruszenie taśmy). Jeśli go nie ma, pozwala jednokrotnie
/// dosłać parę 0x02 (bezpieczna prędkość) + 0x07, co odblokowuje taśmę po
/// pauzie z panelu. Nigdy nie wstrzymuje ani nie odrzuca stanu aplikacji.
class FtmsStartSupervisor {
  bool _pending = false;
  bool _confirmed = false;
  bool _recovered = false;
  int _seq = -1;

  void start(int seq) {
    _seq = seq;
    _pending = true;
    _confirmed = false;
    _recovered = false;
  }

  void confirmRunning({int? seq}) {
    if (seq != null && seq != _seq) return;
    _confirmed = true;
    _pending = false;
  }

  void cancel() {
    _pending = false;
    _confirmed = false;
    _recovered = false;
    _seq = -1;
  }

  bool shouldRecoverStart(int seq) {
    if (!_pending || _confirmed || _recovered || seq != _seq) return false;
    _recovered = true;
    return true;
  }

  bool get isPending => _pending && !_confirmed;
}
