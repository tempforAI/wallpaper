package com.tempforai.wallpaper.data.local

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.emptyPreferences
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import java.io.IOException
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.first

private val Context.settingsDataStore: DataStore<Preferences> by preferencesDataStore(name = "settings")

/**
 * Small persisted settings: server URL and auth tokens.
 *
 * Tradeoff: tokens are stored in the app-private DataStore file (sandboxed, excluded from
 * backups) rather than encrypted with the Keystore. EncryptedSharedPreferences is deprecated
 * and Keystore-backed encryption adds failure modes (key invalidation after restore). Refresh
 * tokens are revocable server-side via /v1/auth/logout.
 */
class AppPreferences(context: Context) {

    private val store: DataStore<Preferences> = context.applicationContext.settingsDataStore

    data class Snapshot(
        val serverUrl: String?,
        val accessToken: String?,
        val refreshToken: String?,
    )

    suspend fun load(): Snapshot {
        val prefs = store.data
            .catch { e -> if (e is IOException) emit(emptyPreferences()) else throw e }
            .first()
        return Snapshot(
            serverUrl = prefs[SERVER_URL]?.takeIf { it.isNotBlank() },
            accessToken = prefs[ACCESS_TOKEN]?.takeIf { it.isNotBlank() },
            refreshToken = prefs[REFRESH_TOKEN]?.takeIf { it.isNotBlank() },
        )
    }

    suspend fun setServerUrl(url: String?) {
        store.edit { prefs ->
            if (url.isNullOrBlank()) prefs.remove(SERVER_URL) else prefs[SERVER_URL] = url
        }
    }

    suspend fun saveTokens(accessToken: String?, refreshToken: String?) {
        store.edit { prefs ->
            if (accessToken.isNullOrEmpty()) prefs.remove(ACCESS_TOKEN) else prefs[ACCESS_TOKEN] = accessToken
            if (refreshToken.isNullOrEmpty()) prefs.remove(REFRESH_TOKEN) else prefs[REFRESH_TOKEN] = refreshToken
        }
    }

    private companion object {
        val SERVER_URL = stringPreferencesKey("server_url")
        val ACCESS_TOKEN = stringPreferencesKey("access_token")
        val REFRESH_TOKEN = stringPreferencesKey("refresh_token")
    }
}
