package org.novrin.store.ui

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.SubcomposeAsyncImage
import org.novrin.store.data.CatalogRepository
import org.novrin.store.data.StoreApp
import org.novrin.store.install.DeviceStatus
import org.novrin.store.install.InstallState
import org.novrin.store.install.Installer

@Composable
fun AppIcon(app: StoreApp, repo: CatalogRepository, size: Dp) {
    val shape = RoundedCornerShape(size * 0.24f)
    val accent = parseAccent(app.accent)
    val url = repo.iconUrl(app)
    val fallback = @Composable {
        Box(
            Modifier.size(size).clip(shape).background(accent),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                app.name.split(" ").mapNotNull { it.firstOrNull() }.take(2).joinToString(""),
                color = Color.White, fontWeight = FontWeight.ExtraBold, fontSize = (size.value * 0.36f).sp,
            )
        }
    }
    if (url == null) fallback() else SubcomposeAsyncImage(
        model = url, contentDescription = null, contentScale = ContentScale.Crop,
        modifier = Modifier.size(size).clip(shape).background(Novrin.Surface),
        error = { fallback() },
    )
}

fun formatSize(bytes: Long?): String {
    if (bytes == null || bytes <= 0) return ""
    val units = listOf("B", "KB", "MB", "GB")
    var v = bytes.toDouble(); var i = 0
    while (v >= 1024 && i < units.lastIndex) { v /= 1024; i++ }
    return if (v >= 100 || i == 0) "${v.toInt()} ${units[i]}" else "%.1f %s".format(v, units[i])
}

/**
 * The Install / Update / Open button. Handles the one-time "allow installs" permission,
 * download progress, and failures.
 */
@Composable
fun InstallButton(app: StoreApp, vm: StoreViewModel, modifier: Modifier = Modifier, compact: Boolean = false) {
    val context = LocalContext.current
    val states by Installer.states.collectAsState()
    val changed by Installer.installedChanged.collectAsState()
    val state = states[app.id] ?: InstallState.Idle
    val status = remember(app, changed, states) { vm.status(app) }
    var askPermission by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    fun start() {
        if (!Installer.canInstall(context)) { askPermission = true; return }
        vm.install(app)
    }

    when (state) {
        is InstallState.Downloading -> ProgressPill(
            if (state.total > 0) "${(state.progress * 100).toInt()}%" else formatSize(state.bytes),
            state.progress.takeIf { state.total > 0 }, modifier, compact)
        InstallState.Verifying -> ProgressPill("Verifying", null, modifier, compact)
        InstallState.Installing -> ProgressPill("Installing", null, modifier, compact)
        InstallState.WaitingForUser -> ProgressPill("Confirm…", null, modifier, compact)
        is InstallState.Failed -> {
            GradientButton("Retry", modifier, compact) { error = null; start() }
            if (!compact) Text(state.message, color = Novrin.Error, style = MaterialTheme.typography.labelSmall,
                modifier = Modifier.padding(top = 6.dp))
        }
        InstallState.Idle -> if (app.android?.installGuide != null && status !is DeviceStatus.UpToDate) {
            // Needs manual setup steps: show the guide instead of installing.
            GradientButton(if (compact) "Guide" else "How to install", modifier, compact) {
                context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(app.android!!.installGuide)))
            }
        } else when (status) {
            DeviceStatus.NotAndroid -> OutlinedButton(onClick = {}, enabled = false, modifier = modifier) {
                Text(if (app.otherPlatforms.isNotEmpty()) "For ${app.otherPlatforms.joinToString { org.novrin.store.data.platformLabel(it) }}" else "Coming soon")
            }
            DeviceStatus.NotInstalled -> GradientButton("Install", modifier, compact) { start() }
            is DeviceStatus.UpdateAvailable -> GradientButton("Update", modifier, compact) { start() }
            is DeviceStatus.UpToDate -> {
                val launch = Installer.launchIntent(context, app)
                OutlinedButton(onClick = { launch?.let { context.startActivity(it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) } },
                    enabled = launch != null, modifier = modifier) { Text(if (launch != null) "Open" else "Installed") }
            }
        }
    }

    if (askPermission) AlertDialog(
        onDismissRequest = { askPermission = false },
        title = { Text("Allow Novrin Store to install apps") },
        text = { Text("Android needs your OK once before Novrin Store can install apps. Turn on \"Allow from this source\" on the next screen, then come back and tap Install. You only do this once.") },
        confirmButton = {
            TextButton(onClick = { askPermission = false; context.startActivity(Installer.permissionIntent(context)) }) { Text("Open settings") }
        },
        dismissButton = { TextButton(onClick = { askPermission = false }) { Text("Not now") } },
    )
}

@Composable
fun GradientButton(label: String, modifier: Modifier = Modifier, compact: Boolean = false, onClick: () -> Unit) {
    Button(
        onClick = onClick,
        modifier = modifier.height(if (compact) 36.dp else 44.dp),
        colors = ButtonDefaults.buttonColors(containerColor = Color.Transparent, contentColor = MaterialTheme.colorScheme.onPrimary),
        contentPadding = androidx.compose.foundation.layout.PaddingValues(),
        shape = RoundedCornerShape(50),
    ) {
        Box(
            Modifier.background(Novrin.AccentBrush, RoundedCornerShape(50))
                .padding(horizontal = if (compact) 18.dp else 28.dp, vertical = if (compact) 8.dp else 11.dp),
            contentAlignment = Alignment.Center,
        ) { Text(label, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onPrimary) }
    }
}

@Composable
private fun ProgressPill(label: String, progress: Float?, modifier: Modifier, compact: Boolean) {
    if (compact) {
        Box(modifier.size(36.dp), contentAlignment = Alignment.Center) {
            if (progress != null) CircularProgressIndicator(progress = { progress }, strokeWidth = 3.dp, color = Novrin.Accent)
            else CircularProgressIndicator(strokeWidth = 3.dp, color = Novrin.Accent)
        }
        return
    }
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.weight(1f)) {
            if (progress != null) LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth().height(6.dp).clip(RoundedCornerShape(3.dp)), color = Novrin.Accent, trackColor = Novrin.Surface2)
            else LinearProgressIndicator(modifier = Modifier.fillMaxWidth().height(6.dp).clip(RoundedCornerShape(3.dp)), color = Novrin.Accent, trackColor = Novrin.Surface2)
        }
        Text(label, color = Novrin.Muted, style = MaterialTheme.typography.labelSmall)
        Spacer(Modifier.width(4.dp))
    }
}
