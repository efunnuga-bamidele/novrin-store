package org.novrin.store.ui

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import org.novrin.store.NovrinStoreApplication
import org.novrin.store.data.Catalog
import org.novrin.store.data.CatalogRepository
import org.novrin.store.data.StoreApp
import org.novrin.store.install.DeviceStatus
import org.novrin.store.install.Installer

data class UiState(
    val catalog: Catalog? = null,
    val loading: Boolean = true,
    val error: String? = null,
)

class StoreViewModel(app: Application) : AndroidViewModel(app) {
    val repo = CatalogRepository(app)
    private val _ui = MutableStateFlow(UiState(catalog = repo.cached(), loading = true))
    val ui: StateFlow<UiState> = _ui

    private var lastRefresh = 0L

    init {
        refresh()
        // While the store is on screen, look for new apps, versions and icons every 5 minutes.
        viewModelScope.launch {
            while (true) {
                delay(5 * 60_000L)
                if (NovrinStoreApplication.inForeground) refreshIfStale()
            }
        }
    }

    /** Re-checks the store unless it was checked in the last 30 seconds (for returning to the app). */
    fun refreshIfStale() {
        if (System.currentTimeMillis() - lastRefresh >= 30_000L && !_ui.value.loading) refresh()
    }

    fun refresh() {
        lastRefresh = System.currentTimeMillis()
        _ui.value = _ui.value.copy(loading = true, error = null)
        viewModelScope.launch {
            _ui.value = try {
                UiState(catalog = repo.refresh(), loading = false)
            } catch (e: Exception) {
                _ui.value.copy(loading = false, error = e.message ?: "Couldn't reach the store")
            }
        }
    }

    fun app(id: String): StoreApp? = _ui.value.catalog?.apps?.firstOrNull { it.id == id }

    fun status(app: StoreApp): DeviceStatus = Installer.status(getApplication(), app)

    fun install(app: StoreApp) {
        viewModelScope.launch { runCatching { Installer.install(getApplication(), app) } }
    }

    fun updates(): List<StoreApp> =
        _ui.value.catalog?.apps.orEmpty().filter { status(it) is DeviceStatus.UpdateAvailable }
}
