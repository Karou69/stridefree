-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-dontwarn io.flutter.embedding.**

# Flutter Blue Plus (BLE) plugin
-keep class com.lib.flutter_blue_plus.** { *; }
-dontwarn com.lib.flutter_blue_plus.**

# Foreground task plugin
-keep class com.pravera.flutter_foreground_task.** { *; }
-dontwarn com.pravera.flutter_foreground_task.**

# TFLite / Play Core (safe no-op keeps/warnings for release shrinking)
-keep class org.tensorflow.** { *; }
-dontwarn org.tensorflow.**
-dontwarn com.google.android.play.core.**
