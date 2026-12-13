# BurnDrop QA Verification & Pixel Sign-Off Report

**Project:** BurnDrop (`com.burndrop.burndrop`)  
**Spec Baseline:** [PRD.md](PRD.md) v1.1 · [ARCHITECTURE.md](ARCHITECTURE.md) v1.1 · [TRANSFER_PROTOCOL.md](TRANSFER_PROTOCOL.md) v1.1 · [WORK_ORDERS.md](WORK_ORDERS.md)  
**QA Owner:** `@qa` (QA Lead & Pixel Verification Engineer)  
**Verification Date:** 2026-12-13  
**Overall Verdict:** **PASS — Verified & Ready for Google Pixel Installation**

---

## 1. Executive Summary

All engineering review gates (**G1–G5**) passed with zero unresolved findings, and every automated QA gate is green:

| Gate | Command / Check | Result |
| :--- | :--- | :--- |
| **Static Analysis** | `flutter analyze` (full repository) | **PASS — 0 issues found** (`12.3s`) |
| **Automated Tests** | `flutter test` (all 6 suites: `core`, `import`, `player`, `transfer`, `ui`, `qa`) | **PASS — 85 / 85 tests passed** (`25s`) |
| **Android APK Build** | `flutter build apk --debug` | **PASS — 0 errors** (`31.1s`) |
| **APK Signature** | `apksigner verify --verbose build/app/outputs/flutter-apk/app-debug.apk` | **PASS — Verifies** (APK Signature Scheme v2, 1 signer) |
| **APK Manifest Audit** | `aapt2 dump badging` & `aapt2 dump xmltree` | **PASS** (`minSdk 26`, `targetSdk 35`, `compileSdk 36`, all Pixel permissions, optional hardware features, `AudioService`, `BurnTransferForegroundService`) |
| **Pixel Viewport Visual QA** | Pixel 9 Pro (`412×915 @ 2x`) rendered screen inspection (`QA-5`) | **PASS — 0 overflows, 256×256 PNG covers decoded & verified** |
| **Pixel Installer Script** | `scripts/install_pixel.ps1` (PS parser + strict-mode dry-run) | **PASS — 0 syntax errors, graceful USB checklist when no device attached** |

### Defect Found & Resolved During QA
- **QA-BUG-001 (Resolved):** Full `flutter test` execution of `QA-5` caught two `RenderFlex` right-edge overflows in `lib/features/burn/presentation/widgets/burn_laser_ring.dart` (`:55` transport pill `+46 px`, `:210` `burn_sas_badge` `+38 px`) under larger/test font metrics on a `412 px` Google Pixel viewport.
  - **Resolution (`@flutter-ui-2`, board `#50`):** Wrapped both rows' text/column children in `Flexible(...)` with ellipsis truncation, hardened sibling narrow-viewport badges in `burn_session_view.dart` and `burn_status_cards.dart`, and added a Pixel `412×915` + compact `360×780` overflow regression test in `test/ui/burn_overlay_ui_test.dart`. Re-verified **85/85 passing** and rebuilt the final APK.

---

## 2. Detailed Automated Test Matrix (`85 / 85 Passed`)

