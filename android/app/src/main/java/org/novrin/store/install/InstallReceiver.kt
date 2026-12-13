package org.novrin.store.install

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import org.novrin.store.Notifications
import org.novrin.store.NovrinStoreApplication
import java.io.File

/** Receives PackageInstaller results and either finishes, asks the user, or reports the error. */
class InstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val appId = intent.getStringExtra(EXTRA_APP_ID) ?: return
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val confirm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU)
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                else @Suppress("DEPRECATION") intent.getParcelableExtra(Intent.EXTRA_INTENT)
                if (confirm == null) {
                    Installer.set(appId, InstallState.Failed("Android didn't provide the install confirmation"))
                    return
                }
                Installer.set(appId, InstallState.WaitingForUser)
                confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (NovrinStoreApplication.inForeground) {
                    context.startActivity(confirm)
                } else {
                    // Background (e.g. auto-update): Android won't let us open a screen, so ask via notification.
                    val pi = PendingIntent.getActivity(context, appId.hashCode(), confirm,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                    Notifications.confirmInstall(context, appId, pi)
                }
            }
            PackageInstaller.STATUS_SUCCESS -> {
                Installer.set(appId, InstallState.Idle)
                Installer.installedChanged.value += 1
                intent.getStringExtra(EXTRA_APK_PATH)?.let { File(it).delete() }
                Notifications.cancelConfirm(context, appId)
            }
            PackageInstaller.STATUS_FAILURE_ABORTED -> Installer.set(appId, InstallState.Idle)
            else -> {
                val msg = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
                Installer.set(appId, InstallState.Failed(explain(status, msg)))
            }
        }
    }

    private fun explain(status: Int, msg: String?): String = when (status) {
        PackageInstaller.STATUS_FAILURE_CONFLICT ->
            "This app is already installed with a different signature. Uninstall the old copy first, then install it again."
        PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> "This app isn't compatible with this device."
        PackageInstaller.STATUS_FAILURE_STORAGE -> "Not enough storage space to install."
        PackageInstaller.STATUS_FAILURE_BLOCKED -> "Installation was blocked by the device."
        PackageInstaller.STATUS_FAILURE_INVALID -> "The downloaded file isn't a valid app."
        else -> msg ?: "Install failed (code $status)"
    }

    companion object {
        const val EXTRA_APP_ID = "org.novrin.store.APP_ID"
        const val EXTRA_APK_PATH = "org.novrin.store.APK_PATH"
    }
}
