package br.com.truckbox.multimedia.next.data

import android.content.Context
import androidx.core.content.edit
import br.com.truckbox.multimedia.next.domain.*

/** Preferências locais de apresentação e conexão. */
class PreferencesStore(context: Context) {
    private val store = context.getSharedPreferences("multimedia_next_local_v1",Context.MODE_PRIVATE)
    private val cartography = context.getSharedPreferences("multimedia_next_cartography_v1",Context.MODE_PRIVATE)
    fun read() = LocalPreferences(
        appearance = runCatching { Appearance.valueOf(store.getString("appearance",Appearance.AUTO.name)!!) }.getOrDefault(Appearance.AUTO),
        coreHost = store.getString("core_host","truckbox.local").takeIf { it != null && validCoreHost(it) } ?: "truckbox.local",
        mapStyles = MapStyles(
            day = cartography.getString("map_day", null)?.takeIf(::validMapStyle) ?: MapStyles.DEFAULT_DAY,
            night = cartography.getString("map_night", null)?.takeIf(::validMapStyle) ?: MapStyles.DEFAULT_NIGHT,
        ),
        cartographyEnabled = cartography.getBoolean("cartography_enabled", true),
    )
    fun save(preferences: LocalPreferences) {
        require(validCoreHost(preferences.coreHost))
        require(validMapStyle(preferences.mapStyles.day) && validMapStyle(preferences.mapStyles.night))
        store.edit {
            putString("appearance",preferences.appearance.name)
            putString("core_host",preferences.coreHost)
        }
        cartography.edit {
            putString("map_day", preferences.mapStyles.day)
            putString("map_night", preferences.mapStyles.night)
            putBoolean("cartography_enabled", preferences.cartographyEnabled)
        }
    }
}