| Suite | File(s) | Tests | Key Scenarios Verified |
| :--- | :--- | :---: | :--- |
| **Core DB, Sort Key & Storage** | `test/core/sort_key_normalizer_test.dart`, `content_fingerprint_test.dart`, `database_and_storage_test.dart` | 20 | All 9 locked `sort_key` test vectors (diacritics, ligatures, quotes, `"The "` toggle, `#` after `Z`), `burndrop-fp-v1` canonical fingerprint determinism, atomic `.tmp → final` commit, DB-failure rollback preserving `incoming/<session>/` `.part` files + retry commit, SHA-256 tamper rejection, path-traversal sandbox guard, free-space check (`1.15x + 50 MiB`), startup GC |
| **Import & Sample Albums** | `test/features/import/sample_album_generator_and_import_test.dart` | 5 | `SampleAlbumGenerator` synthesis of 4 locked albums (12s 44.1 kHz 16-bit PCM WAV `1,058,444 B`/track + valid 256×256 RGB PNG covers), strict fingerprint idempotency, `removeSampleAlbums()`, folder/ZIP import + Zip Slip defense, `albumArtist → artist → folder → Unknown Artist` precedence |
| **Audio Playback Queue** | `test/features/player/playback_queue_test.dart` | 3 | Album-first `(disc_number, track_number)` queue ordering, play/pause/seek/next/previous transitions, non-blocking playback state updates |
| **Transfer Engine & Localhost TCP** | `test/transfer/crypto_and_framing_test.dart`, `qr_and_state_machine_test.dart`, `tcp_integration_test.dart` | 29 | X25519 ECDH + transcript-bound HKDF-SHA256 + directional ChaCha20-Poly1305 AEAD (`[4x00][u64 BE]` counter nonce, `aad=[type]`), 6-digit SAS, BLE 2-byte MTU fragmentation/reassembly, `BURN1:` QR encode/decode (LAN + Hotspot), full localhost TCP multi-track WAV+PNG burn, mid-track disconnect + exact byte-offset resume (0 prior bytes re-sent), `resume_file_index == track_count` skip-to-verify, SHA-256 corruption rejection, wrong OOB `pubS` pin & AEAD tamper `AUTH_FAILED`, `ALBUM_OFFER` `sessionId` mismatch rejection, duplicate policies (`decline`/`keepBoth`/`replace`), `DISK_FULL` rejection, Pigeon P2P byte-pipe round-trip, `BurnController` epoch isolation & serialized BLE `HANDSHAKE → CONTROL` |
| **Mixtape / CD UI Widgets** | `test/ui/library_shelf_ui_test.dart`, `burn_overlay_ui_test.dart`, `player_ui_test.dart` | 23 | Empty shelf CTAs, A–Z CD Shelf ordering + O(1) Spine Scrubber, `"The "` toggle display, CD-R provenance badge, Album Detail hero `Burn Copy` CTA, Mini-Player & spinning-disc Now Playing, every Burn/Receive state (Ready, ProximityLockOn ripple, Nearby Radar, `BURN1:` QR sheet, Incoming Offer + iOS OGG/Opus warning + Duplicate dialog, laser burn ring + SAS, PausedResumable `?resume=` GoRouter routing, Completed, Failed), compact `360×780` & Pixel `412×915` overflow regression |
| **End-to-End QA Verification** | `test/qa/burndrop_e2e_qa_test.dart` | 5 | **QA-1:** Sample WAV+PNG disk validation + `#` bottom bucket (`2Pac`) + live `"The "` toggle + selective sample removal preserving user imports; **QA-2:** Two-device real localhost TCP burn of 3 MiB sample WAV album with abrupt mid-track drop, exact byte-offset resume, independent receiver `sort_key` recomputation (`M → T`), byte-identical WAV+PNG commit & staging cleanup; **QA-3:** Security matrix (path-traversal title sanitization, `application/x-msdownload` `UNSUPPORTED_CODEC` rejection, iOS OGG/Opus advisory, real TCP encrypted throughput benchmark); **QA-4:** Full `BurnDropApp` Pixel 9 Pro journey across Empty Shelf → Sample Load → Settings `"The "` toggle → Album Detail → Playback & Now Playing → real `BurnSendScreen` & `BurnReceiveScreen` (zero placeholders); **QA-5:** `256×256` PNG codec decode check + Pixel 9 Pro visual screenshot verification |

On-device integration smoke test ready for physical Pixel execution: `integration_test/app_test.dart` (`flutter analyze`: 0 issues).

---

## 3. Verified Android APK Artifact Details

