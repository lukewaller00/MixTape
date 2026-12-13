# BurnDrop Engineering Work Orders & Review Gates

**Project:** BurnDrop (`com.burndrop.burndrop`)  
**Workspace:** `e:\Projects\MixtapesAndMusic`  
**Owner:** `@pm` (Project Manager & Technical Spec Lead)  
**Spec Baseline:** [PRD.md](PRD.md) v1.1 · [ARCHITECTURE.md](ARCHITECTURE.md) v1.1 · [TRANSFER_PROTOCOL.md](TRANSFER_PROTOCOL.md) v1.1  
**Final Status:** **ALL GATES G1–G5 & QA SIGN-OFF PASSED** (see [QA_REPORT.md](QA_REPORT.md))

---

## 0. Final Milestone & Gate Sign-Off Summary

| Gate / WO | Owner | Verification Evidence | Status |
| :--- | :--- | :--- | :---: |
| **G1 — Locked Specs** | `@pm` → `@reviewer` | All 6 docs aligned (`#18`) | **APPROVED** |
| **G2 / WO-1 — Core, DB, Import, Sample WAV/PNG & Audio** | `@flutter-core` → `@reviewer` | 28/28 tests passed, 0 analyzer issues, 4 review defects fixed & verified (`#31`) | **APPROVED** |
| **G3 / WO-2 — Pigeon, Crypto, Wire Engine & Resume** | `@transfer-eng` → `@reviewer` | 29/29 tests passed (incl. localhost TCP, resume, SHA-256/AEAD tamper), 0 analyzer issues (`#41`) | **APPROVED** |
| **G4 / WO-3 — Native Kotlin/Swift & Pixel APK** | `@native-mobile` → `@reviewer` | `flutter build apk --debug` + `compileDebugKotlin` 0 errors, 5 threading/flow-control fixes verified (`#48`) | **APPROVED** |
| **G5 / WO-4 — Mixtape/CD UI & Widgets** | `@flutter-ui` / `@flutter-ui-2` → `@reviewer` | 23/23 UI widget tests passed (incl. Pixel 412×915 & 360×780 overflow fixes), 0 analyzer issues (`#44`, `#50`) | **APPROVED** |
| **Phase 3 / WO-6 — Final QA & Pixel Readiness** | `@qa` | `flutter analyze` 0 issues, **85/85 tests passed**, `apksigner` & `aapt2` verified debug APK, `scripts/install_pixel.ps1`, [QA_REPORT.md](QA_REPORT.md) (`#51`) | **VERIFIED** |

---

## 1. Execution Dependency Graph & Review Gates

```mermaid
flowchart LR
    P1["Phase 1: Locked Specs (@pm)"] --> G1{"Gate G1: Doc Review (@reviewer)"}
    FC0["M0: Flutter Scaffold & Core Models (@flutter-core)"] --> TE["Pigeon IDL + Transfer Engine (@transfer-eng)"]
    FC0 --> UI["Mixtape/CD UI & Widgets (@flutter-ui)"]
    TE --> NM["Native Android Kotlin & iOS Swift (@native-mobile)"]
    FC0 --> FC1["DB, Storage, Import, Sample Albums & Audio (@flutter-core)"]
    FC1 --> G2{"Gate G2: Core Review (@reviewer)"}
    TE --> G3{"Gate G3: Transfer Review (@reviewer)"}
    NM --> G4{"Gate G4: Native & APK Build Review (@reviewer)"}
    UI --> G5{"Gate G5: UI Review (@reviewer)"}
    G2 & G3 & G4 & G5 --> QA["Final QA, Emulator/Pixel Test & APK Sign-Off (@qa)"]
    QA --> DONE["Pixel-Ready Delivery (@pm -> @coordinator)"]
```

---

## 2. File Ownership Boundaries (Zero-Conflict Rules)

