# Head-to-Head Transfer Protocol

**Project:** BurnDrop (`com.burndrop.burndrop`)  
**Protocol Version:** `1` (`0x01`)  
**Scope:** Cross-platform proximity trigger + off-grid & same-LAN album transfer (`iOS ↔ iOS`, `Android ↔ Android`, `iOS ↔ Android`)  
**Document Version:** 1.1 (Locked Wire & Radio Spec)

---

## 1. Overview & Platform Realities

Apple's **NameDrop** relies on system-private NFC phone-to-phone proximity + UWB + AWDL handoffs that are **not exposed to third-party apps**. On iOS, `CoreNFC` only reads/writes passive NFC tags, and Android removed peer-to-peer NFC beaming (Android Beam) in Android 10.

To deliver an authentic **head-to-head "touch phones to burn an album"** workflow across both ecosystems, BurnDrop uses a **two-stage architecture**:
1. **Stage 1 — Proximity Trigger & Out-of-Band Control (BLE + UWB/RSSI):** Detects when two devices running BurnDrop come within ~15 cm head-to-head, plays the magnetic lock-on animation/haptic, and exchanges peer info, ephemeral public keys, and high-speed transport endpoints over BLE GATT.
2. **Stage 2 — High-Speed Wi-Fi Data Plane:** Upgrades immediately from BLE to a local Wi-Fi link (≥ 10 MB/s) carrying an authenticated, ChaCha20-Poly1305 encrypted, length-prefixed binary protocol over either **Dart TCP sockets** (LAN / `LocalOnlyHotspot` / `WifiP2p` group) or a **Pigeon backpressure byte-pipe** (`MultipeerConnectivity` / Android Nearby Connections)—so full albums transfer in seconds even after users pull their phones apart.

---

## 2. Transfer State Machine

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> ReadyToBurn : Sender opens album / taps Burn
    Idle --> ReadyToReceive : Receiver opens Blank CD / Shelf ready
    ReadyToBurn --> ProximityLockOn : UWB <= 15cm or RSSI+Tap or Radar/QR
    ReadyToReceive --> ProximityLockOn : UWB <= 15cm or RSSI+Tap or Radar/QR
    ProximityLockOn --> BleHandshake : GATT connect + INFO read + control channel (or direct TCP for LAN/QR)
    BleHandshake --> TransportNegotiation : mDNS nonce probe / hotspot or P2P setup
    TransportNegotiation --> DataPlaneConnecting : TCP connect or P2P byte-pipe open
    DataPlaneConnecting --> Burning : HELLO ECDH + ALBUM_OFFER + OFFER_ACCEPT
    Burning --> Verifying : All tracks received
    Verifying --> Completed : Full-file SHA-256 verified + atomic library commit
    Burning --> PausedResumable : Socket drop / interruption
    PausedResumable --> DataPlaneConnecting : Reconnect with resume_file_index & resume_byte_offset
    DataPlaneConnecting --> Failed : Auth rejected / hotspot declined / timeout
    Verifying --> Failed : Checksum mismatch
    Burning --> Cancelled : User cancel
    Completed --> Idle
    Failed --> Idle
    Cancelled --> Idle
