package org.novrin.store.install

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext
import okhttp3.Request
import org.novrin.store.data.CatalogRepository
import org.novrin.store.data.StoreApp
import java.io.File
import java.io.IOException
import java.security.MessageDigest

sealed interface InstallState {
    data object Idle : InstallState
    data class Downloading(val progress: Float, val bytes: Long, val total: Long) : InstallState
    data object Verifying : InstallState
    data object Installing : InstallState
    data object WaitingForUser : InstallState
    data class Failed(val message: String) : InstallState
}

/** What the store knows about an app on this device. */
/** The installed version as shown to people, or null when the app isn't on this phone. */
fun DeviceStatus.installedVersion(): String? = when (this) {
    is DeviceStatus.UpToDate -> versionName ?: "installed"
    is DeviceStatus.UpdateAvailable -> installed ?: "older version"
    else -> null
}

sealed interface DeviceStatus {
    data object NotAndroid : DeviceStatus
    data object NotInstalled : DeviceStatus
    data class UpToDate(val versionName: String?) : DeviceStatus
    data class UpdateAvailable(val installed: String?, val available: String) : DeviceStatus
}

object Installer {
    private val _states = MutableStateFlow<Map<String, InstallState>>(emptyMap())
    val states: StateFlow<Map<String, InstallState>> = _states

    /** Bumped after every finished install so the UI re-reads installed versions. */
    val installedChanged = MutableStateFlow(0)

    fun set(appId: String, s: InstallState) = _states.update { it + (appId to s) }

    fun canInstall(context: Context): Boolean = context.packageManager.canRequestPackageInstalls()

    fun permissionIntent(context: Context): Intent =
        Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}"))

    fun status(context: Context, app: StoreApp): DeviceStatus {
        val rel = app.android ?: return DeviceStatus.NotAndroid
        val pkg = rel.packageName ?: return DeviceStatus.NotInstalled
        val info = try {
            context.packageManager.getPackageInfo(pkg, 0)
        } catch (_: PackageManager.NameNotFoundException) {
            return DeviceStatus.NotInstalled
        }
        val installedCode = info.longVersionCode
        val available = rel.versionCode ?: return DeviceStatus.UpToDate(info.versionName)
        return if (available > installedCode) DeviceStatus.UpdateAvailable(info.versionName, rel.versionName)
        else DeviceStatus.UpToDate(info.versionName)
    }

    /** True when this store installed the app, so Android 12+ can update it without a prompt. */
    fun installedByUs(context: Context, packageName: String): Boolean = try {
        val src = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R)
            context.packageManager.getInstallSourceInfo(packageName).installingPackageName
        else @Suppress("DEPRECATION") context.packageManager.getInstallerPackageName(packageName)
        src == context.packageName
    } catch (_: PackageManager.NameNotFoundException) {
        false
    }

    fun launchIntent(context: Context, app: StoreApp): Intent? =
        app.android?.packageName?.let { context.packageManager.getLaunchIntentForPackage(it) }

    /**
     * Download, verify and hand the APK to Android's PackageInstaller.
     * Throws with a readable message on failure; the UI shows it.
     */
    suspend fun install(context: Context, app: StoreApp) {
        val rel = app.android ?: throw IOException("${app.name} has no Android build")
        val pkg = rel.packageName ?: throw IOException("${app.name} has no package name in the catalog")
        try {
            val apk = download(context, app.id, rel.url, rel.size ?: -1L,
                File(context.cacheDir, "apks/${app.id}-${rel.versionCode ?: 0}.apk"))
            if (rel.sha256 != null) {
                set(app.id, InstallState.Verifying)
                val actual = sha256(apk)
                if (!actual.equals(rel.sha256, ignoreCase = true)) {
                    apk.delete()
                    throw IOException("The download doesn't match the published fingerprint. Nothing was installed.")
                }
            }
            set(app.id, InstallState.Installing)
            commit(context, app.id, pkg, apk)
        } catch (e: Exception) {
            set(app.id, InstallState.Failed(e.message ?: e.javaClass.simpleName))
            throw e
        }
    }

    private suspend fun download(context: Context, appId: String, url: String, expected: Long, dest: File): File =
        withContext(Dispatchers.IO) {
            dest.parentFile?.mkdirs()
            if (dest.exists() && expected > 0 && dest.length() == expected) return@withContext dest
            set(appId, InstallState.Downloading(0f, 0, expected))
            val req = Request.Builder().url(url).build()
            CatalogRepository.http.newCall(req).execute().use { res ->
                if (!res.isSuccessful) throw IOException("Download failed: HTTP ${res.code}")
                val body = res.body ?: throw IOException("Download was empty")
                val ctype = body.contentType()?.toString().orEmpty()
                if (ctype.startsWith("text/html")) {
                    throw IOException("The file host returned a web page instead of the app. If it's on Google Drive, share it as 'Anyone with the link'.")
                }
                val total = body.contentLength().takeIf { it > 0 } ?: expected
                val tmp = File(dest.path + ".part")
                body.byteStream().use { input ->
                    tmp.outputStream().use { out ->
                        val buf = ByteArray(256 * 1024)
                        var done = 0L
                        var last = 0L
                        while (true) {
                            val n = input.read(buf)
                            if (n < 0) break
                            out.write(buf, 0, n)
                            done += n
                            if (done - last > 512 * 1024) {
                                last = done
                                set(appId, InstallState.Downloading(if (total > 0) done.toFloat() / total else 0f, done, total))
                            }
                        }
                    }
                }
                if (!tmp.renameTo(dest)) throw IOException("Couldn't save the download")
            }
            dest
        }

    private fun sha256(f: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        f.inputStream().use { input ->
            val buf = ByteArray(1 shl 16)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    private suspend fun commit(context: Context, appId: String, pkg: String, apk: File) = withContext(Dispatchers.IO) {
        val pi = context.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(pkg)
            setSize(apk.length())
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                setPackageSource(PackageInstaller.PACKAGE_SOURCE_STORE)
            }
        }
        val sessionId = pi.createSession(params)
        pi.openSession(sessionId).use { session ->
            apk.inputStream().use { input ->
                session.openWrite("base.apk", 0, apk.length()).use { out ->
                    input.copyTo(out, 1 shl 16)
                    session.fsync(out)
                }
            }
            val intent = Intent(context, InstallReceiver::class.java)
                .putExtra(InstallReceiver.EXTRA_APP_ID, appId)
                .putExtra(InstallReceiver.EXTRA_APK_PATH, apk.absolutePath)
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
            val sender = PendingIntent.getBroadcast(context, sessionId, intent, flags)
            session.commit(sender.intentSender)
        }
    }
}