| Agent | Exclusive Write Ownership | Forbidden Areas |
| :--- | :--- | :--- |
| **`@pm`** | `README.md`, `docs/PRD.md`, `docs/ARCHITECTURE.md`, `docs/TRANSFER_PROTOCOL.md`, `docs/ROADMAP.md`, `docs/WORK_ORDERS.md` | `lib/`, `packages/`, `android/`, `ios/`, `test/`, `integration_test/`, `scripts/` |
| **`@flutter-core`** | `pubspec.yaml`, `analysis_options.yaml`, `.gitignore`, `lib/main.dart`, `lib/app/`, `lib/core/db/`, `lib/core/models/`, `lib/core/storage/`, `lib/core/audio/`, `lib/features/import/`, `lib/features/player/domain/`, `lib/features/player/data/`, `test/core/`, `test/features/import/`, `test/features/player/` | `docs/`, `lib/core/theme/`, `lib/features/library/`, `lib/features/burn/`, `lib/features/player/presentation/`, `packages/burn_transport/` (beyond minimal pubspec stub), native Gradle/Manifest/Plist edits after initial `flutter create` |
| **`@transfer-eng`** | `packages/burn_transport/pigeons/transport_api.dart`, `packages/burn_transport/lib/`, `lib/features/burn/domain/`, `lib/features/burn/data/`, `test/transfer/` | `docs/`, `packages/burn_transport/android/`, `packages/burn_transport/ios/`, `lib/features/burn/presentation/`, `lib/core/db/` |
| **`@native-mobile`** | `packages/burn_transport/android/`, `packages/burn_transport/ios/`, `android/app/src/main/AndroidManifest.xml`, `android/app/build.gradle(.kts)`, `android/build.gradle(.kts)`, `android/settings.gradle(.kts)`, `android/gradle.properties`, `android/app/src/main/kotlin/.../MainActivity.kt`, `ios/Runner/Info.plist`, `ios/Runner/Runner.entitlements` | `docs/`, `lib/`, `packages/burn_transport/pigeons/`, `packages/burn_transport/lib/` |
| **`@flutter-ui`** | `lib/core/theme/`, `lib/features/library/`, `lib/features/burn/presentation/`, `lib/features/player/presentation/`, `test/ui/` | `docs/`, `pubspec.yaml`, `lib/core/db/`, `lib/features/burn/domain/`, `lib/features/burn/data/`, `packages/burn_transport/` |
| **`@reviewer`** | *(Read-Only — edits zero files)* | All files |
| **`@qa`** | `integration_test/`, `test/qa/`, `scripts/install_pixel.ps1`, `docs/QA_REPORT.md` | `lib/`, `packages/`, `android/`, `ios/` |

---

## 3. Detailed Work Orders

### WO-1: `@flutter-core` — Scaffold, Drift DB, Storage, Import, Sample Albums & Audio Engine

**Deliverables:**
1. **Toolchain & Scaffold (Unblocks Everyone):**
   - Run `flutter doctor -v` on Windows (`E:\flutter\bin\flutter.bat`, Android SDK `C:\Users\LJ\AppData\Local\Android\Sdk`) and report JDK/Android SDK findings on the board for `@native-mobile` and `@qa`.
   - Run `git init` and scaffold Flutter project (`org: com.burndrop`, `project-name: burndrop`, `platforms: android,ios`) preserving `README.md` and `docs/`.
   - Configure `pubspec.yaml` with locked dependencies + local path dependency on `packages/burn_transport` (minimal stub `packages/burn_transport/pubspec.yaml` so `flutter pub get` succeeds cleanly).
   - Export stable domain models & repository interfaces in `lib/core/models/` and `lib/app/providers.dart`, then immediately ping `@flutter-ui @transfer-eng @native-mobile`.
