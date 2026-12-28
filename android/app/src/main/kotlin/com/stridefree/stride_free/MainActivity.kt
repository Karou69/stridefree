package com.stridefree.stride_free

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "stridefree/workout_notification",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    try {
                        showWorkoutNotification(
                            title = call.argument<String>("title") ?: "StrideFree",
                            text = call.argument<String>("text") ?: "",
                            openLabel = call.argument<String>("openLabel") ?: "Open",
                            channelName = call.argument<String>("channelName")
                                ?: "Active workout",
                            channelDescription =
                                call.argument<String>("channelDescription") ?: "",
                        )
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("NOTIFICATION_ERROR", e.message, null)
                    }
                }
                "cancel" -> {
                    notificationManager().cancel(WORKOUT_NOTIFICATION_ID)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun notificationManager(): NotificationManager =
        getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun showWorkoutNotification(
        title: String,
        text: String,
        openLabel: String,
        channelName: String,
        channelDescription: String,
    ) {
        val manager = notificationManager()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                WORKOUT_CHANNEL_ID,
                channelName,
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = channelDescription
                setSound(null, null)
                enableVibration(false)
                setShowBadge(false)
            }
            manager.createNotificationChannel(channel)
        }

        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_OPEN_WORKOUT, true)
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            WORKOUT_NOTIFICATION_ID,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, WORKOUT_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setContentIntent(pendingIntent)
            .addAction(
                Notification.Action.Builder(
                    android.R.drawable.ic_media_play,
                    openLabel,
                    pendingIntent,
                ).build(),
            )
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setCategory(Notification.CATEGORY_WORKOUT)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .build()

        manager.notify(WORKOUT_NOTIFICATION_ID, notification)
    }

    companion object {
        private const val WORKOUT_CHANNEL_ID = "workout_fallback_v1"
        private const val WORKOUT_NOTIFICATION_ID = 1002
        private const val EXTRA_OPEN_WORKOUT = "stridefree.open_workout"
    }
}
