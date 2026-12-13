# Product Requirements Document (PRD)

**Project:** BurnDrop (`com.burndrop.burndrop`)  
**Platforms:** Android (Google Pixel Primary Hardware Target, Android 12–16 / API 26+ minSdk) & iOS (iOS 15+)  
**Document Version:** 1.1 (Implementation-Ready Baseline)

---

## 1. Product Vision & Principles

### Vision
Recreate the physical ritual of burning a CD-R and handing it to a friend—reimagined for modern smartphones. Users keep a personal, local-first album library ordered alphabetically by artist and can "burn" a full album onto a friend's phone simply by touching the top edges of both phones together.

### Core Principles
1. **Sharing Is the Hero; Playback Is Secondary:** Every primary screen, animation, and gesture treats album-to-album physical transfer as the signature experience. Playback is clean, reliable, and album-first, never bloated with streaming-service feeds or social graphs.
2. **Tactile Mixtape / CD Aesthetic:** Jewel cases, metallic CD-R discs, laser burn rings, subtle haptics, and clear visual provenance distinguish personal imports from albums burned by friends.
3. **Local-First & Zero Accounts:** No user accounts, logins, cloud servers, or telemetry required. Your music lives in your device storage and moves peer-to-peer.
4. **DRM-Free Personal Audio Only:** Built strictly for user-owned DRM-free audio files. Zero DRM circumvention or integration with locked streaming caches.
5. **Instant Out-of-Box Testability:** A fresh install on a Google Pixel (or iPhone) must be immediately verifiable—sorting, playback, and peer-to-peer burning—via a built-in **Load Sample Albums** action that synthesizes real playable local WAV albums and cover art on device.

---

## 2. Target Audience & Core Scenarios

### Target Audience
- **Independent & Bandcamp Listeners:** People who buy DRM-free albums, live recordings, demos, or DJ sets and want to share them effortlessly with friends in person.
- **Local Music Collectors:** Listeners maintaining curated album libraries on their phones who dislike streaming subscriptions or cloud lock-in.
- **Musicians & Producers:** Artists sharing unreleased EPs, masters, or rehearsal albums directly with collaborators or fans at shows.

### Core Scenarios
- **On the Train / Road Trip (Off-Grid):** Two friends are sitting next to each other with no cellular service or Wi-Fi router. One has an album on Android, the other on iPhone. They touch phones head-to-head and burn the album directly.
- **At a Hangout or Record Store (Same Wi-Fi):** On shared Wi-Fi, a friend opens the app to receive; the sender opens an album, taps the phones together (or selects the friend from Nearby Radar / scans a Burn Code QR), and watches the synced laser burn progress finish in seconds.
- **Quiet Personal Listening:** On a commute, the user scrolls their A–Z artist shelf, opens a jewel case, and listens to the album with lock-screen controls and gapless playback.
- **Fresh Device / Pixel Demo & Verification:** A new user or App Store / Play Store reviewer opens the app with zero local MP3s on the phone, taps **Load Sample Albums**, and immediately tests A–Z artist browsing, gapless audio playback, and head-to-head / LAN / QR album burning.

---

## 3. Scope Definition (v1 vs. Post-v1)

