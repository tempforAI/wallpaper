# Android client

Kotlin + Jetpack Compose (Material 3) client for the API in [`api.md`](api.md). Single Gradle module
in `android/app`, package `com.tempforai.wallpaper`, minSdk 26, target/compileSdk 35.

## Structure

```
android/
  gradle/libs.versions.toml      version catalog (all library versions)
  app/src/main/java/com/tempforai/wallpaper/
    AppContainer.kt              manual DI: preferences, session, repository, billing, wallpaper helpers
    WallpaperApp.kt / MainActivity.kt
    data/api/                    Retrofit API, kotlinx.serialization Json, ApiException, auth interceptor + 401 refresh
    data/model/                  @Serializable models mirroring api.md (snake_case via @SerialName)
    data/repo/                   WallpaperRepository interface + RemoteWallpaperRepository
    data/mock/                   MockWallpaperRepository (24 wallpapers, 8 categories), offline gradient images
    data/paging/                 cursor Paginator ({"items","next_cursor"})
    data/local/                  DataStore preferences, token store, SessionManager
    data/upload/                 media inspection (size/dimensions/duration/thumbnail) and streaming upload bodies
    billing/                     PaymentGateway, BillingManager (Play Billing 7), MockPaymentGateway, PriceFormatter
    wallpaper/                   apply static/live wallpaper, VideoLiveWallpaperService, gallery saver, crop math
    ui/<feature>/                Compose screens + ViewModels (feed, detail, search, category, publish, auth,
                                 profile, store, settings), ui/theme, ui/components
  app/src/test/                  JVM unit tests (models, MockWebServer API, mock repo, feed paging, crop, prices)
```

## Build and run

Requirements: JDK 17 and the Android SDK (platform 35). From `android/`:

```
./gradlew assembleDebug            # app/build/outputs/apk/debug/app-debug.apk
./gradlew testDebugUnitTest lintDebug
./gradlew installDebug             # on a connected device/emulator
```

CI (`.github/workflows/android.yml`) runs `assembleDebug testDebugUnitTest lintDebug` on every change under
`android/` and uploads the APK plus test and lint reports.

## Backend URL and demo mode

The app starts in **demo mode** (badge "演示数据"): an in-memory repository with 24 sample wallpapers, generated
gradient images (`mock://` URLs, no network) and a mock store. Any 6-digit SMS code, any email with an 8+
character password signs in.

To use the real backend open **我的 → 设置 → 服务器**, enter the server root and tap 保存 (the app restarts its
UI and signs out, because tokens belong to a server). Leave it empty to go back to demo data.

- Emulator, backend on your machine: `http://10.0.2.2:8080`
- Physical device: an HTTPS URL (or use `adb reverse tcp:8080 tcp:8080` and `http://localhost:8080`)

A trailing `/` or `/v1` is accepted. Cleartext HTTP is only allowed for `10.0.2.2`, `localhost` and
`127.0.0.1` (`res/xml/network_security_config.xml`); everything else must be HTTPS.

Tokens are kept in Jetpack DataStore in the app's private storage. This is not encrypted at rest
(EncryptedSharedPreferences is deprecated); `allowBackup` is off and the DataStore folder is excluded
from cloud backup and device transfer, and the refresh token is revoked on logout. If you need encryption at rest, wrap the values with an Android
Keystore AES key in `AppPreferences`.

Sign in with Apple is not offered on Android; the API's Apple endpoints are only used by the Apple clients.

## Google Play billing

Create these products in Play Console (ids must match `google_product_id` in `GET /v1/store/products`):

| Type | Product id | Notes |
|---|---|---|
| Subscription | `member_monthly` | base plan with billing period P1M |
| Subscription | `member_yearly` | optional, P1Y (shown if the server lists it) |
| In-app (consumable) | `wallpaper_tier1`, `wallpaper_tier2`, `wallpaper_tier3` | price tiers for paid wallpapers |

Flow: the app launches the purchase with `obfuscatedAccountId = user id` (and `obfuscatedProfileId = wallpaper
id` for tiers), sends the token to `POST /v1/purchases/google`, and only after a 200 consumes the tier product
or acknowledges the subscription. Unfinished purchases are retried on start; 设置/购买记录 → 恢复购买 re-syncs
everything owned. Prices shown come from Play (`ProductDetails`); the server's `amount_cents` is used in demo mode.

When the server reports `mock_enabled: true` (development), the app uses `POST /v1/purchases/mock` with the
Google product id instead of Play Billing.

Server side: configure Real-time developer notifications (Play Console → Monetization setup) to a Pub/Sub topic
whose push subscription targets `POST /v1/webhooks/google` (see `backend.md`), so renewals, refunds and
cancellations reach the backend.

Testing real billing requires the app to be uploaded to an internal testing track with license testers.

## Wallpapers

- Static: the full asset is downloaded, center-cropped to the screen's aspect ratio and set with
  `WallpaperManager.setBitmap(bitmap, null, true, FLAG_SYSTEM | FLAG_LOCK)` (home, lock or both).
- Live: the video is downloaded to private storage and played by `VideoLiveWallpaperService` (muted, looping).
  The first time, the system live-wallpaper picker opens (`ACTION_CHANGE_LIVE_WALLPAPER`); later the running
  service reloads the new file.
- Dynamic (macOS HEIC): the preview image is used as a static wallpaper.
- Save to gallery uses MediaStore (`Pictures/Wallpaper`, `Movies/Wallpaper`); Android 8–9 ask for storage permission.

## Release signing

1. Create a keystore: `keytool -genkeypair -v -keystore wallpaper-release.jks -alias wallpaper -keyalg RSA -keysize 4096 -validity 10000`
2. Keep it out of git. Add to `~/.gradle/gradle.properties` (or CI secrets as env vars):
   `WALLPAPER_STORE_FILE`, `WALLPAPER_STORE_PASSWORD`, `WALLPAPER_KEY_ALIAS`, `WALLPAPER_KEY_PASSWORD`.
3. Add a `signingConfigs { create("release") { ... } }` block in `app/build.gradle.kts` reading those properties
   and set `signingConfig = signingConfigs.getByName("release")` in the `release` build type.
4. `./gradlew bundleRelease` and upload `app/build/outputs/bundle/release/app-release.aab`, enrolling in Play App
   Signing. Bump `versionCode`/`versionName` in `app/build.gradle.kts` for every upload.