```

Exact persisted `transfer_sessions.state` enum values:
`idle`, `readyToBurn`, `readyToReceive`, `proximityLockOn`, `bleHandshake`, `transportNegotiation`, `dataPlaneConnecting`, `burning`, `verifying`, `pausedResumable`, `completed`, `failed`, `cancelled`.

---

## 3. Stage 1 — Discovery & Head-to-Head Proximity Trigger

### Locked BLE GATT Service & Characteristic UUIDs
Discovery runs **only** while the app is foregrounded in `ReadyToBurn` or `ReadyToReceive`.

| Role | Locked 128-bit UUID (RFC 4122 v4) | Properties | Purpose |
| :--- | :--- | :--- | :--- |
| **Primary Service** | `8d2f4100-9c74-4b5e-a316-5f8e2c10d4a1` | Primary | Advertised by both Sender and Receiver peripherals |
| **`INFO` Characteristic** | `8d2f4101-9c74-4b5e-a316-5f8e2c10d4a1` | `READ` | Unencrypted public peer descriptor (replaces adv service data for iOS compatibility) |
| **`HANDSHAKE` Characteristic** | `8d2f4102-9c74-4b5e-a316-5f8e2c10d4a1` | `WRITE`, `NOTIFY` | Ephemeral X25519 pubkey exchange & BLE session negotiation |
| **`CONTROL` Characteristic** | `8d2f4103-9c74-4b5e-a316-5f8e2c10d4a1` | `WRITE`, `NOTIFY` | AEAD-encrypted BLE control messages (compact offer preview, hotspot credentials, cancel) |
| **`UWB_CONFIG` Characteristic** | `8d2f4104-9c74-4b5e-a316-5f8e2c10d4a1` | `READ`, `WRITE`, `NOTIFY` | Same-OS UWB token / FiRa session parameter exchange |
| **CCCD Descriptor** | `00002902-0000-1000-8000-00805f9b34fb` | Standard | Enables notifications on `HANDSHAKE`, `CONTROL`, and `UWB_CONFIG` |

### BLE Advertising Packet (31-Byte Legacy Safe & iOS-Compatible)
Because iOS `CBPeripheralManager.startAdvertising()` only supports `CBAdvertisementDataServiceUUIDsKey` and `CBAdvertisementDataLocalNameKey` (stripping custom Service Data) and legacy BLE advertising packets are limited to **31 bytes**:
- **Primary Advertisement:** Flags (3 B) + Complete 128-bit Service UUID `8d2f4100-9c74-4b5e-a316-5f8e2c10d4a1` (18 B) + short `LocalName` `"BD-<4hex>"` (optional, ≤ 9 B, derived from first 2 bytes of `session_nonce`) → fits cleanly within **31 bytes** on both iOS and Android without `ADVERTISE_FAILED_DATA_TOO_LARGE`.
- **Full Peer Metadata via `INFO` Characteristic (`8d2f4101-...`):** Immediately upon GATT connect, the central reads `INFO` (big-endian binary):
  ```text
  +---------+-------+---------+------------+-------------------+-------------+---------------------+
  | ver(1B) | os(1B)| role(1B)| caps (1B)  | session_nonce(4B) | label_len(1)| device_label (0..32B|
  +---------+-------+---------+------------+-------------------+-------------+---------------------+
  ```
  - `ver`: `0x01`
  - `os`: `0x01` = iOS, `0x02` = Android
  - `role`: `0x01` = Sender (`ReadyToBurn`), `0x02` = Receiver (`ReadyToReceive`)
  - `caps` bitmask:
    - Bit 0 (`0x01`): `UWB` hardware + permission available
    - Bit 1 (`0x02`): `MultipeerConnectivity` (iOS)
    - Bit 2 (`0x04`): `NearbyConnections / WifiP2p` (Android)
    - Bit 3 (`0x08`): `LocalOnlyHotspot` (Android) / `NEHotspotConfiguration` (iOS)
    - Bit 4 (`0x10`): `WiFiAware` (NAN 4.0)
  - `session_nonce`: 4 ephemeral random bytes used to correlate BLE discovery with mDNS `_cdburn._tcp` TXT records.
  - `device_label`: UTF-8 display name (truncated cleanly to ≤ 32 bytes).

### BLE MTU Negotiation & Control Fragmentation
- Android centrals call `gatt.requestMtu(517)` upon connect; iOS queries `maximumWriteValueLength(for:)`.
- Floor payload size if MTU negotiation fails: `20 bytes` (ATT MTU 23 − 3).
- Every message written/notified on `HANDSHAKE`, `CONTROL`, or `UWB_CONFIG` is chunked with a **2-byte fragment header**:
  `[u8 flags (bit 0 = START (0x01), bit 1 = END (0x02))][u8 frag_seq (0..255 wrapping)][payload_chunk]`
- Single-packet messages use `flags = 0x03`, `frag_seq = 0`. Maximum reassembled BLE control message size: **4,096 bytes** (drop & error if exceeded).

### Proximity Lock-On Matrix (Hardware-Realistic v1 Tiers)

| Pair | Tier 1 — UWB (Primary where supported) | Tier 2 — BLE RSSI + Motion (Universal v1 Fallback / Cross-OS Primary) |
| :--- | :--- | :--- |
| **iOS ↔ iOS** (iPhone 11+) | `NINearbyPeerConfiguration` (`NIDiscoveryToken` via `UWB_CONFIG`) | Filtered RSSI ≥ `-48 dBm` for `600 ms` + optional accelerometer bump (`300 ms` window) |
| **Android ↔ Android** (UWB Pixels/flagships, `UWB_RANGING` granted) | `androidx.core.uwb` FiRa Controller/Controlee (`UwbAddress`, Channel, Preamble, Session ID, STS via `UWB_CONFIG`) | Filtered RSSI ≥ `-48 dBm` for `600 ms` + optional accelerometer bump |
| **iOS ↔ Android** & **Non-UWB Phones** (e.g. non-Pro Pixels) | *Experimental / Post-v1* *(Apple `NINearbyAccessoryConfiguration` requires NI Accessory Protocol config blobs that stock `androidx.core.uwb` does not emit natively)* | **v1 Primary Head-to-Head Path:** Filtered moving-average BLE RSSI ≥ `-48 dBm` sustained for `600 ms`, corroborated by gentle tap acceleration spike when available |

### Lock-On Trigger Rules & Always-Available Fallbacks
1. **Tier 1 (Same-OS UWB):** Distance ≤ `0.15 m` sustained for `400 ms` (or `< 0.25 m` with closing velocity) → lock-on haptic + ripple. Any UWB initialization/permission failure degrades silently to Tier 2.
2. **Tier 2 (BLE RSSI + Motion):** Exponential/moving-average RSSI ≥ `-48 dBm` sustained for `600 ms` (with accelerometer bump lowering sustain threshold to `250 ms` at ≥ `-55 dBm`).
3. **Tier 3 (Manual Zero-Touch Fallbacks — Always Accessible):**
   - **Nearby Radar:** Displays all discovered BLE & mDNS `_cdburn._tcp` peers as interactive cards; 1 tap initiates transfer directly.
   - **Burn Code (QR):** Sender renders a compact QR code (`BURN1:...`); Receiver scans via `mobile_scanner` to connect directly with a pinned sender public key.

---

## 4. Stage 2 — Transport Selection & Data-Plane Byte Path

### Same-LAN Detection (Zero Location Permissions Needed)
BurnDrop **never** reads or hashes Wi-Fi router BSSIDs (which conflicts with `neverForLocation` on Android and requires location entitlements on iOS). Instead:
- Every active Sender/Receiver advertises and browses mDNS / Bonjour service **`_cdburn._tcp`** with TXT records:
  `ver=1`, `sid=<32-char lowercase hex session_id>`, `nonce=<8-char hex session_nonce>`, `role=send|recv`, `os=android|ios`, `name=<device_label>`.
- When BLE discovers a peer with `session_nonce`, the local mDNS browser checks if a `_cdburn._tcp` peer with the **same `session_nonce`** is already resolved (or resolves within `1,500 ms`). If yes → **Same LAN confirmed** → connect directly via Dart TCP socket!

### Transport Priority Matrix

| Priority | Pair & Environment | Selected Transport | Data-Plane Byte Path | Friction / UX |
| :---: | :--- | :--- | :--- | :--- |
| **1** | **Any ↔ Any (Same Wi-Fi Router)** | mDNS / Bonjour (`_cdburn._tcp`) matching `session_nonce` | **Dart TCP Socket** (`ServerSocket` / `Socket`) | Zero OS prompts; full LAN speed |
| **2** | **iOS ↔ iOS (Off-Grid)** | `MultipeerConnectivity` (AWDL Peer-to-Peer Wi-Fi) | **Pigeon Byte-Pipe** (`openP2pChannel` / `writeP2pChannel` / `onP2pChannelData`) carrying identical framed wire bytes | Zero Wi-Fi switching; automatic AWDL |
| **3** | **Android ↔ Android (Off-Grid)** | Android `WifiP2pManager` Group Owner IP **or** Nearby Connections (`P2P_POINT_TO_POINT`) | **Dart TCP Socket** (over `WifiP2p` GO `192.168.49.1`) **or** **Pigeon Byte-Pipe** (Nearby `STREAM` payload) | Fully offline high-speed P2P link |
| **4** | **iOS ↔ Android (Off-Grid — Progressive)** | **Wi-Fi Aware (NAN 4.0):** `#available(iOS 26.0, *)` `WiFiAware` ↔ Android `WifiAwareManager` (`_cdburn._tcp`) | **Dart TCP Socket** over NAN link-local IPv6/IPv4 | Used only when both OS/chipsets pass capability check |
| **5** | **iOS ↔ Android (Off-Grid — Universal Primary)** | Android `LocalOnlyHotspot` (with `WifiP2pManager.createGroup()` SoftAP fallback) ↔ iOS `NEHotspotConfigurationManager` | **Dart TCP Socket** over hotspot subnet | Works on all iOS + Android hardware off-grid; single iOS *"Join Wi-Fi Network?"* prompt; auto-teardown on completion/cancel |

### Sequence Diagram: iOS ↔ Android Off-Grid Head-to-Head Burn

```mermaid
sequenceDiagram
    autonumber
    actor S as "Sender (Android Pixel — TCP Server)"
    actor R as "Receiver (iOS — TCP Client)"

    Note over S,R: Stage 1: BLE Discovery & Head-to-Head Proximity
    S->>R: BLE Advertise (Service UUID 8d2f4100-... + LocalName BD-xxxx)
    R->>S: BLE GATT Connect + MTU 517 + Read INFO (os, role, caps, nonce, label)
    Note over S,R: Tier 2 RSSI >= -48dBm + Tap -> Lock-On Haptic & Ripple!
    S-->>R: BLE HANDSHAKE: Exchange ephemeral pubS/pubC for BLE control channel
    S->>R: Encrypted BLE CONTROL: Compact offer preview (Artist, Album, TrackCount, Bytes)

    Note over S,R: Stage 2: Off-Grid Wi-Fi Data Plane Setup
    S->>S: Start LocalOnlyHotspot (or WifiP2p SoftAP) + Dart TCP ServerSocket + connectedDevice FGS
    S->>R: Encrypted BLE CONTROL: HOTSPOT_CREDS (SSID, WPA2 Pass, Host IP, TCP Port, pubS)
    R->>R: NEHotspotConfigurationManager.apply(SSID, Pass, joinOnce=true)
    Note right of R: Receiver taps "Join" on native iOS system prompt
    R->>S: Dart TCP Connect over Hotspot

    Note over S,R: Stage 3: Authenticated Encrypted Wire Protocol & Resumable Burn
    R->>S: 0x01 HELLO (66B: ver, role=2, sid, pubC, nonceC)
    S->>R: 0x01 HELLO (66B: ver, role=1, sid, pubS, nonceS) [R pins pubS == oob_pubS]
    Note over S,R: HKDF(ECDH||ble_psk, salt=SHA256("burndrop/v1"||C||S)) -> k_c2s, k_s2c, sas_seed
    S->>R: 0x02 ALBUM_OFFER [AEAD] (Full JSON manifest + Cover art bytes)
    Note right of R: Duplicate check + Free disk check + Codec check -> User taps "Accept Burn"
    R->>S: 0x03 OFFER_ACCEPT [AEAD] (accepted=1, policy, resume_file_index=0, resume_byte_offset=0)
    loop For each track (256 KiB FILE_CHUNK frames)
        S->>R: 0x04 FILE_CHUNK [AEAD] (file_index, byte_offset, chunk_len, bytes)
        R-->>S: 0x05 FILE_ACK [AEAD] (file_index, committed_offset) [every 1-2 MiB & EOF]
    end
    R->>R: Full-file SHA-256 verification (0..EOF) + Atomic commit to A-Z Library
    R->>S: 0x06 BURN_COMPLETE [AEAD] (status=0 ok, summary)
    R->>R: Remove temporary NEHotspotConfiguration
    S->>S: Stop LocalOnlyHotspot + Stop connectedDevice FGS
```

---

## 5. Stage 3 — Locked Binary Wire Framing, Cryptography & Resumability

> **Endianness & Role Convention:** All multi-byte integers are **Big-Endian (network byte order)**. On every data-plane connection (TCP or Pigeon byte-pipe), **Receiver = Client** (initiates connection and speaks first) and **Sender = Server** (listens and responds).

### Outer Framing Format
Every frame on the data plane (including `HELLO`) uses:
```text
+-----------------------+-------------------+-------------------------------------+
| length (4B uint32 BE) | type (1B uint8)   | payload (length - 1 bytes)          |
+-----------------------+-------------------+-------------------------------------+
```
- **`length`** = byte count **after** the 4-byte length field (`1 + payload.length`).
- **Minimum `length`:** `1` (empty payload). **Maximum `length`:** `16,777,216` bytes (`16 MiB`). Frames outside `[1, 16 MiB]` immediately terminate the connection with `ERROR(PROTOCOL_VIOLATION)`.

### Cryptographic Handshake (`0x01 HELLO`) & Transcript-Bound Key Schedule
`HELLO` is exchanged in **plaintext** in both directions immediately upon opening the data-plane stream (works identically across BLE-bootstrapped Hotspot, Same-Wi-Fi mDNS, Nearby Radar, QR Burn Code, and localhost tests):

**`0x01 HELLO` Payload (Fixed 66 Bytes — exact length required):**
```text
+----------+----------+-------------------+--------------------+-------------------+
| ver (1B) | role(1B) | session_id (16B)  | x25519_pub (32B)   | conn_nonce (16B)  |
+----------+----------+-------------------+--------------------+-------------------+
```
- `ver`: `0x01` (mismatch → send plaintext `ERROR(VERSION_MISMATCH)` and close).
- `role`: `0x01` = Sender (Server), `0x02` = Receiver (Client). **Anti-reflection check:** Server MUST verify `C_HELLO.role == 0x02` and Client MUST verify `S_HELLO.role == 0x01` (violation → plaintext `ERROR(PROTOCOL_VIOLATION)` and close).
- `session_id`: 16 raw bytes of the session UUID v4. On direct mDNS Nearby Radar connections where the receiver did not learn `sid` out-of-band, Client may send 16 zero bytes (`0x00 * 16`) meaning "join Sender's currently armed `readyToBurn` session" (Server echoes its active 16-byte `session_id` in `S_HELLO`). For resume or explicit `sid` connections, an unknown or expired `session_id` emits plaintext `ERROR(SESSION_UNKNOWN)` and closes.
- `x25519_pub`: 32-byte ephemeral X25519 public key (`pubC` for Receiver, `pubS` for Sender).
- `conn_nonce`: 16-byte cryptographically random per-connection nonce (`nonceC` for Receiver, `nonceS` for Sender).
- **Out-of-Band Key Pinning (QR & BLE Paths — MITM Prevention):**
  - When `expected_pubS` was delivered out-of-band via QR Burn Code or BLE `HANDSHAKE`, Client (Receiver) MUST verify `S_HELLO.x25519_pub == expected_pubS` in constant time before deriving keys. Similarly, on BLE-bootstrapped connections where `expected_pubC` was exchanged over BLE `HANDSHAKE`, Server (Sender) MUST verify `C_HELLO.x25519_pub == expected_pubC` in constant time. Any mismatch immediately emits plaintext `ERROR(AUTH_FAILED)` and terminates the connection.
- **Transcript Hash & HKDF-SHA256 Key Schedule:**
  1. `transcript = SHA-256(utf8("burndrop/v1") || C_HELLO_66B || S_HELLO_66B)` (32 bytes — hashes the exact 66-byte raw `HELLO` payloads in `Client || Server` order).
  2. `ecdh = X25519(sk_local, pub_remote)` (32 bytes).
  3. `ikm = ecdh || oob_ble_psk` where `oob_ble_psk` is the 32-byte PSK derived from the BLE `HANDSHAKE` channel when BLE-bootstrapped, or empty (`0 bytes`) on direct LAN / Nearby Radar / QR connections.
  4. Derive 96 bytes of key material:
     ```text
     key_block (96B) = HKDF-SHA256(
         ikm  = ikm,
         salt = transcript,
         info = utf8("burndrop/v1/keys"),
         len  = 96
     )
     k_c2s    = key_block[0..31]   // Receiver -> Sender ChaCha20-Poly1305 key
     k_s2c    = key_block[32..63]  // Sender   -> Receiver ChaCha20-Poly1305 key
     sas_seed = key_block[64..95]  // 6-digit Short Authentication String seed
     ```
  5. **6-Digit Short Authentication String (SAS) for Non-OOB Links (Nearby Radar / Same-LAN):**
     - `sas_code = (uint32_be(sas_seed[0..3]) % 1000000)` formatted zero-padded `000000`–`999999`.
     - Displayed on both transfer overlays during non-OOB Radar/LAN burns so users can visually confirm no local Wi-Fi MITM (while QR/BLE paths are cryptographically pinned via `expected_pubS` / `oob_ble_psk`; on Radar/LAN without manual SAS check, unauthenticated ECDH MITM risk is explicitly accepted).

### Pre-Handshake vs. Post-Handshake Encryption & AEAD Rules (`ChaCha20-Poly1305`)
- **Pre-Handshake `0xFF ERROR`:** Before BOTH `HELLO` frames complete and traffic keys are derived (`VERSION_MISMATCH`, `SESSION_UNKNOWN`, `AUTH_FAILED`, `PROTOCOL_VIOLATION`), `0xFF ERROR` is sent in **plaintext** and the connection closes immediately.
- **Post-Handshake Frames (every frame after both `HELLO`s complete, including `0xFF ERROR`):**
  - Outer `type` byte stays cleartext and is bound as **AAD** (`aad = [u8 type]`) so type tampering fails Poly1305 authentication.
  - Wire `payload` = `ciphertext || tag (16 bytes)` from `ChaCha20-Poly1305(key = k_dir, nonce = nonce_96bit, plaintext = inner_payload, aad = [u8 type])`.
  - **`nonce_96bit` (12 bytes):** `[4 bytes 0x00000000][8 bytes uint64 BE frame_counter]`, starting at `0` independently per direction (`k_c2s` and `k_s2c`) and incremented by `1` per frame. Reject and close immediately if `frame_counter` would overflow (`>= 0xFFFFFFFFFFFFFFFF`).
  - **AEAD Failure Handling:** On ANY Poly1305 authentication failure, close the socket immediately without replying and transition to `failed` (`AUTH_FAILED`).
  - **Exact Payload Length Rule:** Every frame parser MUST verify exact decrypted payload byte length matches the sum of fixed fields and declared length-prefixed fields; trailing unparsed bytes MUST trigger `ERROR(PROTOCOL_VIOLATION)` and close.

### Exact Decrypted Inner Payload Layouts

| `type` | Name | Direction | Exact Decrypted Payload Layout (Big-Endian) |
| :---: | :--- | :--- | :--- |
| `0x01` | `HELLO` | R → S, then S → R | *(Plaintext, exact 66 B)* `[u8 ver=1][u8 role][16B sid][32B pub][16B conn_nonce]` |
| `0x02` | `ALBUM_OFFER` | S → R | `[u32 json_len][utf8 json manifest][u32 cover_len][cover_bytes]` *(always sent on data plane; caps: `json_len ≤ 2 MiB`, `cover_len ≤ 5 MiB`, `tracks ≤ 500`; exact total length = `4 + json_len + 4 + cover_len`)* |
| `0x03` | `OFFER_ACCEPT` | R → S | *(Exact 12 B)* `[u8 accepted (0=no, 1=yes)][u8 policy (0=keep_both, 1=replace)][u16 resume_file_index][u64 resume_byte_offset]` |
| `0x04` | `FILE_CHUNK` | S → R | `[u16 file_index][u64 byte_offset][u32 chunk_len][raw_bytes (chunk_len bytes)]` *(default `chunk_len = 262,144 B` / 256 KiB; max `1 MiB`; exact total length = `14 + chunk_len`)* |
| `0x05` | `FILE_ACK` | R → S | *(Exact 10 B)* `[u16 file_index][u64 committed_offset]` (sent every 1–2 MiB and unconditionally at EOF of each track) |
| `0x06` | `BURN_COMPLETE` | R → S | `[u8 status (0=ok, 1=hash_mismatch)][utf8 summary]` |
| `0xFF` | `ERROR` | Both | `[u8 error_code][utf8 message]` *(plaintext pre-HELLO completion, AEAD-encrypted post-HELLO)* |

#### `OFFER_ACCEPT` Edge-Case Semantics
- **`accepted == 0`:** Clean user/duplicate cancellation. Sender closes the transfer cleanly and transitions to `cancelled` (not `failed`); Receiver cleans up pending state.
- **`accepted == 1` with `resume_file_index == track_count` and `resume_byte_offset == 0`:** All tracks were already staged on disk prior to an earlier disconnect. Sender sends **zero** `FILE_CHUNK` frames and awaits Receiver's full-file SHA-256 verification and `0x06 BURN_COMPLETE`.
- **Bounds Check:** If `resume_file_index > track_count`, or (`resume_file_index == track_count` and `resume_byte_offset != 0`), or `resume_byte_offset > tracks[resume_file_index].size_bytes`, Sender responds with `ERROR(PROTOCOL_VIOLATION)` and closes.

#### `ALBUM_OFFER` JSON Manifest Schema
```json
{
  "session_id": "550e8400-e29b-41d4-a716-446655440000",
  "artist_name": "Analog Drift",
  "album_title": "Cassette Horizons",
  "release_year": 1998,
  "burned_from_name": "Pixel 9 Pro",
  "content_fingerprint": "<64-char lowercase hex sha256 per burndrop-fp-v1>",
  "cover_mime_type": "image/png",
  "total_bytes": 3175332,
  "tracks": [
    {
      "index": 0,
      "disc_number": 1,
      "track_number": 1,
      "title": "Tape Warmup",
      "duration_ms": 12000,
      "mime_type": "audio/wav",
      "size_bytes": 1058444,
      "sha256": "<64-char lowercase hex>"
    }
  ]
}
```
*(Note: Receiver ignores any sender filename/sort_key hints, validates `mime_type` against the allowlist, verifies `content_fingerprint` locally from `tracks`, checks free storage `≥ total_bytes * 1.15 + 50 MiB`, and synthesizes safe local paths.)*

#### Locked `ERROR` Codes (`0xFF`)
| Code | Constant | Meaning |
| :---: | :--- | :--- |
| `0x01` | `USER_CANCELLED` | Either peer cancelled the burn |
| `0x02` | `DISK_FULL` | Receiver lacks required free disk space (`total_bytes * 1.15 + 50 MiB`) |
| `0x03` | `UNSUPPORTED_CODEC` | Non-allowlisted MIME type or unplayable codec rejected by user |
| `0x04` | `TIMEOUT` | Handshake, accept prompt, or data stream inactivity timeout |
| `0x05` | `HASH_MISMATCH` | Full-file SHA-256 verification failed after receiving all chunks |
| `0x06` | `AUTH_FAILED` | OOB `pubS`/`pubC` pin mismatch or AEAD tag failure |
| `0x07` | `PROTOCOL_VIOLATION` | Invalid frame length, unexpected state message, out-of-bounds offset/index, or cap exceeded |
| `0x08` | `SESSION_UNKNOWN` | Requested resume `session_id` does not exist or has expired |
| `0x09` | `VERSION_MISMATCH` | Unsupported `HELLO.ver` |
| `0x0A` | `OFFER_DECLINED` | Receiver explicitly declined the album offer or duplicate dialog |
| `0x7F` | `INTERNAL` | Unexpected I/O or OS error |

### Resumability & Recovery Rules
1. Receiver writes chunks sequentially to `<ApplicationSupportDirectory>/incoming/<session_id>/tracks/<file_index>.part`, checking `byte_offset == current_file_length` on every `FILE_CHUNK`.
2. Receiver flushes `.part` data to disk before emitting `FILE_ACK` and persisting `(resume_file_index, resume_byte_offset, bytes_transferred, updated_at)` to `transfer_sessions`.
3. On unexpected socket drop during `Burning`:
   - Both sides transition to `pausedResumable` and retain staging files + `manifest_json` for **24 hours** (`expires_at`).
   - Reconnecting with the same `session_id` performs a fresh `HELLO` with new `conn_nonce` values (deriving fresh traffic keys and resetting AEAD counters to `0`), sends `ALBUM_OFFER`, and Receiver inspects its `.part` files on disk (clamping any truncated/corrupt tail > `size_bytes` back to `0`) to send `OFFER_ACCEPT(accepted=1, resume_file_index, resume_byte_offset)`.
   - Sender seeks directly to `resume_byte_offset` of `resume_file_index`—completed tracks are never re-transferred.
   - Upon reaching EOF of a resumed track, Receiver computes streaming SHA-256 across the **entire file (`0..EOF`)**, guaranteeing end-to-end integrity across interruptions.

---

## 6. QR Burn Code Payload Specification

For zero-BLE / crowded-RF fallback pairing, Sender encodes a binary-packed URI string rendered by `qr_flutter` and scanned by `mobile_scanner`:

```text
BURN1:<base64url_no_padding(payload_bytes)>
```

**`payload_bytes` Binary Layout (Big-Endian):**
```text
[u8 ver = 0x01]
[16B session_id]
[4B session_nonce]
[32B sender_x25519_pubS]
[u8 flags]                 // bit 0 (0x01) = has_hotspot_creds, bit 1 (0x02) = has_lan_endpoint
[u8 host_len][utf8 host]   // IPv4/IPv6 string (empty if host_len == 0)
[u16 port]                 // TCP listening port (big-endian)
[if flags & 0x01: u8 ssid_len, utf8 ssid, u8 pass_len, utf8 passphrase]
[u8 label_len][utf8 device_label]
```

- **Security:** Because `sender_x25519_pubS` is carried visually inside the QR code, Receiver pins `S_HELLO.x25519_pub == sender_x25519_pubS` during `0x01 HELLO`, delivering server-authenticated ECDH + transcript-bound ChaCha20-Poly1305 AEAD with MITM resistance against rogue Wi-Fi senders (while BLE-bootstrapped sessions mutually bind both peers via `oob_ble_psk` and pinned `expected_pubS`/`expected_pubC`).
