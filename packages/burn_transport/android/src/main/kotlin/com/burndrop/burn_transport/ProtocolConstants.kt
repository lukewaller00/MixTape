package com.burndrop.burn_transport

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID

/**
 * Locked BLE GATT UUIDs, capability bitmask constants, binary INFO characteristic
 * codec, and 2-byte BLE fragmentation/reassembly state machine per TRANSFER_PROTOCOL.md §3.
 */
internal object ProtocolConstants {
    const val PROTOCOL_VERSION: Byte = 0x01
    const val OS_IOS: Byte = 0x01
    const val OS_ANDROID: Byte = 0x02
    const val ROLE_SEND: Byte = 0x01
    const val ROLE_RECEIVE: Byte = 0x02

    // Locked capability bits (ARCHITECTURE.md §10 / TRANSFER_PROTOCOL.md §3)
    const val CAP_UWB: Long = 1L shl 0             // 0x01
    const val CAP_MULTIPEER: Long = 1L shl 1       // 0x02
    const val CAP_NEARBY_WIFI_P2P: Long = 1L shl 2 // 0x04
    const val CAP_HOTSPOT: Long = 1L shl 3         // 0x08
    const val CAP_WIFI_AWARE: Long = 1L shl 4      // 0x10

    // Locked 128-bit RFC 4122 v4 BLE GATT UUIDs (TRANSFER_PROTOCOL.md §3)
    val SERVICE_UUID: UUID = UUID.fromString("8d2f4100-9c74-4b5e-a316-5f8e2c10d4a1")
    val CHAR_INFO_UUID: UUID = UUID.fromString("8d2f4101-9c74-4b5e-a316-5f8e2c10d4a1")
    val CHAR_HANDSHAKE_UUID: UUID = UUID.fromString("8d2f4102-9c74-4b5e-a316-5f8e2c10d4a1")
    val CHAR_CONTROL_UUID: UUID = UUID.fromString("8d2f4103-9c74-4b5e-a316-5f8e2c10d4a1")
    val CHAR_UWB_CONFIG_UUID: UUID = UUID.fromString("8d2f4104-9c74-4b5e-a316-5f8e2c10d4a1")
    val CCCD_UUID: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

    // mDNS / Bonjour service type & Nearby Connections service ID
    const val MDNS_SERVICE_TYPE = "_cdburn._tcp."
    const val NEARBY_SERVICE_ID = "com.burndrop.burndrop.p2p"

    // BLE fragmentation constants
    const val FRAG_FLAG_START: Int = 0x01
    const val FRAG_FLAG_END: Int = 0x02
    const val FRAG_HEADER_BYTES: Int = 2
    const val MAX_REASSEMBLED_BLE_MESSAGE: Int = 4096
    const val MIN_ATT_PAYLOAD_BYTES: Int = 20
    const val DEFAULT_REQUESTED_MTU: Int = 517
    const val MAX_DEVICE_LABEL_BYTES: Int = 32

    // Proximity lock-on thresholds (TRANSFER_PROTOCOL.md §3)
    const val UWB_LOCK_DISTANCE_METERS: Double = 0.15
    const val UWB_LOCK_SUSTAIN_MS: Long = 400L
    const val UWB_CLOSING_DISTANCE_METERS: Double = 0.25
    const val RSSI_LOCK_THRESHOLD_DBM: Double = -48.0
    const val RSSI_LOCK_SUSTAIN_MS: Long = 600L
    const val RSSI_BUMP_THRESHOLD_DBM: Double = -55.0
    const val RSSI_BUMP_SUSTAIN_MS: Long = 250L
    const val BUMP_CORRELATION_WINDOW_MS: Long = 300L
    const val LOCK_ON_COOLDOWN_MS: Long = 4000L

    data class PeerInfoPayload(
        val version: Int,
        val os: TransportOs,
        val role: TransportRole,
        val capabilitiesMask: Long,
        val sessionNonceHex: String,
        val deviceLabel: String,
    )

