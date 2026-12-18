package app.peel.peel_native

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build
import android.os.SystemClock
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Turns part of an audio file, or a video's sound track, into the Opus
 * packets of a WhatsApp sticker sound: mono, 48 kHz, about 32 kbps, at most
 * 9.9 seconds. Dart wraps the packets in an Ogg file
 * (lib/sticker_engine/sticker_sound.dart).
 *
 * Android's Opus encoder arrived in Android 10, so older phones get null and
 * their packs go without sound.
 */
object StickerSoundEncoder {
    private const val RATE = 48000
    private const val MAX_MS = 9900L
    private const val TIMEOUT_US = 10_000L
    // A codec can keep returning INFO_TRY_AGAIN_LATER forever. Share one
    // budget across decoding and encoding, including the final EOS drain.
    private const val JOB_TIMEOUT_MS = 15_000L

    fun encode(path: String, startMs: Long, durationMs: Long): OpusClip? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || durationMs <= 0) return null
        if (startMs > Long.MAX_VALUE / 1000 - MAX_MS) return null
        val deadline = SystemClock.elapsedRealtime() + JOB_TIMEOUT_MS
        val samples = readMono(path, startMs.coerceAtLeast(0), min(durationMs, MAX_MS), deadline)
            ?: return null
        if (samples.isEmpty()) return null
        normalize(samples)
        return encodeOpus(samples, deadline)
    }

    /** The sound as mono 48 kHz floats; null when the file has no sound. */
    private fun readMono(path: String, startMs: Long, durationMs: Long, deadline: Long): FloatArray? {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(path)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: return null
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            val startUs = startMs * 1000
            val endUs = (startMs + durationMs) * 1000
            extractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)

            var sourceRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            if (sourceRate <= 0 || channels <= 0) return null
            val decoder = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            var mono: FloatArray? = null
            var written = 0
            try {
                decoder.configure(format, null, null, 0)
                decoder.start()
                val info = MediaCodec.BufferInfo()
                var inputDone = false
                var outputDone = false
                while (!outputDone) {
                    check(SystemClock.elapsedRealtime() < deadline) { "Audio decoding timed out" }
                    if (!inputDone) {
                        val i = decoder.dequeueInputBuffer(TIMEOUT_US)
                        if (i >= 0) {
                            val buffer = decoder.getInputBuffer(i)!!
                            val size = extractor.readSampleData(buffer, 0)
                            if (size < 0 || extractor.sampleTime > endUs) {
                                decoder.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                inputDone = true
                            } else {
                                decoder.queueInputBuffer(i, 0, size, extractor.sampleTime, 0)
                                extractor.advance()
                            }
                        }
                    }
                    val o = decoder.dequeueOutputBuffer(info, TIMEOUT_US)
                    when {
                        o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            val out = decoder.outputFormat
                            val newRate = out.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                            channels = out.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                            if (newRate <= 0 || channels <= 0) return null
                            if (newRate != sourceRate) {
                                if (written > 0) return null
                                sourceRate = newRate
                                mono = null
                            }
                        }
                        o >= 0 -> {
                            // Bound storage even for broken timestamps. Cap the
                            // decoder's claimed rate before allocating up to 10 s.
                            if (sourceRate > 384_000) return null
                            val samples = mono ?: FloatArray(((durationMs * sourceRate + 999) / 1000).toInt())
                                .also { mono = it }
                            val buffer = decoder.getOutputBuffer(o)!!
                            buffer.position(info.offset)
                            buffer.limit(info.offset + info.size)
                            val pcm = buffer.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                            val frames = pcm.remaining() / channels
                            for (f in 0 until frames) {
                                val t = info.presentationTimeUs + f * 1_000_000L / sourceRate
                                if (t !in startUs until endUs) continue
                                var sum = 0f
                                for (c in 0 until channels) sum += pcm.get(f * channels + c) / 32768f
                                samples[written++] = sum / channels
                                if (written == samples.size) break
                            }
                            decoder.releaseOutputBuffer(o, false)
                            outputDone = written == samples.size || info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                        }
                    }
                }
            } finally {
                // release() works even when configure() or start() failed.
                decoder.release()
            }
            val samples = mono ?: return null
            return resample(if (written == samples.size) samples else samples.copyOf(written), sourceRate, durationMs)
        } finally {
            extractor.release()
        }
    }

    /** Linear resampling to 48 kHz; fine for short sticker sounds. */
    private fun resample(input: FloatArray, fromRate: Int, maxMs: Long): FloatArray {
        val limit = (maxMs * RATE / 1000).toInt()
        if (fromRate == RATE) return if (input.size > limit) input.copyOf(limit) else input
        if (input.isEmpty()) return input
        val count = min((input.size.toLong() * RATE / fromRate).toInt(), limit)
        val step = fromRate.toDouble() / RATE
        return FloatArray(count) { i ->
            val x = i * step
            val a = x.toInt().coerceAtMost(input.size - 1)
            val b = (a + 1).coerceAtMost(input.size - 1)
            val frac = (x - a).toFloat()
            input[a] * (1 - frac) + input[b] * frac
        }
    }

    /**
     * Lifts quiet sounds so stickers play at a similar level: the loudest
     * peak goes to about -1 dB, with at most 4× (12 dB) of gain. Never makes
     * anything quieter.
     */
    private fun normalize(samples: FloatArray) {
        val peak = samples.maxOf { abs(it) }
        if (peak < 0.001f) return
        val gain = min(0.89f / peak, 4f)
        if (gain <= 1.01f) return
        for (i in samples.indices) samples[i] *= gain
    }

    private fun encodeOpus(samples: FloatArray, deadline: Long): OpusClip {
        val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, RATE, 1).apply {
            setInteger(MediaFormat.KEY_BIT_RATE, 32000)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 960 * 2 * 4)
        }
        val encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS)
        val packets = ArrayList<ByteArray>()
        var preSkip = 312L
        try {
            encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            encoder.start()
            val info = MediaCodec.BufferInfo()
            var fed = 0
            var inputDone = false
            var outputDone = false
            while (!outputDone) {
                check(SystemClock.elapsedRealtime() < deadline) { "Opus encoding timed out" }
                if (!inputDone) {
                    val i = encoder.dequeueInputBuffer(TIMEOUT_US)
                    if (i >= 0) {
                        val buffer = encoder.getInputBuffer(i)!!.order(ByteOrder.LITTLE_ENDIAN)
                        buffer.clear()
                        val count = min(buffer.capacity() / 2, samples.size - fed)
                        for (k in 0 until count) {
                            val v = (samples[fed + k] * 32767f).roundToInt().coerceIn(-32768, 32767)
                            buffer.putShort(v.toShort())
                        }
                        val timeUs = fed * 1_000_000L / RATE
                        fed += count
                        if (fed >= samples.size) {
                            encoder.queueInputBuffer(i, 0, count * 2, timeUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            encoder.queueInputBuffer(i, 0, count * 2, timeUs, 0)
                        }
                    }
                }
                val o = encoder.dequeueOutputBuffer(info, TIMEOUT_US)
                when {
                    o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED ->
                        encoder.outputFormat.getByteBuffer("csd-0")?.let { csd ->
                            opusHeadPreSkip(ByteArray(csd.remaining()).also { csd.get(it) })?.let { preSkip = it }
                        }
                    o >= 0 -> {
                        val buffer = encoder.getOutputBuffer(o)!!
                        buffer.position(info.offset)
                        buffer.limit(info.offset + info.size)
                        val bytes = ByteArray(info.size).also { buffer.get(it) }
                        if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) {
                            opusHeadPreSkip(bytes)?.let { preSkip = it }
                        } else if (bytes.isNotEmpty()) {
                            packets.add(bytes)
                        }
                        encoder.releaseOutputBuffer(o, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                    }
                }
            }
        } finally {
            encoder.release()
        }
        check(packets.isNotEmpty()) { "Opus encoding made nothing" }
        return OpusClip(preSkip = preSkip, sampleCount = samples.size.toLong(), packets = packets)
    }

    /** The pre-skip from an OpusHead found anywhere in [bytes]. */
    private fun opusHeadPreSkip(bytes: ByteArray): Long? {
        val magic = "OpusHead".toByteArray()
        for (i in 0..bytes.size - 19) {
            if ((magic.indices).all { bytes[i + it] == magic[it] }) {
                return ((bytes[i + 10].toInt() and 0xFF) or ((bytes[i + 11].toInt() and 0xFF) shl 8)).toLong()
            }
        }
        return null
    }
}
