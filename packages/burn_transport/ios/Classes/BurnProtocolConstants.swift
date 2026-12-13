import Foundation

/// Locked BLE GATT UUIDs, capability bitmask constants, binary INFO codec,
/// and 2-byte BLE fragmentation/reassembly state machine per TRANSFER_PROTOCOL.md §3.
enum BurnProtocolConstants {
  static let protocolVersion: UInt8 = 0x01
  static let osIos: UInt8 = 0x01
  static let osAndroid: UInt8 = 0x02
  static let roleSend: UInt8 = 0x01
  static let roleReceive: UInt8 = 0x02

  // Capability bitmask bits
  static let capUwb: Int64 = 1 << 0             // 0x01
  static let capMultipeer: Int64 = 1 << 1       // 0x02
  static let capNearbyWifiP2p: Int64 = 1 << 2   // 0x04
  static let capHotspot: Int64 = 1 << 3         // 0x08
  static let capWifiAware: Int64 = 1 << 4       // 0x10

  // Locked 128-bit RFC 4122 v4 BLE GATT UUIDs
  static let serviceUUIDString = "8d2f4100-9c74-4b5e-a316-5f8e2c10d4a1"
  static let charInfoUUIDString = "8d2f4101-9c74-4b5e-a316-5f8e2c10d4a1"
  static let charHandshakeUUIDString = "8d2f4102-9c74-4b5e-a316-5f8e2c10d4a1"
  static let charControlUUIDString = "8d2f4103-9c74-4b5e-a316-5f8e2c10d4a1"
  static let charUwbConfigUUIDString = "8d2f4104-9c74-4b5e-a316-5f8e2c10d4a1"

  // Bonjour & MultipeerConnectivity service types
  static let bonjourServiceType = "_cdburn._tcp"
  static let multipeerServiceType = "burnp2p"

  // BLE fragmentation constants
  static let fragFlagStart: UInt8 = 0x01
  static let fragFlagEnd: UInt8 = 0x02
  static let fragHeaderBytes = 2
  static let maxReassembledBleMessage = 4096
  static let minAttPayloadBytes = 20
  static let maxDeviceLabelBytes = 32

  // Proximity thresholds (TRANSFER_PROTOCOL.md §3)
  static let uwbLockDistanceMeters: Double = 0.15
  static let uwbLockSustainSec: TimeInterval = 0.40
  static let uwbClosingDistanceMeters: Double = 0.25
  static let rssiLockThresholdDbm: Double = -48.0
  static let rssiLockSustainSec: TimeInterval = 0.60
  static let rssiBumpThresholdDbm: Double = -55.0
  static let rssiBumpSustainSec: TimeInterval = 0.25
  static let bumpCorrelationWindowSec: TimeInterval = 0.30
  static let lockOnCooldownSec: TimeInterval = 4.0

  struct PeerInfoPayload {
    let version: UInt8
    let os: TransportOs
    let role: TransportRole
    let capabilitiesMask: Int64
    let sessionNonceHex: String
    let deviceLabel: String
  }

  static func encodeInfoPayload(
    role: TransportRole,
    capabilitiesMask: Int64,
    sessionNonceHex: String,
    deviceLabel: String
  ) -> Data {
    let nonceBytes = hexToBytes4(sessionNonceHex)
    let labelData = truncateUtf8(deviceLabel, maxBytes: maxDeviceLabelBytes)
    var out = Data(capacity: 9 + labelData.count)
    out.append(protocolVersion)
    out.append(osIos)
    out.append(role == .send ? roleSend : roleReceive)
    out.append(UInt8(capabilitiesMask & 0xFF))
    out.append(nonceBytes)
    out.append(UInt8(labelData.count))
    out.append(labelData)
    return out
  }

  static func decodeInfoPayload(_ data: Data) -> PeerInfoPayload? {
    guard data.count >= 9 else { return nil }
    let bytes = [UInt8](data)
    let version = bytes[0]
    let os: TransportOs
    switch bytes[1] {
    case osIos:
      os = .ios
    case osAndroid:
      os = .android
    default:
      os = .unknown
    }
    let role: TransportRole
    switch bytes[2] {
    case roleSend:
      role = .send
    case roleReceive:
      role = .receive
    default:
      return nil
    }
    let caps = Int64(bytes[3])
    let nonceHex = bytes[4..<8].map { String(format: "%02x", $0) }.joined()
    let labelLen = Int(bytes[8])
    guard labelLen <= maxDeviceLabelBytes, 9 + labelLen <= bytes.count else {
      return nil
    }
    let label: String
    if labelLen == 0 {
      label = "BurnDrop Peer"
    } else {
      label = String(decoding: bytes[9..<(9 + labelLen)], as: UTF8.self)
    }
    return PeerInfoPayload(
      version: version,
      os: os,
      role: role,
      capabilitiesMask: caps,
      sessionNonceHex: nonceHex,
      deviceLabel: label
    )
  }

