import 'dart:ui' show PlatformDispatcher;

enum AppLang { pl, en }

AppLang? langOverride;

AppLang get appLang {
  if (langOverride != null) return langOverride!;
  final code = PlatformDispatcher.instance.locale.languageCode;
  return code == 'pl' ? AppLang.pl : AppLang.en;
}

bool get isEn => appLang == AppLang.en;

String tx(String pl, String en) => isEn ? en : pl;