| Field | Verified Value |
| :--- | :--- |
| **APK Path** | `build/app/outputs/flutter-apk/app-debug.apk` (`e:\Projects\MixtapesAndMusic\build\app\outputs\flutter-apk\app-debug.apk`) |
| **File Size** | `187,888,501 bytes` (`179.18 MB`, unstripped multi-ABI debug APK; `0 MB` bundled audio assets) |
| **SHA-256** | `e6b6e336bd386a4538ec0784981955791dfe1b8245634b8f67bb2750a54b771d` |
| **Signature Verification** | `apksigner verify --verbose`: **Verifies** (APK Signature Scheme v2, 1 debug signer) |
| **Application ID / Version** | `com.burndrop.burndrop` · `versionName 1.0.0` (`versionCode 1`) |
| **SDK Levels** | `minSdkVersion 26` (Android 8.0) · `targetSdkVersion 35` (Android 15) · `compileSdkVersion 36` (Android 16) |
| **Launcher Activity** | `com.burndrop.burndrop.MainActivity` (extends `AudioServiceActivity`, `exported=true`) |
| **Foreground Services** | `com.ryanheise.audioservice.AudioService` (`foregroundServiceType=mediaPlayback`, `exported=true`) · `com.burndrop.burn_transport.BurnTransferForegroundService` (`foregroundServiceType=connectedDevice`, `exported=false`) · `MediaButtonReceiver` (`exported=true`) |
| **Permissions Verified** | `INTERNET`, `ACCESS_NETWORK_STATE`, `ACCESS_WIFI_STATE`, `CHANGE_WIFI_STATE`, `CHANGE_WIFI_MULTICAST_STATE`, `BLUETOOTH` / `BLUETOOTH_ADMIN` (`maxSdk=30`), `BLUETOOTH_SCAN` (`neverForLocation`), `BLUETOOTH_ADVERTISE`, `BLUETOOTH_CONNECT`, `UWB_RANGING`, `NEARBY_WIFI_DEVICES`, `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`, `READ_MEDIA_AUDIO`, `READ_EXTERNAL_STORAGE` (`maxSdk=32`), `POST_NOTIFICATIONS`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, `FOREGROUND_SERVICE_CONNECTED_DEVICE`, `WAKE_LOCK`, `CAMERA`, `VIBRATE` |
| **Hardware Features** | `bluetooth_le`, `camera`, `uwb`, `wifi.aware`, `wifi.direct` — **all declared `android:required="false"`** (installable on all Pixel Pro, Pixel a-series, and non-UWB Android phones) |

---

## 4. Hardware & Visual Smoke Verification Notes

- **ADB / Emulator Environment Check:** `adb devices -l` reported no physical Google Pixel attached over USB on this Windows workstation during automated QA, and Android SDK `emulator.exe` is not installed (`C:\Users\LJ\AppData\Local\Android\Sdk` contains `platform-tools`, `build-tools/34.0.0 & 35.0.0`, `platforms/android-34/35/36`, `ndk/28.2.13676358`, `cmake/3.22.1`).
- **Rendered Pixel 9 Pro Visual Verification (`412×915 @ 2x`):** Captured and visually inspected full-resolution rendered UI screenshots of the real `BurnDropApp` with synthesized WAV+PNG sample albums, confirming zero layout overflows, crisp jewel-case bevels, metallic iridescent CD-R provenance badge (`Burned from Maya's Pixel`), active A–Z spine scrubber, spinning-disc Now Playing screen, and radial CD-R laser burn ring (`68%`, `24.5 MB/s`, `482 917` SAS).
- **Physical Radio Matrix Reminder (`docs/ROADMAP.md` §2):** BLE GATT, UWB ranging, Android `LocalOnlyHotspot` / `WifiP2pManager`, and Nearby Connections require real physical phones; follow Section 5 below once your Google Pixel is plugged in.

---

## 5. Google Pixel Installation & Testing Guide

### Step 1: Enable USB Debugging on Your Google Pixel
1. On your Google Pixel, open **Settings → About phone** and tap **Build number** 7 times until *"You are now a developer!"* appears.
2. Open **Settings → System → Developer options** and enable **USB debugging**.
3. Connect the Pixel to your Windows PC with a data-capable USB-C cable, unlock the phone, and tap **Allow** on the *"Allow USB debugging?"* prompt.

