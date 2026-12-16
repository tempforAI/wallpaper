# Wallpaper / 壁纸社区

A wallpaper community app for macOS, iOS and Android with a self-hosted backend.
一个壁纸社区 App：Mac、iOS、安卓三端，加一套自建后端。

| Folder | What | Docs |
|---|---|---|
| `backend/` | Go + PostgreSQL + S3-compatible storage API, admin console at `/admin` | [docs/backend.md](docs/backend.md) |
| `deploy/` | Docker Compose: Postgres, MinIO, API, demo seed | [docs/backend.md](docs/backend.md) |
| `apple/` | `WallpaperKit` Swift package + macOS and iOS SwiftUI apps (XcodeGen) | [docs/apple.md](docs/apple.md) |
| `android/` | Kotlin + Jetpack Compose app | [docs/android.md](docs/android.md) |
| `docs/api.md` | The API contract every client follows | [docs/api.md](docs/api.md) |

## Quick start / 快速开始

```bash
# Backend with demo data
cd deploy && docker compose up -d --build
docker compose --profile seed run --rm seed
# API: http://localhost:8080   Admin: http://localhost:8080/admin
```

- macOS / iOS: `brew install xcodegen && cd apple && xcodegen && open Wallpaper.xcodeproj`
- Android: open `android/` in Android Studio, or `cd android && ./gradlew assembleDebug`

All clients run on built-in demo data (演示数据) until a server URL is entered in Settings.

## CI

GitHub Actions builds and tests each part: `backend.yml` (Go tests against Postgres, Docker image),
`apple.yml` (Swift package tests, macOS and iOS app builds and tests), `android.yml` (build, unit tests, lint).

## What needs your own accounts / 需要你自己的账号

- Signing and release: Apple Developer Program and Google Play Console.
- In-app products: create the product ids listed in `docs/api.md` in App Store Connect and Play Console.
- SMS: Aliyun or Twilio credentials (`SMS_PROVIDER`); until then codes are printed in the server log.
- Production hosting: any server that runs Docker, plus S3-compatible storage (MinIO, Aliyun OSS, R2, S3).