    /**
     * Encodes the BLE INFO characteristic binary payload:
     * `[ver(1B)][os(1B)][role(1B)][caps(1B)][session_nonce(4B)][label_len(1B)][device_label(0..32B)]`
     */
    fun encodeInfoPayload(
        role: TransportRole,
        capabilitiesMask: Long,
        sessionNonceHex: String,
        deviceLabel: String,
    ): ByteArray {
        val nonceBytes = hexToBytes4(sessionNonceHex)
        val labelUtf8 = truncateUtf8(deviceLabel, MAX_DEVICE_LABEL_BYTES)
        val buffer = ByteBuffer.allocate(9 + labelUtf8.size).order(ByteOrder.BIG_ENDIAN)
        buffer.put(PROTOCOL_VERSION)
        buffer.put(OS_ANDROID)
        buffer.put(if (role == TransportRole.SEND) ROLE_SEND else ROLE_RECEIVE)
        buffer.put((capabilitiesMask and 0xFFL).toByte())
        buffer.put(nonceBytes)
        buffer.put(labelUtf8.size.toByte())
        buffer.put(labelUtf8)
        return buffer.array()
    }

    /**
     * Decodes a peer's BLE INFO characteristic payload, returning null if malformed.
     */
    fun decodeInfoPayload(bytes: ByteArray): PeerInfoPayload? {
        if (bytes.size < 9) return null
        val version = bytes[0].toInt() and 0xFF
        val os = when (bytes[1]) {
            OS_IOS -> TransportOs.IOS
            OS_ANDROID -> TransportOs.ANDROID
            else -> TransportOs.UNKNOWN
        }
        val role = when (bytes[2]) {
            ROLE_SEND -> TransportRole.SEND
            ROLE_RECEIVE -> TransportRole.RECEIVE
            else -> return null
        }
        val caps = (bytes[3].toInt() and 0xFF).toLong()
        val nonceHex = bytesToHex(bytes, 4, 4)
        val labelLen = bytes[8].toInt() and 0xFF
        if (labelLen > MAX_DEVICE_LABEL_BYTES || 9 + labelLen > bytes.size) {
            return null
        }
        val label = if (labelLen == 0) {
            "BurnDrop Peer"
        } else {
            String(bytes, 9, labelLen, Charsets.UTF_8)
        }
        return PeerInfoPayload(
            version = version,
            os = os,
            role = role,
            capabilitiesMask = caps,
            sessionNonceHex = nonceHex,
            deviceLabel = label,
        )
    }

    fun shortLocalName(sessionNonceHex: String): String {
        val clean = sessionNonceHex.lowercase().filter { it in '0'..'9' || it in 'a'..'f' }
        val prefix = clean.padEnd(4, '0').take(4)
        return "BD-$prefix"
    }

    fun hexToBytes4(hex: String): ByteArray {
        val clean = hex.lowercase().filter { it in '0'..'9' || it in 'a'..'f' }
            .padEnd(8, '0')
            .take(8)
        return ByteArray(4) { i ->
            clean.substring(i * 2, i * 2 + 2).toInt(16).toByte()
        }
    }

    fun bytesToHex(bytes: ByteArray, offset: Int = 0, length: Int = bytes.size - offset): String {
        val sb = StringBuilder(length * 2)
        for (i in offset until (offset + length)) {
            val v = bytes[i].toInt() and 0xFF
            sb.append("0123456789abcdef"[v ushr 4])
            sb.append("0123456789abcdef"[v and 0x0F])
        }
        return sb.toString()
    }

    fun truncateUtf8(text: String, maxBytes: Int): ByteArray {
        val full = text.toByteArray(Charsets.UTF_8)
        if (full.size <= maxBytes) return full
        var end = maxBytes
        // Avoid slicing inside a UTF-8 multi-byte code point continuation (10xxxxxx).
        while (end > 0 && (full[end].toInt() and 0xC0) == 0x80) {
            end--
        }
        return full.copyOf(end)
    }

