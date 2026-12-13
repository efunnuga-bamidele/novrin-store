package org.novrin.store.data

import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request
import org.novrin.store.BuildConfig
import java.io.File
import java.io.IOException
import java.util.concurrent.TimeUnit

@Serializable
data class Catalog(
    val schema: Int = 1,
    val generatedAt: String? = null,
    val apps: List<StoreApp> = emptyList(),
)

@Serializable
data class StoreApp(
    val id: String,
    val name: String,
    val developer: String? = null,
    val category: String = "Apps",
    val tagline: String = "",
    val description: String = "",
    val icon: String? = null,
    val iconUrl: String? = null,
    val accent: String? = null,
    val featured: Boolean = false,
    val repoUrl: String? = null,
    val screenshots: List<String> = emptyList(),
    val releases: Map<String, Release> = emptyMap(),
    val updatedAt: String? = null,
) {
    val android: Release? get() = releases["android"]
    val otherPlatforms: List<String> get() = releases.keys.filter { it != "android" }

    /** "Android 1.0.1 · Linux 1.0.5 · Windows 1.0.5" */
    val versionsLine: String get() = releases.entries.joinToString(" · ") { (p, r) ->
        listOf(platformLabel(p), r.versionName.takeIf { p != "web" }).filter { !it.isNullOrEmpty() }.joinToString(" ")
    }
}

fun platformLabel(p: String): String = when (p) {
    "android" -> "Android"; "windows" -> "Windows"; "linux" -> "Linux"; "macos" -> "macOS"; "web" -> "Web"
    else -> p.replaceFirstChar(Char::uppercase)
}

@Serializable
data class Release(
    val fileName: String? = null,
    val url: String,
    val size: Long? = null,
    val sha256: String? = null,
    val versionName: String = "",
    val versionCode: Long? = null,
    val packageName: String? = null,
    val minSdk: Int? = null,
    val targetSdk: Int? = null,
    val releasedAt: String? = null,
    val releaseNotes: String = "",
    val source: String? = null,
    /** Set when the app needs manual setup steps: open this page instead of installing. */
    val installGuide: String? = null,
)

/** Fetches the catalog from the website and keeps the last good copy for offline use. */
class CatalogRepository(private val context: Context) {
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }
    private val cacheFile get() = File(context.filesDir, "catalog.json")

    val baseUrl: String = BuildConfig.CATALOG_URL.substringBeforeLast('/') + "/"

    fun iconUrl(app: StoreApp): String? = when {
        app.icon != null -> if (app.icon.startsWith("http")) app.icon else baseUrl + app.icon
        else -> app.iconUrl
    }

    fun cached(): Catalog? = runCatching { json.decodeFromString<Catalog>(cacheFile.readText()) }.getOrNull()

    suspend fun refresh(): Catalog = withContext(Dispatchers.IO) {
        // GitHub's CDN keeps catalog.json for up to 10 minutes and ignores no-cache; a new query string
        // always reaches the latest copy, so new apps, versions and icons show up on the next check.
        val req = Request.Builder().url(freshUrl(BuildConfig.CATALOG_URL, System.currentTimeMillis()))
            .header("Cache-Control", "no-cache").build()
        http.newCall(req).execute().use { res ->
            if (!res.isSuccessful) throw IOException("Store catalog returned HTTP ${res.code}")
            val body = res.body?.string() ?: throw IOException("Store catalog was empty")
            val cat = json.decodeFromString<Catalog>(body)
            cacheFile.writeText(body)
            cat
        }
    }

    companion object {
        /** The catalog URL with a cache-busting `t` parameter. */
        fun freshUrl(url: String, now: Long): String = url + (if ('?' in url) "&" else "?") + "t=" + now

        val http: OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(20, TimeUnit.SECONDS)
            .readTimeout(60, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
            .build()
    }
}
