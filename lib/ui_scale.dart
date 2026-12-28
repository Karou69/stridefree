// Skalowanie całego UI: dziecko dostaje mniejszy/większy rozmiar logiczny,
// a Transform.scale mapuje je na rzeczywisty viewport. Sama podmiana
// MediaQuery nie wystarcza, bo nie zmienia constraints z View.
import 'package:flutter/widgets.dart';

abstract final class UiScale {
  static const int autoPercent = 0;
  static const int minPercent = 80;
  static const int maxPercent = 200;
  static const int stepPercent = 5;

  @pragma('vm:prefer-inline')
  static int normalizePercent(int percent) => percent == autoPercent
      ? autoPercent
      : percent < minPercent
      ? minPercent
      : percent > maxPercent
      ? maxPercent
      : ((percent + (stepPercent >> 1)) ~/ stepPercent) * stepPercent;

  /// Telefon: 100%. Tablet: rośnie od 115% przy 600 dp do 160% przy
  /// >=~835 dp najkrótszego boku. Ręczny wybór zawsze wygrywa z Auto.
  @pragma('vm:prefer-inline')
  static double effective(int percent, double shortestSide) {
    final p = normalizePercent(percent);
    if (p != autoPercent) return p * 0.01;
    if (!(shortestSide > 600)) return 1;
    final auto = shortestSide * (1 / 600);
    return auto < 1.15 ? 1.15 : (auto > 1.6 ? 1.6 : auto);
  }

  @pragma('vm:prefer-inline')
  static int effectivePercent(int percent, double shortestSide) =>
      (effective(percent, shortestSide) * 100).round();

  static MediaQueryData apply(MediaQueryData mq, int percent) {
    final scale = effective(percent, mq.size.shortestSide);
    return scale == 1 ? mq : _applyScale(mq, scale);
  }

  static MediaQueryData _applyScale(MediaQueryData mq, double scale) {
    final inv = 1 / scale;
    EdgeInsets div(EdgeInsets e) => EdgeInsets.fromLTRB(
      e.left * inv,
      e.top * inv,
      e.right * inv,
      e.bottom * inv,
    );
    return mq.copyWith(
      size: Size(mq.size.width * inv, mq.size.height * inv),
      devicePixelRatio: mq.devicePixelRatio * scale,
      padding: div(mq.padding),
      viewPadding: div(mq.viewPadding),
      viewInsets: div(mq.viewInsets),
      systemGestureInsets: div(mq.systemGestureInsets),
    );
  }
}

class UiScaleScope extends StatelessWidget {
  final int percent;
  final Widget child;

  const UiScaleScope({super.key, required this.percent, required this.child});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final scale = UiScale.effective(percent, mq.size.shortestSide);
    if (scale == 1) return child;

    final logicalSize = Size(mq.size.width / scale, mq.size.height / scale);
    return SizedBox.expand(
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: logicalSize.width,
          maxWidth: logicalSize.width,
          minHeight: logicalSize.height,
          maxHeight: logicalSize.height,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.topLeft,
            child: SizedBox.fromSize(
              size: logicalSize,
              child: MediaQuery(
                data: UiScale._applyScale(mq, scale),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
