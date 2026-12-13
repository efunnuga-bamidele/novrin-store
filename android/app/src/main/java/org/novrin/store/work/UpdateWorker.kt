package org.novrin.store.work

import android.content.Context
import android.os.Build
import android.util.Log
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import org.novrin.store.Notifications
import org.novrin.store.Prefs
import org.novrin.store.data.CatalogRepository
import org.novrin.store.install.DeviceStatus
import org.novrin.store.install.Installer
import java.util.concurrent.TimeUnit

/**
 * Every few hours: fetch the catalog, find apps with a newer build, and either update them in the
 * background (Android 12+, apps this store installed, auto-update on) or post a notification.
 */
class UpdateWorker(ctx: Context, params: WorkerParameters) : CoroutineWorker(ctx, params) {
    override suspend fun doWork(): Result {
        val repo = CatalogRepository(applicationContext)
        val catalog = try {
            repo.refresh()
        } catch (e: Exception) {
            Log.w(TAG, "catalog refresh failed", e)
            return Result.retry()
        }
        val updates = catalog.apps.filter { Installer.status(applicationContext, it) is DeviceStatus.UpdateAvailable }
        if (updates.isEmpty()) return Result.success()

        val silent = Prefs.autoUpdate(applicationContext) && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            Installer.canInstall(applicationContext)
        val needsUser = mutableListOf<String>()
        for (app in updates) {
            val pkg = app.android?.packageName ?: continue
            if (silent && app.android?.installGuide == null && Installer.installedByUs(applicationContext, pkg)) {
                runCatching { Installer.install(applicationContext, app) }
                    .onFailure { Log.w(TAG, "auto-update of ${app.id} failed", it); needsUser += app.name }
            } else {
                needsUser += app.name
            }
        }
        Notifications.updatesAvailable(applicationContext, needsUser)
        return Result.success()
    }

    companion object {
        private const val TAG = "NovrinUpdate"
        private const val NAME = "novrin-update-check"

        fun schedule(c: Context, replace: Boolean = false) {
            val net = if (Prefs.wifiOnly(c)) NetworkType.UNMETERED else NetworkType.CONNECTED
            val req = PeriodicWorkRequestBuilder<UpdateWorker>(6, TimeUnit.HOURS)
                .setConstraints(Constraints.Builder().setRequiredNetworkType(net).setRequiresBatteryNotLow(true).build())
                .build()
            WorkManager.getInstance(c).enqueueUniquePeriodicWork(NAME,
                if (replace) ExistingPeriodicWorkPolicy.UPDATE else ExistingPeriodicWorkPolicy.KEEP, req)
        }
    }
}
