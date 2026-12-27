# D-OBS Controller — Mobile-First OBS Studio PWA

A full-featured mobile controller for **OBS Studio 28+** built with an authentic OBS **Yami dark theme**, LAN auto-detection, Studio Mode, audio mixer with live VU meters, and seamless image/video uploading from your phone.

## Features

- **Authentic OBS-Style Mobile UI (PWA)**: Installable on Android & iOS via *Add to Home Screen*. Responsive multi-dock layout on tablets & desktops mirrors OBS Studio.
- **Auto-Detect OBS Servers on Your Network**: The zero-dependency companion server runs parallel **mDNS (`_obs_websocket._tcp.local.`)** discovery, `/24` LAN TCP port `4455` scanning, and real **OBS WebSocket v5 Hello** handshakes (reports OBS version, latency, and password lock status).
- **Direct Phone Image & Video Uploads**:
  - **Native PC Local File**: Saves uploaded images/videos to `./media/` and adds them to OBS as native `image_source` / `ffmpeg_source` (`is_local_file: true`).
  - **Zero-Setup HTTP Streaming**: Serves every uploaded file with `Accept-Ranges: bytes` (206 Partial Content) so OBS can stream videos/images over HTTP with smooth seeking.
  - **Media Library**: Preview, reuse, or delete uploaded assets anytime.
- **Full Remote Control (OBS WebSocket v5)**:
  - **Scenes**: List & Stream-Deck-style grid view, create, rename, delete, send to Preview/Program.
  - **Sources**: Layer reordering, visibility/lock toggles, duplicate/remove, Transform editor (position, scale, rotation, crop), Filters manager (Color Correction, Chroma Key, Sharpen, Noise Suppression, Compressor, Limiter, Gain), plus add Text, Browser, Color, Image, and Media sources.
  - **Studio Mode**: Dual Preview & Program monitors, Cut/Transition buttons, transition picker, duration control, and manual **T-Bar fader**.
  - **Audio Mixer**: Live dB VU meters, tactile volume faders, mute/unmute all, and advanced Audio Properties (Sync Offset, L/R Balance, Monitoring Mode, Tracks 1–6).
  - **Media Controls**: Play/Pause, Restart, Stop, and scrub seek bar for all `ffmpeg_source` / `vlc_source` items.
  - **Broadcast Controls**: Streaming, Recording (+ Pause/Resume & Split File), Virtual Camera, Replay Buffer (+ Save Replay), Profiles, Scene Collections, Quick Hotkeys, and live CPU/FPS/Dropped Frames/Bitrate telemetry.
- **Pure-JS SHA-256 Auth Fallback**: OBS WebSocket v5 password authentication works cleanly on mobile browsers over plain LAN HTTP (`http://192.168.x.x:8080`) where `crypto.subtle` is disabled.
- **Built-in Demo Studio Mode**: Explore and test every control immediately before connecting to a real OBS server.

## Quick Start (Zero Dependencies)

1. **Enable WebSocket in OBS Studio**
   Open OBS Studio → **Tools** → **WebSocket Server Settings** → check **Enable WebSocket server** (default port `4455`). Note your password if authentication is enabled.

2. **Start the Companion Server (Node.js 18+)**
   ```bash
   cd D-OBS-Controller
   node server.js
   ```
   The terminal will display your **Phone URL** (e.g. `http://192.168.1.50:8080`).

3. **Open on Your Mobile Phone**
   Connect your phone to the same Wi-Fi network, open the printed Phone URL in Chrome or Safari, and tap **Add to Home Screen** to install it like a native app.

4. **Auto-Detect & Connect**
   Tap **Connect** in the top bar → **Scan LAN** → pick your OBS PC → enter the WebSocket password if locked → enjoy full control!

### Optional: Standalone Python 3 Media Helper

If you host the `public/` folder elsewhere or prefer Python 3 on your OBS PC:
```bash
python3 obs-media-helper.py --port 8081 --media-dir ./obs_media
```
Then enter `http://<pc-ip>:8081` under **Controls → Settings → Custom Media Helper URL**.

## Environment Variables (`server.js`)

| Variable | Default | Description |
| --- | --- | --- |
| `PORT` | `8080` | HTTP server port |
| `HOST` | `0.0.0.0` | Bind interface |
| `OBS_PORT` | `4455` | Default OBS WebSocket port |
| `MEDIA_DIR` | `./media` | Folder where phone uploads are stored |
