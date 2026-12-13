package org.novrin.store

import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import org.novrin.store.work.UpdateWorker

class NovrinStoreApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        Notifications.createChannels(this)
        UpdateWorker.schedule(this)
    }

    companion object {
        /** Set by MainActivity; lets the installer open the confirm screen only when we're visible. */
        @Volatile var inForeground = false
    }
}

object Prefs {
    private fun p(c: Context) = c.getSharedPreferences("store", Context.MODE_PRIVATE)
    fun autoUpdate(c: Context) = p(c).getBoolean("autoUpdate", true)
    fun setAutoUpdate(c: Context, v: Boolean) = p(c).edit().putBoolean("autoUpdate", v).apply()
    fun wifiOnly(c: Context) = p(c).getBoolean("wifiOnly", true)
    fun setWifiOnly(c: Context, v: Boolean) {
        p(c).edit().putBoolean("wifiOnly", v).apply()
        UpdateWorker.schedule(c, replace = true)
    }
}

object Notifications {
    private const val UPDATES = "updates"
    private const val INSTALLS = "installs"

    fun createChannels(c: Context) {
        val nm = c.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(UPDATES, "App updates", NotificationManager.IMPORTANCE_DEFAULT))
        nm.createNotificationChannel(NotificationChannel(INSTALLS, "Install confirmations", NotificationManager.IMPORTANCE_HIGH))
    }

    private fun canPost(c: Context) = c.getSystemService(NotificationManager::class.java).areNotificationsEnabled()

    fun updatesAvailable(c: Context, names: List<String>) {
        if (names.isEmpty() || !canPost(c)) return
        val open = PendingIntent.getActivity(c, 1,
            Intent(c, MainActivity::class.java).putExtra(MainActivity.EXTRA_TAB, "updates"),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val title = if (names.size == 1) "Update available: ${names[0]}" else "${names.size} updates available"
        val n = android.app.Notification.Builder(c, UPDATES)
            .setSmallIcon(R.drawable.ic_stat_store)
            .setContentTitle(title)
            .setContentText(names.joinToString(", "))
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        c.getSystemService(NotificationManager::class.java).notify(100, n)
    }

    fun confirmInstall(c: Context, appId: String, pi: PendingIntent) {
        if (!canPost(c)) return
        val n = android.app.Notification.Builder(c, INSTALLS)
            .setSmallIcon(R.drawable.ic_stat_store)
            .setContentTitle("Tap to finish installing")
            .setContentText(appId)
            .setContentIntent(pi)
            .setAutoCancel(true)
            .build()
        c.getSystemService(NotificationManager::class.java).notify(appId.hashCode(), n)
    }

    fun cancelConfirm(c: Context, appId: String) =
        c.getSystemService(NotificationManager::class.java).cancel(appId.hashCode())
}
