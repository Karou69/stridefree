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
  'No treadmill connected': 'Nie połączono z bieżnią',
  'Treadmills with FTMS or FitShow modules are supported': 'Obsługiwane są bieżnie z modułami FTMS lub FitShow',
  'Connect': 'Połącz',
  'Disconnect': 'Rozłącz',
  'Connected': 'Połączono',
  'Connecting...': 'Łączenie...',
  'Scanning...': 'Skanowanie...',
  'Find treadmill': 'Znajdź bieżnię',
  'Turn on the treadmill. Treadmills with FTMS or FitShow modules are supported.': 'Włącz bieżnię. Obsługiwane są bieżnie z modułami FTMS lub FitShow.',
  'Show all Bluetooth devices': 'Pokaż wszystkie urządzenia Bluetooth',
  'Turn on if your treadmill is not listed': 'Włącz, jeśli Twojej bieżni nie ma na liście',
  'No devices found': 'Nie znaleziono urządzeń',
  'Find heart-rate strap': 'Znajdź czujnik tętna',
  'Demo': 'Demo',
  'Heart-rate strap (optional)': 'Czujnik tętna (opcjonalnie)',
  'No heart-rate service found on this device.': 'Nie znaleziono usługi pomiaru tętna w tym urządzeniu.',
  'No supported treadmill protocol found on this device (FTMS or FitShow).': 'Nie znaleziono obsługiwanego protokołu bieżni w tym urządzeniu (FTMS ani FitShow).',
  'Put on your chest strap or turn on heart-rate broadcast on your watch.': 'Załóż pas tętna lub włącz udostępnianie tętna na opasce / zegarku.',
  'Quick start': 'Szybki start',
  'Free': 'Swobodny',
  'Time': 'Czas',
  'Distance': 'Dystans',
  'Calories': 'Kalorie',
  'Connect a treadmill first': 'Najpierw połącz bieżnię',
  'Start': 'Start',

  // Ekran treningu i podsumowanie
  'Free Run': 'Swobodny bieg',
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
  'Finish workout?': 'Zakończyć trening?',
  'The treadmill will stop and the workout will be saved.': 'Bieżnia zatrzyma się, a trening zostanie zapisany.',
  'Keep going': 'Kontynuuj',
  'Nice work!': 'Dobra robota!',
  'Done': 'Gotowe',
  'Avg speed': 'Śr. prędkość',
  'Max speed': 'Maks. prędkość',
  'Heart rate (bpm)': 'Tętno (bpm)',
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

  // Strefy tętna
  'Zone 1': 'Strefa 1',
  'Zone 2': 'Strefa 2',
  'Zone 3': 'Strefa 3',
  'Zone 4': 'Strefa 4',
  'Zone 5': 'Strefa 5',
  'Warm up': 'Rozgrzewka',
  'Aerobic': 'Aerobowa',
  'Anaerobic': 'Anaerobowa',
  'Maximum': 'Maksymalna',

  // Programy i edytor programów
  'Built-in programs': 'Wbudowane programy',
  'New program': 'Nowy program',
  'Edit program': 'Edytuj program',
  'Name': 'Nazwa',
  'Description': 'Opis',
  'time': 'czas',
  'incline %': 'nachylenie %',
  'Add segment': 'Dodaj etap',
  'Add intervals': 'Dodaj interwały',
  'Brisk Walk': 'Szybki marsz',
  '30 min easy-paced walk with a slight incline. Great for beginners.': '30 min spokojnego marszu z lekkim nachyleniem. Świetny dla początkujących.',
  '8 rounds of 30 s sprint / 90 s recovery. Ideal for burning fat.': '8 rund po 30 s sprintu / 90 s odpoczynku. Idealny na spalanie tłuszczu.',
  'Hill Climb': 'Podjazd pod górę',
  '25 min of gradually rising incline, focused on leg strength.': '25 min stopniowo rosnącego nachylenia, skupiony na sile nóg.',
  'Incline 30': 'Nachylenie 30',
  '12% incline, 4.8 km/h, 30 minutes. The classic incline walk.': '12% nachylenia, 4,8 km/h, 30 minut. Klasyczny marsz pod górę.',
  '5K Prep – Week 1': 'Przygotowanie do 5 km – Tydzień 1',
  '60 s run / 90 s walk × 8. The plan that takes you from zero to 5K.': '60 s biegu / 90 s marszu × 8. Plan, który zabierze Cię od zera do 5 km.',
  'Pyramid Run': 'Bieg piramidowy',
  'Speed 7 → 11 → 7 km/h, 2 min per step.': 'Prędkość 7 → 11 → 7 km/h, 2 min na każdy poziom.',
  'Fat Burn Zone': 'Strefa spalania tłuszczu',
  '40 min at a moderate pace, keeps heart rate in the 60–70% zone.': '40 min w umiarkowanym tempie, utrzymuje tętno w strefie 60–70%.',
  'Fat Burn': 'Spalanie tłuszczu',
  'HIIT Intervals': 'Interwały HIIT',
  'Endurance Run': 'Bieg wytrzymałościowy',
  '5K Tempo': 'Tempo 5 km',
  'Custom Program': 'Własny program',
  'Create Program': 'Utwórz program',

  // Historia i statystyki
  'History & Statistics': 'Historia i statystyki',
  'Week': 'Tydzień',
  'Month': 'Miesiąc',
  'Year': 'Rok',
  'All': 'Wszystko',
  'This month': 'Ten miesiąc',
  'This year': 'Ten rok',
  'All time': 'Cały czas',
  'Count': 'Liczba',
  'Active days': 'Aktywne dni',
  'days': 'dni',
  'Avg pace': 'Śr. tempo',
  'Streak': 'Seria',
  'Longest run': 'Najdłuższy bieg',
  'Total': 'Łącznie',
  'No workouts yet. Go for your first run!': 'Brak zapisanych treningów. Ruszaj na pierwszy bieg!',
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
  'Profile & Settings': 'Profil i ustawienia',
  'Settings': 'Ustawienia',
  'Language': 'Język',
  'System': 'Systemowy',
  'System default': 'Domyślny systemowy',
  'Türkçe': 'Polski',
  'Weight': 'Waga',
  'Height': 'Wzrost',
  'Age': 'Wiek',
  'yrs': 'lat',
  'Goals': 'Cele',
  'Weekly goal': 'Cel tygodniowy',
  'Safety & control': 'Bezpieczeństwo i sterowanie',
  'Speed limit': 'Limit prędkości',
  'Speed step (+/-)': 'Skok prędkości (+/-)',
  'Heart-rate zones': 'Strefy tętna',
  'Manual incline': 'Ręczne nachylenie',
  'My treadmill has manual incline': 'Moja bieżnia ma ręczne nachylenie',
  'Turn on if incline is set by raising the front feet (treadmills without motorized incline)': 'Włącz, jeśli nachylenie ustawia się nóżkami z przodu (bieżnie bez silnika nachylenia)',
  'To measure: with the feet attached, subtract the rear end height from the front end height, divide by the treadmill length and multiply by 100. Example: 5 cm difference, 100 cm length → 5 / 100 × 100 = 5% (e.g. Relax RL-890: the maker specifies 5 cm manual incline).': 'Jak zmierzyć: przy rozłożonych nóżkach odejmij wysokość tyłu od wysokości przodu, podziel przez długość bieżni i pomnóż przez 100. Przykład: 5 cm różnicy, 100 cm długości → 5 / 100 × 100 = 5%.',
  'My data': 'Moje dane',
  'Import / back up data': 'Import / kopia zapasowa danych',
  'Strava, Apple Health, TCX, GPX, CSV · back up / restore': 'Strava, Apple Health, TCX, GPX, CSV · kopia / przywracanie',
  'FitShow treadmills': 'Bieżnie FitShow',
  'Treadmill speed in miles': 'Prędkość bieżni w milach',
  'Turn on if the app speed differs from the treadmill display by 1.6x': 'Włącz, jeśli prędkość w aplikacji różni się od wyświetlacza bieżni 1,6x',
  'Prefer FitShow protocol': 'Preferuj protokół FitShow',
  'Use FitShow if the treadmill supports both FTMS and FitShow': 'Użyj FitShow, jeśli bieżnia obsługuje jednocześnie FTMS i FitShow',
  'Transfer data': 'Przenoszenie danych',
  'Import from another app': 'Importuj z innej aplikacji',
  'Add your past runs from Strava, Apple Health or files to your history in one go:': 'Dodaj swoje dotychczasowe biegi ze Stravy, Apple Health lub plików do historii za jednym razem:',
  'From Strava': 'Ze Stravy',
  'strava.com → Settings → My Account → "Download or Delete Your Account". Pick the activities.csv file from the zip you receive.': 'strava.com → Ustawienia → Moje konto → „Pobierz lub usuń swoje konto”. Wybierz plik activities.csv z pobranego archiwum zip.',
  'From Apple Health (iPhone)': 'Z Apple Health (iPhone)',
  'Health → profile picture → "Export All Health Data". Pick export.xml from export.zip; you can choose which apps\' records to import.': 'Zdrowie → zdjęcie profilowe → „Eksportuj wszystkie dane zdrowotne”. Wybierz export.xml z archiwum export.zip; możesz wybrać aplikacje do zaimportowania.',
  'TCX / GPX files': 'Pliki TCX / GPX',
  'Files exported from Garmin, Zwift, Strava and similar apps.': 'Pliki wyeksportowane z aplikacji Garmin, Zwift, Strava i podobnych.',
  'Manual spreadsheet (CSV)': 'Własny arkusz (CSV)',
  'Columns: date, duration, distance, calories (e.g. "05.11.2025 07:30, 32:10, 5.2, 310").': 'Kolumny: data, czas trwania, dystans, kalorie (np. „05.11.2025 07:30, 32:10, 5.2, 310”).',
  'Choose file and import': 'Wybierz plik i zaimportuj',
  'Backup': 'Kopia zapasowa',
  'Your data stays only on this device. Make a backup when switching phones and restore it on the new device with "Choose file" above.': 'Twoje dane pozostają wyłącznie na tym urządzeniu. Utwórz kopię zapasową przy zmianie telefonu i przywróć ją na nowym urządzeniu przyciskiem „Wybierz plik” powyżej.',
  'Back up (.json)': 'Utwórz kopię (.json)',
  'About': 'O aplikacji',
  'StrideFree – an open, free controller app for Bluetooth FTMS and FitShow treadmills. No subscription, no ads, no locked features. Your data is stored only on this device.': 'StrideFree – otwarta, darmowa aplikacja do obsługi bieżni Bluetooth FTMS i FitShow. Bez subskrypcji, bez reklam i bez zablokowanych funkcji. Twoje dane są zapisywane wyłącznie na tym urządzeniu.',
};

