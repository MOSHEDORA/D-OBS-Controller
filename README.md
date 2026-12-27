# D-OBS Controller

A full-featured **native mobile app (Flutter — Android & iOS)** for controlling **OBS Studio 28+** directly over your Wi-Fi network — with **zero browser mixed-content restrictions**, **zero cloud servers**, and an authentic OBS **Yami dark theme**.

> Also includes the original browser-based PWA (`public/`), zero-dependency Node.js companion server (`server.js`), and standalone Python 3 PC helper (`obs-media-helper.py`).

## Why the Native Mobile App (`mobile/`)?

Unlike a web app hosted on Vercel or Render, the **D-OBS Controller** native Flutter app runs directly on your phone:
- **Strict Wi-Fi LAN Only (Zero Internet, Zero Lag)** — on Android, binds the app process directly to `TRANSPORT_WIFI` (`ConnectivityManager.bindProcessToNetwork`) so even **offline Wi-Fi routers/hotspots with zero internet** carry OBS traffic at full speed (never cellular/4G/5G!). Disables WebSocket zlib deflate overhead, uses per-channel `ValueNotifier` + `RepaintBoundary` 60fps VU meters, throttles faders/T-BAR, pauses preview polling in the background, and includes a **Turbo Remote (Preview Off)** mode.
- **Mobile Camera as OBS Camera Source** — native Android **Camera2 → MJPEG** HTTP streamer (`http://<phone-ip>:<port>/camera.mjpg`) with Front/Back switch, Torch, 360p/720p/1080p, 15/24/30 FPS, 0/90/180/270° rotation, live in-app preview, and one-tap **Add to OBS Scene** (low-latency Media Source or Browser Source) — zero internet, zero PC plugins!
- **Direct OBS WebSocket v5 (`ws://<pc-ip>:4455`)** — zero HTTPS/mixed-content blocks, full SHA-256 auth, strict private LAN IP guard.
- **Native Wi-Fi LAN Auto-Detection** — fast 64-way parallel scan of your phone's real Wi-Fi `/24` subnet on port `4455` + OBS WebSocket v5 Hello handshake.
- **Built-in Embedded Phone HTTP Media Server (`dart:io HttpServer`)** — pick any photo, video, or audio file from your phone and stream it straight to stock OBS Studio over Wi-Fi with HTTP Range (`206 Partial Content`) seeking — **no companion software required on the PC**.
- **Optional PC Helper Upload** — connect `obs-media-helper.py` or `server.js` if you want picked files saved permanently to your OBS PC's hard drive as native `image_source` / `ffmpeg_source` local files.

## Features

- **Authentic OBS-Style Yami Dark Theme** with Program monitor and dual **Studio Mode** (Preview green + Program red + Cut / Transition / T-Bar slider).
- **Scenes (Full Editor)**: List & grid view, create, **edit** (rename, duplicate with all sources, per-scene transition override, scene filters, laptop projector, send to Preview/Program, delete with confirm).
- **Sources (4-Tab Desktop Editor)**: Explicit **Edit** button on every row opening **Props** (rename, tailored Text/Image/Media/Browser/Color editors, browser cache refresh, Raw JSON editor for any OBS source), **Transform** (Pos/Scale/Rot, Crop T/B/L/R, Bounding Box, Blending Mode, Fit/Stretch/Center/Flip H/Flip V/Rotate 90°/Reset presets), **Filters** (15+ video/audio filters, add/edit JSON/rename/toggle/reorder/delete), and **Actions** (Move Top/Bottom, Duplicate, Copy to Another Scene, Laptop Projector, Remove).
- **Audio Mixer**: Live 60fps `ValueNotifier` dB VU meters, throttled faders, mute/unmute all, per-channel **Audio Filters**, and advanced Audio Properties (Monitoring Mode, Sync Offset ms, L/R Balance, Tracks 1–6).
- **Media Controls**: Play/Pause, Restart, Stop, and scrub seek bar for all `ffmpeg_source` / `vlc_source` items + live Phone Media Library.
- **Full Desktop OBS Tools (`Controls`)**: Video & Canvas Settings (1080p60/30, 720p60, Vertical 9:16, 1440p60, custom W×H & FPS), Stream Service & Recording Folder (RTMP URL, masked Stream Key, Record Dir), Full Stats & Diagnostics (CPU, RAM, Disk, Render ms, Missed/Dropped Frames, Congestion), Split Rec File, Add Chapter Marker, Save Screenshot to PC, Multiview/Program Laptop Projectors, Create/Switch Profiles & Scene Collections, and Searchable **All Hotkeys**.
- **Built-in Demo Studio Mode**: Try every single desktop feature offline before connecting to a real OBS PC.

## Build & Run the Mobile App (`mobile/`)

```bash
cd D-OBS-Controller/mobile
flutter pub get
flutter build apk --release
```

Install the generated APK on your Android device:
```
mobile/build/app/outputs/flutter-apk/app-release.apk
```

For iOS, open `mobile/ios/Runner.xcworkspace` in Xcode on macOS, select your signing team, and run.

### Enabling OBS WebSocket v5
In OBS Studio → **Tools** → **WebSocket Server Settings** → check **Enable WebSocket server** (default port `4455`). Note your password if authentication is enabled.

### Optional PC Media Helper (for saving files permanently to PC disk)
```bash
python3 obs-media-helper.py --port 8081 --media-dir ./obs_media
```
Then enter `http://<pc-ip>:8081` under **Controls → Settings → Optional PC Helper URL**.

## Repository Layout

| Path | Description |
| --- | --- |
| `mobile/` | Native Flutter mobile app (Android & iOS) — **recommended** |
| `mobile/lib/services/obs_client.dart` | Native OBS WebSocket v5.x client + SHA-256 auth |
| `mobile/lib/services/lan_discovery.dart` | Native Wi-Fi `/24` LAN scanner + WS Hello probe |
| `mobile/lib/services/phone_media_server.dart` | Embedded phone HTTP media server with Range `206` support |
| `public/` | Original mobile-first web PWA |
| `server.js` | Zero-dependency Node.js LAN server for the web PWA |
| `obs-media-helper.py` | Optional standalone Python 3 media upload helper |
