# Implementation Roadmap

**Project:** BurnDrop (`com.burndrop.burndrop`)  
**Target:** v1 Cross-Platform Release (Google Pixel Android Primary Verification Target & iOS 15+)  
**Document Version:** 1.2 (v1 M0–M6 Implemented & QA-Verified — Ready for Physical Pixel Testing)

---

## 1. Phased Implementation Plan (M0–M6) — All v1 Milestones Complete

### M0 — Project Scaffold & Toolchain *(Complete — Gate G2/G3)*
- Identifiers locked: Dart package `burndrop`, Android `applicationId` & iOS Bundle ID `com.burndrop.burndrop`, native Pigeon plugin `packages/burn_transport`.
- Initialize Flutter workspace (`flutter create --org com.burndrop --project-name burndrop --platforms android,ios .`) preserving `README.md` and `docs/`.
- Configure `pubspec.yaml` with `flutter_riverpod`, `go_router`, `drift`, `sqlite3_flutter_libs`, `path_provider`, `path`, `just_audio`, `audio_service`, `audio_session`, `audio_metadata_reader`, `file_picker`, `archive`, `crypto`, `cryptography`, `qr_flutter`, `mobile_scanner`, `uuid`, `intl`, plus `packages/burn_transport`.
- Author `packages/burn_transport/pigeons/transport_api.dart` and generate type-safe Dart, Kotlin, and Swift Pigeon bindings.
- Verify Windows Android toolchain (`flutter doctor -v`, JDK 17/21 for Gradle, Android SDK API 35+).

### M1 — Local Music Import, Built-in Demo Generator & A–Z Artist Shelf *(Complete — Gate G2/G5)*
- Implement Drift SQLite schema (`artists` with `canonical_name UNIQUE`, `albums` with `is_sample`, `tracks`, `transfer_sessions`, `app_settings`) with `PRAGMA foreign_keys = ON`.
- Implement deterministic `SortKeyNormalizer` (diacritic table, `"The "` toggle, `#` bottom bucket, tie-breaks) and canonical `burndrop-fp-v1` `ContentFingerprint`.
- Implement sandboxed relative-path storage (`<AppDocumentsDir>/library/`, `<AppSupportDir>/incoming/`), atomic staging commits with rollback, and startup GC.
- Build local audio import (SAF folders, audio files, `.zip` extraction, `audio_metadata_reader` with `albumArtist → artist → folder` precedence) **AND** the pure-Dart **Load Sample Albums** WAV + PNG synthesizer (4 distinct artists: `Analog Drift`, `Björkholm Trio`, `The Midnight Press` [CD-R], `Zero Signal`).
- Build the primary **CD Shelf** UI: dark stereo-cabinet theme, A–Z artist headers, jewel-case cards, metallic CD-R burned provenance badges, interactive A–Z spine scrubber with haptics, album detail jewel case with **Burn Copy** CTA, and Settings sheet.

### M2 — Secondary Audio Player *(Complete — Gate G2/G4/G5)*
- Implement `BurnAudioHandler` (`audio_service` + `just_audio` `setAudioSources(...)` + `audio_session` interruption/becoming-noisy handling).
- Wire Android `MainActivity` (`AudioServiceActivity`), `AudioService` (`foregroundServiceType="mediaPlayback"`), and `MediaButtonReceiver`, plus iOS `UIBackgroundModes: audio`.
- Build album-first queue management, persistent mini-player bar in `ShellRoute`, and **Now Playing** spinning-disc screen (play/pause, seek, next/prev, tracklist drawer).

### M3 — Encrypted Wire Protocol, Resumability & Same-Wi-Fi Transfer *(Complete — Gate G3/G5)*
- Build the Dart `TransferOrchestrator` implementing the locked protocol in [docs/TRANSFER_PROTOCOL.md](TRANSFER_PROTOCOL.md):
  - 66-byte plaintext `0x01 HELLO`, transcript-bound `HKDF-SHA256`, directional `ChaCha20-Poly1305` with 96-bit BE counters, 6-digit SAS, and OOB `pubS` pinning.
  - Data-plane `ALBUM_OFFER`, `OFFER_ACCEPT` (including `accepted==0` and `resume_file_index==track_count`), `256 KiB` `FILE_CHUNK`, `FILE_ACK`, `BURN_COMPLETE`, and pre/post-handshake `ERROR`.
  - Free-disk check, MIME allowlist, path-traversal-safe naming, full-file `0..EOF` SHA-256 verification, and exact byte-offset `.part` resume.
  - `BURN1:` binary-packed QR payload encoder/decoder + Riverpod `BurnController`.
