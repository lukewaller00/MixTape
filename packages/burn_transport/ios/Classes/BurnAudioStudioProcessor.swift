import AVFoundation
import Foundation

/// Native iOS audio DSP processor powered by `AVAssetReader`, `AVAssetWriter`,
/// and `AVAudioFile` for waveform extraction, sample-accurate trimming,
/// dB gain with soft-limiting, cosine fades, and `.m4a` / `.wav` export.
final class BurnAudioStudioProcessor {
  static func analyzeAudioFile(
    filePath: String,
    bucketCount: Int
  ) throws -> AudioAnalysisResult {
    let url = URL(fileURLWithPath: filePath)
    let asset = AVURLAsset(url: url)
    let tracks = asset.tracks(withMediaType: .audio)
    guard let track = tracks.first else {
      throw NSError(domain: "BurnAudioStudio", code: 1, userInfo: [NSLocalizedDescriptionKey: "No audio track found"])
    }

    let safeBuckets = max(8, min(512, bucketCount))
    let formatDesc = track.formatDescriptions.first as! CMAudioFormatDescription?
    let asbd = formatDesc.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
    let sampleRate = Int64(asbd?.mSampleRate ?? 44100)
    let channels = Int64(max(1, asbd?.mChannelsPerFrame ?? 2))

    let reader = try AVAssetReader(asset: asset)
    let outputSettings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVLinearPCMBitDepthKey: 32,
      AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsNonInterleaved: false,
    ]
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
    output.alwaysCopiesSampleData = false
    reader.add(output)
    reader.startReading()

    let durationSec = CMTimeGetSeconds(asset.duration)
    let estimatedFrames = max(1, Int64(durationSec * Double(sampleRate)))
    var peaks = [Double](repeating: 0.0, count: safeBuckets)
    var decodedFrames: Int64 = 0

    while let sampleBuffer = output.copyNextSampleBuffer() {
      guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
      let byteCount = CMBlockBufferGetDataLength(blockBuffer)
      let floatCount = byteCount / MemoryLayout<Float>.size
      var floats = [Float](repeating: 0, count: floatCount)
      CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: byteCount, destination: &floats)