  static func shortLocalName(sessionNonceHex: String) -> String {
    let hex = sessionNonceHex.lowercased().filter { "0123456789abcdef".contains($0) }
    let padded = hex.padding(toLength: 4, withPad: "0", startingAt: 0)
    return "BD-\(String(padded.prefix(4)))"
  }

  static func hexToBytes4(_ hex: String) -> Data {
    let clean = hex.lowercased().filter { "0123456789abcdef".contains($0) }
      .padding(toLength: 8, withPad: "0", startingAt: 0)
    var data = Data(capacity: 4)
    var index = clean.startIndex
    for _ in 0..<4 {
      let next = clean.index(index, offsetBy: 2)
      let byte = UInt8(clean[index..<next], radix: 16) ?? 0
      data.append(byte)
      index = next
    }
    return data
  }

  static func truncateUtf8(_ text: String, maxBytes: Int) -> Data {
    let full = Data(text.utf8)
    guard full.count > maxBytes else { return full }
    var end = maxBytes
    while end > 0 && (full[end] & 0xC0) == 0x80 {
      end -= 1
    }
    return full.prefix(end)
  }

  static func fragmentBleMessage(_ payload: Data, maxAttPayloadBytes: Int) -> [Data] {
    let effectiveAtt = max(minAttPayloadBytes, maxAttPayloadBytes)
    let maxChunk = max(1, effectiveAtt - fragHeaderBytes)
    if payload.isEmpty {
      return [Data([fragFlagStart | fragFlagEnd, 0])]
    }
    var packets: [Data] = []
    var offset = 0
    var seq: UInt8 = 0
    while offset < payload.count {
      let remaining = payload.count - offset
      let chunkLen = min(maxChunk, remaining)
      var flags: UInt8 = 0
      if offset == 0 { flags |= fragFlagStart }
      if offset + chunkLen >= payload.count { flags |= fragFlagEnd }
      var packet = Data(capacity: fragHeaderBytes + chunkLen)
      packet.append(flags)
      packet.append(seq)
      packet.append(payload[offset..<(offset + chunkLen)])
      packets.append(packet)
      offset += chunkLen
      seq = seq &+ 1
    }
    return packets
  }
}

final class BurnBleReassembler {
  enum Result {
    case incomplete
    case complete(Data)
    case error(String)
  }

  private var buffer = Data()
  private var active = false
  private var expectedSeq: UInt8 = 0

  func feed(_ packet: Data) -> Result {
    guard packet.count >= BurnProtocolConstants.fragHeaderBytes else {
      reset()
      return .error("BLE fragment shorter than 2-byte header")
    }
    let flags = packet[0]
    let seq = packet[1]
    let isStart = (flags & BurnProtocolConstants.fragFlagStart) != 0
    let isEnd = (flags & BurnProtocolConstants.fragFlagEnd) != 0
    let chunk = packet.subdata(in: BurnProtocolConstants.fragHeaderBytes..<packet.count)

    if isStart {
      buffer.removeAll(keepingCapacity: true)
      active = true
      expectedSeq = seq
    } else if !active {
      return .error("Non-START BLE fragment received without active message")
    }

    guard seq == expectedSeq else {
      reset()
      return .error("Out-of-order BLE fragment seq=\(seq) expected=\(expectedSeq)")
    }
    expectedSeq = expectedSeq &+ 1

    if buffer.count + chunk.count > BurnProtocolConstants.maxReassembledBleMessage {
      reset()
      return .error("Reassembled BLE message exceeds \(BurnProtocolConstants.maxReassembledBleMessage) bytes")
    }

    buffer.append(chunk)
    if isEnd {
      let completed = buffer
      reset()
      return .complete(completed)
    }
    return .incomplete
  }

  func reset() {
    buffer.removeAll(keepingCapacity: false)
    active = false
    expectedSeq = 0
  }
}