### v1 In-Scope
| Area | Requirement |
| :--- | :--- |
| **Audio Import** | Import DRM-free albums (`MP3`, `M4A/AAC`, `FLAC`, `WAV`, `ALAC`) from Android Storage Access Framework (SAF) folders / MediaStore audio / `.zip` archives and iOS Files / iCloud Drive / `.zip` archives. |
| **Built-In Demo / Testability** | Built-in **"Load Sample Albums"** action (in Empty Shelf state, Import sheet, and Settings) that generates 4 real, playable local PCM WAV demo albums (3 tracks each, ~10–15s per track, ~1 MB/track) with synthesized PNG cover art covering `A`, diacritics (`B`), leading `"The "` + friend-burned CD-R provenance (`M`/`T`), and `Z`. |
| **A–Z Artist Library** | Primary library view lists **albums grouped and ordered strictly A → Z by Artist** (with non-Latin/numeric artists under `#` at the bottom), featuring an interactive right-edge A–Z spine scrubber with haptics and CD shelf / jewel-case visual cards. |
| **Head-to-Head Burn (Transfer)** | NameDrop-style proximity lock-on (BLE + UWB where supported, BLE RSSI + motion/tap fallback on non-UWB phones, plus Nearby Radar & QR Burn Code fallbacks) initiating an authenticated, AEAD-encrypted high-speed local Wi-Fi transfer across **iOS ↔ iOS**, **Android ↔ Android**, and **iOS ↔ Android**—both on shared Wi-Fi and off-grid. |
| **Burn Provenance** | Received albums record provenance metadata: `"Burned from <Sender Device/Display Name> • <Date>"` and display a metallic **CD-R** badge visually distinct from standard user-imported jewel cases. |
| **Secondary Audio Player** | Album-first playback: persistent mini-player bar, spinning disc Now Playing screen, tracklist drawer, play/pause/seek/next/prev, background audio, Android `MediaSession` / iOS Control Center lock-screen controls, and gapless playback. |
| **Resumability & Integrity** | End-to-end X25519 + ChaCha20-Poly1305 encryption, per-track streaming SHA-256 checksum verification, atomic staging-to-library commit, and exact byte-offset resumable chunked transfers if interrupted mid-burn. |
| **Local Settings** | Persisted local preferences (no accounts): **Ignore leading `"The "` in artist sorting** (default `ON`), customizable **Device Display Name** (shown to peers and written as `burned_from_name`), toggleable **CD Burn Sound Effects** (default `ON`), and **Load / Remove Sample Albums**. |
| **Custom Albums (v1.1)** | Dedicated **New Custom Album** studio formulated **strictly from newly downloaded, external, or Audio-Splicer-exported tracks** (never pulling tracks from existing library albums). Commits with `source_type = 'custom'` and `CUSTOM ALBUM` jewel-case styling on the A–Z shelf. |
| **Universal Metadata & Filename Editor (v1.1)** | Edit album title, artist name (recomputes `sort_key` and moves on the A–Z shelf live), release year, cover art, track title, disc/track order, and sanitized on-disk filenames across **all** albums (`imported`, `burned_cd`, and `custom`), with best-effort embedded tag sync and `SHA-256`/`burndrop-fp-v1` recomputation. |
| **Full-Effects Audio Splicer & Share Intake (v1.1)** | Interactive waveform timeline with trim In/Out, multi-track split markers, cosine fade-in/fade-out, dB gain with soft-clipping limiter, audition preview, `.m4a`/`.wav` export, and Android/iOS Share Sheet (`audio/*`) intake. |
| **Playlists (v1.1)** | Dedicated **Playlists** collection (`playlists` + `playlist_tracks`) for assembling, reordering, and playing songs picked across different existing albums in the library. |

### Post-v1.1 (Future)
- **Sharpie Handwriting & Liner Notes Editor:** Freehand drawing on the disc face, custom cover/label stickers, and editable personal liner-note dedications.
- **Audio DSP Polish:** Multi-band equalizer, ReplayGain normalization, crossfade, and sleep timer.
- **Desktop Companion:** Drag-and-drop Wi-Fi desktop uploader/browser UI.

---

## 4. Core User Journeys

### Journey A: Importing Local Albums
1. User taps **Import** in the library header (or from the empty-state prompt).
2. On Android (Google Pixel), user picks a music folder via SAF, picks audio files, or picks a `.zip` archive (with graceful `READ_MEDIA_AUDIO` / SAF permission handling). On iOS, user picks a folder, audio files, or `.zip` from the Files picker.
3. App extracts archives (if `.zip`), parses embedded tags (`artist`, `albumArtist`, `album`, `title`, `trackNumber`, `discNumber`, `year`, `duration`, cover art) on a background isolate, and falls back cleanly to folder/filename heuristics if tags are sparse.
4. App computes per-track SHA-256 digests and the canonical `content_fingerprint`, checks for duplicates, copies files atomically into the app's sandboxed library directory, and indexes rows into Drift SQLite under the normalized artist `sort_key` (A → Z).

### Journey B: Browsing the A–Z Artist Shelf
1. Opening the app lands directly on the **CD Shelf** sorted **A → Z by Artist** (e.g., *Analog Drift*, *Björkholm Trio*, *The Midnight Press* [under `M` when `"The "` is ignored, or `T` when disabled], *Zero Signal*, followed by `#`).
2. Under each artist header, albums are arranged in a horizontal shelf or jewel-case grid ordered deterministically by release year ascending (unknown year last), then album title A–Z.
3. Dragging the right-edge **A–Z Spine Scrubber** jumps smoothly to the selected letter section with subtle haptic ticks and a floating letter pill.
4. User-imported albums display standard dark-acrylic printed jewel-case styling; friend-burned albums display a metallic **CD-R** indicator badge and `"Burned from <Name> • <Date>"` provenance subtitle on the card and inside the album detail jewel case.

