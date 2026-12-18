package com.plestrange.deadbug

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId
import org.json.JSONObject

/**
 * The morning "Today: PT + Legs · Run 5.00 km" notification.
 *
 * The app sends each upcoming day's text (worded on the Dart side) and the time to
 * remind; they're kept here so the reminder still comes with the app closed. Days
 * with nothing planned have no text, so there's no notification. An inexact alarm
 * (no special permission) goes off around the time, posts today's text, and sets
 * the next one.
 */
object PlanReminders {
    private const val PREFS = "plan_reminders"
    private const val MINUTE = "minute"
    private const val DAYS = "days"
    private const val POSTED = "posted"
    private const val ARMED_FOR = "armed_for"
    private const val CHANNEL = "plan"
    private const val NOTIFICATION_ID = 4201

    /** Minutes after midnight, or null to turn it off; and texts by yyyy-mm-dd. */
    fun configure(context: Context, minute: Int?, days: Map<String, String>) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putInt(MINUTE, minute ?: -1)
            .putString(DAYS, JSONObject(days).toString())
            .apply()
        schedule(context)
    }

    /** Set the alarm for the next reminder time, or clear it when off. */
    fun schedule(context: Context) {
        val alarms = context.getSystemService(AlarmManager::class.java)
        val pending = alarmIntent(context)
        alarms.cancel(pending)
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val minute = prefs.getInt(MINUTE, -1)
        if (minute < 0) {
            prefs.edit().remove(ARMED_FOR).apply()
            return
        }
        val now = LocalDateTime.now()
        var next = now.toLocalDate().atStartOfDay().plusMinutes(minute.toLong())
        if (!next.isAfter(now)) next = next.plusDays(1)
        // The local day it's for, so a clock change can tell a missed one (postIfMissed).
        prefs.edit().putString(ARMED_FOR, next.toLocalDate().toString()).apply()
        val at = next.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
    }

    /** Today's text, if anything's planned, once a day. */
    fun post(context: Context) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (prefs.getInt(MINUTE, -1) < 0) return
        val today = LocalDate.now().toString()
        // Once: after flying west, the reminder time can come round again today.
        if (prefs.getString(POSTED, null) == today) return
        prefs.edit().putString(POSTED, today).apply()
        val days = JSONObject(prefs.getString(DAYS, "{}")!!)
        val text = days.optString(today).ifEmpty { return }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) return
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL,
                "Today's plan",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply { description = "A morning reminder of what's planned that day" }
        )
        val open = Intent(context, MainActivity::class.java)
            .putExtra(ImportNotifications.ROUTE, "/plan")
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val notification = Notification.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("Today")
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setContentIntent(
                PendingIntent.getActivity(
                    context,
                    NOTIFICATION_ID,
                    open,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                )
            )
            .setAutoCancel(true)
            .build()
        manager.notify(NOTIFICATION_ID, notification)
    }

    /**
     * After the clock or time zone changes: post today's reminder now if it was missed
     * (flying east past its time). See [missed].
     */
    fun postIfMissed(context: Context) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val now = LocalDateTime.now()
        if (missed(
                armedFor = prefs.getString(ARMED_FOR, null),
                posted = prefs.getString(POSTED, null),
                today = now.toLocalDate(),
                now = now.toLocalTime(),
                minute = prefs.getInt(MINUTE, -1),
            )
        ) post(context)
    }

    /**
     * Whether today's reminder was missed: an alarm was set for today (not, say, for
     * tomorrow because the reminder was turned on after its time), its time has passed
     * here, and it hasn't been posted. Android also sends TIME_SET when network time
     * corrects the clock, so anything looser would post at random times.
     */
    internal fun missed(
        armedFor: String?,
        posted: String?,
        today: LocalDate,
        now: LocalTime,
        minute: Int,
    ): Boolean =
        minute >= 0 &&
            armedFor == today.toString() &&
            posted != today.toString() &&
            now.hour * 60 + now.minute >= minute

    private fun alarmIntent(context: Context): PendingIntent = PendingIntent.getBroadcast(
        context,
        NOTIFICATION_ID,
        Intent(context, PlanReminderReceiver::class.java).setAction(ACTION),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    const val ACTION = "com.plestrange.deadbug.PLAN_REMINDER"

    /** The "deadbug/plan" channel: setReminders(minute, days). */
    fun register(context: Context, engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "deadbug/plan")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setReminders" -> {
                        configure(
                            context,
                            call.argument<Int>("minute"),
                            call.argument<Map<String, String>>("days") ?: emptyMap(),
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}

/**
 * The alarm going off, the phone restarting (alarms don't survive that), or the time or
 * time zone changing (the alarm is for a moment, not a local time).
 */
class PlanReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            PlanReminders.ACTION -> PlanReminders.post(context)
            Intent.ACTION_TIMEZONE_CHANGED, Intent.ACTION_TIME_CHANGED ->
                PlanReminders.postIfMissed(context)
        }
        PlanReminders.schedule(context)
    }
}