### Step 2: One-Command Install & Launch
From PowerShell in `e:\Projects\MixtapesAndMusic`:

```powershell
# Install the verified debug APK and launch BurnDrop on your connected Pixel:
.\scripts\install_pixel.ps1

# Optional: stream live filtered Flutter + BurnTransport native logs while testing:
.\scripts\install_pixel.ps1 -Logcat

# Optional: wipe app data first to test fresh-install empty shelf onboarding:
.\scripts\install_pixel.ps1 -ClearData -Logcat

# Optional: run the on-device Flutter integration smoke test directly on your Pixel:
flutter test integration_test/app_test.dart -d (adb get-serialno)
```

### Step 3: On-Pixel End-to-End Test Walkthrough
1. **Load Built-In Sample Albums (Instant Testability):**
   - On the empty CD Shelf, tap **Load Sample Albums** (completes in ~1–3s).
   - Confirm 4 real playable WAV albums with geometric cover art appear strictly A → Z:
     - **A** — *Analog Drift* · *Cassette Horizons* (`1998`, imported jewel case)
     - **B** — *Björkholm Trio* · *Nordic Static* (`2004`, diacritic folded `ö → o`)
     - **M** — *The Midnight Press* · *Late Night FM* (`2019`, metallic **CD-R** badge · `"Burned from Maya's Pixel"`)
     - **Z** — *Zero Signal* · *Subway Dubs* (`2023`, full A–Z spine scrubber span)
2. **Test A–Z Spine Scrubber & Leading `"The "` Toggle:**
   - Drag the right-edge A–Z spine scrubber between `A`, `B`, `M`, and `Z` and confirm tactile haptic ticks + smooth jumps.
   - Tap the **Settings** icon (top right), toggle **Ignore leading "The"** OFF, and confirm *The Midnight Press* moves cleanly from **M** to **T** (`A–Z (LITERAL)`). Customize your **Device Display Name** (stamped onto burned CD-Rs).
3. **Test Secondary Audio Playback & MediaSession:**
   - Open any jewel case and tap Track 1. Confirm audio plays smoothly, the docked **Mini-Player** appears, tapping it opens the **Now Playing** spinning-disc view (disc spins on play, pauses cleanly on pause), and Android lock-screen / notification shade MediaSession controls work in the background.
4. **Test Local Music Import:**
   - Tap **+** (Import) in the top bar to import your own DRM-free MP3, M4A/AAC, FLAC, ALAC, WAV files, folder, or `.zip` archive via Android SAF.
5. **Test Head-to-Head / Same-Wi-Fi / Off-Grid Album Burning (with a 2nd Pixel or iPhone):**
   - **Device A (Sender):** Open *Cassette Horizons* → tap the orange **Burn Copy** hero button. Grant Bluetooth / Nearby Wi-Fi / UWB / Notification permissions when prompted (or verify graceful fallback if declined).
   - **Device B (Receiver):** Tap **Receive CD** on the shelf header.
   - **Transfer via any of 3 paths:**
     - *Head-to-Head Proximity:* Bring the top edges of both phones together (`≤ 15 cm`) for magnetic lock-on haptic + ripple.
     - *Same-Wi-Fi Nearby Radar:* Ensure both phones are on the same Wi-Fi network and tap the discovered peer card under **Nearby Radar** (confirm matching 6-digit SAS code).
     - *Burn Code (QR) / Off-Grid Hotspot:* On Sender, optionally tap **Start Off-Grid Hotspot** (no router needed) → tap **Burn Code**; on Receiver tap **Scan QR** to connect with pinned X25519 sender key.
   - Watch the synchronized circular CD-R laser burn ring, speed (`MB/s`), and ETA finish, then confirm the received album commits atomically to Receiver's A–Z shelf with a metallic **CD-R** badge reading `"Burned from <Sender Device Name> • <Date>"`.