      let frameCount = Int64(floatCount) / channels
      let denom = max(estimatedFrames, decodedFrames + frameCount)
      for f in 0..<Int(frameCount) {
        var framePeak = 0.0
        for c in 0..<Int(channels) {
          let v = Double(abs(floats[f * Int(channels) + c]))
          if v > framePeak { framePeak = v }
        }
        let bucket = min(safeBuckets - 1, max(0, Int(((decodedFrames + Int64(f)) * Int64(safeBuckets)) / denom)))
        if framePeak > peaks[bucket] {
          peaks[bucket] = min(1.0, framePeak)
        }
      }
      decodedFrames += frameCount
    }

    let durationMs = max(Int64(durationSec * 1000.0), (decodedFrames * 1000) / max(1, sampleRate))
    return AudioAnalysisResult(
      durationMs: durationMs,
      sampleRate: sampleRate,
      channels: channels,
      waveformPeaks: peaks
    )
  }

  static func renderAudioSegment(
    request: AudioRenderSegmentRequest
  ) throws -> AudioRenderResult {
    let inUrl = URL(fileURLWithPath: request.inputPath)
    let outUrl = URL(fileURLWithPath: request.outputPath)
    try FileManager.default.createDirectory(at: outUrl.deletingLastPathComponent(), withIntermediateDirectories: true)
    if FileManager.default.fileExists(atPath: outUrl.path) {
      try FileManager.default.removeItem(at: outUrl)
    }

    let asset = AVURLAsset(url: inUrl)
    guard let track = asset.tracks(withMediaType: .audio).first else {
      throw NSError(domain: "BurnAudioStudio", code: 1, userInfo: [NSLocalizedDescriptionKey: "No audio track found"])
    }

    let formatDesc = track.formatDescriptions.first as! CMAudioFormatDescription?
    let asbd = formatDesc.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
    let sampleRate = Double(asbd?.mSampleRate ?? 44100.0)
    let channels = Int(max(1, min(2, asbd?.mChannelsPerFrame ?? 2)))

    let reader = try AVAssetReader(asset: asset)
    let startSec = Double(max(0, request.startMs)) / 1000.0
    let assetDurationSec = CMTimeGetSeconds(asset.duration)
    let endSec = request.endMs > 0 ? min(assetDurationSec, Double(request.endMs) / 1000.0) : assetDurationSec
    reader.timeRange = CMTimeRange(
      start: CMTime(seconds: startSec, preferredTimescale: 44100),
      duration: CMTime(seconds: max(0.01, endSec - startSec), preferredTimescale: 44100)
    )

    let outputSettings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVLinearPCMBitDepthKey: 32,
      AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsNonInterleaved: false,
      AVSampleRateKey: sampleRate,
      AVNumberOfChannelsKey: channels,
    ]
    let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
    reader.add(readerOutput)
    reader.startReading()

    var samples: [Float] = []
    while let sampleBuffer = readerOutput.copyNextSampleBuffer() {
      guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
      let byteCount = CMBlockBufferGetDataLength(blockBuffer)
      let floatCount = byteCount / MemoryLayout<Float>.size
      var chunk = [Float](repeating: 0, count: floatCount)
      CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: byteCount, destination: &chunk)
      samples.append(contentsOf: chunk)
    }

    let totalFrames = samples.count / channels
    let fadeInFramesRaw = Int((Double(max(0, request.fadeInMs)) / 1000.0) * sampleRate)
    let fadeOutFramesRaw = Int((Double(max(0, request.fadeOutMs)) / 1000.0) * sampleRate)
    var fadeInFrames = min(totalFrames, fadeInFramesRaw)
    var fadeOutFrames = min(totalFrames, fadeOutFramesRaw)
    if fadeInFrames + fadeOutFrames > totalFrames && (fadeInFrames + fadeOutFrames) > 0 {
      let scale = Double(totalFrames) / Double(fadeInFrames + fadeOutFrames)
      fadeInFrames = Int(Double(fadeInFrames) * scale)
      fadeOutFrames = totalFrames - fadeInFrames
    }

    let linearGain = pow(10.0, max(-24.0, min(24.0, request.gainDb)) / 20.0)
    for i in 0..<totalFrames {
      var env = 1.0
      if fadeInFrames > 0 && i < fadeInFrames {
        env *= 0.5 - 0.5 * cos(Double.pi * Double(i) / Double(fadeInFrames))
      }
      if fadeOutFrames > 0 && i >= totalFrames - fadeOutFrames {
        env *= 0.5 - 0.5 * cos(Double.pi * Double(totalFrames - 1 - i) / Double(fadeOutFrames))
      }
      let base = i * channels
      for c in 0..<channels {
        let v = Double(samples[base + c]) * linearGain * env
        samples[base + c] = Float(softLimit(v))
      }
    }

    let pcmFormat = AVAudioFormat(
      commonFormat: .pcmFormatFloat32,
      sampleRate: sampleRate,
      channels: AVAudioChannelCount(channels),
      interleaved: true
    )!
    let pcmBuffer = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(totalFrames))!
    pcmBuffer.frameLength = AVAudioFrameCount(totalFrames)
    let dst = pcmBuffer.floatChannelData![0]
    samples.withUnsafeBufferPointer { ptr in
      dst.initialize(from: ptr.baseAddress!, count: samples.count)
    }

    let fmt = request.outputFormat.lowercased()
    let mimeType: String
    if fmt == "wav" {
      let wavSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: channels,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
      ]
      let audioFile = try AVAudioFile(forWriting: outUrl, settings: wavSettings)
      try audioFile.write(from: pcmBuffer)
      mimeType = "audio/wav"
    } else {
      let aacSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: channels,
        AVEncoderBitRateKey: max(96, min(320, Int(request.bitrateKbps))) * 1000,
      ]
      let audioFile = try AVAudioFile(forWriting: outUrl, settings: aacSettings)
      try audioFile.write(from: pcmBuffer)
      mimeType = "audio/mp4"
    }

    let attrs = try FileManager.default.attributesOfItem(atPath: outUrl.path)
    let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
    let durationMs = Int64((Double(totalFrames) * 1000.0) / max(1.0, sampleRate))

    return AudioRenderResult(
      outputPath: outUrl.path,
      durationMs: durationMs,
      fileSizeBytes: size,
      mimeType: mimeType
    )
  }

  private static func softLimit(_ x: Double) -> Double {
    let threshold = 0.92
    let absX = abs(x)
    if absX <= threshold { return x }
    let excess = (absX - threshold) / (1.0 - threshold)
    let compressed = threshold + (1.0 - threshold) * tanh(excess)
    return x < 0.0 ? -compressed : compressed
  }
}