### Journey C: Head-to-Head Album Burn (NameDrop-Style)
1. **Prepare:**
   - **Sender** opens any album in their library and taps the prominent **Burn Copy** CTA (or long-presses an album card) to enter `ReadyToBurn`.
   - **Receiver** taps **Receive CD** (Blank CD modal) or leaves the shelf open in passive receive mode (`ReadyToReceive`).
2. **Head-to-Head Lock-On (or Radar / QR Fallback):**
   - Users bring the top edges of their phones together (≤ 15 cm).
   - Both screens pulse with a magnetic ripple animation and trigger a lock-on haptic chime.
   - Alternatively, either user can tap a peer card in **Nearby Radar** (Same Wi-Fi mDNS / BLE discovered peers) or scan the sender's **Burn Code (QR)** without waiting for proximity ranging.
   - Receiver sees an incoming disc preview (Cover Art, Album Title, Artist, Track Count, Total Size, Sender Name, plus any codec warning if OGG/Opus is sent to iOS) and taps **Accept Burn** (or auto-accepts if explicitly armed on the Blank CD screen with auto-accept enabled).
   - *Duplicate Handling:* If the receiver already owns an album matching `content_fingerprint`, a dialog offers **Keep Both**, **Replace Existing**, or **Cancel** before bulk transfer starts.
3. **Burning & Pull-Apart:**
   - Once the high-speed Wi-Fi data plane connects (Same-Wi-Fi LAN TCP, AWDL Multipeer, Nearby/Wi-Fi Direct, Wi-Fi Aware, or Android `LocalOnlyHotspot` ↔ iOS `NEHotspotConfigurationManager`), users can hold their phones naturally.
   - Both screens show synchronized circular CD-R laser-burn progress rings filling from inner hub to outer rim, current track name (`Track 2 of 3`), live throughput (`MB/s`), and ETA.
   - On Android, an active `connectedDevice` Foreground Service keeps the transfer alive with a progress notification if the screen dims.
   - If the connection drops mid-burn, both sides enter `PausedResumable`, preserving `.part` staging files and exact byte offsets for 24 hours; tapping **Resume** or touching phones again continues directly from the last verified byte offset.
4. **Burn Complete:**
   - Receiver verifies every track's SHA-256 digest, commits the staged directory atomically into the library and SQLite in a single transaction, tears down any temporary hotspot, plays a subtle completion haptic/chime, and presents **Play Album** and **View in Shelf** actions.

### Journey D: Secondary Audio Playback
1. Tapping any track inside an album jewel case starts gapless playback immediately (queuing the full album in `disc_number`, `track_number` order) and reveals a persistent mini-player bar docked above the shelf bottom edge.
2. Tapping the mini-player expands the **Now Playing** screen with a spinning CD/artwork disc (pauses rotation smoothly when paused), scrub bar with elapsed/remaining timestamps, play/pause, previous/next track, and an up-next tracklist drawer.
3. Playback continues smoothly in the background via `audio_service` (`mediaPlayback` Foreground Service on Android; `UIBackgroundModes: audio` on iOS) with full Android `MediaSession` notification, iOS Control Center / Lock Screen, and Bluetooth headset controls.

### Journey E: Instant Demo Mode ("Load Sample Albums")
1. On a fresh Google Pixel (or any device with an empty library), the CD Shelf shows a tactile empty-shelf card with two clear CTAs: **Import Music** and **Load Sample Albums**.
2. Tapping **Load Sample Albums** synthesizes 4 real, locally playable PCM WAV albums with generated PNG cover art directly into the sandboxed library and Drift database (showing a brief progress indicator; completes in < 3 seconds):
   - **Analog Drift** — *Cassette Horizons* (1998, `imported`, 3 WAV tracks) → validates letter `A` & standard jewel case.
   - **Björkholm Trio** — *Nordic Static* (2004, `imported`, 3 WAV tracks) → validates Unicode diacritic folding (`ö → o` under `B`).
   - **The Midnight Press** — *Late Night FM* (2019, `burned_cd`, `burned_from_name: "Maya's Pixel"`, 3 WAV tracks) → validates leading `"The "` sorting (`M` vs `T` in Settings) AND the friend-burned CD-R badge/provenance subtitle.
   - **Zero Signal** — *Subway Dubs* (2023, `imported`, 3 WAV tracks) → validates full A–Z spine scrubber span (`Z`).
