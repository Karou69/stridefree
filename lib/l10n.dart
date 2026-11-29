// Basit iki dilli (Türkçe / İngilizce) metin altyapısı.
//
// Her metin kullanıldığı yerde iki diliyle yan yana yazılır:
//   Text(tx('Başla', 'Start'))
// BuildContext gerektirmez; model, istatistik ve bildirim kodunda da çalışır.
// Dil değişince uygulama ağacı yeniden kurulur (bkz. main.dart).
import 'dart:ui' show PlatformDispatcher;

enum AppLang { tr, en }

AppLang? langOverride;

AppLang get appLang {
  if (langOverride != null) return langOverride!;
  final code = PlatformDispatcher.instance.locale.languageCode;
  return (code == 'tr' || code == 'pl') ? AppLang.tr : AppLang.en;
}

bool get isEn => appLang == AppLang.en;

const Map<String, String> _plDict = {
  // Nawigacja i ekran główny
  'Run': 'Bieg',
  'Programs': 'Programy',
  'History': 'Historia',
  'Profile': 'Profil',
  'ALL FEATURES FREE': 'WSZYSTKIE FUNKCJE DARMOWE',
  'This week': 'Ten tydzień',
  'No treadmill connected': 'Nie połączono bieżni',
  'Treadmills with FTMS or FitShow modules are supported': 'Obsługiwane są bieżnie z modułami FTMS lub FitShow',
  'Connect': 'Połącz',
  'Disconnect': 'Rozłącz',
  'Connected': 'Połączono',
  'Connecting...': 'Łączenie...',
  'Scanning...': 'Skanowanie...',
  'Demo': 'Demo',
  'Heart-rate strap (optional)': 'Pas tętna (opcjonalnie)',
  'Quick start': 'Szybki start',
  'Free': 'Swobodny',
  'Time': 'Czas',
  'Distance': 'Dystans',
  'Calories': 'Kalorie',
  'Connect a treadmill first': 'Najpierw połącz bieżnię',
  'Start': 'Start',

  // Ekran treningu
  'TIME': 'CZAS',
  'SPEED km/h': 'PRĘDKOŚĆ km/h',
  'SPEED mph': 'PRĘDKOŚĆ mph',
  'Speed (km/h)': 'Prędkość (km/h)',
  'Speed (mph)': 'Prędkość (mph)',
  'Incline (%)': 'Nachylenie (%)',
  'Steps': 'Kroki',
  'Pace': 'Tempo',
  'Incline': 'Nachylenie',
  'Elevation': 'Wznios',
  'Pause': 'Pauza',
  'Resume': 'Wznów',
  'Finish': 'Zakończ',
  'Stop': 'Stop',
  'Segment': 'Etap',
  'Next:': 'Następnie:',
  'left': 'pozostało',
  'target': 'cel',
  'Warm-up': 'Rozgrzewka',
  'Fat burn': 'Spalanie tłuszczu',
  'Cardio': 'Cardio',
  'Peak': 'Szczyt',
  'Cool-down': 'Schłodzenie',
  'Incline risers fitted': 'Podkładki podwyższające włączone',
  'Calories and elevation are calculated for this incline': 'Kalorie i wznios są obliczane dla tego nachylenia',

  // Programy
  'Brisk Walk': 'Szybki marsz',
  'Fat Burn': 'Spalanie tłuszczu',
  'HIIT Intervals': 'Interwały HIIT',
  'Hill Climb': 'Podjazd pod górę',
  'Endurance Run': 'Bieg wytrzymałościowy',
  '5K Tempo': 'Tempo 5 km',
  'Custom Program': 'Własny program',
  'Create Program': 'Utwórz program',

  // Historia i podsumowanie
  'Workout Summary': 'Podsumowanie treningu',
  'Save': 'Zapisz',
  'Discard': 'Odrzuć',
  'Delete': 'Usuń',
  'Cancel': 'Anuluj',
  'Confirm': 'Potwierdź',
  'No workouts yet': 'Brak zapisanych treningów',
  'Total Distance': 'Całkowity dystans',
  'Total Time': 'Całkowity czas',
  'Total Calories': 'Spalone kalorie',
  'Workouts': 'Treningi',
  'Avg Speed': 'Śr. prędkość',
  'Avg Pace': 'Śr. tempo',
  'Avg HR': 'Śr. tętno',
  'Max HR': 'Maks. tętno',

  // Profil i ustawienia
  'Settings': 'Ustawienia',
  'Language': 'Język',
  'System default': 'Domyślny systemowy',
  'Units': 'Jednostki',
  'Metric (km/h)': 'Metryczne (km/h)',
  'Imperial (mph)': 'Imperialne (mph)',
  'Weight (kg)': 'Waga (kg)',
  'Weekly Goal (km)': 'Cel tygodniowy (km)',
  'Treadmill Protocol': 'Protokół bieżni',
  'Auto': 'Auto',
  'Treadmill speed in miles': 'Prędkość bieżni w milach',
  'Export': 'Eksportuj',
  'Export TCX': 'Eksportuj TCX',
  'Export CSV': 'Eksportuj CSV',
};

String tx(String tr, String en) {
  if (appLang == AppLang.tr) return _plDict[en] ?? en;
  return en;
}
