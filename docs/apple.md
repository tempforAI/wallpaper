# Apple clients (macOS + iOS)

Everything lives in `apple/`:

```
apple/
├── project.yml                 XcodeGen spec (apps + hostless unit-test bundles)
├── Config/                     Info.plist / entitlements written by `xcodegen generate`
├── StoreKit/Products.storekit  local StoreKit config (tier1–3 consumables, monthly/yearly subscriptions)
├── WallpaperKit/               Swift package shared by both apps (macOS 14, iOS 17)
│   ├── Sources/WallpaperKit/
│   │   ├── Models/             API models (snake_case JSON, lenient decoding)
│   │   ├── Networking/         APIClient (+ token refresh), APIError, Keychain token store, uploads
│   │   ├── Services/           WallpaperService protocol, Remote + Mock implementations, demo data
│   │   ├── Session/ Store/ Downloads/   SessionStore, PurchaseManager (StoreKit 2), DownloadManager
│   │   ├── Media/              ImageLoader (cache), MediaProcessor (upload prep), mock:// media
│   │   └── ViewModels/         Feed, search, detail, comments, login, upload, profile…
│   └── Tests/WallpaperKitTests/
├── App/
│   ├── Shared/                 SwiftUI screens used by both apps + Localizable.xcstrings
│   ├── macOS/                  App, sidebar UI, menu bar, desktop wallpaper engine
│   └── iOS/                    App, tabs, Photos saving, Live Photo builder, wallpaper guide
└── AppTests/{macOS,iOS}/       Unit tests for platform-only code
```

## Building

Requirements: Xcode 16 (Swift 6 compiler, Swift 5 language mode), XcodeGen.

```sh
cd apple/WallpaperKit && swift test          # package tests, no Xcode project needed
cd apple && brew install xcodegen && xcodegen generate
open Wallpaper.xcodeproj
```

Schemes: `WallpaperMac` (bundle id `com.tempforai.wallpaper.mac`) and `WallpaperiOS`
(`com.tempforai.wallpaper`). `DEVELOPMENT_TEAM` is empty and signing is Automatic: pick
your team in Xcode to run on a device. CI builds with `CODE_SIGNING_ALLOWED=NO`.

The test bundles are *hostless*: each compiles the few pure app files it covers
(`DesktopState.swift`, `ScreenGeometry.swift`, `LivePhotoBuilder.swift`) and links
WallpaperKit, so no app is launched and nothing needs signing.

The run action uses `StoreKit/Products.storekit`, so purchases work in the simulator and
on macOS without App Store Connect.

## Demo mode vs. a real server

With no server URL the apps use `MockWallpaperService`: 24 wallpapers across 自然 / 城市 /
动漫 / 抽象 / 极简 / 太空 / 动物 / 游戏, generated offline through `mock://gradient/…` and
`mock://video/…` URLs (CoreGraphics gradients and H.264 loops rendered on device).
A 演示数据 badge is shown. Demo sign-in: any phone number with code `123456`, or any
email with a password of 8+ characters. Demo purchases go through the mock rules
(membership or single-wallpaper ownership) and cost nothing.

Settings › 服务器 takes the server origin (`https://api.example.com`, `/v1` is optional),
can test it with `GET /healthz`, and switches the whole app to `RemoteWallpaperService`.
Plain `http://` only works for local-network addresses (ATS `NSAllowsLocalNetworking`).
Tokens are stored per server in the Keychain.

## Networking

`APIClient` follows `docs/api.md`: `/v1/...` paths, snake_case JSON, errors decoded from
`{"error":{"code","message"}}` and shown in Chinese, pages as `{"items","next_cursor"}`.
On a 401 it refreshes once (`POST /v1/auth/refresh`, concurrent 401s share one refresh) and
retries; a rejected refresh token signs the user out, a network failure does not.

## Purchases

StoreKit 2 with `appAccountToken` = user id. The transaction's `jwsRepresentation` goes to
`POST /v1/purchases/apple` and the transaction is finished only after the server accepts
it. Unfinished transactions and `Transaction.updates` are retried on launch; 恢复购买 runs
`AppStore.sync()` and re-submits current entitlements. When the server reports
`mock_enabled` and StoreKit has no product, the app uses `POST /v1/purchases/mock` with
`product_id` set to the **Apple product id**.

Product ids: `com.tempforai.wallpaper.tier1|tier2|tier3` (consumable, one per paid
wallpaper) and `com.tempforai.wallpaper.member.monthly|yearly` (auto-renewable, one group).

## macOS specifics

* Still and dynamic HEIC wallpapers: `NSWorkspace.setDesktopImageURL(_:for:options:)`, for
  all screens or one chosen display.
* Live wallpapers: one borderless window per screen at `CGWindowLevelForKey(.desktopWindow)`,
  `[.canJoinAllSpaces, .stationary, .ignoresCycle]`, click-through, `AVPlayerLayer` +
  `AVPlayerLooper`, muted. The poster also becomes the desktop picture. Playback pauses
  when the user pauses it, on battery (optional, polled every 20 s), in Low Power Mode and
  when every wallpaper window is occluded. Windows are rebuilt on
  `didChangeScreenParametersNotification` and after wake; the state is saved to
  Application Support and restored at launch.
* Menu bar: next wallpaper from 我的收藏, pause/stop video, open the app, settings, quit.
  Closing the main window keeps the app running in the menu bar.
* 登录时启动 uses `SMAppService.mainApp`.
* Sandbox entitlements: app-sandbox, network.client, files.user-selected.read-only,
  Sign in with Apple.

## iOS specifics

* Tabs 首页 / 分类 / 发布 / 我的; search from the 首页 toolbar.
* Save to Photos with add-only access: still images, videos, and Live Photos. The Live
  Photo builder takes a key frame from the middle of the clip (JPEG with the asset
  identifier at MakerApple key `17`) and remuxes the clip to `.mov` with
  `com.apple.quicktime.content.identifier` plus a timed `still-image-time` metadata track,
  then adds both with `PHAssetCreationRequest` (`.photo` + `.pairedVideo`).
* iOS cannot set the wallpaper for the user; 如何设为壁纸 explains the Settings steps.

## Localization

The UI is written in Simplified Chinese (development language `zh-Hans`).
`App/Shared/Resources/Localizable.xcstrings` holds English translations and
`InfoPlist.xcstrings` translates the app name and permission prompts. Xcode adds new
strings to the catalog when it builds.

## Known gaps

* No app icon or asset catalog yet (`ASSETCATALOG_COMPILER_APPICON_NAME` is empty).
* Sign in with Apple needs a signed build with the capability enabled for your team.
* The 用户协议 / 隐私政策 links are plain text until their URLs exist.
