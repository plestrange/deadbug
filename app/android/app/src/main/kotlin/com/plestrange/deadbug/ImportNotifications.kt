package com.plestrange.deadbug

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build

/** "Run imported": one notification per new run or ride, once the API has it. */
object ImportNotifications {
    private const val CHANNEL = "imports"

    /** The route a tapped notification opens, e.g. /history/activities/<id>. */
    const val ROUTE = "route"

    /** Each item has id, title, text and route, worded by the Dart side. */
    fun post(context: Context, items: List<Map<String, String>>) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) return
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL,
                "New runs and rides",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply { description = "When a run or ride from Health Connect reaches Dead Bug" }
        )
        for (item in items) {
            val id = item.getValue("id").hashCode()
            val open = Intent(context, MainActivity::class.java)
                .putExtra(ROUTE, item.getValue("route"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            val notification = Notification.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(item.getValue("title"))
                .setContentText(item.getValue("text"))
                .setContentIntent(
                    PendingIntent.getActivity(
                        context,
                        id,
                        open,
                        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                    )
                )
                .setAutoCancel(true)
                // Posted again while still showing (two imports at once): no second sound.
                .setOnlyAlertOnce(true)
                .build()
            // The same id again (two imports at once) replaces it rather than doubling up.
            manager.notify(id, notification)
        }
    }
}