3. Tapping **Load Sample Albums** again is idempotent (skips already-present `content_fingerprint` entries without duplicating albums). Users can remove demo albums at any time via **Settings → Remove Sample Albums**.
4. Each demo album is ~3–4 MB total (~1 MB per WAV track), making it large enough to exercise multi-chunk (`256 KiB`) streaming, `FILE_ACK` progress updates, SHA-256 verification, and pause/resume over real Wi-Fi/hotspot transfers while keeping APK size minimal (0 MB bundled audio assets).

---

## 5. Aesthetic & Interaction Direction

- **Visual Language:** Tactile physical-media nostalgia with modern legibility—warm charcoal/obsidian stereo-cabinet surfaces (`#0E0E11` / `#17171C`), translucent acrylic jewel-case bevels with left hinge ridges, brushed metallic silver/iridescent CD-R sheen gradients for burned copies, high-contrast typography, and vivid crisp cover art.
- **Burn Feedback:** Synchronized circular progress ring styled as a spinning CD-R laser burning from inner hub to outer rim, accompanied by progressive haptic ticks (`HapticFeedback.selectionClick` / `mediumImpact`) and toggleable mechanical CD cues.
- **Graceful Hardware & Permission UX:**
  - Pre-permission rationale sheets clearly explain why Bluetooth, Nearby Wi-Fi Devices, UWB, Notifications, or Camera (QR) are needed—solely for local album burning.
  - Denied permissions or missing hardware (e.g., non-UWB Pixel or Android emulator) **never crash the app**; the UI cleanly highlights available modes (e.g., Same-Wi-Fi Nearby Radar and QR Burn Code remain 1-tap accessible).

---

## 6. Legal, Privacy & App Store / Play Store Compliance

- **DRM-Free Positioning:** App Store and Google Play descriptions, onboarding copy, and empty states explicitly target personal DRM-free audio (Bandcamp downloads, independent releases, band demos, self-recorded sets, local MP3/FLAC/WAV archives).
- **No DRM Bypass:** The app never reads, decrypts, or exports Apple Music, Spotify, Tidal, YouTube Music, or other subscription-locked caches.
- **No Background Tracking:** Bluetooth and Wi-Fi discovery run **only** while the app is actively foregrounded in Ready/Burn/Receive mode (plus an explicit user-visible foreground service during an active album transfer). Zero location history, analytics, or telemetry are collected or transmitted.
- **Zero Bundled Copyrighted Media:** Sample demo albums are 100% procedurally synthesized original waveforms and geometric cover art generated on-device—zero copyright or licensing ambiguity for App Review.

---

## 7. Non-Functional Requirements & v1 Success Criteria

| Metric / Requirement | v1 Target & Verification Method |
| :--- | :--- |
| **Transfer Throughput** | ≥ 10 MB/s on local Wi-Fi / P2P Wi-Fi data plane (~100 MB MP3 album in ≤ 12s; ~350 MB FLAC album in ≤ 40s); verified on localhost/LAN benchmarks |
| **Proximity Lock-On Latency** | ≤ 1.5 seconds from phones coming within 15 cm (app open on both devices) to lock-on prompt |
| **Library Scroll Performance** | Sustained 60fps (120fps on Pixel Pro / ProMotion displays) across ≥ 500 albums / 5,000 tracks |
| **Transfer Integrity** | 100% streaming SHA-256 verification per track before atomic library commit; corrupted chunk tests MUST be rejected with zero partial albums in shelf |
| **Resumability** | Interrupted transfers resume from exact last flushed `.part` byte offset within 24h TTL without re-sending completed tracks; verified by automated disconnect/resume integration test |
| **Deterministic Sorting** | Strict A–Z ordering by normalized artist `sort_key` (with diacritic folding, configurable `"The "` toggle, and `#` bottom bucket); 100% pass on canonical unit test vectors |
| **Google Pixel Readiness** | Clean `flutter analyze` (0 errors), 100% unit/widget/transfer/QA test pass, clean debug APK build (`build/app/outputs/flutter-apk/app-debug.apk`), zero uncaught exceptions on Android 12–16 Pixel startup, sample load, playback, and transfer screens |