    /**
     * Splits an outgoing BLE control/handshake payload into 2-byte-header fragments:
     * `[u8 flags (bit0=START, bit1=END)][u8 frag_seq][chunk]`.
     */
    fun fragmentBleMessage(payload: ByteArray, maxAttPayloadBytes: Int): List<ByteArray> {
        val effectiveAtt = maxOf(MIN_ATT_PAYLOAD_BYTES, maxAttPayloadBytes)
        val maxChunk = maxOf(1, effectiveAtt - FRAG_HEADER_BYTES)
        if (payload.isEmpty()) {
            return listOf(byteArrayOf((FRAG_FLAG_START or FRAG_FLAG_END).toByte(), 0))
        }
        val chunks = mutableListOf<ByteArray>()
        var offset = 0
        var seq = 0
        while (offset < payload.size) {
            val remaining = payload.size - offset
            val chunkLen = minOf(maxChunk, remaining)
            var flags = 0
            if (offset == 0) flags = flags or FRAG_FLAG_START
            if (offset + chunkLen >= payload.size) flags = flags or FRAG_FLAG_END
            val packet = ByteArray(FRAG_HEADER_BYTES + chunkLen)
            packet[0] = flags.toByte()
            packet[1] = (seq and 0xFF).toByte()
            System.arraycopy(payload, offset, packet, FRAG_HEADER_BYTES, chunkLen)
            chunks.add(packet)
            offset += chunkLen
            seq = (seq + 1) and 0xFF
        }
        return chunks
    }
}

/**
 * Per-(peer, characteristic) reassembler enforcing the 4,096-byte BLE message cap
 * and sequential fragment ordering per TRANSFER_PROTOCOL.md §3.
 */
internal class BleMessageReassembler {
    private var buffer = ByteArray(0)
    private var active = false
    private var expectedSeq = 0

    sealed class Result {
        data object Incomplete : Result()
        data class Complete(val payload: ByteArray) : Result()
        data class Error(val reason: String) : Result()
    }

    fun feed(packet: ByteArray): Result {
        if (packet.size < ProtocolConstants.FRAG_HEADER_BYTES) {
            reset()
            return Result.Error("BLE fragment shorter than 2-byte header")
        }
        val flags = packet[0].toInt() and 0xFF
        val seq = packet[1].toInt() and 0xFF
        val isStart = (flags and ProtocolConstants.FRAG_FLAG_START) != 0
        val isEnd = (flags and ProtocolConstants.FRAG_FLAG_END) != 0
        val chunkLen = packet.size - ProtocolConstants.FRAG_HEADER_BYTES

        if (isStart) {
            buffer = ByteArray(0)
            active = true
            expectedSeq = seq
        } else if (!active) {
            return Result.Error("Received non-START BLE fragment without active message")
        }

        if (seq != expectedSeq) {
            reset()
            return Result.Error("Out-of-order BLE fragment seq=$seq expected=$expectedSeq")
        }
        expectedSeq = (expectedSeq + 1) and 0xFF

        if (buffer.size + chunkLen > ProtocolConstants.MAX_REASSEMBLED_BLE_MESSAGE) {
            reset()
            return Result.Error(
                "Reassembled BLE message exceeds ${ProtocolConstants.MAX_REASSEMBLED_BLE_MESSAGE} bytes"
            )
        }

        val next = ByteArray(buffer.size + chunkLen)
        if (buffer.isNotEmpty()) {
            System.arraycopy(buffer, 0, next, 0, buffer.size)
        }
        if (chunkLen > 0) {
            System.arraycopy(packet, ProtocolConstants.FRAG_HEADER_BYTES, next, buffer.size, chunkLen)
        }
        buffer = next

        return if (isEnd) {
            val completed = buffer
            reset()
            Result.Complete(completed)
        } else {
            Result.Incomplete
        }
    }

    fun reset() {
        buffer = ByteArray(0)
        active = false
        expectedSeq = 0
    }
}
