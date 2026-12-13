package org.novrin.store.ui

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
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

    init { refresh() }

    fun refresh() {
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
