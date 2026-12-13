package org.novrin.store

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Apps
import androidx.compose.material.icons.filled.SportsEsports
import androidx.compose.material.icons.filled.SystemUpdate
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.unit.dp
import androidx.navigation.NavHostController
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import org.novrin.store.install.Installer
import org.novrin.store.ui.Novrin
import org.novrin.store.ui.NovrinTheme
import org.novrin.store.ui.DetailScreen
import org.novrin.store.ui.HomeScreen
import org.novrin.store.ui.SettingsScreen
import org.novrin.store.ui.StoreViewModel
import org.novrin.store.ui.UpdatesScreen

class MainActivity : ComponentActivity() {
    private val vm: StoreViewModel by viewModels()
    private val pendingRoute = mutableStateOf<String?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        handle(intent)
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
        }
        setContent { NovrinTheme { StoreRoot(vm, pendingRoute.value) { pendingRoute.value = null } } }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handle(intent)
    }

    override fun onStart() { super.onStart(); NovrinStoreApplication.inForeground = true }
    override fun onStop() { super.onStop(); NovrinStoreApplication.inForeground = false }
    override fun onResume() {
        super.onResume()
        // Re-read installed versions (the user may have installed/uninstalled elsewhere).
        Installer.installedChanged.value += 1
        // Coming back to the store: pick up apps, versions and icons published meanwhile.
        vm.refreshIfStale()
    }

    private fun handle(i: Intent?) {
        val data = i?.data
        pendingRoute.value = when {
            data?.scheme == "novrin" && data.host == "app" -> data.pathSegments.firstOrNull()?.let { "app/$it" }
            i?.getStringExtra(EXTRA_TAB) == "updates" -> "updates"
            else -> pendingRoute.value
        }
    }

    companion object { const val EXTRA_TAB = "tab" }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun StoreRoot(vm: StoreViewModel, pending: String?, consumed: () -> Unit) {
    val nav = rememberNavController()
    val entry by nav.currentBackStackEntryAsState()
    val route = entry?.destination?.route
    val ui by vm.ui.collectAsState()
    val changed by Installer.installedChanged.collectAsState()
    val updateCount = remember(ui.catalog, changed) { vm.updates().size }

    LaunchedEffect(pending) {
        if (pending != null) { nav.navigate(pending); consumed() }
    }
    val topLevel = route in setOf("apps", "games", "updates")

    Scaffold(
        containerColor = Novrin.Bg,
        topBar = {
            if (topLevel) TopAppBar(
                title = {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Image(painterResource(R.mipmap.ic_launcher_foreground), null,
                            Modifier.size(34.dp).clip(RoundedCornerShape(9.dp)).background(Novrin.Surface2))
                        Spacer(Modifier.width(10.dp))
                        Text(buildAnnotatedString {
                            append("Novrin ")
                            withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append("Store") }
                        })
                    }
                },
                actions = { IconButton(onClick = { nav.navigate("settings") }) { Icon(Icons.Outlined.Settings, "Settings") } },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Novrin.Bg),
            )
        },
        bottomBar = {
            if (topLevel) NavigationBar(containerColor = Novrin.Surface, tonalElevation = 0.dp) {
                Tab(nav, route, "apps", "Apps") { Icon(Icons.Default.Apps, null) }
                Tab(nav, route, "games", "Games") { Icon(Icons.Default.SportsEsports, null) }
                Tab(nav, route, "updates", "Updates") {
                    BadgedBox(badge = { if (updateCount > 0) Badge { Text("$updateCount") } }) { Icon(Icons.Default.SystemUpdate, null) }
                }
            }
        },
    ) { pad ->
        NavHost(nav, startDestination = "apps", modifier = Modifier.padding(pad)) {
            composable("apps") { HomeScreen(vm, gamesOnly = false) { nav.navigate("app/$it") } }
            composable("games") { HomeScreen(vm, gamesOnly = true) { nav.navigate("app/$it") } }
            composable("updates") { UpdatesScreen(vm) { nav.navigate("app/$it") } }
            composable("settings") { SettingsScreen(vm) { nav.popBackStack() } }
            composable("app/{id}") { e -> DetailScreen(e.arguments?.getString("id").orEmpty(), vm) { nav.popBackStack() } }
        }
    }
}

@Composable
private fun androidx.compose.foundation.layout.RowScope.Tab(
    nav: NavHostController, current: String?, route: String, label: String, icon: @Composable () -> Unit,
) = NavigationBarItem(
    selected = current == route,
    onClick = { if (current != route) nav.navigate(route) { popUpTo("apps"); launchSingleTop = true } },
    icon = icon, label = { Text(label) },
    colors = NavigationBarItemDefaults.colors(indicatorColor = Novrin.AccentSoft, selectedIconColor = Novrin.Accent, selectedTextColor = Novrin.Accent),
)