- Add automated localhost TCP integration tests covering full album burn, mid-transfer disconnect + exact byte-offset resume, SHA-256 corruption rejection, and AEAD tamper rejection.
- Build the synced **Burn Overlay** UI: NameDrop-style lock-on ripple, CD-R laser progress ring (`MB/s` & ETA), Blank CD Receive view, Duplicate policy dialog, Nearby Radar cards, QR Burn Code display/scanner sheet, and Pause/Resume banner.

### M4 — Native Proximity (BLE + Same-OS UWB / RSSI+Tap) & Same-Platform Off-Grid *(Complete — Gate G4)*
- Implement Kotlin (Android) and Swift (iOS) BLE GATT peripheral/central using locked UUIDs (`8d2f4100-...`..`8d2f4104-...`), 31-byte legacy-safe advertising, `INFO` characteristic reads, MTU 517 negotiation, and 2-byte control fragmentation.
- Implement Tier 1 Same-OS UWB (`androidx.core.uwb` on Android ↔ Android, `NearbyInteraction` `NINearbyPeerConfiguration` on iOS ↔ iOS) and Tier 2 universal BLE RSSI moving-average + accelerometer bump detection (v1 primary head-to-head path for `iOS ↔ Android` and non-UWB Pixels).
- Wire same-platform off-grid data planes via Dart TCP over `WifiP2pManager` group IP and Pigeon byte-pipe (`openP2pChannel` / `writeP2pChannel` / `closeP2pChannel` / `onP2pChannelData` / `onP2pChannelClosed`) for `MultipeerConnectivity` (iOS) and Nearby Connections (Android).
- Wire `NsdManager` / `Network` mDNS/Bonjour (`_cdburn._tcp`) with `session_nonce` TXT matching for zero-location Same-LAN detection.

### M5 — Cross-Platform Off-Grid Bridge (`iOS ↔ Android`) & Foreground Service *(Complete — Gate G4)*
- Implement Android `LocalOnlyHotspot` (with `WifiP2pManager.createGroup()` SoftAP fallback) publishing encrypted credentials over BLE `CONTROL`.
- Implement iOS `NEHotspotConfigurationManager` (`joinOnce = true`) auto-join and cleanup upon `BURN_COMPLETE` or cancel.
- Add optional progressive capability checks for **Wi-Fi Aware (NAN 4.0)** (`WifiAwareManager` on Android, `#available(iOS 26.0, *)` `WiFiAware` on iOS).
- Wire `BurnTransferForegroundService` (`foregroundServiceType="connectedDevice"`) on Android 14–16 with graceful permission checks and progress notifications.

### M6 — QA Verification, Google Pixel APK & Release Readiness *(Complete — QA Sign-Off in [QA_REPORT.md](QA_REPORT.md))*
- All architecture & code review gates (`G1–G5`) passed with zero unresolved defects.
- Full automated verification suite green: `flutter analyze` (**0 issues**), `flutter test` (**85 / 85 passed**), `flutter build apk --debug` (**0 errors**, `apksigner` v2 verified, `aapt2` manifest audited), Pixel 9 Pro (`412×915 @ 2x`) visual verification passed with 0 overflows.
- Delivered `scripts/install_pixel.ps1`, `integration_test/app_test.dart`, and [docs/QA_REPORT.md](QA_REPORT.md) for physical Google Pixel installation and multi-device radio testing.