const Map<String, String> _dynamicTokens = {
  'Zone ': 'Strefa ',
  'Isınma': 'Rozgrzewka',
  'Yağ yakımı': 'Spalanie tłuszczu',
  'Aerobik': 'Aerobowa',
  'Anaerobik': 'Anaerobowa',
  'Maksimum': 'Maksymalna',
  'Warm up': 'Rozgrzewka',
  'Fat burn': 'Spalanie tłuszczu',
  'Aerobic': 'Aerobowa',
  'Anaerobic': 'Anaerobowa',
  'Maximum': 'Maksymalna',
  'This month': 'Ten miesiąc',
  'This year': 'Ten rok',
  'All time': 'Cały czas',
  'Total ': 'Łącznie ',
  'Segment ': 'Etap ',
  'target ': 'cel ',
  'max ': 'maks. ',
  'incline ': 'nachylenie ',
  '-day streak': ' dni serii',
  ' days': ' dni',
  ' workouts': ' treningów',
  "Calories are based on your weight (ACSM formula), heart-rate zones on your age (": "Kalorie są obliczane na podstawie wagi (wzór ACSM), a strefy tętna na podstawie wieku (",
"). If the treadmill doesn't count steps, they're estimated from your height and speed (≈).": "). Jeśli bieżnia nie liczy kroków, są one szacowane na podstawie wzrostu i prędkości (≈).",
  
};

final RegExp _dynamicRegex = RegExp(
  _dynamicTokens.keys.map(RegExp.escape).join('|'),
);

final Map<String, String> _dynamicCache = {};

String tx(String tr, String en) {
  if (appLang != AppLang.tr) return en;

  final direct = _plDict[en];
  if (direct != null) return direct;

  final cached = _dynamicCache[en];
  if (cached != null) return cached;

  final translated = en.replaceAllMapped(
    _dynamicRegex,
    (m) => _dynamicTokens[m.group(0)!]!,
  );
  if (_dynamicCache.length < 256) {
    _dynamicCache[en] = translated;
  }
  return translated;
}
