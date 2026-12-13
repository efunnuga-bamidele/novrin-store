package org.novrin.store.ui

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import org.novrin.store.BuildConfig
import org.novrin.store.Prefs
import org.novrin.store.data.StoreApp
import org.novrin.store.data.platformLabel
import org.novrin.store.install.DeviceStatus
import org.novrin.store.install.installedVersion
import org.novrin.store.install.Installer

private val PagePad = PaddingValues(horizontal = 18.dp)

@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
fun HomeScreen(vm: StoreViewModel, gamesOnly: Boolean, open: (String) -> Unit) {
    val ui by vm.ui.collectAsState()
    var query by remember { mutableStateOf("") }
    var category by remember { mutableStateOf("All") }
    val all = ui.catalog?.apps.orEmpty()
    val q = query.trim().lowercase()
    // Apps tab shows apps, Games tab shows games; searching looks everywhere.
    val pool = if (q.isNotEmpty()) all else all.filter { (it.category == "Games") == gamesOnly }
    val categories = listOf("All") + pool.map { it.category }.distinct().sorted()
    val filtered = pool.filter {
        (category == "All" || it.category == category) &&
            (q.isEmpty() || "${it.name} ${it.tagline} ${it.description}".lowercase().contains(q))
    }

    PullToRefreshBox(isRefreshing = ui.loading && ui.catalog != null, onRefresh = vm::refresh, modifier = Modifier.fillMaxSize()) {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
            item { SearchBar(query) { query = it } }
            if (ui.catalog == null) {
                item { StatusBox(if (ui.loading) "Loading the store…" else (ui.error ?: "Store unavailable"), ui.loading, vm::refresh) }
                return@LazyColumn
            }
            ui.error?.let { item { Text("Offline: showing the last saved catalog", color = Novrin.Dim, style = MaterialTheme.typography.labelSmall, modifier = Modifier.padding(PagePad)) } }
            item {
                Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 14.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    categories.forEach { c ->
                        FilterChip(selected = c == category, onClick = { category = c }, label = { Text(c) },
                            colors = FilterChipDefaults.filterChipColors(selectedContainerColor = Novrin.AccentSoft, selectedLabelColor = Novrin.Accent))
                    }
                }
            }
            val featured = filtered.filter { it.featured }
            if (q.isEmpty() && category == "All" && featured.isNotEmpty()) {
                item {
                    LazyRow(contentPadding = PaddingValues(horizontal = 18.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        items(featured, key = { it.id }) { FeatureCard(it, vm) { open(it.id) } }
                    }
                }
                item { SectionTitle("Recently updated") }
                item {
                    LazyRow(contentPadding = PaddingValues(horizontal = 18.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        items(filtered.filter { it.updatedAt != null && it.id != "novrin-store" }.sortedByDescending { it.updatedAt }.take(10), key = { it.id }) { a ->
                            Column(Modifier.width(92.dp).clickable { open(a.id) }) {
                                AppIcon(a, vm.repo, 92.dp)
                                Spacer(Modifier.height(6.dp))
                                Text(a.name, maxLines = 2, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }
                }
                item { SectionTitle(if (gamesOnly) "All games" else "All apps") }
            }
            if (filtered.isEmpty()) item { StatusBox("Nothing found", false, null) }
            items(filtered, key = { it.id }) { AppRow(it, vm) { open(it.id) } }
        }
    }
}

@Composable
private fun SearchBar(value: String, onChange: (String) -> Unit) {
    TextField(
        value = value, onValueChange = onChange,
        placeholder = { Text("Search apps and games") },
        leadingIcon = { Icon(Icons.Default.Search, null) },
        singleLine = true,
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        shape = RoundedCornerShape(50),
        colors = TextFieldDefaults.colors(
            focusedContainerColor = Novrin.Surface, unfocusedContainerColor = Novrin.Surface,
            focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent),
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
    )
}

@Composable
private fun SectionTitle(t: String) =
    Text(t, style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(start = 18.dp, end = 18.dp, top = 22.dp, bottom = 10.dp))

@Composable
private fun StatusBox(msg: String, loading: Boolean, retry: (() -> Unit)?) {
    Column(Modifier.fillMaxWidth().padding(48.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        if (loading) androidx.compose.material3.CircularProgressIndicator(color = Novrin.Accent)
        Spacer(Modifier.height(12.dp))
        Text(msg, color = Novrin.Muted)
        if (retry != null && !loading) OutlinedButton(onClick = retry, modifier = Modifier.padding(top = 12.dp)) { Text("Try again") }
    }
}

@Composable
private fun FeatureCard(app: StoreApp, vm: StoreViewModel, onClick: () -> Unit) {
    val accent = parseAccent(app.accent)
    Box(
        Modifier.width(300.dp).height(180.dp).clip(RoundedCornerShape(22.dp))
            .background(Novrin.Bg).background(accent.copy(alpha = 0.12f))
            .border(1.dp, accent.copy(alpha = 0.22f), RoundedCornerShape(22.dp))
            .clickable(onClick = onClick).padding(18.dp),
    ) {
        Box(Modifier.align(Alignment.TopEnd)) { AppIcon(app, vm.repo, 72.dp) }
        Column(Modifier.align(Alignment.BottomStart).fillMaxWidth(0.8f)) {
            Text(app.category.uppercase(), style = MaterialTheme.typography.labelSmall, color = accent, fontWeight = FontWeight.SemiBold)
            Text(app.name, style = MaterialTheme.typography.titleLarge)
            Text(app.tagline, style = MaterialTheme.typography.bodyMedium, color = Novrin.Muted, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
fun AppRow(app: StoreApp, vm: StoreViewModel, showInstalled: Boolean = false, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 18.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        AppIcon(app, vm.repo, 60.dp)
        Column(Modifier.weight(1f).padding(horizontal = 14.dp)) {
            Text(app.name, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(app.tagline, style = MaterialTheme.typography.bodyMedium, color = Novrin.Muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
            val st = if (showInstalled) vm.status(app) else null
            val meta = when (st) {
                is DeviceStatus.UpdateAvailable -> "Installed ${st.installedVersion()} · ${st.available} available"
                is DeviceStatus.UpToDate -> "Installed ${st.installedVersion()}"
                else -> listOf(app.category, app.versionsLine).filter { it.isNotEmpty() }.joinToString(" · ")
            }
            Text(meta, style = MaterialTheme.typography.labelSmall, color = Novrin.Dim)
        }
        InstallButton(app, vm, compact = true)
    }
}

@Composable
fun DetailScreen(id: String, vm: StoreViewModel, back: () -> Unit) {
    val ui by vm.ui.collectAsState()
    val app = ui.catalog?.apps?.firstOrNull { it.id == id }
    val context = LocalContext.current
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        IconButton(onClick = back, modifier = Modifier.padding(6.dp)) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
        if (app == null) { StatusBox("App not found", false, null); return@Column }
        val rel = app.android
        Row(Modifier.padding(horizontal = 18.dp), verticalAlignment = Alignment.CenterVertically) {
            AppIcon(app, vm.repo, 96.dp)
            Column(Modifier.padding(start = 18.dp)) {
                Text(app.name, style = MaterialTheme.typography.headlineMedium)
                Text("by " + (app.developer ?: "BJTM Technologies"), color = Novrin.Accent, fontWeight = FontWeight.SemiBold)
                Text(app.category, color = Novrin.Muted, style = MaterialTheme.typography.labelSmall)
            }
        }
        Row(Modifier.fillMaxWidth().padding(18.dp), horizontalArrangement = Arrangement.SpaceEvenly) {
            Stat(rel?.versionName?.ifEmpty { null } ?: app.releases.values.firstOrNull()?.versionName ?: "—",
                if (rel != null && app.releases.size > 1) "Android version" else "Version")
            Stat(formatSize(rel?.size).ifEmpty { "—" }, "Size")
            Stat(app.updatedAt?.take(10) ?: "—", "Updated")
        }
        if (app.releases.isNotEmpty()) {
            Row(Modifier.horizontalScroll(rememberScrollState()).padding(start = 18.dp, end = 18.dp, bottom = 14.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                app.releases.forEach { (p, r) ->
                    Row(Modifier.clip(RoundedCornerShape(8.dp)).background(Novrin.Surface).padding(horizontal = 10.dp, vertical = 5.dp)) {
                        Text(platformLabel(p), style = MaterialTheme.typography.labelSmall, color = Novrin.Muted)
                        if (p != "web" && r.versionName.isNotEmpty())
                            Text(" " + r.versionName, style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
        }
        Box(Modifier.padding(horizontal = 18.dp).fillMaxWidth()) { InstallButton(app, vm, Modifier.fillMaxWidth()) }
        val changed by Installer.installedChanged.collectAsState()
        val st = remember(app, changed) { vm.status(app) }
        val installedLine = when (st) {
            is DeviceStatus.UpdateAvailable -> "Installed on this phone: ${st.installedVersion()} · ${st.available} available"
            is DeviceStatus.UpToDate -> "Installed on this phone: ${st.installedVersion()} (up to date)"
            DeviceStatus.NotInstalled -> "Not installed on this phone"
            DeviceStatus.NotAndroid -> null
        }
        if (installedLine != null) Text(installedLine, color = Novrin.Muted, style = MaterialTheme.typography.labelSmall,
            modifier = Modifier.padding(horizontal = 18.dp, vertical = 6.dp))
        if (app.otherPlatforms.isNotEmpty()) {
            Text("Also available for ${app.otherPlatforms.joinToString { it.replaceFirstChar(Char::uppercase) }} on the Novrin Store website.",
                color = Novrin.Muted, style = MaterialTheme.typography.labelSmall, modifier = Modifier.padding(horizontal = 18.dp, vertical = 8.dp)
                    .clickable { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(vm.repo.baseUrl + "#/app/" + app.id))) })
        }
        Panel("About this app") { Text(app.description, style = MaterialTheme.typography.bodyMedium) }
        val notes = app.releases.values.firstOrNull { it.releaseNotes.isNotBlank() }?.releaseNotes
        if (notes != null) Panel("What's new") { Text(notes.take(1500), style = MaterialTheme.typography.bodyMedium, color = Novrin.Muted) }
        if (rel != null) Panel("App info") {
            Info("Installed", st.installedVersion() ?: "Not installed")
            Info("Latest", rel.versionName.ifEmpty { "—" })
            Info("Package", rel.packageName ?: "—")
            Info("Version code", rel.versionCode?.toString() ?: "—")
            Info("Requires", rel.minSdk?.let { "Android API $it+" } ?: "—")
            rel.sha256?.let { Info("SHA-256", it) }
        }
        Spacer(Modifier.height(32.dp))
    }
}

@Composable
private fun Stat(v: String, label: String) = Column(horizontalAlignment = Alignment.CenterHorizontally) {
    Text(v, fontWeight = FontWeight.Bold)
    Text(label, color = Novrin.Muted, style = MaterialTheme.typography.labelSmall)
}

@Composable
private fun Panel(title: String, content: @Composable () -> Unit) {
    Column(
        Modifier.padding(horizontal = 18.dp, vertical = 8.dp).fillMaxWidth().clip(RoundedCornerShape(18.dp))
            .background(Novrin.Surface).padding(18.dp),
    ) {
        Text(title, style = MaterialTheme.typography.titleMedium)
        Spacer(Modifier.height(8.dp))
        content()
    }
}

@Composable
private fun Info(k: String, v: String) = Row(Modifier.padding(vertical = 3.dp)) {
    Text(k, color = Novrin.Muted, modifier = Modifier.width(110.dp), style = MaterialTheme.typography.labelSmall)
    Text(v, style = MaterialTheme.typography.labelSmall)
}

@Composable
fun UpdatesScreen(vm: StoreViewModel, open: (String) -> Unit) {
    val ui by vm.ui.collectAsState()
    val changed by Installer.installedChanged.collectAsState()
    val updates = remember(ui.catalog, changed) { vm.updates() }
    val installed = remember(ui.catalog, changed) {
        ui.catalog?.apps.orEmpty().filter { vm.status(it) is DeviceStatus.UpToDate }
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(vertical = 12.dp)) {
        item {
            Row(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(if (updates.isEmpty()) "All apps are up to date" else "${updates.size} update${if (updates.size > 1) "s" else ""} available",
                    style = MaterialTheme.typography.titleLarge, modifier = Modifier.weight(1f))
                if (updates.size > 1) GradientButton("Update all", compact = true) { updates.forEach(vm::install) }
                else OutlinedButton(onClick = vm::refresh, enabled = !ui.loading) { Text(if (ui.loading) "Checking…" else "Check now") }
            }
        }
        items(updates, key = { "u-" + it.id }) { AppRow(it, vm, showInstalled = true) { open(it.id) } }
        if (installed.isNotEmpty()) {
            item { HorizontalDivider(Modifier.padding(vertical = 12.dp), color = Novrin.Line) }
            item { SectionTitle("Installed") }
            items(installed, key = { "i-" + it.id }) { AppRow(it, vm, showInstalled = true) { open(it.id) } }
        }
    }
}

@Composable
fun SettingsScreen(vm: StoreViewModel, back: () -> Unit) {
    val context = LocalContext.current
    var auto by remember { mutableStateOf(Prefs.autoUpdate(context)) }
    var wifi by remember { mutableStateOf(Prefs.wifiOnly(context)) }
    val canInstall = Installer.canInstall(context)
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        IconButton(onClick = back, modifier = Modifier.padding(6.dp)) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
        Text("Settings", style = MaterialTheme.typography.headlineMedium, modifier = Modifier.padding(horizontal = 18.dp))
        Toggle("Update apps automatically", "On Android 12 and later, apps installed from Novrin Store update in the background.", auto) {
            auto = it; Prefs.setAutoUpdate(context, it)
        }
        Toggle("Only on Wi-Fi", "Check for and download updates on unmetered networks only.", wifi) {
            wifi = it; Prefs.setWifiOnly(context, it)
        }
        Panel("Install permission") {
            Text(if (canInstall) "Novrin Store is allowed to install apps." else "Not allowed yet. You'll be asked the first time you install an app.",
                style = MaterialTheme.typography.bodyMedium)
            if (!canInstall) OutlinedButton(onClick = { context.startActivity(Installer.permissionIntent(context)) },
                modifier = Modifier.padding(top = 10.dp)) { Text("Allow now") }
        }
        Panel("About") {
            Info("Version", "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
            val ui by vm.ui.collectAsState()
            val self = ui.catalog?.apps?.firstOrNull { it.id == "novrin-store" }
            val latest = self?.android
            Info("Latest", when {
                latest == null -> "—"
                (latest.versionCode ?: 0) > BuildConfig.VERSION_CODE -> "${latest.versionName} available"
                else -> "You're up to date"
            })
            if (self != null && latest != null && (latest.versionCode ?: 0) > BuildConfig.VERSION_CODE)
                GradientButton("Update Novrin Store", Modifier.padding(top = 10.dp)) { vm.install(self) }
            Info("Made by", "BJTM Technologies")
            Info("Catalog", BuildConfig.CATALOG_URL)
            OutlinedButton(onClick = { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(vm.repo.baseUrl))) },
                modifier = Modifier.padding(top = 10.dp)) { Text("Open the website") }
        }
    }
}

@Composable
private fun Toggle(title: String, sub: String, value: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().clickable { onChange(!value) }.padding(horizontal = 18.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.titleMedium)
            Text(sub, color = Novrin.Muted, style = MaterialTheme.typography.labelSmall)
        }
        Switch(checked = value, onCheckedChange = onChange)
    }
}