### M7 (v1.1.0) — Custom Album Studio, Audio Splicer, Metadata Editor & Playlists *(Implemented)*
- **SQLite Schema v2 (`onUpgrade 1 -> 2`):** Extended `albums.source_type` (`'imported' | 'burned_cd' | 'custom'`) and added `playlists` + `playlist_tracks` without data loss.
- **Custom Album Studio:** Strictly new/downloaded/spliced track intake (`CustomAlbumBuilderService`), cover art picker, drag-to-reorder, and inline filename/title editing.
- **Universal Metadata & Filename Editor:** Live album/artist/year/cover editing, track title/filename editing with sanitized disk renames, embedded tag sync, and `SHA-256`/`burndrop-fp-v1` recomputation across all album types.
- **Full-Effects Audio Splicer & Share Intake:** Native Android `MediaCodec`/`MediaMuxer` + iOS `AVAssetReader`/`AVAssetWriter` + pure-Dart WAV DSP (`WavDspEngine`) via Pigeon (`analyzeAudioFile`, `renderAudioSegment`, `consumePendingSharedFiles`, `onSharedFilesReceived`), supporting trim, multi-split, cosine fades, dB gain + soft-limiter, and `.m4a`/`.wav` output.
- **Cross-Album Playlists:** Separate `PlaylistsView`, `PlaylistDetailView`, cross-album `PlaylistTrackPickerSheet`, and `BurnAudioHandler.playPlaylist`.

---

## 2. Physical Hardware Test Matrix

> [!IMPORTANT]
> **Emulators cannot verify physical BLE, UWB, MultipeerConnectivity, LocalOnlyHotspot, or Wi-Fi Direct radios.** Automated localhost/widget/QA tests validate protocol, UI, storage, and APK bootability on Windows; multi-device radio paths require real hardware.

### Core Device Matrix
| Pair | Same Wi-Fi (mDNS `_cdburn._tcp`) | Off-Grid Transfer | Head-to-Head Lock-On (v1) |
| :--- | :---: | :--- | :--- |
| **Google Pixel (Pro / UWB) ↔ Android (UWB)** | Dart TCP | `WifiP2p` GO IP / Nearby Byte-Pipe | Tier 1 UWB (`androidx.core.uwb`) + Tier 2 RSSI/Tap |
| **Google Pixel (Non-UWB) ↔ Android** | Dart TCP | `WifiP2p` GO IP / Nearby Byte-Pipe | Tier 2 BLE RSSI + Tap |
| **iOS (iPhone 11+) ↔ iOS** | Dart TCP | `MultipeerConnectivity` Byte-Pipe | Tier 1 UWB (`NINearbyPeerConfiguration`) + Tier 2 RSSI/Tap |
| **Google Pixel ↔ iOS** | Dart TCP | Android `LocalOnlyHotspot` ↔ iOS `NEHotspotConfiguration` *(+ Wi-Fi Aware opt.)* | **Tier 2 BLE RSSI + Tap** *(iOS↔Android UWB deferred to post-v1)* |

---

## 3. Technical Risks & Mitigations

| Risk | Severity | Mitigation |
| :--- | :---: | :--- |
| **iOS ↔ Android UWB Incompatibility** | High | Explicitly scoped as experimental/post-v1; Tier 2 BLE RSSI moving average + accelerometer tap is the primary v1 cross-OS proximity trigger, backed by 1-tap Nearby Radar & QR Burn Code. |
| **Android 13–16 Pixel Runtime Permissions & `connectedDevice` FGS Restrictions** | High | Declare all modern permissions (`BLUETOOTH_*`, `NEARBY_WIFI_DEVICES`, `UWB_RANGING`, `POST_NOTIFICATIONS`, `FOREGROUND_SERVICE_CONNECTED_DEVICE`) and `uses-feature required="false"`; guard `startForeground` and `LocalOnlyHotspot` with runtime permission checks + clean fallback without crashing. |
| **iOS `CBPeripheralManager` 31-Byte Adv Limit & No Service Data** | Medium | Advertise only 128-bit Service UUID `8d2f4100-...` + short LocalName (`BD-xxxx`); serve all peer metadata cleanly via the GATT `INFO` characteristic (`8d2f4101-...`). |
| **Unauthenticated ECDH MITM on Open Wi-Fi Radar** | Medium | QR and BLE paths cryptographically pin `expected_pubS` (and mix `oob_ble_psk` when BLE-bootstrapped); pure mDNS Radar binds the full `HELLO` transcript and displays a 6-digit SAS on both devices. |
| **App Store / Play Store Copyright Review** | High | Position strictly around DRM-free personal audio; built-in **Load Sample Albums** generates 100% original synthesized WAV waveforms and geometric PNG art for instant reviewer testing. |