2. **Drift Database & Data Contracts (`lib/core/db/` & `lib/core/models/`):**
   - Implement exact tables per [ARCHITECTURE.md §4](ARCHITECTURE.md#4-database-schema--exact-data-contracts-drift--sqlite): `artists` (with `canonical_name TEXT NOT NULL UNIQUE`), `albums` (with `is_sample`), `tracks`, `transfer_sessions` (including `content_fingerprint`, `bytes_transferred`, `staging_dir`, `manifest_json`, `error_code`, `error_message`, `created_at`, `expires_at`), and `app_settings`.
   - Enable `PRAGMA foreign_keys = ON`.
   - Implement `SortKeyNormalizer` (`computeArtistSortKey`, `computeSpineSection`) matching all 9 test vectors in [ARCHITECTURE.md §5](ARCHITECTURE.md#5-deterministic-az-artist-sort_key-normalization-contract) and SQL `ORDER BY` with `id ASC` tie-break.
   - Implement `ContentFingerprint.compute(List<TrackHashSize>)` matching `burndrop-fp-v1` in [ARCHITECTURE.md §6](ARCHITECTURE.md#6-canonical-content_fingerprint-formula--duplicate-policy).
   - Implement `LibraryRepository` (`watchArtistShelf()`, `getAlbumWithTracks(albumId)`, `findAlbumsByFingerprint(fp)`, `commitStagedAlbum(...)`, `deleteAlbum(albumId)`, `rebuildAllSortKeys(ignoreLeadingThe)`) and `TransferSessionRepository` (`upsertSession`, `getResumableSessions`, `updateProgress`, `markState`).
3. **Sandboxed Storage (`lib/core/storage/`):**
   - Implement `LibraryStorage` storing relative POSIX paths beneath `<ApplicationDocumentsDirectory>/library/` and staging beneath `<ApplicationSupportDirectory>/incoming/` (never Cache).
   - Implement safe filename sanitization (never trusting peer filenames), MIME allowlist + extension mapping, atomic `.tmp → final` directory promote with DB-failure rollback, free-disk space check (`total_bytes * 1.15 + 50 MiB`), and startup orphan GC.
4. **Audio Import & Built-In Demo Generator (`lib/features/import/`):**
   - Implement `AudioImportService` supporting SAF folder/files + `.zip` archives via `file_picker` + `archive` + `audio_metadata_reader` (`albumArtist → artist → folder → "Unknown Artist"` precedence) on background isolates.
   - Implement `SampleAlbumGenerator` synthesizing the 4 locked demo albums (`Analog Drift`, `Björkholm Trio`, `The Midnight Press` [`burned_cd` from `"Maya's Pixel"`], `Zero Signal`), each with 3 valid 12-second 44.1 kHz 16-bit PCM WAV files (~1.01 MiB/track) and pure-Dart 256×256 PNG cover art; strictly idempotent via `content_fingerprint`; plus `removeSampleAlbums()`.
5. **Audio Engine (`lib/features/player/domain/`, `lib/features/player/data/`, `lib/core/audio/`):**
   - Implement `BurnAudioHandler` (`audio_service` + `just_audio` `setAudioSources(...)` + `audio_session` interruption/becoming-noisy handling) exposing album-first `playAlbum(album, startIndex)`, `play/pause/seek/skipToNext/skipToPrevious`, and reactive Riverpod playback providers.
   - Configure `lib/app/router.dart` (`go_router` `ShellRoute` with shelf, album detail, burn, receive, now-playing, and settings routes) and `lib/app/app.dart`.

**Acceptance Criteria & Gate G2:**
- `dart run build_runner build --delete-conflicting-outputs` succeeds cleanly.
- `flutter analyze` passes with 0 errors.
- Unit tests in `test/core/`, `test/features/import/`, `test/features/player/` pass 100%: all 9 `sort_key` test vectors, `"The "` toggle DB rebuild, `burndrop-fp-v1` determinism, atomic commit + rollback on DB error, `SampleAlbumGenerator` WAV header/PCM + PNG signature + idempotency, and album-first queue ordering.
- Handoff: `@reviewer [done] Core scaffold, DB, import, and audio engine ready for review`.

---

### WO-2: `@transfer-eng` — Pigeon Contract, Encrypted Wire Engine, Resumability & Burn Controller

**Deliverables:**
1. **Pigeon IDL & Dart Plugin Wrapper (Unblocks `@native-mobile` Immediately):**
   - Author `packages/burn_transport/pigeons/transport_api.dart` matching [ARCHITECTURE.md §10](ARCHITECTURE.md#10-pigeon-native-transport-bridge-contract-packagesburn_transport) including `TransportHostApi`, `TransportFlutterApi`, and the P2P byte-pipe methods (`openP2pChannel`, `writeP2pChannel`, `closeP2pChannel`, `onP2pChannelData`, `onP2pChannelClosed`).
   - Run `dart run pigeon --input packages/burn_transport/pigeons/transport_api.dart` to generate Dart, Kotlin (`packages/burn_transport/android/...`), and Swift (`packages/burn_transport/ios/...`) bindings cleanly.
   - Implement `BurnTransportPlugin` Dart wrapper in `packages/burn_transport/lib/` exposing clean `Stream`s and mockable interface for tests.
   - Immediately notify `@native-mobile @reviewer` once Pigeon bindings are generated!
2. **Domain State Machine & Protocol Constants (`lib/features/burn/domain/`):**
   - Exact `TransferState` enum matching `transfer_sessions.state`, locked BLE UUID constants (`8d2f4100-...`..`8d2f4104-...`), wire `MessageType` and `TransferErrorCode` enums, `AlbumOffer`, `OfferAccept`, `TransferProgressSnapshot`, and `BurnSessionState`.
3. **Crypto, Binary Wire Codec, Staging & Orchestrator (`lib/features/burn/data/`):**
   - Implement exact wire spec from [TRANSFER_PROTOCOL.md §5](TRANSFER_PROTOCOL.md#5-stage-3--locked-binary-wire-framing-cryptography--resumability):
     - `[u32 BE length][u8 type][payload]` (`1..16 MiB` bounds, exact payload length validation).
     - 66-byte plaintext `0x01 HELLO` with anti-reflection role check and constant-time OOB `expected_pubS` pin check.
     - `transcript = SHA-256("burndrop/v1" || C_HELLO || S_HELLO)`, `HKDF-SHA256(ECDH || oob_ble_psk, salt=transcript, info="burndrop/v1/keys", 96B) → k_c2s || k_s2c || sas_seed` (6-digit SAS).
     - Directional `ChaCha20-Poly1305` with `[4x 0x00][u64 BE counter]` nonce (overflow guarded) and `aad = [type]`; plaintext pre-HELLO `ERROR`, AEAD-encrypted post-HELLO `ERROR`; immediate close on AEAD failure.
     - `ALBUM_OFFER` (`json ≤ 2 MiB`, `cover ≤ 5 MiB`, `tracks ≤ 500`, MIME allowlist, free-disk check), `OFFER_ACCEPT` (`accepted == 0` clean cancel; `resume_file_index == track_count` skip to verify), `FILE_CHUNK` (`256 KiB` default, `≤ 1 MiB`), `FILE_ACK`, `BURN_COMPLETE`, `ERROR`.
   - Implement `DataPlaneTransport` abstraction with **Dart TCP Socket** implementation (`ServerSocket` / `Socket`) AND **Pigeon Byte-Pipe** implementation (`openP2pChannel`/`writeP2pChannel`/`onP2pChannelData`).
   - Implement streaming full-file `0..EOF` SHA-256 verification and atomic commit via `@flutter-core`'s `LibraryStorage` + `LibraryRepository` + `TransferSessionRepository`.
   - Implement `BurnQrCodec` encoding/decoding exact `BURN1:<base64url_nopad>` binary layout ([TRANSFER_PROTOCOL.md §6](TRANSFER_PROTOCOL.md#6-qr-burn-code-payload-specification)).
   - Expose Riverpod `BurnController` (`burnControllerProvider`) for `@flutter-ui` (start send/receive, accept/decline offer, duplicate policy selection, pause/resume/cancel, Nearby Radar peer list, QR payload generation & scan connect, live throughput MB/s & ETA).

**Acceptance Criteria & Gate G3:**
- `flutter analyze` passes with 0 errors.
- `flutter test test/transfer/` passes 100%, including real localhost TCP integration tests:
  1. Full multi-track album transfer end-to-end (including sample WAV album + cover art + atomic library commit + `burned_cd` provenance).
  2. Mid-transfer disconnect mid-track & mid-album followed by reconnect and **exact byte-offset resume** (asserting completed bytes are NOT re-sent and final full-file SHA-256 passes).
  3. Edge case `resume_file_index == track_count` skipping straight to verification & `BURN_COMPLETE`.
  4. Corrupted chunk / tampered SHA-256 rejected cleanly with zero corrupt albums in library.
  5. Tampered AEAD ciphertext / wrong OOB `pubS` pin rejected with `AUTH_FAILED`.
  6. `BURN1:` QR payload encode/decode round-trip (with and without hotspot creds).
- Handoff: `@reviewer [done] Transfer engine, Pigeon contract, and loopback tests ready for review`.

---

### WO-3: `@native-mobile` — Android (Google Pixel) Kotlin Plugin, iOS Swift Plugin & Build Config

**Deliverables:**
1. **Android App Build & Manifest Configuration (`android/`):**
   - Configure `minSdk = 26`, `compileSdk = 35` (or highest installed ≥ 35), `targetSdk = 35`, Kotlin/Java 17 compatibility.
   - Configure `AndroidManifest.xml` per [ARCHITECTURE.md §11](ARCHITECTURE.md#11-android-google-pixel--ios-permissions-foreground-services--entitlements):
     - All required permissions (`INTERNET`, Wi-Fi/Multicast, `BLUETOOTH*`, `UWB_RANGING`, `NEARBY_WIFI_DEVICES`, `ACCESS_FINE_LOCATION` fallback, `READ_MEDIA_AUDIO`, `POST_NOTIFICATIONS`, `FOREGROUND_SERVICE*`, `WAKE_LOCK`, `CAMERA`, `VIBRATE`).
     - All `<uses-feature>` entries explicitly `android:required="false"`.
     - `MainActivity` extending `AudioServiceActivity`, plus `AudioService` (`mediaPlayback`) and `MediaButtonReceiver`.
     - `BurnTransferForegroundService` (`connectedDevice`, `android:exported="false"`).
2. **Android Kotlin Plugin (`packages/burn_transport/android/`):**
   - Implement generated Pigeon `TransportHostApi` and emit `TransportFlutterApi` callbacks on main thread:
     - BLE GATT peripheral + central using locked UUIDs (`8d2f4100-...`..`8d2f4104-...`), 31-byte legacy-safe adv, `INFO` characteristic, MTU 517 + 2-byte fragmentation/reassembly.
     - Tier 1 `androidx.core.uwb` ranging (guarded cleanly when UWB hardware/permission unavailable) + Tier 2 BLE RSSI moving-average (`≥ -48 dBm` / `600 ms`) + accelerometer bump detector (`SensorManager`).
     - `NsdManager` mDNS (`_cdburn._tcp`) advertise + browse with `session_nonce` TXT record matching (`WifiManager.MulticastLock` acquired only during active discovery and released in `stopDiscovery`).
     - Off-grid `LocalOnlyHotspot` with `WifiP2pManager.createGroup()` SoftAP fallback, `WifiAwareManager` capability check, and P2P byte-pipe implementation.
     - `BurnTransferForegroundService` with Android 14+ `SecurityException` protection (never crashes if permissions are denied or on emulators).
3. **iOS Swift Plugin & Manifest/Entitlements (`packages/burn_transport/ios/`, `ios/Runner/`):**
   - Implement generated Pigeon `TransportHostApi` in Swift: `CoreBluetooth` peripheral/central GATT (Service UUID + LocalName adv + `INFO` char + 2-byte fragmentation), `NearbyInteraction` (`NINearbyPeerConfiguration`) + `CoreMotion`/RSSI fallback, `MultipeerConnectivity` byte-pipe (`openP2pChannel`/`writeP2pChannel`/`closeP2pChannel`), `Network` framework Bonjour (`_cdburn._tcp`), `NEHotspotConfigurationManager` (`joinOnce = true`) + teardown, `#available(iOS 26.0, *)` `WiFiAware` capability check.
   - Configure `ios/Runner/Info.plist` (all usage descriptions, `NSBonjourServices` including `_cdburn._tcp`, `_burnp2p._tcp`, `_burnp2p._udp`, `UIBackgroundModes: audio`) and `ios/Runner/Runner.entitlements` (`com.apple.developer.networking.HotspotConfiguration`).

**Acceptance Criteria & Gate G4:**
- `flutter build apk --debug` succeeds cleanly on Windows with zero Kotlin/Gradle/Manifest errors, producing `build/app/outputs/flutter-apk/app-debug.apk`.
- Zero crashes when permissions are denied or hardware (UWB/BLE-adv/Hotspot) is missing.
- Swift plugin compiles cleanly conceptually / passes strict syntax & API audit by `@reviewer`.
- Handoff: `@reviewer [done] Native Android/iOS transport plugins and build config ready for review`.

---

### WO-4: `@flutter-ui` — Tactile Mixtape/CD Aesthetic, A–Z Shelf, Burn Overlays & Secondary Player

**Deliverables:**
1. **Theme & Tactile Primitives (`lib/core/theme/`):**
   - Dark stereo-cabinet color tokens, acrylic jewel-case widget frame (hinge ridges + specular sheen), metallic iridescent CD-R disc painter & provenance badge, typography scale, and haptic helpers.
2. **A–Z Artist CD Shelf & Album Detail (`lib/features/library/`):**
   - Home CD Shelf strictly ordered A–Z by artist with `#` at bottom, interactive right-edge A–Z spine scrubber with floating letter indicator + haptic ticks.
   - Empty shelf state with prominent **Load Sample Albums** and **Import Music** CTAs (plus Import & Sample Albums trigger in Library header + Settings sheet with `Ignore leading "The"`, `Device Display Name`, `Burn SFX`, `Load/Remove Sample Albums`).
   - Distinct visual styling for `imported` jewel cases vs `burned_cd` metallic CD-Rs showing `"Burned from <Name> • <Date>"`.
   - Album Detail screen with prominent **Burn Copy** hero CTA, tracklist (tapping starts album-first playback), and delete action.
3. **Hero Head-to-Head Burn UI (`lib/features/burn/presentation/`):**
   - NameDrop-style proximity lock-on ripple overlay & magnetic pulse animation.
   - Synchronized circular CD-R laser burn progress ring (inner hub → outer rim), current track label, live `MB/s` + ETA, 6-digit SAS badge (on non-OOB Radar/LAN transfers), and Pause/Resume banner.
   - **Receive CD (Blank CD)** modal with incoming album preview, iOS OGG/Opus codec warning banner, and Duplicate album dialog (**Keep Both** / **Replace Existing** / **Cancel**).
   - Always-accessible **Nearby Radar** peer cards and **Burn Code (QR)** display (`qr_flutter`) + scanner (`mobile_scanner`) sheet, plus graceful permission rationale cards.
4. **Secondary Audio Player (`lib/features/player/presentation/`):**
   - Persistent mini-player bar docked above the bottom edge whenever a queue is active.
   - Spinning-disc **Now Playing** screen (disc rotates smoothly while playing, pauses on pause) with scrub bar, elapsed/total duration, play/pause, prev/next, and tracklist drawer.

**Acceptance Criteria & Gate G5:**
- All screens wired to real Riverpod providers (zero dead buttons, zero hardcoded fake data).
- `flutter analyze` passes with 0 errors.
- `flutter test test/ui/` passes 100% covering A–Z shelf ordering & `"The "` toggle display, spine scrubber interaction, empty state + Load Sample Albums trigger, CD-R provenance badge rendering, Burn Overlay states (Ready, Lock-On, Burning, Duplicate Dialog, PausedResumable, Complete), and Mini-Player / Now Playing UI.
- Handoff: `@reviewer [done] Mixtape/CD UI and widget tests ready for review`.

---

### WO-5: `@reviewer` — Principal Architecture, Security & Code Review Gates

**Gates:**
- **G1 (Phase 1 Docs):** Verify `README.md`, `PRD.md`, `ARCHITECTURE.md`, `TRANSFER_PROTOCOL.md`, `ROADMAP.md`, `WORK_ORDERS.md` for zero ambiguity, zero contradictions, and full `#9`/`#11` resolution.
- **G2 (`@flutter-core`), G3 (`@transfer-eng`), G4 (`@native-mobile`), G5 (`@flutter-ui`):** Review code against locked specs; file exact `file:line` actionable defects directly to authors or approve cleanly to `@qa`.

---

### WO-6: `@qa` — End-to-End Verification, Pixel Installer & Final QA Sign-Off

**Deliverables:**
1. **Device / Emulator Discovery:** Check `adb devices -l` and `flutter emulators`.
2. **Verification Test Suite (`test/qa/`, `integration_test/`):**
   - End-to-end tests covering: Load Sample Albums → deterministic A–Z shelf order & `"The "` toggle → album playback queue → localhost burn with real sample WAV album + disconnect/resume + SHA-256 verification + `burned_cd` provenance commit.
3. **Full Verification Gates:**
   - `flutter analyze` → **0 errors**.
   - `flutter test` → **100% pass across all suites** (`core`, `import`, `player`, `transfer`, `ui`, `qa`).
   - `flutter build apk --debug` → clean APK at `build/app/outputs/flutter-apk/app-debug.apk`.
   - Launch on attached Google Pixel or Android emulator: check `adb logcat` for fatal exceptions/crashes, exercise Sample Albums + shelf + playback + burn screen, capture verification screenshots into `<appData>/brain/<conversation-id>/` and flag each with `Screenshot: <path> | <summary>`.
4. **One-Command Pixel Installer (`scripts/install_pixel.ps1`):**
   - PowerShell script checking `adb devices`, installing `build/app/outputs/flutter-apk/app-debug.apk` (`adb install -r`), launching `com.burndrop.burndrop/.MainActivity`, and optionally printing live filtered `adb logcat` errors.
5. **Final QA Report (`docs/QA_REPORT.md`):**
   - Test execution summary, APK path/size/SHA-256, emulator/device smoke test evidence, and step-by-step Google Pixel installation & testing guide.
   - Handoff: `@coordinator [done] QA complete and Pixel APK verified` + `@pm`.
