# BurnDrop

> **Burn a CD for a friend by touching phones head-to-head.**

BurnDrop (`com.burndrop.burndrop`) is a cross-platform (Android / Google Pixel & iOS) local-first music app built around the tactile ritual of **burning and trading CDs/mixtapes in person**. Your personal DRM-free album library is displayed as a CD shelf sorted **strictly alphabetically by artist (A → Z)**, paired with a clean secondary gapless audio player. Its hero feature is a **NameDrop-style head-to-head physical handoff**: touch the top edges of two phones together (or tap a Nearby Radar peer / scan a Burn Code QR) to lock on and beam an entire album—audio files, cover art, and CD-R burn provenance—over an authenticated, ChaCha20-Poly1305 encrypted, resumable local Wi-Fi transfer both on shared Wi-Fi and completely off-grid.

---

## Locked Tech Stack & Identifiers

| Layer | Choice |
| :--- | :--- |
| **App Identifiers** | Dart package `burndrop` · Android `applicationId` & iOS Bundle ID `com.burndrop.burndrop` |
| **App Framework & UI** | Flutter (Dart) with tactile jewel-case, metallic CD-R sheen, and 60/120fps laser-burn animations |
| **State & Routing** | `flutter_riverpod` + `go_router` |
| **Local Database** | `drift` (SQLite `schemaVersion: 2`) — `artists`, `albums` (`imported`/`burned_cd`/`custom`), `tracks`, `playlists`, `playlist_tracks`, `transfer_sessions`, `app_settings` |
| **Audio Playback** | `just_audio` + `audio_service` + `audio_session` (gapless album & playlist playback, MediaSession / Control Center) |
| **Audio Studio & DSP** | Custom Album Studio (external/spliced tracks only), Universal Album & Track/Filename Editor, Waveform Audio Splicer (Android `MediaCodec`/`MediaMuxer`, iOS `AVAssetReader`/`AVAssetWriter`, Dart WAV DSP: trim, split, cosine fade-in/out, dB gain + limiter, M4A/WAV) |
| **Metadata & Demo Audio** | `audio_metadata_reader` (ID3/MP4/Vorbis) + built-in **Load Sample Albums** pure-Dart WAV & PNG synthesizer |
| **Security & Transfer** | Ephemeral X25519 ECDH + HKDF-SHA256 + ChaCha20-Poly1305 AEAD, streaming SHA-256, resumable `.part` staging, `BURN1:` QR fallback |
| **Native Bridge** | `pigeon` type-safe Dart ↔ Kotlin / Swift platform plugin (`packages/burn_transport`) |
| **Android (Google Pixel)** | Kotlin: BLE GATT, `androidx.core.uwb` + RSSI/motion fallback, `NsdManager` `_cdburn._tcp`, `LocalOnlyHotspot` / `WifiP2pManager`, `connectedDevice` Foreground Service |
| **iOS** | Swift: `CoreBluetooth`, `NearbyInteraction` (iOS↔iOS UWB) + CoreMotion/RSSI fallback, `MultipeerConnectivity` byte-pipe, `Network` Bonjour, `NEHotspotConfigurationManager`, optional `#available(iOS 26.0, *)` `WiFiAware` |

---

## Quick Start (Google Pixel Test Flow)

1. Build & install on a connected Google Pixel via USB debugging:
   ```powershell
   .\scripts\install_pixel.ps1
   ```
   *(Or run `flutter build apk --debug` and install `build/app/outputs/flutter-apk/app-debug.apk` via `adb install -r`.)*
2. Open **BurnDrop** on the Pixel and tap **Load Sample Albums** on the empty CD Shelf to synthesize 4 playable WAV albums (`Analog Drift`, `Björkholm Trio`, `The Midnight Press` [CD-R], `Zero Signal`) with generated cover art in < 3 seconds.
3. Test A–Z spine scrubbing, toggle **Ignore leading "The"** in Settings, tap any track for gapless playback + lock-screen controls, and tap **Burn Copy** / **Receive CD** to test head-to-head lock-on, Nearby Radar, or Burn Code QR transfers.

---

## Documentation Index

| Document | Purpose |
| :--- | :--- |
| [Product Requirements Document](docs/PRD.md) | Vision, v1 vs. post-v1 scope, core journeys (including built-in Load Sample Albums), aesthetic direction, store compliance, and NFRs |
| [System & App Architecture](docs/ARCHITECTURE.md) | Flutter + Pigeon plugin architecture, Drift SQLite schema, `sort_key` & `content_fingerprint` formulas, atomic storage rules, audio subsystem, and Android Pixel / iOS permissions matrix |
| [Head-to-Head Transfer Protocol](docs/TRANSFER_PROTOCOL.md) | Locked BLE GATT UUIDs & fragmentation, hardware-realistic UWB/RSSI tiers, mDNS LAN detection, Pigeon byte-pipe, transcript-bound X25519 + ChaCha20-Poly1305 binary wire spec, resumability, and `BURN1:` QR format |
| [Implementation Roadmap](docs/ROADMAP.md) | Phased milestones (M0–M6), Google Pixel hardware verification matrix, and technical risks/mitigations |
| [Engineering Work Orders](docs/WORK_ORDERS.md) | Exact deliverables, file ownership, interface contracts, review gates, and acceptance criteria for all engineering tracks |
| [QA Sign-Off Report](docs/QA_REPORT.md) | Final verification report (`85/85` tests passing, `0` analyzer issues), APK SHA-256/size, manifest audit, and Google Pixel installation & walkthrough guide |

---

## Current Status

**Stage:** **v1.1.0 Implemented — Custom Albums, Playlists, Universal Metadata/Filename Editor & Audio Splicer**  
- **Static Analysis:** `flutter analyze` — **0 issues**
- **Automated Test Suite:** `flutter test` — **85 / 85 passed** (`core`/`import`/`player` 28, `transfer` 29, `ui` 23, `qa` 5)
- **Verified Debug APK:** `build/app/outputs/flutter-apk/app-debug.apk` (`187,888,501 bytes`, SHA-256 `e6b6e336bd386a4538ec0784981955791dfe1b8245634b8f67bb2750a54b771d`, `apksigner` v2 verified, `minSdk 26` / `targetSdk 35` / `compileSdk 36`)
- **Pixel Installer:** `.\scripts\install_pixel.ps1` (supports `-Logcat` and `-ClearData`) — see [docs/QA_REPORT.md](docs/QA_REPORT.md) for the complete Pixel testing walkthrough.
