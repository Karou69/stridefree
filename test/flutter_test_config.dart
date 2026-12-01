import 'dart:async';

import 'package:stride_free/l10n.dart';

/// Testy domyślnie działają w języku polskim (niezależnie od ustawień systemu).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  langOverride = AppLang.pl;
  await testMain();
}
