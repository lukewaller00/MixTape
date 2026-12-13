package com.burndrop.burn_transport

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.tanh

/**
 * Native Android audio DSP processor powered by [MediaExtractor], [MediaCodec],
 * and [MediaMuxer].
 *
 * Supports:
 * - Waveform envelope extraction across MP3, M4A/AAC, FLAC, WAV, and OGG/Opus.
 * - Sample-accurate trimming (`startMs`..`endMs`), dB gain (`-24..+24 dB`) with
 *   smooth `tanh` soft-clipping limiter, and cosine fade-in / fade-out.
 * - Export to AAC-LC `.m4a` (`audio/mp4`) or 16-bit PCM `.wav` (`audio/wav`).
 */
object AudioStudioProcessor {

    private const val TIMEOUT_US = 10_000L

    fun analyzeAudioFile(filePath: String, bucketCount: Int): AudioAnalysisResult {
        val file = File(filePath)
        require(file.exists() && file.isFile) { "Audio file does not exist: $filePath" }

        val safeBuckets = bucketCount.coerceIn(8, 512)
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        try {
            extractor.setDataSource(file.absolutePath)
            val trackIndex = selectAudioTrack(extractor)
            require(trackIndex >= 0) { "No audio track found in $filePath" }

            extractor.selectTrack(trackIndex)
            val inputFormat = extractor.getTrackFormat(trackIndex)
            val mime = inputFormat.getString(MediaFormat.KEY_MIME)
                ?: throw IllegalArgumentException("Missing audio MIME type")
            val durationUs = if (inputFormat.containsKey(MediaFormat.KEY_DURATION)) {
                inputFormat.getLong(MediaFormat.KEY_DURATION)
            } else {
                0L
            }
            var sampleRate = if (inputFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                inputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            } else {
                44100
            }
            var channels = if (inputFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                inputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            } else {
                2
            }

            decoder = MediaCodec.createDecoderByType(mime)
            decoder.configure(inputFormat, null, null, 0)
            decoder.start()

            val peaks = DoubleArray(safeBuckets)
            val bufferInfo = MediaCodec.BufferInfo()
            var sawInputEos = false
            var sawOutputEos = false
            var decodedFrames = 0L
            val estimatedTotalFrames =
                if (durationUs > 0L) ((durationUs * sampleRate) / 1_000_000L).coerceAtLeast(1L) else 0L

            while (!sawOutputEos) {
                if (!sawInputEos) {
                    val inIdx = decoder.dequeueInputBuffer(TIMEOUT_US)
                    if (inIdx >= 0) {
                        val inBuf = decoder.getInputBuffer(inIdx)
                        if (inBuf != null) {
                            val sampleSize = extractor.readSampleData(inBuf, 0)
                            if (sampleSize < 0) {
                                decoder.queueInputBuffer(
                                    inIdx,
                                    0,
                                    0,
                                    0L,
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                                )
                                sawInputEos = true
                            } else {
                                val ptsUs = extractor.sampleTime.coerceAtLeast(0L)
                                decoder.queueInputBuffer(inIdx, 0, sampleSize, ptsUs, 0)
                                extractor.advance()
                            }
                        }
                    }
                }

                val outIdx = decoder.dequeueOutputBuffer(bufferInfo, TIMEOUT_US)
                when {
                    outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outFmt = decoder.outputFormat
                        if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                            sampleRate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        }
                        if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                            channels = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
                        }
                    }
                    outIdx >= 0 -> {
                        val outBuf = decoder.getOutputBuffer(outIdx)
                        if (outBuf != null && bufferInfo.size > 0) {
                            outBuf.position(bufferInfo.offset)
                            outBuf.limit(bufferInfo.offset + bufferInfo.size)
                            val frameBytes = channels * 2
                            val frameCount = bufferInfo.size / frameBytes
                            val pcm = outBuf.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                            val totalFramesEstimate = max(estimatedTotalFrames, decodedFrames + frameCount)

                            for (f in 0 until frameCount) {
                                var framePeak = 0.0
                                for (c in 0 until channels) {
                                    val s = pcm.get(f * channels + c).toInt()
                                    val v = abs(s) / 32768.0
                                    if (v > framePeak) framePeak = v
                                }
                                val bucketIdx = if (totalFramesEstimate > 0L) {
                                    (((decodedFrames + f) * safeBuckets) / totalFramesEstimate)
                                        .toInt()
                                        .coerceIn(0, safeBuckets - 1)
                                } else {
                                    0
                                }
                                if (framePeak > peaks[bucketIdx]) {
                                    peaks[bucketIdx] = framePeak.coerceIn(0.0, 1.0)
                                }
                            }
                            decodedFrames += frameCount
                        }
                        decoder.releaseOutputBuffer(outIdx, false)
                        if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            sawOutputEos = true
                        }
                    }
                }
            }

            val measuredDurationMs = ((decodedFrames * 1000L) / sampleRate.coerceAtLeast(1)).let {
                if (it > 0L) it else (durationUs / 1000L)
            }

            return AudioAnalysisResult(
                durationMs = measuredDurationMs,
                sampleRate = sampleRate.toLong(),
                channels = channels.toLong(),
                waveformPeaks = peaks.toList(),
            )
        } finally {
            try {
                decoder?.stop()
            } catch (_: Exception) {}
            try {
                decoder?.release()
            } catch (_: Exception) {}
            try {
                extractor.release()
            } catch (_: Exception) {}
        }
    }

    fun renderAudioSegment(request: AudioRenderSegmentRequest): AudioRenderResult {
        val inFile = File(request.inputPath)
        require(inFile.exists() && inFile.isFile) { "Input audio not found: ${request.inputPath}" }

        val outFile = File(request.outputPath)
        outFile.parentFile?.mkdirs()
        if (outFile.exists()) outFile.delete()

        val decoded = decodeTrimmedPcm(
            inputFile = inFile,
            startMs = request.startMs.coerceAtLeast(0L),
            endMs = request.endMs,
        )

        val processedPcm = applyDspEffects(
            pcm = decoded.samples,
            sampleRate = decoded.sampleRate,
            channels = decoded.channels,
            fadeInMs = request.fadeInMs.coerceAtLeast(0L),
            fadeOutMs = request.fadeOutMs.coerceAtLeast(0L),
            gainDb = request.gainDb,
        )

        val totalFrames = processedPcm.size / decoded.channels
        val actualDurationMs = ((totalFrames.toLong() * 1000L) / decoded.sampleRate.coerceAtLeast(1))

        val format = request.outputFormat.lowercase().trim()
        return if (format == "wav") {
            writeWavFile(
                outFile = outFile,
                samples = processedPcm,
                sampleRate = decoded.sampleRate,
                channels = decoded.channels,
            )
            AudioRenderResult(
                outputPath = outFile.absolutePath,
                durationMs = actualDurationMs,
                fileSizeBytes = outFile.length(),
                mimeType = "audio/wav",
            )
        } else {
            val bitrateBps = (request.bitrateKbps.toInt().coerceIn(96, 320)) * 1000
            encodeM4aAacFile(
                outFile = outFile,
                samples = processedPcm,
                sampleRate = decoded.sampleRate,
                channels = decoded.channels,
                bitrateBps = bitrateBps,
            )
            AudioRenderResult(
                outputPath = outFile.absolutePath,
                durationMs = actualDurationMs,
                fileSizeBytes = outFile.length(),
                mimeType = "audio/mp4",
            )
        }
    }

    private data class DecodedPcm(
        val samples: ShortArray,
        val sampleRate: Int,
        val channels: Int,
    )

    private fun decodeTrimmedPcm(
        inputFile: File,
        startMs: Long,
        endMs: Long,
    ): DecodedPcm {
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        try {
            extractor.setDataSource(inputFile.absolutePath)
            val trackIndex = selectAudioTrack(extractor)
            require(trackIndex >= 0) { "No audio track found in ${inputFile.absolutePath}" }
            extractor.selectTrack(trackIndex)

            val inputFormat = extractor.getTrackFormat(trackIndex)
            val mime = inputFormat.getString(MediaFormat.KEY_MIME)
                ?: throw IllegalArgumentException("Missing MIME type")

            var sampleRate = if (inputFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                inputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            } else {
                44100
            }
            var channels = if (inputFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                inputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceIn(1, 2)
            } else {
                2
            }

            val startUs = startMs * 1000L
            val endUs = if (endMs > 0L) endMs * 1000L else Long.MAX_VALUE
            require(endUs > startUs) { "endMs must be greater than startMs" }

            if (startUs > 0L) {
                // Seek slightly prior for codec priming, then trim exact frames below.
                extractor.seekTo(max(0L, startUs - 200_000L), MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            }

            decoder = MediaCodec.createDecoderByType(mime)
            decoder.configure(inputFormat, null, null, 0)
            decoder.start()

            val bufferInfo = MediaCodec.BufferInfo()
            var sawInputEos = false
            var sawOutputEos = false

            // Collect into chunk list to avoid repeated large array copies.
            val collected = ArrayList<ShortArray>()
            var totalShorts = 0

            while (!sawOutputEos) {
                if (!sawInputEos) {
                    val inIdx = decoder.dequeueInputBuffer(TIMEOUT_US)
                    if (inIdx >= 0) {
                        val inBuf = decoder.getInputBuffer(inIdx)
                        if (inBuf != null) {
                            val sampleSize = extractor.readSampleData(inBuf, 0)
                            val ptsUs = extractor.sampleTime
                            if (sampleSize < 0 || (endUs < Long.MAX_VALUE && ptsUs > endUs + 250_000L)) {
                                decoder.queueInputBuffer(
                                    inIdx,
                                    0,
                                    0,
                                    0L,
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                                )
                                sawInputEos = true
                            } else {
                                decoder.queueInputBuffer(inIdx, 0, sampleSize, ptsUs.coerceAtLeast(0L), 0)
                                extractor.advance()
                            }
                        }
                    }
                }

                val outIdx = decoder.dequeueOutputBuffer(bufferInfo, TIMEOUT_US)
                when {
                    outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outFmt = decoder.outputFormat
                        if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                            sampleRate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        }
                        if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                            channels = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceIn(1, 2)
                        }
                    }
                    outIdx >= 0 -> {
                        val outBuf = decoder.getOutputBuffer(outIdx)
                        if (outBuf != null && bufferInfo.size > 0) {
                            outBuf.position(bufferInfo.offset)
                            outBuf.limit(bufferInfo.offset + bufferInfo.size)
                            val frameBytes = channels * 2
                            val frameCount = bufferInfo.size / frameBytes
                            val chunkStartUs = bufferInfo.presentationTimeUs
                            val frameDurationUs = 1_000_000.0 / sampleRate.coerceAtLeast(1)

                            val pcm = outBuf.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                            val rawShorts = ShortArray(frameCount * channels)
                            pcm.get(rawShorts)

                            var firstFrame = -1
                            var lastFrame = -1
                            for (f in 0 until frameCount) {
                                val fUs = chunkStartUs + (f * frameDurationUs).toLong()
                                if (fUs >= startUs && fUs < endUs) {
                                    if (firstFrame < 0) firstFrame = f
                                    lastFrame = f
                                }
                            }
                            if (firstFrame >= 0 && lastFrame >= firstFrame) {
                                val fromIdx = firstFrame * channels
                                val toIdx = (lastFrame + 1) * channels
                                val slice = rawShorts.copyOfRange(fromIdx, toIdx)
                                collected.add(slice)
                                totalShorts += slice.size
                            }
                        }
                        decoder.releaseOutputBuffer(outIdx, false)
                        if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            sawOutputEos = true
                        }
                    }
                }
            }

            require(totalShorts > 0) { "Selected trim range contains no audio frames." }
            val merged = ShortArray(totalShorts)
            var pos = 0
            for (chunk in collected) {
                System.arraycopy(chunk, 0, merged, pos, chunk.size)
                pos += chunk.size
            }
            return DecodedPcm(merged, sampleRate, channels)
        } finally {
            try {
                decoder?.stop()
            } catch (_: Exception) {}
            try {
                decoder?.release()
            } catch (_: Exception) {}
            try {
                extractor.release()
            } catch (_: Exception) {}
        }
    }

    private fun applyDspEffects(
        pcm: ShortArray,
        sampleRate: Int,
        channels: Int,
        fadeInMs: Long,
        fadeOutMs: Long,
        gainDb: Double,
    ): ShortArray {
        val outFrames = pcm.size / channels
        if (outFrames <= 0) return pcm

        val fadeInFramesRaw = ((fadeInMs.coerceIn(0L, 60_000L) * sampleRate) / 1000L).toInt()
        val fadeOutFramesRaw = ((fadeOutMs.coerceIn(0L, 60_000L) * sampleRate) / 1000L).toInt()

        var fadeInFrames = fadeInFramesRaw.coerceIn(0, outFrames)
        var fadeOutFrames = fadeOutFramesRaw.coerceIn(0, outFrames)
        if (fadeInFrames + fadeOutFrames > outFrames) {
            val scale = outFrames.toDouble() / (fadeInFrames + fadeOutFrames).toDouble()
            fadeInFrames = (fadeInFrames * scale).toInt()
            fadeOutFrames = outFrames - fadeInFrames
        }

        val linearGain = 10.0.pow(gainDb.coerceIn(-24.0, 24.0) / 20.0)
        val out = ShortArray(pcm.size)

        for (i in 0 until outFrames) {
            var env = 1.0
            if (fadeInFrames > 0 && i < fadeInFrames) {
                val t = i.toDouble() / fadeInFrames.toDouble()
                env *= 0.5 - 0.5 * cos(PI * t)
            }
            if (fadeOutFrames > 0 && i >= outFrames - fadeOutFrames) {
                val t = (outFrames - 1 - i).toDouble() / fadeOutFrames.toDouble()
                env *= 0.5 - 0.5 * cos(PI * t)
            }

            val base = i * channels
            for (c in 0 until channels) {
                val norm = (pcm[base + c].toDouble() / 32768.0) * linearGain * env
                val limited = softLimit(norm)
                out[base + c] = (limited * 32767.0).roundToInt().coerceIn(-32768, 32767).toShort()
            }
        }
        return out
    }

    private fun softLimit(x: Double): Double {
        val threshold = 0.92
        val absX = abs(x)
        if (absX <= threshold) return x
        val excess = (absX - threshold) / (1.0 - threshold)
        val compressed = threshold + (1.0 - threshold) * tanh(excess)
        return if (x < 0.0) -compressed else compressed
    }

    private fun writeWavFile(
        outFile: File,
        samples: ShortArray,
        sampleRate: Int,
        channels: Int,
    ) {
        val dataBytes = samples.size * 2
        val totalBytes = 44 + dataBytes
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        header.put("RIFF".toByteArray(Charsets.US_ASCII))
        header.putInt(totalBytes - 8)
        header.put("WAVE".toByteArray(Charsets.US_ASCII))
        header.put("fmt ".toByteArray(Charsets.US_ASCII))
        header.putInt(16)
        header.putShort(1.toShort())
        header.putShort(channels.toShort())
        header.putInt(sampleRate)
        header.putInt(sampleRate * channels * 2)
        header.putShort((channels * 2).toShort())
        header.putShort(16.toShort())
        header.put("data".toByteArray(Charsets.US_ASCII))
        header.putInt(dataBytes)

        val pcmBuf = ByteBuffer.allocate(dataBytes).order(ByteOrder.LITTLE_ENDIAN)
        for (s in samples) {
            pcmBuf.putShort(s)
        }

        RandomAccessFile(outFile, "rw").use { raf ->
            raf.setLength(0)
            raf.write(header.array())
            raf.write(pcmBuf.array())
        }
    }

    private fun encodeM4aAacFile(
        outFile: File,
        samples: ShortArray,
        sampleRate: Int,
        channels: Int,
        bitrateBps: Int,
    ) {
        val mime = MediaFormat.MIMETYPE_AUDIO_AAC
        val format = MediaFormat.createAudioFormat(mime, sampleRate, channels).apply {
            setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            setInteger(MediaFormat.KEY_BIT_RATE, bitrateBps)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 32 * 1024)
        }

        val encoder = MediaCodec.createEncoderByType(mime)
        val muxer = MediaMuxer(outFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        var muxerStarted = false
        var muxerTrack = -1

        try {
            encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            encoder.start()

            val bufferInfo = MediaCodec.BufferInfo()
            val totalShorts = samples.size
            var shortOffset = 0
            var inputEos = false
            var outputEos = false
            val frameBytes = channels * 2

            while (!outputEos) {
                if (!inputEos) {
                    val inIdx = encoder.dequeueInputBuffer(TIMEOUT_US)
                    if (inIdx >= 0) {
                        val inBuf = encoder.getInputBuffer(inIdx)
                        if (inBuf != null) {
                            inBuf.clear()
                            if (shortOffset >= totalShorts) {
                                val endPtsUs = ((totalShorts / channels).toLong() * 1_000_000L) / sampleRate
                                encoder.queueInputBuffer(
                                    inIdx,
                                    0,
                                    0,
                                    endPtsUs,
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                                )
                                inputEos = true
                            } else {
                                val maxShorts = inBuf.remaining() / 2
                                val toWrite = min(maxShorts - (maxShorts % channels), totalShorts - shortOffset)
                                val ptsUs = ((shortOffset / channels).toLong() * 1_000_000L) / sampleRate
                                val little = inBuf.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                                little.put(samples, shortOffset, toWrite)
                                val writtenBytes = toWrite * 2
                                inBuf.limit(writtenBytes)
                                encoder.queueInputBuffer(inIdx, 0, writtenBytes, ptsUs, 0)
                                shortOffset += toWrite
                            }
                        }
                    }
                }

                val outIdx = encoder.dequeueOutputBuffer(bufferInfo, TIMEOUT_US)
                when {
                    outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        if (!muxerStarted) {
                            muxerTrack = muxer.addTrack(encoder.outputFormat)
                            muxer.start()
                            muxerStarted = true
                        }
                    }
                    outIdx >= 0 -> {
                        val outBuf = encoder.getOutputBuffer(outIdx)
                        if (outBuf != null && bufferInfo.size > 0 &&
                            (bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0 &&
                            muxerStarted
                        ) {
                            outBuf.position(bufferInfo.offset)
                            outBuf.limit(bufferInfo.offset + bufferInfo.size)
                            muxer.writeSampleData(muxerTrack, outBuf, bufferInfo)
                        }
                        encoder.releaseOutputBuffer(outIdx, false)
                        if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            outputEos = true
                        }
                    }
                }
            }
        } finally {
            try {
                encoder.stop()
            } catch (_: Exception) {}
            try {
                encoder.release()
            } catch (_: Exception) {}
            try {
                if (muxerStarted) muxer.stop()
            } catch (_: Exception) {}
            try {
                muxer.release()
            } catch (_: Exception) {}
        }
    }

    private fun selectAudioTrack(extractor: MediaExtractor): Int {
        for (i in 0 until extractor.trackCount) {
            val fmt = extractor.getTrackFormat(i)
            val mime = fmt.getString(MediaFormat.KEY_MIME) ?: continue
            if (mime.startsWith("audio/")) return i
        }
        return -1
    }
}
