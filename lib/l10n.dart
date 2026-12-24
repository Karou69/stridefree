import 'dart:ui' show PlatformDispatcher;

enum AppLang { pl, en }

AppLang? langOverride;

@pragma('vm:prefer-inline')
AppLang get appLang {
  if (langOverride != null) return langOverride!;
  final code = PlatformDispatcher.instance.locale.languageCode;
  return code == 'pl' ? AppLang.pl : AppLang.en;
}

@pragma('vm:prefer-inline')
bool get isEn => appLang == AppLang.en;

@pragma('vm:prefer-inline')
String tx(String pl, String en) => isEn ? en : pl;

@pragma('vm:prefer-inline')
String plPlural(int n, String one, String few, String many) {
  final abs = n.abs();
  if (abs == 1) return one;
  final mod10 = abs % 10;
  final mod100 = abs % 100;
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
    return few;
  }
  return many;
}
