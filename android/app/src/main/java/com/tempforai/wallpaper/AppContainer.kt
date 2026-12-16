package com.tempforai.wallpaper

import android.content.Context
import com.tempforai.wallpaper.billing.BillingManager
import com.tempforai.wallpaper.billing.MockPaymentGateway
import com.tempforai.wallpaper.billing.PaymentGateway
import com.tempforai.wallpaper.data.api.ApiClient
import com.tempforai.wallpaper.data.api.InMemoryTokenStore
import com.tempforai.wallpaper.data.local.AppPreferences
import com.tempforai.wallpaper.data.local.PersistentTokenStore
import com.tempforai.wallpaper.data.local.SessionManager
import com.tempforai.wallpaper.data.mock.MockWallpaperRepository
import com.tempforai.wallpaper.data.model.StoreProducts
import com.tempforai.wallpaper.data.repo.RemoteWallpaperRepository
import com.tempforai.wallpaper.data.repo.WallpaperRepository
import com.tempforai.wallpaper.data.upload.MediaInspector
import com.tempforai.wallpaper.wallpaper.AssetFetcher
import com.tempforai.wallpaper.wallpaper.GallerySaver
import com.tempforai.wallpaper.wallpaper.WallpaperApplier
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient

/**
 * Manual dependency container (no Hilt). The repository is swapped at runtime when the user
 * changes the server URL in Settings: blank URL → [MockWallpaperRepository] ("演示数据").
 */
class AppContainer(context: Context) {

    val appContext: Context = context.applicationContext
    val appScope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    val preferences = AppPreferences(appContext)
    val tokenStore = PersistentTokenStore(preferences, appScope)
    val session = SessionManager(tokenStore)

    private val baseHttpClient: OkHttpClient = OkHttpClient()

    private val mockRepository: MockWallpaperRepository by lazy { MockWallpaperRepository(tokenStore) }

    @Volatile
    private var apiClient: ApiClient? = null

    @Volatile
    var repository: WallpaperRepository = mockRepository
        private set

    private val _ready = MutableStateFlow(false)
    /** False until preferences are loaded; the UI shows nothing before that. */
    val ready: StateFlow<Boolean> = _ready.asStateFlow()

    private val _serverUrl = MutableStateFlow<String?>(null)
    val serverUrl: StateFlow<String?> = _serverUrl.asStateFlow()

    private val _isMock = MutableStateFlow(true)
    val isMock: StateFlow<Boolean> = _isMock.asStateFlow()

    val assetFetcher: AssetFetcher by lazy {
        AssetFetcher(appContext) { apiClient?.plainClient ?: baseHttpClient }
    }
    val wallpaperApplier: WallpaperApplier by lazy { WallpaperApplier(appContext, assetFetcher) }
    val gallerySaver: GallerySaver by lazy { GallerySaver(appContext, assetFetcher) }
    val mediaInspector: MediaInspector by lazy { MediaInspector(appContext) }

    private val billingManager: BillingManager by lazy {
        BillingManager(appContext, { repository }, session, appScope)
    }
    private val mockPaymentGateway: MockPaymentGateway by lazy {
        MockPaymentGateway({ repository }, session)
    }

    /** Play Billing for real servers; the mock store in demo mode or when the server says so. */
    fun paymentGateway(products: StoreProducts?): PaymentGateway =
        if (repository.isMock || products?.mockEnabled == true) mockPaymentGateway else billingManager

    fun start() {
        appScope.launch {
            val snapshot = preferences.load()
            tokenStore.restore(snapshot.accessToken, snapshot.refreshToken)
            session.syncFromTokens()
            configure(snapshot.serverUrl)
            _ready.value = true
            refreshMe()
            if (!repository.isMock && session.isLoggedIn) {
                runCatching { billingManager.syncUnfinished() }
            }
        }
    }

    private fun configure(url: String?) {
        val normalized = url?.trim()?.takeIf { it.isNotEmpty() && ApiClient.isValidServerUrl(it) }
        if (normalized == null) {
            apiClient = null
            repository = mockRepository
        } else {
            val client = ApiClient(
                serverUrl = normalized,
                tokenStore = tokenStore,
                onSessionExpired = { session.onExpired() },
                onTokensRefreshed = { auth -> session.updateMe(auth.user) },
                baseClient = baseHttpClient,
                enableLogging = BuildConfig.DEBUG,
            )
            apiClient = client
            repository = RemoteWallpaperRepository(client)
        }
        _serverUrl.value = normalized
        _isMock.value = repository.isMock
    }

    /** Switches backend. Tokens belong to a server, so the session is cleared. */
    suspend fun changeServer(url: String?) {
        val normalized = url?.trim()?.takeIf { it.isNotEmpty() }
        preferences.setServerUrl(normalized)
        session.clear()
        configure(normalized)
    }

    /** Tests a server URL without switching to it. */
    suspend fun testServer(url: String): Boolean {
        val probe = ApiClient(url, InMemoryTokenStore(), onSessionExpired = {}, baseClient = baseHttpClient)
        return RemoteWallpaperRepository(probe).healthCheck()
    }

    fun refreshMe() {
        if (!session.isLoggedIn) return
        appScope.launch {
            runCatching { repository.me() }.onSuccess { session.updateMe(it) }
        }
    }

    suspend fun logout() {
        val refresh = tokenStore.refreshToken
        if (!refresh.isNullOrEmpty()) runCatching { repository.logout(refresh) }
        session.clear()
    }

    suspend fun restorePurchases(): Int = paymentGateway(null).restore()
}
